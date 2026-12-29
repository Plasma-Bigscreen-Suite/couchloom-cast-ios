import CouchloomClient
import CouchloomCore

/// What the person feels, by meaning. The app plays it (`Haptics` of CouchloomPlatform).
public enum Feedback: Sendable, CaseIterable {
    /// A key of the remote, the microphone button going down.
    case press
    /// The press became a hold.
    case hold
    /// It worked, or the TV took over.
    case confirm
    /// It did not work.
    case reject
}

/// Every seam the features stand on. The app's composition root fills it in; tests give their own.
public struct AppServices: Sendable {
    public var pairedTVs: any PairedTVStore
    public var credentials: any CredentialStore
    public var settings: any SettingsStore
    public var discovery: any TVDiscovery
    public var resolver: any HostResolver
    public var transports: any ReceiverTransportFactory
    public var microphone: any MicrophoneCapture
    public var feedback: @MainActor @Sendable (Feedback) -> Void
    /// What a TV shows and lists for this device.
    public var deviceName: String
    public var timing: ClientTiming

    public init(
        pairedTVs: any PairedTVStore, credentials: any CredentialStore, settings: any SettingsStore,
        discovery: any TVDiscovery, resolver: any HostResolver, transports: any ReceiverTransportFactory,
        microphone: any MicrophoneCapture, feedback: @escaping @MainActor @Sendable (Feedback) -> Void,
        deviceName: String, timing: ClientTiming = .system
    ) {
        self.pairedTVs = pairedTVs
        self.credentials = credentials
        self.settings = settings
        self.discovery = discovery
        self.resolver = resolver
        self.transports = transports
        self.microphone = microphone
        self.feedback = feedback
        self.deviceName = deviceName
        self.timing = timing
    }
}
