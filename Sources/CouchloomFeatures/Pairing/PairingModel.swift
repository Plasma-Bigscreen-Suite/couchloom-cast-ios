import CouchloomClient
import CouchloomCore
import CouchloomProtocol
import Foundation
import Observation

/// Why a pairing came to nothing. Nothing was stored, and nothing was shared.
public enum PairingProblem: Sendable, Equatable {
    case declined, expired, canceled
    /// The TV shows no pairing code.
    case closed
    case tooManyTries, tooManyDevices, unsupportedVersion, unreachable
    /// iOS does not let the app use the local network, so nothing can be reached.
    case localNetworkDenied
    case failed
    /// The TV agreed, and this device could not keep the credential.
    case notSaved
    /// Something else than the expected TV answered.
    case identityMismatch(host: String)
}

/// The sheet for connecting to a TV: finding it, its address or its QR code, and the pairing itself. One
/// is made each time the sheet opens.
@MainActor @Observable public final class PairingModel {
    /// The screens over Find a TV.
    public enum Page: Sendable, Hashable {
        case address, scan, pairing
    }

    /// How far the pairing is. `name` is nil while only an address is known.
    public enum Step: Sendable, Equatable {
        case contacting(name: String?)
        /// `identity`: the start of the TV's pin.
        case verify(name: String, identity: String, address: String, matchesDiscovery: Bool)
        case enterCode(name: String, problem: CodeIssue?)
        case checkingCode(name: String)
        case waiting(name: String, confirmCode: String, expiresAt: Date)
        case approved
        case failed(PairingProblem, name: String?)
    }

    public enum CodeIssue: Sendable, Equatable {
        case malformed, wrong, expired, unreachable
    }

    public enum AddressIssue: Sendable, Equatable {
        /// Not an address.
        case malformed
        /// The TV of the scanned code is not where the code says: its address is needed too.
        case notWhereTheCodeSays
    }

    public var path: [Page]
    public private(set) var step = Step.contacting(name: nil)
    public private(set) var addressIssue: AddressIssue?
    /// What was scanned is no pairing code.
    public private(set) var isWrongCode = false
    /// A code was to be typed and it is not clear for which TV.
    public private(set) var mustChooseTV = false
    public let nearby: Nearby
    public let deviceName: String
    /// Something shared is sent once a TV is paired.
    public let hasWaitingShare: Bool
    @ObservationIgnored public let timing: ClientTiming

    @ObservationIgnored private let services: AppServices
    @ObservationIgnored private let approved: @MainActor (PairingGrant) async -> Bool
    @ObservationIgnored private var target: PairingTarget?
    /// A scanned code whose TV could not be reached.
    @ObservationIgnored private var scannedTarget: PairingTarget?
    @ObservationIgnored private var session: PairingSession?
    @ObservationIgnored private var following: Task<Void, Never>?

    /// `approved` keeps the grant, and says whether it could.
    init(
        start: ConnectStart, services: AppServices, nearby: Nearby, hasWaitingShare: Bool,
        approved: @escaping @MainActor (PairingGrant) async -> Bool
    ) {
        path = start == .scan ? [.scan] : []
        self.services = services
        self.nearby = nearby
        self.hasWaitingShare = hasWaitingShare
        self.approved = approved
        deviceName = services.deviceName
        timing = services.timing
    }

    // MARK: The sheet

    public func appear() { nearby.start(.connecting) }

    /// The sheet is gone: a pairing that is not done is given up.
    public func disappear() {
        nearby.stop(.connecting)
        abandon()
    }

    // MARK: The ways to begin

    public func pick(_ tv: DiscoveredTV) { begin(PairingTarget(discovered: tv)) }

    /// "Enter pairing code": a code always belongs to one TV, the only one nearby or one the person names.
    public func enterCode() {
        switch nearby.tvs.count {
        case 0: open(.address)
        case 1: pick(nearby.tvs[0])
        default: mustChooseTV = true
        }
    }

    /// Opens the address or the scanner.
    public func open(_ page: Page) {
        addressIssue = nil
        scannedTarget = nil
        isWrongCode = false
        mustChooseTV = false
        path.append(page)
    }

