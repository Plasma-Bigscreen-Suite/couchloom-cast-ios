import CouchloomClient
import CouchloomCore
import CouchloomProtocol
import CouchloomTestSupport
import CouchloomTransport
import Foundation
import Testing

@testable import CouchloomFeatures

struct Broken: Error {}

/// What this device keeps, in memory.
actor Storage: PairedTVStore, CredentialStore, SettingsStore {
    private var tvs: [PairedTV]
    private var settings: [String: Data] = [:]

    init(_ tvs: [PairedTV]) { self.tvs = tvs }

    func all() -> [PairedTV] { tvs }
    func save(_ tv: PairedTV) { tvs = tvs.map { $0.id == tv.id ? tv : $0 } }
    func remove(id: String) { tvs.removeAll { $0.id == id } }
    func token(forTV id: String) -> String? { FakeReceiver.token }
    func setToken(_ token: String, forTV id: String) {}
    func removeToken(forTV id: String) {}
    func data(forKey key: String) -> Data? { settings[key] }
    func set(_ data: Data?, forKey key: String) { settings[key] = data }
}

/// No TV is announced, every name leads to this machine, and there is no microphone.
struct Surroundings: TVDiscovery, HostResolver, MicrophoneCapture {
    func browse() -> AsyncStream<DiscoveryState> { AsyncStream { $0.yield(.searching([])) } }
    func addresses(for host: String) async throws -> [String] { ["127.0.0.1"] }
    func authorization() async -> MicrophoneAuthorization { .denied }
    func requestAuthorization() async -> Bool { false }
    func start() async throws -> AsyncThrowingStream<Data, any Error> { throw MicrophoneError.notAuthorized }
    func stop() async {}
}

/// The app without its screens, connected to a TV.
@MainActor final class Phone {
    let tv: FakeReceiver
    let app: AppModel

    /// Every wait is twenty times shorter than in the app.
    init(_ tvs: FakeReceiver...) async throws {
        tv = tvs[0]
        let storage = Storage(tvs.map(\.pairedTV))
        let surroundings = Surroundings()
        let felt = Felt()
        app = AppModel(
            services: AppServices(
                pairedTVs: storage, credentials: storage, settings: storage, discovery: surroundings,
                resolver: surroundings, transports: URLSessionTransportFactory(), microphone: surroundings,
                feedback: { felt.all.append($0) }, deviceName: "Ada’s iPhone",
                timing: ClientTiming(sleep: { try await Task.sleep(for: $0 / 20) })))
        self.sensed = felt
        await app.start()
        try await eventually("connected") { self.context.tv.status == .connected }
    }

    @MainActor private final class Felt { var all: [Feedback] = [] }
    private let sensed: Felt
    var feedback: [Feedback] { sensed.all }

    var context: FeatureContext { app.context! }
    var navigator: Navigator { app.navigator }
    var notice: String? { navigator.notice?.text }

    func hears(_ sentence: String, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        try await eventually(sentence, sourceLocation: sourceLocation) { self.notice == sentence }
    }

    /// Opens the preview as a person does, and waits until the TV has answered.
    func preview(
        _ input: ResolveInput = .url("https://youtu.be/ALPINELIGHT"), sourceLocation: SourceLocation = #_sourceLocation
    ) async throws -> PreviewModel {
        let request = PreviewRequest(input)
        navigator.open(.preview(request))
        let model = PreviewModel.of(request, in: context)
        #expect(model.step == .checking)
        model.check()
        try await eventually("an answer", sourceLocation: sourceLocation) { model.step != .checking }
        return model
    }
}

/// A TV and a phone that is connected to it.
@MainActor func withPhone(_ body: (FakeReceiver, Phone) async throws -> Void) async throws {
    let tv = try await FakeReceiver.paired()
    defer { tv.stop() }
    try await body(tv, try await Phone(tv))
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

extension PreviewModel {
    var stage: CastStage? { if case .cast(let command) = step { command.stage } else { nil } }

    func reach(_ stage: CastStage, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        try await eventually("\(stage)", sourceLocation: sourceLocation) { self.stage == stage }
    }
}

extension JSON {
    /// The fixture's `resolve.json`, changed.
    static func resolved(_ change: (inout JSON) -> Void) -> JSON {
        var answer = fixture("responses/resolve.json")
        change(&answer)
        return answer
    }

    /// Two matches of which the TV asks a person to choose one.
    static var twoMatches: JSON {
        resolved {
            let one = $0["candidates"][0]
            var two = one
            two["media"]["title"] = "Alpine Light 2"
            $0["candidates"] = [one, two]
            $0["ambiguous"] = true
        }
    }

    /// Items of a queue that this phone may change, with these names.
    static func queueItems(_ names: String...) -> [JSON] {
        let item = fixture("responses/snapshot-device.json")["queue"]["items"][0]
        return names.map { name in
            var one = item
            one["item_id"] = .string(name)
            one["command_id"] = .string("c-\(name)")
            one["media"]["title"] = .string(name)
            return one
        }
    }
}
