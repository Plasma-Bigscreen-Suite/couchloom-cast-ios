import CouchloomCore
import CouchloomPlatform
import CouchloomProtocol
import CouchloomTestSupport
import SwiftUI
import Testing
import UIKit

@testable import CouchloomCast
@testable import CouchloomFeatures
@testable import CouchloomUI

/// Casting and controlling, connected to a TV of the test's own.
@MainActor @Suite(.serialized) struct CastingScreens {
    private static let parts = AppParts(scanner: { _, _ in AnyView(Color.black) }, version: "0.1.0")

    /// The app with a paired TV that shows pictures and lets this phone play at once.
    private func withTV(
        _ change: (FakeReceiver) -> Void = { _ in },
        _ body: (FakeReceiver, AppModel, FeatureContext) async throws -> Void
    ) async throws {
        let tv = try await FakeReceiver.paired()
        defer { tv.stop() }
        tv.answer("GET /art/*", body: Self.artwork)
        tv.permit(["interrupt": "play_now"])
        change(tv)
        var scenario = UITestScenario()
        scenario.paired = [tv.pairedTV]
        scenario.tokens = [tv.tvID: FakeReceiver.token]
        let model = AppModel(services: AppServices(.uiTest(scenario)))
        await model.start()
        try await eventually { model.context?.tv.status == .connected }
        try await body(tv, model, try #require(model.context))
    }

    private static var artwork: Data {
        UIGraphicsImageRenderer(size: CGSize(width: 480, height: 320)).pngData { context in
            let colors = [UIColor.systemTeal.cgColor, UIColor.systemIndigo.cgColor] as CFArray
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: nil)!
            context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 480, y: 320), options: [])
        }
    }

    private func app(_ name: String, _ model: AppModel) async throws {
        try await ScreenRenderer.render(name, RootView(model: model, parts: Self.parts))
    }

    /// Opens the preview of what the TV answers with.
    private func preview(_ model: AppModel, _ context: FeatureContext) async throws -> PreviewModel {
        let request = PreviewRequest(.url("https://youtu.be/ALPINELIGHT"))
        model.navigator.open(.preview(request), in: .home)
        let preview = PreviewModel.of(request, in: context)
        preview.check()
        try await eventually { preview.step != .checking }
        return preview
    }

    @Test func sections() async throws {
        try await withTV { tv, model, _ in
            for tab in [AppTab.home, .remote, .queue] {
                if model.navigator.tab != tab { model.navigator.select(tab) }
                try await app(tab.rawValue, model)
            }
            tv.hideFromPhone()
            model.navigator.select(.home)
            try await eventually { model.context?.tv.snapshot?.nowPlaying == .hidden }
            try await app("home-private-session", model)
        }
    }

    @Test func whatPlays() async throws {
        try await withTV { tv, _, context in
            let playback = Playback(context)
            var item = tv.snapshot["now_playing"]
            item["media"] = item["media"].merging([
                "type": "music_track", "title": "Violet Hour", "subtitle": "June Vale",
            ])
            item["capabilities"] = ["play", "pause", "seek", "next", "previous", "shuffle", "repeat"]
            tv.set("now_playing", to: item)
            try await eventually { playback.detail == .music }
            try await ScreenRenderer.render(
                "music", PlaybackSheet(context: context, playback: playback, detail: .music))
            tv.showPhotos()
            try await eventually { playback.detail == .slideshow }
            try await ScreenRenderer.render(
                "slideshow", PlaybackSheet(context: context, playback: playback, detail: .slideshow))
        }
    }

    @Test func sendingALink() async throws {
        try await withTV { _, model, _ in
            model.navigator.open(.sendLink)
            try await app("send-a-link", model)
            let links = SharedLink.links(in: "https://youtu.be/ALPINELIGHT https://example.org/coast-by-rail")
            try await ScreenRenderer.render(
                "choose-a-link", ChooseLinkView(choice: LinkChoice(links: links), pick: { _ in }, close: {}))
        }
    }

    @Test func previews() async throws {
        try await withTV { tv, model, context in
            for name in ["resolve", "resolve-choices", "resolve-music-search"] {
                tv.resolve(to: "\(name).json")
                _ = try await preview(model, context)
                try await app("preview-\(name)", model)
            }
            tv.resolve(to: "resolve.json")
            let chosen = try await preview(model, context)
            guard case .ready(let candidate) = chosen.step else { return #expect(Bool(false)) }
            try await ScreenRenderer.render(
                "open-with",
                OpenWithView(context: context, model: chosen, media: candidate.media, players: candidate.players))
            tv.refuse("POST /resolve", "conflict", message: "The TV’s browser is not installed")
            _ = try await preview(model, context)
            try await app("preview-problem", model)
        }
    }

    /// Not by its screen: the tests and the app have a store of their own for the open previews.
    private func status(_ name: String, _ model: PreviewModel, _ context: FeatureContext) async throws {
        guard case .cast(let command) = model.step else { return #expect(Bool(false)) }
        try await ScreenRenderer.render(
            name,
            NavigationStack {
                CastStatusView(context: context, model: model, command: command).toolbarTitleDisplayMode(.inline)
            })
    }

    @Test func casts() async throws {
        try await withTV { tv, model, context in
            tv.resolve(to: "resolve-matched.json")
            tv.startCasts(as: "ready")
            let film = try await preview(model, context)
            film.send(.playNow)
            try await eventually { film.isReadyInApp }
            try await status("ready-in-app", film, context)
            tv.permit(["interrupt": "ask"])
            tv.resolve(to: "resolve.json")
            let asked = try await preview(model, context)
            try await eventually { asked.primary == .ask }
            asked.send(.ask)
            try await eventually {
                if case .cast(let command) = asked.step { command.stage == .awaitingApproval } else { false }
            }
            try await status("cast-status", asked, context)
        }
    }

    @Test func photos() async throws {
        try await withTV { _, model, context in
            model.navigator.open(.photos)
            try await app("photos-and-files", model)
            let albums = AlbumsModel(context)
            await albums.load()
            try await ScreenRenderer.render("albums", AlbumsView(context: context, model: albums, close: {}))
            guard case .value(let all) = albums.albums else { return #expect(Bool(false)) }
            let album = albums.album(all[0])
            await album.load()
            album.toggle(album.photos[1])
            try await ScreenRenderer.render(
                "album", NavigationStack { AlbumView(context: context, model: album, close: {}) })
        }
    }

    @Test func history() async throws {
        try await withTV { _, model, _ in
            model.navigator.open(.history)
            try await app("cast-history", model)
        }
    }
}
