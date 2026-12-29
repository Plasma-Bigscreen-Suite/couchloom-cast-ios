import CouchloomCore
import CouchloomPlatform
import SwiftUI
import Testing
import UIKit

@testable import CouchloomCast
@testable import CouchloomFeatures
@testable import CouchloomUI

/// The app over what a scenario gives it, without its first view.
@MainActor private func app(_ scenario: UITestScenario = UITestScenario()) async -> AppModel {
    let model = AppModel(services: AppServices(.uiTest(scenario)))
    await model.start()
    return model
}

/// A paired TV that is not there: port 1 answers nobody.
private func paired(_ change: (inout PairedTV) -> Void = { _ in }) -> UITestScenario {
    var tv = PairedTV(
        id: "one", name: "Living Room TV", endpoint: ReceiverEndpoint(host: "127.0.0.1", port: 1),
        pin: TVPin("q3Vt8bW1fixtureZq3Vt8bW1fixtureZq3Vt8bW1fix")!, deviceID: "device", preferred: true)
    change(&tv)
    var scenario = UITestScenario()
    scenario.paired = [tv]
    scenario.tokens = ["one": "token"]
    return scenario
}

private func noScanner(_ problem: ScannerProblem? = nil) -> AppParts {
    AppParts(
        scanner: { _, onProblem in AnyView(Color.black.onAppear { if let problem { onProblem(problem) } }) },
        version: "0.1.0")
}

/// Every step of connecting to a TV.
@MainActor @Suite(.serialized) struct PairingScreens {
    private func render(_ name: String, _ view: some View) async throws {
        try await ScreenRenderer.render(name, NavigationStack { view.toolbarTitleDisplayMode(.inline) })
    }

    @Test func findATV() async throws {
        var scenario = paired()
        scenario.announced = [
            .init(id: "one", name: "Living Room TV", port: 1), .init(id: "two", name: "Bedroom TV", port: 1),
        ]
        let model = await app(scenario)
        try await ScreenRenderer.render(
            "find-a-tv", SheetView(sheet: .connect(.find), model: model, parts: noScanner()))
    }

    @Test func findATVWithoutTheLocalNetwork() async throws {
        var scenario = UITestScenario()
        scenario.localNetworkDenied = true
        let model = await app(scenario)
        try await ScreenRenderer.render(
            "find-a-tv-denied", SheetView(sheet: .connect(.find), model: model, parts: noScanner()))
    }

    @Test func findATVWithDiscoveryOff() async throws {
        let sheet = await app().pairing(.find)
        await sheet.nearby.setEnabled(false)
        try await render("find-a-tv-off", FindTVView(model: sheet, pairedIDs: []))
    }

    @Test func address() async throws {
        let sheet = await app().pairing(.find)
        sheet.submit(address: "?")
        try await render("enter-address", AddressEntryView(model: sheet))
    }

    @Test func scanner() async throws {
        let sheet = await app().pairing(.scan)
        sheet.scanned("https://example.org")
        try await render("scan", ScanView(model: sheet, scanner: noScanner().scanner))
        try await render("scan-denied", ScanView(model: sheet, scanner: noScanner(.denied).scanner))
        try await render("scan-unavailable", ScanView(model: sheet, scanner: noScanner(.unavailable).scanner))
    }

    @Test func steps() async throws {
        try await render("pair-contacting", Waiting(text: "Contacting Living Room TV…").navigationTitle("Pair a phone"))
        try await render(
            "pair-verify",
            VerifyView(
                name: "Living Room TV", identity: "q3Vt8bW1fixtureZ", address: "192.168.1.20:8771",
                matchesDiscovery: true, confirm: {}, cancel: {}))
        try await render(
            "pair-code", CodeEntryView(name: "Living Room TV", problem: .wrong, isBusy: false, submit: { _ in }))
        let now = Date()
        try await render(
            "pair-waiting",
            WaitingForTVView(
                device: "iPhone", name: "Living Room TV", code: "7KQ4-MXD2", end: now + 105, now: { now }, cancel: {}))
    }

    @Test func problems() async throws {
        let sheet = await app().pairing(.find)
        let all: [(String, PairingProblem)] = [
            ("declined", .declined), ("local-network", .localNetworkDenied),
            ("identity", .identityMismatch(host: "192.168.1.20")),
        ]
        for (name, problem) in all {
            try await render(
                "pair-problem-\(name)", PairingProblemView(model: sheet, problem: problem, name: "Living Room TV"))
        }
    }
}

