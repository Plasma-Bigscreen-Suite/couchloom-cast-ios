import CouchloomCore
import CouchloomPlatform
import CouchloomTestSupport
import Foundation
import Testing
import UIKit

@testable import CouchloomCast

/// The app's bundle as it was built, and the real stores behind it.
@Suite(.serialized) struct AppShellTests {
    private let identifiers = AppIdentifiers(bundle: .main)

    private static func strings(_ bundle: Bundle, _ keys: [String]) -> [String] {
        keys.compactMap { bundle.object(forInfoDictionaryKey: $0) as? String }
    }

    @Test func everythingTheSystemAsksForHasAReason() {
        let keys = ["NSLocalNetworkUsageDescription", "NSCameraUsageDescription", "NSMicrophoneUsageDescription"]
        #expect(Self.strings(.main, keys).count == 3)
        #expect(
            Bundle.main.object(forInfoDictionaryKey: "NSBonjourServices") as? [String] == [BonjourDiscovery.serviceType]
        )
        #expect(Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") == nil)
    }

    @Test func theShareExtensionIsEmbeddedAndSharesTheAppsGroups() throws {
        let folder = try #require(Bundle.main.builtInPlugInsURL)
        let sheet = try #require(Bundle(url: folder.appendingPathComponent("ShareExtension.appex")))
        #expect(AppIdentifiers(bundle: sheet) == identifiers)
        #expect(sheet.bundleIdentifier == Bundle.main.bundleIdentifier.map { $0 + ".share" })
        #expect(Self.strings(sheet, ["CFBundleDisplayName"]) == ["Cast to TV"])
        let versions = ["CFBundleShortVersionString", "CFBundleVersion"]
        #expect(Self.strings(sheet, versions) == Self.strings(.main, versions))
        let point = sheet.object(forInfoDictionaryKey: "NSExtension") as? [String: Any]
        #expect(point?["NSExtensionPointIdentifier"] as? String == "com.apple.share-services")
    }

    @Test func aCredentialIsKeptInTheRealKeychain() async throws {
        let store = AppEnvironment.live(identifiers: identifiers).credentials
        let id = "hosted-test-\(UUID().uuidString)"
        #expect(try await store.token(forTV: id) == nil)
        try await store.setToken("one", forTV: id)
        try await store.setToken("two", forTV: id)
        #expect(try await store.token(forTV: id) == "two")
        try await store.removeToken(forTV: id)
        #expect(try await store.token(forTV: id) == nil)
        try await store.removeToken(forTV: id)
    }

    @Test func aPairedTVIsKeptInTheAppGroup() async throws {
        let id = "hosted-test-\(UUID().uuidString)"
        let tv = PairedTV(
            id: id, name: "Living Room TV", endpoint: ReceiverEndpoint(host: "192.0.2.7"), pin: TestIdentity.tvA.pin,
            deviceID: "device")
        try await AppEnvironment.live().pairedTVs.save(tv)
        #expect(try await FilePairedTVStore(directory: identifiers.sharedFolder).all().contains(tv))
        try await AppEnvironment.live().pairedTVs.remove(id: id)
        #expect(try await AppEnvironment.live().pairedTVs.all().allSatisfy { $0.id != id })
    }

    @Test func aSettingIsKeptInTheAppGroup() async {
        let settings = AppEnvironment.live().settings
        await settings.set(Data([1]), forKey: "hosted-test")
        #expect(await DefaultsSettingsStore(suiteName: identifiers.appGroup).data(forKey: "hosted-test") == Data([1]))
        await settings.set(nil, forKey: "hosted-test")
    }

    @MainActor @Test func anOrdinaryStartIsLive() {
        let launch = AppLaunch(environment: [:])
        #expect(launch.environment.pairedTVs is FilePairedTVStore)
        #expect(launch.environment.discovery is BonjourDiscovery)
        #expect(launch.environment.microphone is EngineMicrophone)
    }
}

@MainActor @Suite(.serialized) struct QuickActionsTests {
    private static func item(_ type: String) -> UIApplicationShortcutItem {
        UIApplicationShortcutItem(type: type, localizedTitle: "")
    }

    @Test func theHomeScreenOffersTheActionsTheAppKnows() {
        let items = Bundle.main.object(forInfoDictionaryKey: "UIApplicationShortcutItems") as? [[String: String]]
        #expect(items?.compactMap { $0["UIApplicationShortcutItemType"] } == QuickAction.allCases.map(\.rawValue))
        #expect(items?.compactMap { $0["UIApplicationShortcutItemTitle"] } == ["Remote", "Send a link"])
        // A symbol that does not exist would leave the action without a picture and without an error.
        for item in items ?? [] {
            #expect(UIImage(systemName: item["UIApplicationShortcutItemIconSystemImageName"] ?? "") != nil)
        }
    }

    @Test func aChosenActionIsTakenOnce() {
        let actions = QuickActions()
        #expect(actions.take() == nil)
        #expect(actions.choose(Self.item(QuickAction.remote.rawValue)))
        #expect(actions.choose(Self.item(QuickAction.sendLink.rawValue)))
        #expect(actions.pending == .sendLink)
        #expect(actions.take() == .sendLink)
        #expect(actions.take() == nil)
    }

    @Test func anythingElseIsNotAnAction() {
        let actions = QuickActions()
        #expect(!actions.choose(nil))
        #expect(!actions.choose(Self.item("unknown")))
        #expect(actions.pending == nil)
    }

    @Test func theRunningAppsSceneHandsItsActionOn() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let delegate = try #require(scene.delegate as? any UIWindowSceneDelegate)
        var handled: Bool?
        delegate.windowScene?(scene, performActionFor: Self.item(QuickAction.remote.rawValue)) { handled = $0 }
        #expect(handled == true)
        #expect(QuickActions.shared.take() == .remote)
    }
}
