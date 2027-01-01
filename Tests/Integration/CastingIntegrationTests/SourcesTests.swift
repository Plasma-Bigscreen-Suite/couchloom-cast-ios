import CouchloomClient
import CouchloomProtocol
import CouchloomTestSupport
import Foundation
import PhotosUI
import SwiftUI
import Testing

@testable import CouchloomFeatures
@testable import CouchloomUI

/// What can be sent: links, albums of the TV and files of this device.
@MainActor @Suite(.serialized) struct SourcesTests {
    private func input(_ phone: Phone) -> ResolveInput? {
        guard case .preview(let request)? = phone.navigator.paths[phone.navigator.tab]?.last else { return nil }
        return request.input
    }

    // MARK: A link

    @Test func aTypedLinkOpensThePreview() async throws {
        try await withPhone { tv, phone in
            let model = SendLinkModel(phone.context)
            model.preview()
            model.text = " \n"
            #expect(model.isEmpty)
            model.preview()
            #expect(phone.notice == nil)
            model.text = "not a link"
            model.preview()
            #expect(phone.notice == "That doesn’t look like a web link.")
            model.text = "Look: https://youtu.be/ALPINELIGHT"
            model.preview()
            #expect(input(phone) == .url("https://youtu.be/ALPINELIGHT"))
            #expect(tv.count(of: "POST /commands") == 0)
        }
    }

    @Test func ofSeveralLinksThePersonChooses() async throws {
        try await withPhone { _, phone in
            let model = SendLinkModel(phone.context)
            model.paste([])
            #expect(model.text.isEmpty)
            model.paste([PastedText(text: "https://a.example/1"), PastedText(text: "https://b.example/2")])
            let choice = try #require(model.choices)
            #expect(choice.links.count == 2 && choice.id == choice)
            #expect(input(phone) == nil)
            model.open(choice.links[1])
            #expect(model.choices == nil)
            #expect(input(phone) == .url("https://b.example/2"))
        }
    }

    // MARK: Albums of the TV