    public func submit(address typed: String) {
        guard let endpoint = TypedAddress.parse(typed) else { return addressIssue = .malformed }
        var target = scannedTarget ?? PairingTarget(endpoint: endpoint)
        target.endpoint = endpoint
        begin(target)
    }

    /// The scanner read something.
    public func scanned(_ text: String) {
        // The camera may still see the code while the next screen comes.
        guard path.last == .scan else { return }
        guard let code = PairingQR(text) else { return isWrongCode = true }
        begin(PairingTarget(qr: code, discovered: nearby.tvs))
    }

    /// "Enter the code instead".
    public func leaveScanner() { path = [] }

    // MARK: The pairing

    public func confirmIdentity() {
        let session = session
        Task { await session?.confirmIdentity() }
    }

    public func submit(code: String) {
        let session = session
        Task { await session?.enter(code: code) }
    }

    public func tryAgain() { if let target { begin(target) } }

    public func scanAgain() {
        abandon()
        isWrongCode = false
        path = [.scan]
    }

    /// Leaves the pairing for the screen it began on.
    public func close() {
        abandon()
        path.removeAll { $0 == .pairing }
    }

    private func abandon() {
        following?.cancel()
        let session = session
        self.session = nil
        Task { await session?.cancel() }
    }

    private func begin(_ target: PairingTarget) {
        abandon()
        self.target = target
        addressIssue = nil
        isWrongCode = false
        mustChooseTV = false
        step = .contacting(name: target.name)
        if path.last != .pairing { path.append(.pairing) }
        let session = PairingSession(
            target: target, deviceName: deviceName, factory: services.transports, resolver: services.resolver,
            timing: services.timing)
        self.session = session
        following = Task { [weak self] in
            let states = await session.states()
            await session.start()
            for await state in states {
                if Task.isCancelled { return }
                await self?.adopt(state, target)
            }
        }
    }

    private func adopt(_ state: PairingState, _ target: PairingTarget) async {
        switch state {
        case .contacting: step = .contacting(name: target.name)
        case .verify(let tv, let matches):
            step = .verify(
                name: tv.name, identity: tv.pin.prefix, address: target.endpoint.authority, matchesDiscovery: matches)
        case .enterCode(let tv, let problem, _):
            step = .enterCode(name: tv.name, problem: problem.map(CodeIssue.init))
        case .checkingCode(let tv): step = .checkingCode(name: tv.name)
        case .waiting(let tv, let code, let end):
            step = .waiting(name: tv.name, confirmCode: code, expiresAt: end)
        case .approved(let grant):
            step = .approved
            // In a task of its own: the sheet closes meanwhile, which ends this one.
            let kept = await Task { [approved] in await approved(grant) }.value
            if !kept { step = .failed(.notSaved, name: grant.tv.name) }
        case .identityMismatch: step = .failed(.identityMismatch(host: target.endpoint.host), name: target.name)
        case .ended(.unreachable): unreachable(target)
        case .ended(let end): step = .failed(PairingProblem(end), name: target.name)
        }
    }

    private func unreachable(_ target: PairingTarget) {
        if nearby.state == .denied { return step = .failed(.localNetworkDenied, name: target.name) }
        guard target.offer != nil else { return step = .failed(.unreachable, name: target.name) }
        // The code does not say where the TV is. Discovery may have found out meanwhile, else the person has to.
        if let found = nearby.tvs.first(where: { $0.id.lowercased() == target.tvID }), found.endpoint != target.endpoint
        {
            var target = target
            target.endpoint = found.endpoint
            target.name = found.name
            return begin(target)
        }
        scannedTarget = target
        path = [.address]
        addressIssue = .notWhereTheCodeSays
    }
}

extension PairingModel.CodeIssue {
    init(_ problem: CodeProblem) {
        self =
            switch problem {
            case .malformed: .malformed
            case .wrong: .wrong
            case .expired: .expired
            case .unreachable: .unreachable
            }
    }
}

extension PairingProblem {
    init(_ end: PairingEnd) {
        self =
            switch end {
            case .declined: .declined
            case .expired: .expired
            case .canceled: .canceled
            case .closed: .closed
            case .tooManyTries: .tooManyTries
            case .tooManyDevices: .tooManyDevices
            case .unsupportedVersion: .unsupportedVersion
            case .unreachable: .unreachable
            case .failed: .failed
            }
    }
}
