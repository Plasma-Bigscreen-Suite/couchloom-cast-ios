import CouchloomClient
import CouchloomCore
import CouchloomTestSupport
import CouchloomTransport
import Foundation
import Testing

@testable import CouchloomFeatures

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

struct Loopback: HostResolver, TVDiscovery {
    func addresses(for host: String) async throws -> [String] { ["127.0.0.1"] }
    func browse() -> AsyncStream<DiscoveryState> { AsyncStream { $0.finish() } }
}

/// A microphone that iOS has not been asked about yet, or has been.
actor AskedMicrophone: MicrophoneCapture {
    nonisolated let sound = FakeMicrophone()
    private var now: MicrophoneAuthorization
    private let answer: Bool
    private(set) var asked = 0
    private var running: Task<Void, Never>?

    init(_ now: MicrophoneAuthorization = .granted, answer: Bool = true) {
        self.now = now
        self.answer = answer
    }

    func set(_ now: MicrophoneAuthorization) { self.now = now }
    func authorization() -> MicrophoneAuthorization { now }

    func requestAuthorization() -> Bool {
        asked += 1
        now = answer ? .granted : .denied
        return answer
    }

    /// Like a real one it is never quiet for long while it is on, however slow the TV is: an app that gets
    /// nothing at all for two seconds takes the microphone for broken. One sample at a time, which is next
    /// to nothing for the TV: it goes on when the test speaks or lets go.
    func start() async throws -> AsyncThrowingStream<Data, any Error> {
        let stream = try await sound.start()
        running = Task { [sound] in
            while !Task.isCancelled, sound.isOn {
                sound.hear(Data(repeating: 40, count: 2))
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
        return stream
    }

    func stop() async {
        running?.cancel()
        await sound.stop()
    }
}

/// The app without its screens, connected to a TV. Waits of the app are twenty times shorter.
@MainActor final class Phone {
    let tv: FakeReceiver
    let storage: Storage
    let microphone: AskedMicrophone
    let app: AppModel
    private(set) var felt: [Feedback] = []

    init(_ tv: FakeReceiver, _ microphone: AskedMicrophone = AskedMicrophone()) async throws {
        self.tv = tv
        self.microphone = microphone
        storage = Storage([tv.pairedTV])
        let feel = Feel()
        app = AppModel(
            services: AppServices(
                pairedTVs: storage, credentials: storage, settings: storage, discovery: Loopback(),
                resolver: Loopback(), transports: URLSessionTransportFactory(), microphone: microphone,
                feedback: { feel.note($0) }, deviceName: "iPhone",
                timing: ClientTiming(sleep: { try await Task.sleep(for: $0 / 20) })))
        feel.note = { [weak self] in self?.felt.append($0) }
        await app.start()
        try await eventually("connected") { self.context.tv.status == .connected }
    }

    @MainActor private final class Feel { var note: (Feedback) -> Void = { _ in } }

    var context: FeatureContext { app.context! }

    /// The assistant of a TV that offers one, with the microphone turned on.
    func assistant(optedIn: Bool = true) async throws -> AssistantModel {
        if optedIn { await storage.set(value: true, forKey: SettingKey.assistantMicrophone) }
        let model = AssistantModel(context)
        model.start()
        try await eventually("the TV was asked") { model.isOffered && model.usesMicrophone == optedIn }
        return model
    }

    /// Sound enough for the flows of the contract.
    func speak() { microphone.sound.hear(Data(repeating: 40, count: 8 * VoiceAudioFormat.frameBytes * 2)) }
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
