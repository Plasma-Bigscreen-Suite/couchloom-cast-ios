import CouchloomCore
import CouchloomTestSupport
import SwiftUI
import Testing
import UIKit

@testable import CouchloomCast
@testable import CouchloomFeatures
@testable import CouchloomUI

/// Every state of the share sheet, and the screens about sharing in the app.
@MainActor @Suite(.serialized) struct ShareScreens {
    private static let page = "https://www.imdb.com/title/tt0000001/"

    /// A share sheet over what a scenario gives it.
    private func sheet(_ scenario: UITestScenario, _ attachments: NSItemProvider...) -> ShareSheetModel {
        let environment = AppEnvironment.uiTest(scenario)
        let item = NSExtensionItem()
        item.attachments = attachments
        let temporary = FileManager.default.temporaryDirectory
        return ShareSheetModel(
            services: .sharing(
                pairedTVs: environment.pairedTVs, credentials: environment.credentials, settings: environment.settings,
                resolver: environment.resolver, transports: environment.transports),
            folders: .init(shared: temporary.appendingPathComponent("hosted"), temporary: temporary), items: [item])
    }

    private func text(_ text: String) -> NSItemProvider { NSItemProvider(object: text as NSString) }
    private func link() -> NSItemProvider { NSItemProvider(object: URL(string: Self.page)! as NSURL) }

    private func file(_ name: String, _ bytes: Int = 100_000) throws -> NSItemProvider {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try Data(count: bytes).write(to: url)
        return try #require(NSItemProvider(contentsOf: url))
    }

    /// Paired with TVs that answer nobody: port 1.
    private func paired(_ names: String..., change: (inout PairedTV) -> Void = { _ in }) -> UITestScenario {
        var scenario = UITestScenario()
        for name in names {
            var tv = PairedTV(
                id: name, name: name, endpoint: ReceiverEndpoint(host: "127.0.0.1", port: 1),
                pin: TestIdentity.tvA.pin, deviceID: "device")
            change(&tv)
            scenario.paired.append(tv)
            scenario.tokens[name] = "token"
        }
        return scenario
    }

    private func paired(_ tv: FakeReceiver) -> UITestScenario {
        var scenario = UITestScenario()
        scenario.paired = [tv.pairedTV]
        scenario.tokens = [tv.tvID: FakeReceiver.token]
        return scenario
    }

    private func render(_ name: String, _ model: ShareSheetModel) async throws {
        try await ScreenRenderer.render(name, ShareSheet(model: model, version: "0.1.0") {})
    }

    // MARK: Before a TV is asked

    @Test func whatIsAsked() async throws {
        let choose = sheet(paired("Living Room TV"), link(), try file("clip.mp4"), try file("two.mp4"))
        await choose.start()
        try await render("share-link-or-files", choose)
        let links = sheet(paired("Living Room TV"), text("\(Self.page) https://example.com/two"))
        await links.start()
        try await render("share-links", links)
        let tvs = sheet(paired("Living Room TV", "Bedroom TV"), link())
        await tvs.start()
        try await render("share-choose-tv", tvs)
    }

    @Test func whatIsRefused() async throws {
        let model = sheet(paired("Living Room TV"), try file("paper.pdf"))
        await model.start()
        try await render("share-refused", model)
    }

    @Test func whatWaitsForTheApp() async throws {
        let none = sheet(UITestScenario(), link())
        await none.start()
        try await eventually { if case .waiting = none.stage { true } else { false } }
        try await render("share-no-tv", none)
        let changed = sheet(paired("Living Room TV") { $0.identityChanged = true }, link())
        await changed.start()
        try await eventually { if case .waiting = changed.stage { true } else { false } }
        try await render("share-untrusted", changed)
    }

    // MARK: A link

    @Test func quickShare() async throws {
        let tv = try await FakeReceiver.paired()
        defer { tv.stop() }
        tv.permit(["interrupt": "play_now"])
        tv.resolve(to: "resolve-matched.json")
        let model = sheet(paired(tv), link())
        await model.start()
        guard case .quick(let quick) = model.stage else {
            Issue.record("the link goes to the TV")
            return
        }
        try await eventually { quick.words.look == .success }
        try await render("share-playing", model)
        quick.stop()
    }

    @Test func quickShareInItsOtherStates() async throws {
        let steps: [(String, QuickShareModel.Step)] = [
            ("connecting", .connecting), ("offline", .offline), ("cannot-undo", .cannotUndo),
            ("blocked", .blocked("Stremio TV is installed but cannot be controlled.")),
        ]
        for (name, step) in steps {
            let words = QuickShareWords(step, nil, tv: "Living Room TV", player: nil, title: nil)
            try await ScreenRenderer.render("share-\(name)", QuickShareView(words: words, press: { _ in }, close: {}))
        }
        let over = QuickShareWords(.casting, nil, tv: "Living Room TV", player: nil, title: "Alpine Light")
        #expect(over.look == .working && !over.closesByItself)
    }

    // MARK: Files

    @Test func files() async throws {
        let tv = try await FakeReceiver.paired()
        defer { tv.stop() }
        tv.takeFiles(end: "validating")
        let model = sheet(paired(tv), try file("Alpine Light.mp4", 60_000), try file("two.mp4", 10))
        await model.start()
        guard case .files(let files) = model.stage else {
            Issue.record("the file goes to the TV")
            return
        }
        try await eventually { files.stage == .checking }
        try await render("send-file-checking", model)
        await files.cancel()
        try await render("send-file-canceled", model)
        tv.takeFiles()
        files.again()
        try await eventually { files.stage == .ready }
        model.app.navigator.back()
        try await render("send-file-ready", model)
        tv.refuse("POST /transfers", "too_large", message: "No")
        files.next()
        try await eventually { !files.isRunning }
        try await render("send-file-failed", model)
        tv.clearFaults()
        tv.delay("PUT /transfers/*", by: .seconds(20))
        files.again()
        try await eventually { files.stage == .sending(0) }
        try await render("send-file-sending", model)
        await model.close()
    }

    // MARK: Around it

    @Test func aSectionOfTheTVAndANotice() async throws {
        let model = sheet(paired("Living Room TV"), link())
        await model.start()
        model.app.navigator.select(.queue)
        model.app.navigator.say("Couldn’t reach the TV.")
        try await render("share-queue", model)
        try await withWindow(ShareSheet(model: model, version: "0.1.0") {}) {
            try await eventually { model.app.navigator.notice == nil }
        }
    }

    /// The sheets another feature's screen may ask for. This process pairs no TV.
    @Test func itsSheets() async throws {
        let model = sheet(paired("Living Room TV", "Bedroom TV"), link())
        await model.start()
        for sheet in [AppSheet.connect(.find), .connectionLost(nil), .chooseTV] {
            model.app.navigator.sheet = sheet
            try await withWindow(ShareSheet(model: model, version: "0.1.0") {}) {
                try await eventually { Self.isPresenting }
            }
        }
    }

    private static var isPresenting: Bool {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
            .contains { $0.rootViewController?.presentedViewController != nil }
    }

    @Test func settings() async throws {
        let model = AppModel(services: AppServices(.uiTest(paired("Living Room TV", "Bedroom TV"))))
        await model.start()
        let context = try #require(model.context)
        try await ScreenRenderer.render("default-tv", NavigationStack { ShareTVScreen(context: context) })
        try await ScreenRenderer.render("sharing-settings", List { SharingSettings(context: context) })
    }
}
