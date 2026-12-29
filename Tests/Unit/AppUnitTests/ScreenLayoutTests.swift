import CouchloomClient
import CouchloomCore
import CouchloomProtocol
import Foundation
import SwiftUI
import Testing

@testable import CouchloomFeatures
@testable import CouchloomUI

#if os(macOS)
    import AppKit

    /// Draws a view off screen: it has to be more than one colour.
    @MainActor private func laidOut(_ view: some View, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 390, height: 844), styleMask: .borderless, backing: .buffered,
            defer: true)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: view)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(20))
        host.layoutSubtreeIfNeeded()
        let picture = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: picture)
        let pixels = try #require(picture.bitmapData)
        let first = pixels[0]
        let isDrawn = (0..<picture.bytesPerRow * picture.pixelsHigh).contains { pixels[$0] != first }
        #expect(isDrawn, sourceLocation: sourceLocation)
        window.contentView = nil
    }

    /// Every screen can be drawn in every state it has, on the Mac of a developer too. What they say is checked by the UI tests, how they look
    /// in the rendered screens.
    @MainActor @Suite(.serialized) struct ScreenLayoutTests {
        private static let parts = AppParts(scanner: { _, _ in AnyView(Color.black) }, version: "0.1.0")

        private func app(_ tvs: [PairedTV], _ network: Network = Network()) async -> AppModel {
            let model = AppModel(services: .offline(Storage(tvs), network))
            await model.start()
            return model
        }

        @Test func theWholeApp() async throws {
            let starting = AppModel(services: .offline())
            try await laidOut(RootView(model: starting, parts: Self.parts))
            await starting.start()
            try await laidOut(RootView(model: starting, parts: Self.parts))
            let ready = await app([.sample()])
            ready.navigator.say("Sent to Living Room TV")
            try await laidOut(RootView(model: ready, parts: Self.parts))
        }

        @Test func everySection() async throws {
            let model = await app([.sample(), .sample("two")])
            let context = try #require(model.context)
            for tab in AppTab.allCases {
                #expect(!tab.title.isEmpty && !tab.icon.isEmpty)
                try await laidOut(TabRoot(tab: tab, model: model, context: context))
            }
        }

        /// SwiftUI never asks for the body of a view that says it is empty.
        @Test func whatIsNotBuiltYetShowsNothing() async throws {
            let context = try #require(await app([.sample()]).context)
            #expect(SharingSettings(context: context).body is EmptyView)
            #expect(AssistantSettings(context: context).body is EmptyView)
            #expect(AssistantEntry(context: context, place: .home).body is EmptyView)
        }

        @Test func everyDestination() async throws {
            let model = await app([.sample { $0.preferred = true }])
            let context = try #require(model.context)
            let all: [AppDestination] = [
                .yourTVs, .help, .sendLink, .preview(PreviewRequest(.url("https://example.org"))), .photos, .history,
                .sendFiles([]), .shareTV, .mirror,
            ]
            for destination in all {
                try await laidOut(
                    DestinationView(destination: destination, model: model, context: context, parts: Self.parts))
            }
        }

        @Test func everySheet() async throws {
            let model = await app([.sample { $0.revoked = true }])
            #expect(model.navigator.sheet == .trust)
            let cast = PendingCast(title: "Alpine Light", state: "Not confirmed")
            let all: [AppSheet] = [
                .connect(.find), .connect(.scan), .chooseTV, .trust, .connectionLost(nil), .connectionLost(cast),
            ]
            for sheet in all { try await laidOut(SheetView(sheet: sheet, model: model, parts: Self.parts)) }
            try await laidOut(ConnectionBanner(context: try #require(model.context)))
            try await laidOut(YourTVsView(model: model))
        }

        @Test func theLocalNetworkIsDenied() async throws {
            let model = await app([.sample()], Network(.denied))
            model.nearby.start(.list)
            try await eventually { model.nearby.state == .denied }
            try await laidOut(SheetView(sheet: .connectionLost(nil), model: model, parts: Self.parts))
        }

        @Test func findATVInEveryState() async throws {
            for state in [DiscoveryState.denied, .failed("no network"), .searching([.sample(), .sample("two")])] {
                let sheet = await app([.sample()], Network(state)).pairing(.find)
                sheet.appear()
                try await eventually { sheet.nearby.state != .searching || !sheet.nearby.tvs.isEmpty }
                sheet.enterCode()
                try await laidOut(FindTVView(model: sheet, pairedIDs: ["one"]))
            }
            let model = AppModel(services: .offline(Storage(), Network(), timing: ClientTiming(sleep: { _ in })))
            let sheet = model.pairing(.find)
            sheet.appear()
            try await eventually { sheet.nearby.state == .nothingFound }
            try await laidOut(FindTVView(model: sheet, pairedIDs: []))
            await sheet.nearby.setEnabled(false)
            try await laidOut(FindTVView(model: sheet, pairedIDs: []))
        }

        @Test func theScanner() async throws {
            let sheet = await app([]).pairing(.scan)
            sheet.scanned("something else")
            for problem in [ScannerProblem?.none, .denied, .unavailable] {
                let scanner: ScannerMaker = { _, onProblem in
                    AnyView(Color.black.onAppear { if let problem { onProblem(problem) } })
                }
                try await laidOut(ScanView(model: sheet, scanner: scanner))
            }
        }

        @Test func thePairing() async throws {
            let sheet = await app([]).pairing(.find)
            try await laidOut(AddressEntryView(model: sheet))
            try await laidOut(PairingView(model: sheet))
            try await laidOut(
                VerifyView(
                    name: "Living Room TV", identity: "q3Vt8bW1fixtureZ", address: "192.0.2.7:8771",
                    matchesDiscovery: true,
                    confirm: {}, cancel: {}))
            for problem in [PairingModel.CodeIssue?.none, .wrong] {
                try await laidOut(
                    CodeEntryView(name: "Living Room TV", problem: problem, isBusy: problem == nil, submit: { _ in }))
            }
            for end in [Date.distantPast, Date.distantFuture] {
                try await laidOut(
                    WaitingForTVView(
                        device: "iPhone", name: "Living Room TV", code: "9WXY-3478", end: end, now: { Date() },
                        cancel: {}))
            }
            for problem in [PairingProblem.declined, .localNetworkDenied, .identityMismatch(host: "192.0.2.7")] {
                try await laidOut(PairingProblemView(model: sheet, problem: problem, name: nil))
            }
        }

        @Test func theComponents() async throws {
            for isPlaying in [true, false] {
                try await laidOut(
                    NowPlayingCard(
                        status: "Now playing", isPlaying: isPlaying, title: "Alpine Light", subtitle: "Peaks & Trails",
                        progress: isPlaying ? 0.4 : nil,
                        toggle: isPlaying ? .init(label: "Pause", icon: "pause.fill", action: {}) : nil, open: {},
                        artwork: { Color.gray }))
                try await laidOut(TVSelector(name: "Living Room TV", status: "Connected", isConnected: isPlaying) {})
            }
            try await laidOut(
                NowPlayingCard(status: "On the TV", title: "Alpine Light", open: {}, artwork: { Color.gray }))
            try await laidOut(RoundButton(icon: "plus", label: "Add") {})
        }
    }
#endif