    private func untitled() throws -> Album {
        try JSONDecoder().decode(Album.self, from: Data(#"{"id": "al", "count": 1}"#.utf8))
    }

    private func album(_ phone: Phone) async throws -> AlbumModel {
        let albums = AlbumsModel(phone.context)
        await albums.load()
        guard case .value(let all) = albums.albums else { throw Broken() }
        #expect(all.map(\.title) == ["Italian summer", "Red bicycle"])
        let model = albums.album(all[0])
        #expect(albums.album(all[0]) === model)
        #expect(model.photos.isEmpty && !model.isWhole && !model.canShow)
        await model.load()
        await model.load()
        #expect(model.photos.count == 4)
        return model
    }

    @Test func someOfAnAlbum() async throws {
        try await withPhone { tv, phone in
            let model = try await album(phone)
            #expect(tv.count(of: "GET /immich/albums/*") == 1)
            #expect(model.title == "Italian summer")
            #expect(model.action == "Choose photos to show")
            model.show()
            #expect(input(phone) == nil)
            for index in [2, 0, 1, 1] { model.toggle(model.photos[index]) }
            #expect(model.action == "Ask to show 2 photos on TV")
            model.isLive = true
            #expect(!model.isLive)
            model.show()
            #expect(
                input(phone)
                    == .immich(albumID: nil, assetIDs: ["a-italian-01", "a-italian-03"], startIndex: 0))
            tv.permit(["interrupt": "play_now"])
            model.toggle(model.photos[0])
            try await eventually { model.action == "Show 1 photo on TV" }
        }
    }

    @Test func aWholeAlbumStaysAnAlbum() async throws {
        try await withPhone { _, phone in
            let model = try await album(phone)
            model.toggleAll()
            #expect(model.isWhole)
            model.isLive = true
            #expect(model.isLive)
            model.show()
            #expect(
                input(phone) == .immich(albumID: "al-italian-summer", assetIDs: [], startIndex: 0, live: true))
            model.toggle(model.photos[0])
            #expect(!model.isLive)
            model.toggle(model.photos[0])
            #expect(!model.isLive, "it was turned off with the choice")
            model.isLive = true
            model.toggleAll()
            #expect(model.selected.isEmpty)
            model.showWhole()
            #expect(
                input(phone) == .immich(albumID: "al-italian-summer", assetIDs: [], startIndex: 0, live: false))
        }
    }

    @Test func videosAndMoreThanTheTVTakes() async throws {
        try await withPhone { tv, phone in
            let photo = JSON.fixture("responses/immich-album.json")["items"][0]
            let items = (0..<502).map { index in
                photo.merging(["asset_id": .string("a-\(index)"), "kind": index < 2 ? "video" : "photo"])
            }
            var body = JSON.fixture("responses/immich-album.json")
            body["items"] = .array(items)
            tv.answer("GET /immich/albums/*", with: body.merging(["ok": true]))
            let model = AlbumsModel(phone.context).album(
                try untitled())
            #expect(model.title == "Photos")
            await model.load()
            model.toggle(model.photos[0])
            #expect(model.action == "Ask to show 1 video on TV")
            model.toggle(model.photos[1])
            model.toggle(model.photos[2])
            #expect(model.action == "Ask to show 3 items on TV")
            model.toggleAll()
            #expect(model.canShow, "a whole album has no limit")
            model.toggle(model.photos[0])
            #expect(model.isTooMany && !model.canShow)
            #expect(model.action == "Choose up to 500 items")
        }
    }

    @Test func albumsThatCannotBeRead() async throws {
        try await withPhone { tv, phone in
            tv.refuse("GET /immich/albums", "forbidden")
            tv.refuse("GET /immich/albums/*", "unavailable")
            let albums = AlbumsModel(phone.context)
            await albums.load()
            guard case .failed(let error) = albums.albums else { return #expect(Bool(false)) }
            #expect(error.code == .forbidden)
            let model = albums.album(try untitled())
            await model.load()
            guard case .failed(let error) = model.items else { return #expect(Bool(false)) }
            #expect(error.code == .unavailable)
            tv.clearFaults()
            await albums.load()
            guard case .value = albums.albums else { return #expect(Bool(false)) }
        }
    }

    /// The sheet was closed while the TV was asked.
    @Test func aScreenThatIsGoneChangesNothing() async throws {
        try await withPhone { tv, phone in
            tv.delay("GET /immich/*", by: .seconds(5))
            tv.delay("GET /immich/albums/*", by: .seconds(5))
            tv.delay("GET /history", by: .seconds(5))
            let albums = AlbumsModel(phone.context)
            let album = albums.album(try untitled())
            let history = HistoryModel(phone.context)
            let loads = [
                Task { await albums.load() }, Task { await album.load() }, Task { await history.load() },
            ]
            try await eventually {
                tv.count(of: "GET /immich/*") == 1 && tv.count(of: "GET /immich/albums/*") == 1
                    && tv.count(of: "GET /history") == 1
            }
            for load in loads { load.cancel() }
            for load in loads { await load.value }
            guard case .loading = albums.albums, case .loading = album.items else { return #expect(Bool(false)) }
            #expect(!history.isLoaded && history.problem == nil)
        }
    }

    // MARK: Files of this device

    private func file(_ name: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(name)
        try Data(name.utf8).write(to: file)
        return file
    }

    private func sent(_ phone: Phone) -> [PickedFile]? {
        guard case .sendFiles(let files)? = phone.navigator.paths[.home]?.last else { return nil }
        return files
    }

    @Test func pickedFilesGoToTheScreenThatSendsThem() async throws {
        try await withPhone { _, phone in
            let model = PickModel(phone.context)
            await model.take([])
            #expect(sent(phone) == nil)
            model.imported(.success([try file("Holiday.mp4"), URL(fileURLWithPath: "/gone.mp4")]))
            try await eventually { sent(phone) != nil }
            #expect(sent(phone)?.map(\.name) == ["Holiday.mp4"])
            #expect(phone.notice == "The file is no longer available on this phone.")
            #expect(!model.isPreparing)
        }
    }

    @Test func whatCannotBeReadIsSaid() async throws {
        try await withPhone { _, phone in
            let model = PickModel(phone.context)
            model.imported(.failure(Broken()))
            let first = phone.navigator.notice
            #expect(first?.text == "The file is no longer available on this phone.")
            // A picture that the library no longer has.
            #expect(model.photos.wrappedValue.isEmpty)
            model.photos.wrappedValue = [PhotosPickerItem(itemIdentifier: "gone")]
            try await eventually { phone.navigator.notice != first }
            #expect(sent(phone) == nil)
        }
    }

    @Test func oneChoiceAtATime() async throws {
        try await withPhone { _, phone in
            let model = PickModel(phone.context)
            let picked = PickedFile(url: URL(fileURLWithPath: "/a"), name: "a", mime: "video/mp4")
            let first = Task {
                await model.take([
                    { () async -> PickedFile? in
                        try? await Task.sleep(for: .milliseconds(100))
                        return picked
                    }
                ])
            }
            try await eventually { model.isPreparing }
            await model.take([{ nil }])
            await first.value
            #expect(sent(phone) == [picked])
            #expect(phone.notice == nil)
        }
    }
}
