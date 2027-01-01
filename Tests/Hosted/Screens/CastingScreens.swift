import CouchloomClient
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

    @Test func queueWithAPrivateItem() async throws {
        try await withTV { tv, _, context in
            let item = tv.snapshot["queue"]["items"][0]
            tv.setQueue([item, ["private": true, "item_id": nil]])
            try await eventually { context.tv.snapshot?.queue.items.count == 2 }
            try await ScreenRenderer.render(
                "queue-private-item", NavigationStack { QueueScreen(context: context) })
        }
    }

    /// A stream has no length, so the remote says how it stands.
    @Test func remoteOfAStream() async throws {
        try await withTV { tv, _, context in
            var item = tv.snapshot["now_playing"]
            item["duration"] = nil
            tv.set("now_playing", to: item)
            let playback = Playback(context)
            try await eventually { playback.item != nil && playback.item?.duration == nil }
            try await ScreenRenderer.render("remote-stream", NavigationStack { RemoteScreen(context: context) })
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
            item["capabilities"] = ["pause"]
            tv.set("now_playing", to: item)
            try await eventually { !playback.can(.seekBy(0)) }
            try await ScreenRenderer.render(
                "music-without-seeking", PlaybackSheet(context: context, playback: playback, detail: .music))
            tv.showPhotos()
            try await eventually { playback.detail == .slideshow }
            try await ScreenRenderer.render(
                "slideshow", PlaybackSheet(context: context, playback: playback, detail: .slideshow))
            var photos = tv.snapshot["photos"]
            photos["items"] = .array([photos["items"][0].merging(["kind": "video", "duration": 12])])
            tv.set("photos", to: photos)
            try await eventually { SlideshowModel(context).current?.isVideo == true }
            try await ScreenRenderer.render(
                "slideshow-video", PlaybackSheet(context: context, playback: playback, detail: .slideshow))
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

    /// What the preview says when the choice is still open, or when there is little or nothing to choose.
    @Test func previewsWithACatch() async throws {
        try await withTV { tv, model, context in
            var answer = JSON.fixture("responses/resolve.json")
            let candidate = answer["candidates"][0]
            var other = candidate
            other["media"]["title"] = "Alpine Light 2"
            answer["candidates"] = [candidate, other]
            answer["ambiguous"] = true
            try await self.candidate("preview-open-matches", answer, tv, model, context)
            other = candidate
            other["media"]["live"] = true
            other["players"] = [candidate["players"][0].merging(["availability": "uncontrollable"])]
            answer["ambiguous"] = false
            answer["candidates"] = [other]
            try await self.candidate("preview-live", answer, tv, model, context)
            other["players"] = []
            other["actions"] = []
            answer["candidates"] = [other]
            try await self.candidate("preview-no-app", answer, tv, model, context)
        }
    }

    private func candidate(
        _ name: String, _ answer: JSON, _ tv: FakeReceiver, _ model: AppModel, _ context: FeatureContext
    ) async throws {
        tv.resolve(to: answer)
        let preview = try await preview(model, context)
        guard case .ready(let candidate) = preview.step else { return #expect(Bool(false)) }
        try await ScreenRenderer.render(
            name,
            NavigationStack {
                CandidateView(context: context, model: preview, candidate: candidate).toolbarTitleDisplayMode(.inline)
            })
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

    @Test func castsThatWentWrong() async throws {
        try await withTV { tv, model, context in
            tv.resolve(to: "resolve-matched.json")
            tv.startCasts(as: "opening")
            let partial = try await preview(model, context)
            partial.send(.playNow)
            try await eventually { stage(partial) == .opening }
            tv.report(
                try #require(tv.commandIDs.first), "paused",
                detail: [
                    "code": "partial", "message": "",
                    "partial": [
                        "code": "ui_not_opened", "message": "The film is playing, but its app could not be opened.",
                        "retry": "show",
                    ],
                ])
            try await eventually { stage(partial) == .partial }
            try await status("cast-partial", partial, context)
            // The app tries a second time by itself.
            tv.cut("POST /commands", times: 2)
            let lost = try await preview(model, context)
            lost.send(.playNow)
            try await eventually { stage(lost) == .notReceived }
            try await status("cast-not-received", lost, context)
        }
    }

    private func stage(_ model: PreviewModel) -> CastStage? {
        if case .cast(let command) = model.step { command.stage } else { nil }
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
            var video = album.photos[0]
            video.kind = "video"
            video.duration = 12
            try await ScreenRenderer.render(
                "photos-parts",
                ScrollView {
                    SendTiles(context: context, isPreparing: true, pickFiles: {})
                    PhotoTile(context: context, photo: video, place: "1 of 1", isSelected: false) {}
                        .frame(width: 160)
                })
        }
    }

    @Test func noAlbums() async throws {
        try await withTV { tv, _, context in
            for (name, code) in [("albums-not-allowed", "forbidden"), ("albums-unavailable", "unavailable")] {
                tv.clearFaults()
                tv.refuse("GET /immich/albums", code)
                let albums = AlbumsModel(context)
                await albums.load()
                guard case .failed(let error) = albums.albums else { return #expect(Bool(false)) }
                #expect((error.code == .forbidden) == (code == "forbidden"))
                try await ScreenRenderer.render(name, AlbumsView(context: context, model: albums, close: {}))
            }
        }
    }

    @Test func history() async throws {
        try await withTV { _, model, _ in
            model.navigator.open(.history)
            try await app("cast-history", model)
        }
    }
}
