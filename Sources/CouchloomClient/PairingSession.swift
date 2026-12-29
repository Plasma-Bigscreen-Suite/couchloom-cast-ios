import CouchloomCore
import CouchloomProtocol
import Foundation

/// Pairs this device with one TV: from the first contact to the grant.
///
/// The key that answers first is the only one accepted from then on, and it has to be the one the TV
/// names in `/info`, the QR code carries and discovery announced. Nothing is stored here: the caller
/// takes the `PairingGrant` out of `approved`.
public actor PairingSession {
    /// Wrong codes the TV takes before it withdraws the code.
    static let codeTries = 5
    /// How long to ask for an answer that does not come. The TV itself gives up after 120 seconds.
    static let patience: TimeInterval = 150

    public private(set) var state = PairingState.contacting

    private let target: PairingTarget
    private let deviceName: String
    private let factory: any ReceiverTransportFactory
    private let resolver: any HostResolver
    private let timing: ClientTiming
    private var client: HTTPReceiverClient?
    private var pairingID: String?
    private var work: Task<Void, Never>?
    private var readers: [Int: AsyncStream<PairingState>.Continuation] = [:]
    private var nextReader = 0

    /// `deviceName` is what the TV shows and lists; it is cut to what the contract allows.
    public init(
        target: PairingTarget, deviceName: String, factory: any ReceiverTransportFactory,
        resolver: any HostResolver, timing: ClientTiming = .system
    ) {
        self.target = target
        self.deviceName = Self.cleaned(deviceName)
        self.factory = factory
        self.resolver = resolver
        self.timing = timing
    }

    deinit {
        work?.cancel()
        client?.invalidate()
        for reader in readers.values { reader.finish() }
    }

    /// The state now and after each change, to the last one, which is `approved`, `ended` or
    /// `identityMismatch`.
    public func states() -> AsyncStream<PairingState> {
        let (stream, reader) = AsyncStream.makeStream(of: PairingState.self)
        reader.yield(state)
        guard !state.isFinal else {
            reader.finish()
            return stream
        }
        nextReader += 1
        let id = nextReader
        readers[id] = reader
        reader.onTermination = { [weak self] _ in Task { await self?.forget(id) } }
        return stream
    }

    /// Contacts the TV. With an offer from a QR code the next state is `waiting`, else `verify`.
    public func start() {
        guard work == nil, state == .contacting else { return }
        work = Task { await contact() }
    }

    /// The person has compared the pin.
    public func confirmIdentity() {
        guard case .verify(let tv, _) = state else { return }
        move(to: .enterCode(tv, problem: nil, triesLeft: Self.codeTries))
    }

    /// The code from the TV's screen, as typed.
    public func enter(code typed: String) {
        guard case .enterCode(let tv, _, let tries) = state else { return }
        guard let code = PairingCode(typed) else {
            move(to: .enterCode(tv, problem: .malformed, triesLeft: tries))
            return
        }
        move(to: .checkingCode(tv))
        work = Task { await check(code, tv, tries) }
    }

    /// The person gives up. A question that waits at the TV is taken back.
    public func cancel() async {
        guard !state.isFinal else { return }
        let client = client
        let pairingID = pairingID
        // The request that may be on its way is not cancelled: what it starts at the TV is taken back.
        move(to: .ended(.canceled), closing: false)
        if let client, let pairingID {
            try? await client.cancelPairing(id: pairingID)
            client.invalidate()
        }
    }

    // MARK: Steps

    private func contact() async {
        let trust = target.pin.map { ReceiverTrust.pinned($0, bearerToken: nil) } ?? .firstContact
        let first = connect(trust)
        let answer: (info: ReceiverInfo, presented: TVPin?)
        do throws(ReceiverError) { answer = try await first.contact() } catch {
            first.invalidate()
            finish(error)
            return
        }
        first.invalidate()
        let info = answer.info
        guard info.protocolVersion == Wire.protocolVersion else { return move(to: .ended(.unsupportedVersion)) }
        guard answer.presented == info.pin, target.pin == nil || target.pin == info.pin,
            target.pinPrefix == nil || target.pinPrefix == info.pin.prefix,
            target.tvID == nil || target.tvID?.lowercased() == info.tvID.lowercased()
        else { return move(to: .identityMismatch) }
        guard !state.isFinal else { return }

        client = connect(.pinned(info.pin, bearerToken: nil))
        let tv = PairingTV(id: info.tvID, name: info.name, pin: info.pin)
        if let offer = target.offer {
            do throws(ReceiverError) { try await ask(.offer(offer), tv) } catch { finish(error) }
        } else if info.pairingOpen {
            move(to: .verify(tv, matchesDiscovery: target.pinPrefix != nil))
        } else {
            move(to: .ended(.closed))
        }
    }

    private func check(_ code: PairingCode, _ tv: PairingTV, _ tries: Int) async {
        do throws(ReceiverError) { try await ask(.code(code), tv) } catch {
            switch error {
            case .refused(let refusal) where refusal.code == .forbidden && tries > 1:
                move(to: .enterCode(tv, problem: .wrong, triesLeft: tries - 1))
            // The fifth wrong code withdraws it; before that it was too old. A new code has five tries.
            case .refused(let refusal) where refusal.code == .expired && tries > 1:
                move(to: .enterCode(tv, problem: .expired, triesLeft: Self.codeTries))
            case .refused(let refusal) where [.forbidden, .expired, .rateLimited].contains(refusal.code):
                move(to: .ended(.tooManyTries))
            case .unreachable, .timedOut:
                move(to: .enterCode(tv, problem: .unreachable, triesLeft: tries))
            default: finish(error)
            }
        }
    }

    /// Asks the TV and waits for the person there.
    private func ask(_ proof: PairStart.Proof, _ tv: PairingTV) async throws(ReceiverError) {
        guard let client else { return }
        let nonce = UUID().uuidString.lowercased()
        let started = try await client.startPairing(
            PairStart(deviceName: deviceName, proof: proof, clientNonce: nonce))
        guard !state.isFinal else { return await takeBack(started.pairingID, client) }
        var confirmCode = started.confirmCode
        if case .code(let code) = proof {
            // Never one the TV only told: somebody in between would tell the right one.
            confirmCode = code.confirmCode(pin: tv.pin, clientNonce: nonce)
            guard confirmCode == started.confirmCode else {
                move(to: .identityMismatch, closing: false)
                return await takeBack(started.pairingID, client)
            }
        }
        pairingID = started.pairingID
        move(to: .waiting(tv, confirmCode: confirmCode, expiresAt: started.expiresAt))
        await poll(started.pairingID, tv, client)
    }

    private func takeBack(_ id: String, _ client: HTTPReceiverClient) async {
        try? await client.cancelPairing(id: id)
        client.invalidate()
    }

    private func poll(_ id: String, _ tv: PairingTV, _ client: HTTPReceiverClient) async {
        let deadline = timing.now().addingTimeInterval(Self.patience)
        while !state.isFinal {
            do throws(ReceiverError) {
                let answer = try await client.pairing(id: id)
                switch answer.state {
                case .approved: move(to: granted(answer, tv))
                case .declined: move(to: .ended(.declined))
                case .expired: move(to: .ended(.expired))
                case .canceled: move(to: .ended(.canceled))
                default: break
                }
            } catch {
                switch error {
                case .identityChanged: move(to: .identityMismatch)
                // The TV has forgotten it.
                case .refused(let refusal) where refusal.code == .notFound: move(to: .ended(.expired))
                default: try? await timing.sleep(ClientTiming.pollDelay)
                }
            }
            if timing.now() > deadline { move(to: .ended(.expired)) }
        }
    }

    private func granted(_ answer: PairState, _ tv: PairingTV) -> PairingState {
        guard let device = answer.deviceID, let token = answer.token else { return .ended(.failed) }
        return .approved(
            PairingGrant(
                tv: PairedTV(id: tv.id, name: tv.name, endpoint: target.endpoint, pin: tv.pin, deviceID: device),
                token: token))
    }

    // MARK: Internals

    private func connect(_ trust: ReceiverTrust) -> HTTPReceiverClient {
        HTTPReceiverClient(
            transport: EndpointTransport(endpoint: target.endpoint, trust: trust, factory: factory, resolver: resolver),
            timing: timing)
    }

    private func finish(_ error: ReceiverError) {
        switch error {
        case .identityChanged: move(to: .identityMismatch)
        case .unreachable, .timedOut: move(to: .ended(.unreachable))
        case .refused(let refusal) where refusal.code == .expired: move(to: .ended(.expired))
        case .refused(let refusal) where refusal.code == .rateLimited: move(to: .ended(.tooManyTries))
        case .refused(let refusal) where refusal.code == .conflict: move(to: .ended(.tooManyDevices))
        case .refused, .unreadable, .cancelled: move(to: .ended(.failed))
        }
    }

    /// A final state stays. `closing`: with it the connection ends too.
    private func move(to new: PairingState, closing: Bool = true) {
        guard !state.isFinal else { return }
        state = new
        for reader in readers.values { reader.yield(new) }
        guard new.isFinal else { return }
        for reader in readers.values { reader.finish() }
        readers = [:]
        if closing { client?.invalidate() }
    }

    private func forget(_ reader: Int) { readers[reader] = nil }

    private static func cleaned(_ name: String) -> String {
        let printable = String(name.unicodeScalars.filter { $0.properties.generalCategory != .control })
        let short = String.UnicodeScalarView(
            printable.trimmingCharacters(in: .whitespaces).unicodeScalars.prefix(Wire.deviceNameLength))
        return short.isEmpty ? "iPhone" : String(short)
    }
}

extension PairingState {
    /// Nothing follows any more.
    public var isFinal: Bool {
        switch self {
        case .approved, .ended, .identityMismatch: true
        case .contacting, .verify, .enterCode, .checkingCode, .waiting: false
        }
    }
}
