import CouchloomClient
import CouchloomCore
import Foundation
import SwiftUI
import Testing

@testable import CouchloomFeatures

struct Broken: Error {}

/// What a device keeps, in memory.
actor Storage: PairedTVStore, CredentialStore, SettingsStore {
    private var tvs: [PairedTV]
    private var settings: [String: Data] = [:]

    init(_ tvs: [PairedTV] = []) { self.tvs = tvs }

    func all() -> [PairedTV] { tvs }
    func save(_ tv: PairedTV) {}
    func remove(id: String) {}
    func token(forTV id: String) -> String? { "token" }
    func setToken(_ token: String, forTV id: String) {}
    func removeToken(forTV id: String) {}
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

/// Discovery that says what a test says.
final class Network: TVDiscovery, Sendable {
    private let now = Locked<(state: DiscoveryState, reader: AsyncStream<DiscoveryState>.Continuation?, browsed: Int)>(
        (.searching([]), nil, 0))

    init(_ state: DiscoveryState = .searching([])) { now.withLock { $0.state = state } }

    var browsed: Int { now.withLock { $0.browsed } }

    func browse() -> AsyncStream<DiscoveryState> {
        let (stream, reader) = AsyncStream.makeStream(of: DiscoveryState.self)
        now.withLock {
            $0.browsed += 1
            $0.reader = reader
            reader.yield($0.state)
        }
        return stream
    }

    func say(_ state: DiscoveryState) {
        now.withLock {
            $0.state = state
            _ = $0.reader?.yield(state)
        }
    }
}

/// No TV answers, and no microphone hears.
struct Nothing: HostResolver, ReceiverTransportFactory, ReceiverTransport, MicrophoneCapture {
    func addresses(for host: String) async throws -> [String] { throw Broken() }
    func transport(address: String, port: Int, trust: ReceiverTrust) -> any ReceiverTransport { self }
    func send(_ request: HTTPRequest) async throws -> HTTPResponse { throw Broken() }
    func connect(path: String) async throws -> any WebSocketConnection { throw Broken() }
    func invalidate() {}
    func authorization() async -> MicrophoneAuthorization { .denied }
    func requestAuthorization() async -> Bool { false }
    func start() async throws -> AsyncThrowingStream<Data, any Error> { throw Broken() }
    func stop() async {}
}

extension AppServices {
    static func offline(
        _ storage: Storage = Storage(), _ network: Network = Network(), timing: ClientTiming = .system
    ) -> AppServices {
        AppServices(
            pairedTVs: storage, credentials: storage, settings: storage, discovery: network, resolver: Nothing(),
            transports: Nothing(), microphone: Nothing(), feedback: { _ in }, deviceName: "iPhone", timing: timing)
    }
}

extension PairedTV {
    static func sample(_ id: String = "one", _ change: (inout PairedTV) -> Void = { _ in }) -> PairedTV {
        var tv = PairedTV(
            id: id, name: "Living Room TV", endpoint: ReceiverEndpoint(host: "192.0.2.7"),
            pin: TVPin("q3Vt8bW1fixtureZq3Vt8bW1fixtureZq3Vt8bW1fix")!, deviceID: "device")
        change(&tv)
        return tv
    }
}

extension DiscoveredTV {
    static func sample(_ id: String = "one") -> DiscoveredTV {
        DiscoveredTV(id: id, name: "Living Room TV", endpoint: ReceiverEndpoint(host: "192.0.2.7"))
    }
}

/// Waits until something holds, for at most ten seconds.
@MainActor func eventually(sourceLocation: SourceLocation = #_sourceLocation, _ holds: () async -> Bool) async throws {
    let end = ContinuousClock.now + .seconds(10)
    while await !holds() {
        try #require(ContinuousClock.now < end, sourceLocation: sourceLocation)
        try await Task.sleep(for: .milliseconds(5))
    }
}
