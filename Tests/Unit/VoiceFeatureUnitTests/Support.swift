import CouchloomClient
import CouchloomCore
import CouchloomVoice
import Foundation
import SwiftUI
import Testing

@testable import CouchloomFeatures

struct Broken: Error {}

/// A device that keeps nothing, on a network where nobody answers.
struct Nothing: PairedTVStore, CredentialStore, SettingsStore, TVDiscovery, HostResolver, ReceiverTransportFactory,
    ReceiverTransport, MicrophoneCapture
{
    func all() async throws -> [PairedTV] {
        [
            PairedTV(
                id: "one", name: "Den TV", endpoint: ReceiverEndpoint(host: "192.0.2.7"),
                pin: TVPin("q3Vt8bW1fixtureZq3Vt8bW1fixtureZq3Vt8bW1fix")!, deviceID: "device")
        ]
    }
    func save(_ tv: PairedTV) async throws {}
    func remove(id: String) async throws {}
    func token(forTV id: String) async throws -> String? { "token" }
    func setToken(_ token: String, forTV id: String) async throws {}
    func removeToken(forTV id: String) async throws {}
    func data(forKey key: String) async -> Data? { nil }
    func set(_ data: Data?, forKey key: String) async {}
    func browse() -> AsyncStream<DiscoveryState> { AsyncStream { $0.finish() } }
    func addresses(for host: String) async throws -> [String] { throw Broken() }
    func transport(address: String, port: Int, trust: ReceiverTrust) -> any ReceiverTransport { self }
    func send(_ request: HTTPRequest) async throws -> HTTPResponse { throw Broken() }
    func connect(path: String) async throws -> any WebSocketConnection { throw Broken() }
    func invalidate() {}
    func authorization() async -> MicrophoneAuthorization { .granted }
    func requestAuthorization() async -> Bool { true }
    func start() async throws -> AsyncThrowingStream<Data, any Error> { throw Broken() }
    func stop() async {}
}

@MainActor func offlineContext() async throws -> FeatureContext {
    let nothing = Nothing()
    let app = AppModel(
        services: AppServices(
            pairedTVs: nothing, credentials: nothing, settings: nothing, discovery: nothing, resolver: nothing,
            transports: nothing, microphone: nothing, feedback: { _ in }, deviceName: "iPhone"))
    await app.start()
    return try #require(app.context)
}

extension VoiceAvailability.Facts {
    /// Everything is allowed and there.
    static var ready: Self {
        var facts = Self()
        facts.infoIsKnown = true
        facts.assistProtocol = 1
        facts.mayUse = true
        facts.status = .init(
            available: true, reason: nil, allowsUse: true, allowsAudio: true, allowsText: true,
            sources: ["phone_microphone", "text"], destinations: ["tv", "silent"], encoding: "pcm_s16le",
            sampleRate: 16000, channels: 1)
        facts.microphoneOptIn = true
        facts.microphoneAuthorization = .granted
        return facts
    }
}

extension VoiceTurnState {
    init(_ phase: Phase, _ change: (inout Self) -> Void = { _ in }) {
        self.init()
        self.phase = phase
        change(&self)
    }

    static func answered(_ answer: String?) -> Self {
        Self(.ended(.answered(VoiceAnswer(transcript: "is it cold", response: answer, action: false)))) {
            $0.transcript = "is it cold"
            $0.transcriptIsFinal = true
            $0.response = answer
        }
    }
}
