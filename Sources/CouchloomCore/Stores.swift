import Foundation

// What the app keeps, behind protocols so that logic is tested without a Keychain or files.

/// A TV this device is paired with. The credential is not part of it: `CredentialStore`.
public struct PairedTV: Codable, Sendable, Hashable, Identifiable {
    /// The TV's `tv_id`.
    public var id: String
    public var name: String
    /// As given at pairing. It is what makes a TV on another VLAN reachable without discovery.
    public var endpoint: ReceiverEndpoint
    public var pin: TVPin
    public var deviceID: String
    public var preferred: Bool
    /// The TV answered with another key than `pin`: nothing is sent until it is paired again.
    public var identityChanged: Bool
    /// The TV removed this device.
    public var revoked: Bool

    public init(
        id: String, name: String, endpoint: ReceiverEndpoint, pin: TVPin, deviceID: String,
        preferred: Bool = false, identityChanged: Bool = false, revoked: Bool = false
    ) {
        self.id = id
        self.name = name
        self.endpoint = endpoint
        self.pin = pin
        self.deviceID = deviceID
        self.preferred = preferred
        self.identityChanged = identityChanged
        self.revoked = revoked
    }
}

public protocol PairedTVStore: Sendable {
    func all() async throws -> [PairedTV]
    /// Adds the TV or replaces the one with the same id.
    func save(_ tv: PairedTV) async throws
    func remove(id: String) async throws
}

/// The per-device bearer tokens. The app's implementation is the Keychain
/// (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, shared with the share extension).
public protocol CredentialStore: Sendable {
    func token(forTV id: String) async throws -> String?
    func setToken(_ token: String, forTV id: String) async throws
    func removeToken(forTV id: String) async throws
}

/// Small settings: the in-app microphone opt-in, quick share, the default TV, the destination of
/// answers per TV. The app's implementation is `UserDefaults` of the app group.
public protocol SettingsStore: Sendable {
    func data(forKey key: String) async -> Data?
    func set(_ data: Data?, forKey key: String) async
}
