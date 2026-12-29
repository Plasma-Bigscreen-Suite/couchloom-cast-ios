import Foundation
import Security
import Synchronization
import Testing

@testable import CouchloomPlatform

/// Generic passwords in a dictionary, keyed as the Keychain keys them.
private final class FakeKeychain: KeychainItems {
    struct Key: Hashable {
        var service: String?
        var account: String?
        var group: String?
    }

    struct Stored {
        var data: Data?
        var accessible: String?
    }

    private struct State {
        var items: [Key: Stored] = [:]
        var failure: OSStatus?
    }

    private let state = Mutex(State())

    var items: [Key: Stored] { state.withLock { $0.items } }

    func fail(with status: OSStatus) { state.withLock { $0.failure = status } }

    private func key(_ query: [String: Any]) -> Key {
        #expect(query[kSecClass as String] as? String == kSecClassGenericPassword as String)
        #expect(query[kSecAttrSynchronizable as String] as? Bool == false)
        #expect(query[kSecUseDataProtectionKeychain as String] as? Bool == true)
        return Key(
            service: query[kSecAttrService as String] as? String, account: query[kSecAttrAccount as String] as? String,
            group: query[kSecAttrAccessGroup as String] as? String)
    }

    private func stored(_ attributes: [String: Any]) -> Stored {
        Stored(
            data: attributes[kSecValueData as String] as? Data,
            accessible: attributes[kSecAttrAccessible as String] as? String)
    }

    func copyMatching(_ query: [String: Any]) -> (OSStatus, Data?) {
        let key = key(query)
        return state.withLock { state in
            if let failure = state.failure { return (failure, nil) }
            guard let item = state.items[key] else { return (errSecItemNotFound, nil) }
            return (errSecSuccess, item.data)
        }
    }

    func add(_ attributes: [String: Any]) -> OSStatus {
        let (key, item) = (key(attributes), stored(attributes))
        return state.withLock { state in
            if state.items[key] != nil { return errSecDuplicateItem }
            state.items[key] = item
            return errSecSuccess
        }
    }

    func update(_ query: [String: Any], to attributes: [String: Any]) -> OSStatus {
        let (key, item) = (key(query), stored(attributes))
        return state.withLock { state in
            if let failure = state.failure { return failure }
            if state.items[key] == nil { return errSecItemNotFound }
            state.items[key] = item
            return errSecSuccess
        }
    }

    func delete(_ query: [String: Any]) -> OSStatus {
        let key = key(query)
        return state.withLock { state in
            if let failure = state.failure { return failure }
            return state.items.removeValue(forKey: key) == nil ? errSecItemNotFound : errSecSuccess
        }
    }
}

@Suite struct KeychainCredentialStoreTests {
    private let keychain = FakeKeychain()

    private func store(group: String? = "TEAM.shared") -> KeychainCredentialStore {
        KeychainCredentialStore(service: "app", accessGroup: group, items: keychain)
    }

    @Test func aTokenIsKeptPerTVForThisDeviceOnly() async throws {
        try await store().setToken("one", forTV: "tv-a")
        try await store().setToken("two", forTV: "tv-b")
        #expect(try await store().token(forTV: "tv-a") == "one")
        #expect(try await store().token(forTV: "tv-b") == "two")
        let item = keychain.items[.init(service: "app", account: "tv-a", group: "TEAM.shared")]
        #expect(item?.accessible == kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
    }

    @Test func aNewTokenReplacesTheOldOne() async throws {
        try await store().setToken("one", forTV: "tv-a")
        try await store().setToken("two", forTV: "tv-a")
        #expect(try await store().token(forTV: "tv-a") == "two")
        #expect(keychain.items.count == 1)
    }

    @Test func removingATokenIsFineWhenThereIsNone() async throws {
        try await store().removeToken(forTV: "tv-a")
        try await store().setToken("one", forTV: "tv-a")
        try await store().removeToken(forTV: "tv-a")
        #expect(try await store().token(forTV: "tv-a") == nil)
    }

    @Test func withoutAGroupNoneIsNamed() async throws {
        try await store(group: nil).setToken("one", forTV: "tv-a")
        #expect(keychain.items.keys.map(\.group) == [nil])
    }

    @Test func aRefusalIsReportedAndNotTakenForAMissingToken() async throws {
        let store = store()
        keychain.fail(with: errSecInteractionNotAllowed)
        let refused = KeychainError(status: errSecInteractionNotAllowed)
        await #expect(throws: refused) { try await store.token(forTV: "tv-a") }
        await #expect(throws: refused) { try await store.setToken("one", forTV: "tv-a") }
        await #expect(throws: refused) { try await store.removeToken(forTV: "tv-a") }
    }
}