/// The app around the features, and the screens about its TVs.
@MainActor @Suite(.serialized) struct AppScreens {
    @Test func moreAndItsScreens() async throws {
        let model = await app(paired())
        model.navigator.select(.more)
        try await ScreenRenderer.render("more", RootView(model: model, parts: noScanner()))
        model.navigator.open(.yourTVs)
        try await ScreenRenderer.render("your-tvs", RootView(model: model, parts: noScanner()))
        model.navigator.back()
        model.navigator.open(.help)
        try await ScreenRenderer.render("help", RootView(model: model, parts: noScanner()))
    }

    @Test func choosingATV() async throws {
        let model = await app(paired())
        try await ScreenRenderer.render(
            "choose-a-tv", SheetView(sheet: .chooseTV, model: model, parts: noScanner()))
    }

    @Test func trust() async throws {
        let changed = await app(paired { $0.identityChanged = true })
        try await ScreenRenderer.render(
            "tv-identity-changed", SheetView(sheet: .trust, model: changed, parts: noScanner()))
        let removed = await app(paired { $0.revoked = true })
        try await ScreenRenderer.render(
            "removed-from-tv", SheetView(sheet: .trust, model: removed, parts: noScanner()))
    }

    @Test func connectionLost() async throws {
        let model = await app(paired())
        let cast = PendingCast(title: "Alpine Light", state: "Not confirmed")
        try await ScreenRenderer.render(
            "connection-lost", SheetView(sheet: .connectionLost(cast), model: model, parts: noScanner()))
    }

    @Test func components() async throws {
        try await ScreenRenderer.render(
            "components",
            ScrollView {
                VStack(spacing: 20) {
                    TVSelector(name: "Living Room TV", status: "Connected", isConnected: true) {}
                    TVSelector(name: "Bedroom TV", status: "Offline", isConnected: false) {}
                    ProblemBanner(text: "Living Room TV is offline", icon: "wifi.slash") {}
                    NowPlayingCard(
                        status: "Now playing", isPlaying: true, title: "Alpine Light", subtitle: "Peaks & Trails",
                        progress: 0.4, toggle: .init(label: "Pause", icon: "pause.fill", action: {}), open: {},
                        artwork: { LinearGradient(colors: [.teal, .indigo], startPoint: .top, endPoint: .bottom) })
                    WideButton("Find your TV", icon: "tv") {}
                    WideButton("Cancel", kind: .secondary) {}
                    NoticeBanner(text: "Sent to Living Room TV")
                }
                .padding()
            })
    }

    @Test func theAddressOfSettings() {
        #expect(URL.appSettings.absoluteString == UIApplication.openSettingsURLString)
    }
}

/// What the app adds to its screens.
@MainActor @Suite(.serialized) struct AppViewTests {
    private func show(_ scenario: UITestScenario, _ body: (AppModel, QuickActions) async throws -> Void) async throws {
        let model = AppModel(services: AppServices(.uiTest(scenario)))
        let actions = QuickActions()
        choose(.sendLink, actions)
        try await withWindow(AppView(model: model, parts: noScanner(), actions: actions)) {
            try await body(model, actions)
        }
    }

    private func choose(_ action: QuickAction, _ actions: QuickActions) {
        actions.choose(UIApplicationShortcutItem(type: action.rawValue, localizedTitle: ""))
    }

    @Test func aQuickActionOpensItsScreen() async throws {
        try await show(paired()) { model, actions in
            try await eventually { model.navigator.paths[.home] == [.sendLink] }
            choose(.remote, actions)
            try await eventually { model.navigator.tab == .remote }
        }
    }

    @Test func withoutATVAQuickActionOnlyOpensTheApp() async throws {
        try await show(UITestScenario()) { model, actions in
            try await eventually { actions.pending == nil }
            #expect(model.phase == .welcome)
            #expect(model.navigator.paths.isEmpty)
        }
    }

    @Test func thePartsOfTheEnvironmentReachTheFeatures() {
        var felt: [Haptic] = []
        var environment = AppEnvironment.uiTest(UITestScenario())
        environment.haptics = Haptics { felt.append($0) }
        environment.scanner = QRCodeReader { onCode, onProblem in
            onCode("code")
            onProblem(.denied)
            onProblem(.unavailable)
            return AnyView(EmptyView())
        }
        let services = AppServices(environment)
        for feedback in Feedback.allCases { services.feedback(feedback) }
        #expect(felt == [.press, .hold, .confirm, .reject])
        #expect(!services.deviceName.isEmpty)
        let parts = AppParts(environment)
        #expect(parts.version.contains("."))
        var codes: [String] = []
        var problems: [ScannerProblem] = []
        _ = parts.scanner({ codes.append($0) }, { problems.append($0) })
        #expect(codes == ["code"])
        #expect(problems == [.denied, .unavailable])
    }
}
