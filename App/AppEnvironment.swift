import CouchloomCore
import CouchloomPlatform
import CouchloomTransport
import Foundation

/// The composition root: every seam of the app with what stands behind it. The features get their
/// parts from here and never make one themselves.
struct AppEnvironment: Sendable {
    var pairedTVs: any PairedTVStore
    var credentials: any CredentialStore
    var settings: any SettingsStore
    var discovery: any TVDiscovery
    var resolver: any HostResolver
    var transports: any ReceiverTransportFactory
    var microphone: any MicrophoneCapture
    var scanner: QRCodeReader
    var haptics: Haptics

    /// The device's own: the Keychain and the files shared with the share extension, the network,
    /// the microphone and the camera.
    static func live(identifiers: AppIdentifiers = AppIdentifiers(bundle: .main)) -> AppEnvironment {
        AppEnvironment(
            pairedTVs: FilePairedTVStore(directory: identifiers.sharedFolder),
            credentials: KeychainCredentialStore(
                service: identifiers.keychainService, accessGroup: identifiers.keychainGroup),
            settings: DefaultsSettingsStore(suiteName: identifiers.appGroup),
            discovery: BonjourDiscovery(),
            resolver: SystemHostResolver(),
            transports: URLSessionTransportFactory(),
            microphone: EngineMicrophone(),
            scanner: .camera,
            haptics: .system
        )
    }
}

/// The names the app and its share extension share, from `Info.plist`, where the build fills in the
/// team's prefix. Both bundles carry the same values.
struct AppIdentifiers: Sendable, Equatable {
    var appGroup: String
    var keychainGroup: String
    /// The Keychain service of the credentials, the same in both processes.
    var keychainService = "io.github.plasmabigscreensuite.couchloomcast"

    init(bundle: Bundle) {
        appGroup = bundle.object(forInfoDictionaryKey: "CouchloomAppGroup") as! String
        keychainGroup = bundle.object(forInfoDictionaryKey: "CouchloomKeychainGroup") as! String
    }

    /// The app group's container. A build without the entitlement has none, and nothing the app
    /// kept elsewhere would reach the extension, so that is not hidden behind another folder.
    var sharedFolder: URL {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)!
    }
}
