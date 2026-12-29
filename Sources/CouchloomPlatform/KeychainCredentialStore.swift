import CouchloomCore
import Foundation
import Security

/// The Keychain refused. The status is all it says; it never holds anything of the credential.
public struct KeychainError: Error, Sendable, Equatable {
    public var status: OSStatus

    public init(status: OSStatus) {
        self.status = status
    }
}

/// The four calls into the Keychain, so that what is asked of it can be tested without one.
protocol KeychainItems: Sendable {
    func copyMatching(_ query: [String: Any]) -> (OSStatus, Data?)
    func add(_ attributes: [String: Any]) -> OSStatus
    func update(_ query: [String: Any], to attributes: [String: Any]) -> OSStatus
    func delete(_ query: [String: Any]) -> OSStatus
}

struct SystemKeychain: KeychainItems {
    func copyMatching(_ query: [String: Any]) -> (OSStatus, Data?) {
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        return (status, result as? Data)
    }

    func add(_ attributes: [String: Any]) -> OSStatus {
        SecItemAdd(attributes as CFDictionary, nil)
    }

    func update(_ query: [String: Any], to attributes: [String: Any]) -> OSStatus {
        SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
    }

    func delete(_ query: [String: Any]) -> OSStatus {
        SecItemDelete(query as CFDictionary)
    }
}

/// The bearer tokens as generic passwords: one per TV, readable after the first unlock, never
/// synchronised and never in a backup that is restored to another device.
public struct KeychainCredentialStore: CredentialStore {
    private let service: String
    private let accessGroup: String?
    private let items: any KeychainItems

    /// - Parameters:
    ///   - service: names this app's items; the app's bundle identifier, in the extension too.
    ///   - accessGroup: the Keychain group shared with the share extension, with its team prefix;
    ///     nil keeps the items in the process's own default group.
    public init(service: String, accessGroup: String?) {
        self.init(service: service, accessGroup: accessGroup, items: SystemKeychain())
    }

    init(service: String, accessGroup: String?, items: any KeychainItems) {
        self.service = service
        self.accessGroup = accessGroup
        self.items = items
    }

    public func token(forTV id: String) async throws -> String? {
        var query = item(id)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        let (status, data) = items.copyMatching(query)
        if status == errSecItemNotFound { return nil }
        try check(status)
        return data.map { String(decoding: $0, as: UTF8.self) }
    }

    public func setToken(_ token: String, forTV id: String) async throws {
        let value: [String: Any] = [
            kSecValueData as String: Data(token.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = items.update(item(id), to: value)
        guard status == errSecItemNotFound else { return try check(status) }
        try check(items.add(item(id).merging(value) { _, new in new }))
    }

    public func removeToken(forTV id: String) async throws {
        let status = items.delete(item(id))
        if status != errSecItemNotFound { try check(status) }
    }

    private func item(_ id: String) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id,
            kSecAttrSynchronizable as String: false,
            kSecUseDataProtectionKeychain as String: true,
        ]
        query[kSecAttrAccessGroup as String] = accessGroup
        return query
    }

    private func check(_ status: OSStatus) throws {
        if status != errSecSuccess { throw KeychainError(status: status) }
    }
}
