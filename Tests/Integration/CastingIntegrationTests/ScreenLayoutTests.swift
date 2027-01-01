import CouchloomClient
import CouchloomProtocol
import CouchloomTestSupport
import Foundation
import SwiftUI
import Testing

@testable import CouchloomFeatures
@testable import CouchloomUI

#if os(macOS)
    import AppKit

    /// Every screen of these features can be drawn in every state it has, connected to a TV. What they say
    /// is checked by the UI tests, how they look in the rendered screens.
    @MainActor @Suite(.serialized) struct ScreenLayoutTests {
        /// Draws a view off screen: it has to be more than one colour.
        private func laidOut(
            _ view: some View, for time: Duration = .milliseconds(60), sourceLocation: SourceLocation = #_sourceLocation
        ) async throws {
            let window = NSWindow(
                contentRect: CGRect(x: 0, y: 0, width: 390, height: 1600), styleMask: .borderless,
                backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            let host = NSHostingView(rootView: view)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: time)
            host.layoutSubtreeIfNeeded()
            let picture = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: picture)
            let pixels = try #require(picture.bitmapData)
            let first = pixels[0]
            let isDrawn = (0..<picture.bytesPerRow * picture.pixelsHigh).contains { pixels[$0] != first }
            #expect(isDrawn, sourceLocation: sourceLocation)
            window.contentView = nil
        }

        private func playing(_ tv: FakeReceiver, _ change: (inout JSON) -> Void) async throws {
            var item = tv.snapshot["now_playing"]
            change(&item)
            tv.set("now_playing", to: item)
            try await Task.sleep(for: .milliseconds(50))
        }

        private let picture = Data(
            base64Encoded:
                "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")!

        @Test func picturesOfTheTV() async throws {
            try await withPhone { tv, phone in
                let context = phone.context
                #expect(await TVPictures.picture(nil, context) == nil)
                #expect(await TVPictures.picture("/api/v1/art/broken", context) == nil)
                tv.answer("GET /art/*", body: picture)
                #expect(await TVPictures.picture("/api/v1/art/one", context)?.width == 1)
                #expect(await TVPictures.picture("/api/v1/art/one", context) != nil)
                #expect(tv.count(of: "GET /art/one") == 1)
                try await laidOut(TVArtwork(context: context, path: "/api/v1/art/one"))
                try await laidOut(
                    ArtworkRow(context: context, title: "Alpine Light", subtitle: "YouTube", artwork: nil)
                        .dynamicTypeSize(.accessibility3))
            }
        }

        @Test func homeInEveryState() async throws {
            try await withPhone { tv, phone in
                try await laidOut(NavigationStack { HomeScreen(context: phone.context) })
                try await playing(tv) { $0["media"]["title"] = "Something else" }
                try await laidOut(HomeScreen(context: phone.context))
                tv.hideFromPhone()
                try await laidOut(HomeScreen(context: phone.context).dynamicTypeSize(.accessibility3))
                try await laidOut(SendTiles(context: phone.context, isPreparing: true, pickFiles: {}))
            }
        }

        @Test func theRemoteInEveryState() async throws {
            try await withPhone { tv, phone in
                try await laidOut(NavigationStack { RemoteScreen(context: phone.context) })
                try await playing(tv) {
                    $0["volume"] = ["mode": "step", "level": nil, "muted": true, "target": "Soundbar"]
                    $0["status"] = "paused"
                    $0["duration"] = nil
                    $0["capabilities"] = ["play", "stop", "next"]
                }
                tv.permit(["remote": false])
                tv.set("text_input", to: ["focused": false, "authorized": false, "label": nil])
                try await laidOut(NavigationStack { RemoteScreen(context: phone.context) })
                try await playing(tv) { $0["volume"] = ["mode": "none", "level": nil, "muted": nil, "target": nil] }
                try await laidOut(
                    VStack {
                        Text("Volume")
                        VolumeControl(playback: Playback(phone.context))
                    })
            }
        }

        @Test func theControlsOfWhatPlays() async throws {
            try await withPhone { tv, phone in
                let context = phone.context
                let playback = Playback(context)
                try await playing(tv) {
                    $0["media"]["type"] = "music_track"
                    $0["capabilities"] = ["play", "pause", "seek", "next", "previous"]
                }
                try await laidOut(PlaybackSheet(context: context, playback: playback, detail: .music))
                try await playing(tv) { $0["capabilities"] = ["pause"] }
                context.navigator.say("Something to know")
                try await laidOut(PlaybackSheet(context: context, playback: playback, detail: .music))
                try await playing(tv) {
                    $0["media"]["type"] = "movie"
                    $0["status"] = "ready"
                }
                try await laidOut(PlaybackSheet(context: context, playback: playback, detail: .ready))
                tv.showPhotos()
                var photos = tv.snapshot["photos"]
                photos["items"] = .array([photos["items"][0].merging(["kind": "video", "duration": 12])])
                tv.set("photos", to: photos)
                try await laidOut(PlaybackSheet(context: context, playback: playback, detail: .slideshow))
            }
        }

        /// What a finger moved is let go again when the TV does not follow.
        @Test func aSlider() async throws {
            final class Held { var scrubbing = Scrubbing() }
            let held = Held()
            held.scrubbing.drag(to: 0.8)
            try await laidOut(
                ControlSlider(
                    label: "Volume", value: 0.4, words: { "\($0)" }, commit: { _ in }, step: { _ in },
                    scrubbing: Binding {
                        held.scrubbing
                    } set: {
                        held.scrubbing = $0
                    }), for: .milliseconds(3200))
            #expect(held.scrubbing.value == nil)
        }

        // MARK: Casting

        private func show(_ model: PreviewModel, _ context: FeatureContext) async throws {
            try await laidOut(PreviewScreen(context: context, request: model.request))
        }

        @Test func thePreviewInEveryState() async throws {
            try await withPhone { tv, phone in
                tv.delay("POST /resolve", by: .milliseconds(500), times: 1)
                try await laidOut(
                    PreviewScreen(context: phone.context, request: PreviewRequest(.url("https://a.example"))))
                for fixture in [
                    "resolve", "resolve-choices", "resolve-matched", "resolve-music-search", "resolve-unconfirmed",
                    "resolve-uncontrollable",
                ] {
                    tv.resolve(to: "\(fixture).json")
                    let model = try await phone.preview()
                    try await show(model, phone.context)
                    model.choose(0)
                    try await show(model, phone.context)
                }
                tv.resolve(to: .twoMatches)
                try await show(try await phone.preview(), phone.context)
                for change in [["interrupt": "block"], ["interrupt": "play_now"], ["interrupt": "queue_only"]] as [JSON]
                {
                    tv.permit(change)
                    try await Task.sleep(for: .milliseconds(30))
                    try await show(try await phone.preview(), phone.context)
                }
                tv.resolve(
                    to: .resolved {
                        var candidate = $0["candidates"][0]
                        candidate["players"] = []
                        candidate["actions"] = []
                        candidate["media"]["live"] = true
                        candidate["notes"] = ["A note"]
                        $0["candidates"] = [candidate]
                    })
                try await show(try await phone.preview(), phone.context)
                tv.refuse("POST /resolve", "conflict")
                try await show(try await phone.preview(), phone.context)
                tv.clearFaults()
                tv.cut("POST /resolve", times: .max)
                try await show(try await phone.preview(), phone.context)
            }
        }

        @Test func openWith() async throws {
            try await withPhone { tv, phone in
                let model = try await phone.preview()
                guard case .ready(let candidate) = model.step, var other = candidate.players.first else {
                    return #expect(Bool(false))
                }
                other.id = "browser"
                other.verified = false
                let view = OpenWithView(
                    context: phone.context, model: model, media: candidate.media, players: candidate.players + [other])
                try await laidOut(view)
                tv.permit(["interrupt": "play_now"])
                try await eventually { model.canRemember }
                try await laidOut(view)
            }
        }

        @Test func everyStageOfACast() async throws {
            try await withPhone { tv, phone in
                tv.permit(["interrupt": "play_now"])
                tv.resolve(to: "resolve-matched.json")
                tv.startCasts(as: "opening")
                let model = try await phone.preview()
                try await eventually { model.primary == .playNow }
                model.send(.playNow)
                try await model.reach(.opening)
                try await show(model, phone.context)
                let partial: JSON = [
                    "code": "partial", "message": "", "partial": ["code": "a", "message": "b", "retry": "show"],
                ]
                let id = tv.commandIDs[0]
                for (status, detail) in [
                    ("awaiting_approval", nil), ("paused", partial), ("ready", nil), ("failed", nil),
                ]
                    as [(String, JSON)]
                {
                    tv.report(id, status, detail: detail)
                    try await Task.sleep(for: .milliseconds(50))
                    try await show(model, phone.context)
                }
                tv.cut("POST /commands", times: 2)
                let lost = try await phone.preview()
                lost.send(.playNow)
                try await lost.reach(.notReceived)
                try await show(lost, phone.context)
            }
        }

        @Test func sendingALink() async throws {
            try await withPhone { _, phone in
                try await laidOut(SendLinkScreen(context: phone.context))
                let links = SharedLink.links(in: "https://a.example/1 https://b.example/2")
                try await laidOut(ChooseLinkView(choice: LinkChoice(links: links), pick: { _ in }, close: {}))
            }
        }

        @Test func photosAndAlbums() async throws {
            try await withPhone { tv, phone in
                let context = phone.context
                try await laidOut(PhotosScreen(context: context))
                let albums = AlbumsModel(context)
                try await laidOut(AlbumsView(context: context, model: albums, close: {}))
                guard case .value(let all) = albums.albums else { return #expect(Bool(false)) }
                let album = albums.album(all[0])
                try await laidOut(AlbumView(context: context, model: album, close: {}))
                album.toggle(album.photos[0])
                try await laidOut(AlbumView(context: context, model: album, close: {}))
                album.toggleAll()
                try await laidOut(AlbumView(context: context, model: album, close: {}))
                var video = album.photos[0]
                video.kind = "video"
                try await laidOut(PhotoTile(context: context, photo: video, place: "1 of 1", isSelected: false) {})
                tv.refuse("GET /immich/albums", "forbidden", times: 1)
                try await laidOut(AlbumsView(context: context, model: AlbumsModel(context), close: {}))
                tv.answer("GET /immich/albums", with: ["ok": true, "albums": []])
                try await laidOut(AlbumsView(context: context, model: AlbumsModel(context), close: {}))
                tv.refuse("GET /immich/albums/*", "unavailable")
                try await laidOut(
                    AlbumView(context: context, model: AlbumsModel(context).album(all[1]), close: {}))
            }
        }

        // MARK: Queue and history

        @Test func theQueueInEveryState() async throws {
            try await withPhone { tv, phone in
                var items = JSON.queueItems("One", "Two", "Three", "Four")
                items[0]["can"] = []
                items[1]["can"] = ["move", "remove", "retry"]
                items[2]["media"]["live"] = true
                items.append(["private": true, "item_id": nil])
                tv.setQueue(items)
                try await Task.sleep(for: .milliseconds(50))
                try await laidOut(NavigationStack { QueueScreen(context: phone.context) })
                tv.delay("POST /queue/move", by: .milliseconds(300))
                let model = QueueModel(phone.context)
                model.moveDown("Two")
                try await laidOut(
                    VStack {
                        ForEach(model.rows) { QueueLine(context: phone.context, model: model, row: $0, place: 1) }
                    })
                tv.setQueue([])
                tv.set("now_playing", to: nil)
                try await laidOut(QueueScreen(context: phone.context))
            }
        }

        @Test func historyInEveryState() async throws {
            try await withPhone { tv, phone in
                try await laidOut(NavigationStack { HistoryScreen(context: phone.context) })
                tv.refuse("GET /history", "unavailable", times: 1)
                try await laidOut(HistoryScreen(context: phone.context))
                tv.answer("GET /history", with: ["ok": true, "enabled": true, "items": []], times: 1)
                try await laidOut(HistoryScreen(context: phone.context))
                tv.permit(["history": false])
                try await Task.sleep(for: .milliseconds(50))
                try await laidOut(HistoryScreen(context: phone.context))
            }
        }
    }
#endif
