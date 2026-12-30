import CouchloomClient
import CouchloomCore
import CouchloomTestSupport
import CouchloomTransport
import Foundation
import Testing

@testable import CouchloomFeatures

struct Broken: Error {}

/// What this device keeps, in memory; each part can be made to fail.
actor Storage: PairedTVStore, CredentialStore, SettingsStore {
    private(set) var tvs: [PairedTV]
    private(set) var tokens: [String: String]
    private(set) var settings: [String: Data] = [:]
    private var failsToSave = false
    private var failsWithTokens = false

    init(_ tvs: [PairedTV], _ tokens: [String: String]) {
        self.tvs = tvs
        self.tokens = tokens
    }

    func fail(saving: Bool = false, tokens: Bool = false) {
        failsToSave = saving
        failsWithTokens = tokens
    }

    func all() -> [PairedTV] { tvs }

    func save(_ tv: PairedTV) throws {
        if failsToSave { throw Broken() }
        let index = tvs.firstIndex { $0.id == tv.id } ?? tvs.endIndex
        tvs.replaceSubrange(index..<min(index + 1, tvs.endIndex), with: [tv])
    }

    func remove(id: String) { tvs.removeAll { $0.id == id } }

    func token(forTV id: String) throws -> String? {
        if failsWithTokens { throw Broken() }
        return tokens[id]
    }

    func setToken(_ token: String, forTV id: String) throws {
        if failsWithTokens { throw Broken() }
        tokens[id] = token
    }

    func removeToken(forTV id: String) { tokens[id] = nil }

    func data(forKey key: String) -> Data? { settings[key] }
    func set(_ data: Data?, forKey key: String) { settings[key] = data }
}

/// A value behind a lock.
private final class Locked<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) { self.value = value }

    func withLock<Result>(_ body: (inout Value) -> Result) -> Result { lock.withLock { body(&value) } }
}

/// A network whose TVs a test announces.
final class Network: TVDiscovery, Sendable {
    private struct Now {
        var state = DiscoveryState.searching([])
        var readers: [AsyncStream<DiscoveryState>.Continuation] = []
        var browsed = 0
    }

    private let now = Locked(Now())

    var browsed: Int { now.withLock { $0.browsed } }

    func browse() -> AsyncStream<DiscoveryState> {
        let (stream, reader) = AsyncStream.makeStream(of: DiscoveryState.self)
        now.withLock {
            $0.browsed += 1
            $0.readers.append(reader)
            reader.yield($0.state)
        }
        return stream
    }

    func say(_ state: DiscoveryState) {
        now.withLock {
            $0.state = state
            for reader in $0.readers { reader.yield(state) }
        }
    }

    func announce(_ tvs: DiscoveredTV...) { say(.searching(tvs)) }
}

/// Every name leads to this machine; one that starts with "gone" leads nowhere, and
/// with "slowly-gone" that takes a while to find out.
struct Names: HostResolver {
    func addresses(for host: String) async throws -> [String] {
        if host.hasPrefix("slowly") { try await Task.sleep(for: .milliseconds(300)) }
        if host.contains("gone") { throw Broken() }
        return ["127.0.0.1"]
    }
}

struct NoMicrophone: MicrophoneCapture {
    func authorization() async -> MicrophoneAuthorization { .denied }
    func requestAuthorization() async -> Bool { false }
    func start() async throws -> AsyncThrowingStream<Data, any Error> { throw MicrophoneError.notAuthorized }
    func stop() async {}
}

/// The app without its screens, on a device of its own.
@MainActor final class Phone {
    let storage: Storage
    let network = Network()
    let app: AppModel

    /// Every wait is twenty times shorter than in the app.
    init(paired tvs: [PairedTV] = [], tokens: [String: String]? = nil) {
        let tokens = tokens ?? Dictionary(uniqueKeysWithValues: tvs.map { ($0.id, FakeReceiver.token) })
        storage = Storage(tvs, tokens)
        app = AppModel(
            services: AppServices(
                pairedTVs: storage, credentials: storage, settings: storage, discovery: network, resolver: Names(),
                transports: URLSessionTransportFactory(), microphone: NoMicrophone(), feedback: { _ in },
                deviceName: "Ada’s iPhone", timing: ClientTiming(sleep: { try await Task.sleep(for: $0 / 20) })))
    }

    var status: TVStatus? { app.context?.tv.status }

    func start() async throws {
        await app.start()
        try await reach(.connected)
    }

    func reach(_ status: TVStatus, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        try await eventually("\(status)", sourceLocation: sourceLocation) { self.status == status }
    }

    /// Opens the sheet for connecting.
    func connect(_ start: ConnectStart = .find) -> PairingModel {
        app.navigator.sheet = .connect(start)
        let model = app.pairing(start)
        model.appear()
        return model
    }
}

/// Waits until something holds, for at most twenty seconds.
@MainActor func eventually(
    _ what: String = "", sourceLocation: SourceLocation = #_sourceLocation, _ holds: () async -> Bool
) async throws {
    let end = ContinuousClock.now + .seconds(20)
    while await !holds() {
        try #require(ContinuousClock.now < end, "it did not come: \(what)", sourceLocation: sourceLocation)
        try await Task.sleep(for: .milliseconds(5))
    }
}

extension PairingModel {
    /// Waits for a step that fits.
    func reach(
        _ what: String, sourceLocation: SourceLocation = #_sourceLocation, _ fits: (Step) -> Bool
    ) async throws {
        try await eventually(what, sourceLocation: sourceLocation) { fits(self.step) }
    }

    func reachVerify() async throws { try await reach("verify") { if case .verify = $0 { true } else { false } } }

    func reachCode() async throws {
        try await reachVerify()
        confirmIdentity()
        try await reach("code") { if case .enterCode(_, nil) = $0 { true } else { false } }
    }

    func reachWaiting() async throws { try await reach("waiting") { if case .waiting = $0 { true } else { false } } }

    func reachProblem(_ problem: PairingProblem, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        try await reach("\(problem)", sourceLocation: sourceLocation) {
            if case .failed(problem, _) = $0 { true } else { false }
        }
    }

    /// The whole way by the typed code; somebody at the TV allows it.
    func pairByCode(_ tv: FakeReceiver) async throws {
        try await reachCode()
        submit(code: tv.pairingCode)
        try await reachWaiting()
        tv.approve()
    }
}

/// A TV that shows its pairing code and knows no phone.
func newTV(_ identity: TestIdentity = .tvA) async throws -> FakeReceiver {
    let tv = FakeReceiver(identity: identity)
    try await tv.start()
    return tv
}

extension PairedTV {
    func with(_ change: (inout PairedTV) -> Void) -> PairedTV {
        var tv = self
        change(&tv)
        return tv
    }
}
