import CouchloomClient
import CouchloomCore
import Foundation

extension AppServices {
    /// What the share extension has: the paired TVs, but no looking for others, no microphone and no haptics.
    public static func sharing(
        pairedTVs: any PairedTVStore, credentials: any CredentialStore, settings: any SettingsStore,
        resolver: any HostResolver, transports: any ReceiverTransportFactory, timing: ClientTiming = .system
    ) -> AppServices {
        AppServices(
            pairedTVs: pairedTVs, credentials: credentials, settings: settings, discovery: NoDiscovery(),
            resolver: resolver, transports: transports, microphone: NoMicrophone(), feedback: { _ in },
            deviceName: "", timing: timing)
    }
}

private struct NoDiscovery: TVDiscovery {
    func browse() -> AsyncStream<DiscoveryState> { AsyncStream { $0.finish() } }
}

private struct NoMicrophone: MicrophoneCapture {
    func authorization() async -> MicrophoneAuthorization { .denied }
    func requestAuthorization() async -> Bool { false }
    func start() async throws -> AsyncThrowingStream<Data, any Error> { throw MicrophoneError.notAuthorized }
    func stop() async {}
}
