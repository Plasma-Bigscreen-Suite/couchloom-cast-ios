import Foundation
import Testing
import UniformTypeIdentifiers

@testable import CouchloomShare

/// The attachments of the share sheet, as apps build them.
@Suite struct SharedItemsTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
        "share-unit-\(UUID().uuidString)")

    private func write(_ name: String, _ data: Data = Data("bytes".utf8)) throws -> URL {
        let own = folder.appendingPathComponent("theirs")
        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
        let url = own.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    private func read(
        _ attachments: NSItemProvider..., title: String? = nil, text: String? = nil
    ) async -> SharedContent {
        let item = NSExtensionItem()
        item.attachments = attachments
        item.attributedTitle = title.map(NSAttributedString.init(string:))
        item.attributedContentText = text.map(NSAttributedString.init(string:))
        return await SharedItems([item]).content()
    }

    /// An app that gives its bytes only when they are asked for, as Photos does.
    private func provider(_ types: UTType..., name: String? = nil, bytes: Data?) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.suggestedName = name
        for type in types {
            provider.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .all) { done in
                done(bytes, bytes == nil ? CocoaError(.fileReadNoPermission) : nil)
                return nil
            }
        }
        return provider
    }

    @Test func aPageOfABrowser() async {
        let content = await read(NSItemProvider(object: NSURL(string: "https://a.example/x?y=1#z")!), text: "A page")
        #expect(content.addresses == ["https://a.example/x?y=1#z"])
        #expect(content.texts == ["A page"])
        #expect(content.files.isEmpty)
    }

    @Test func aTextHoweverItWasPacked() async {
        let content = await read(
            NSItemProvider(object: "one" as NSString),
            NSItemProvider(item: "two https://a.example" as NSString, typeIdentifier: UTType.plainText.identifier),
            title: "A title")
        #expect(content.texts == ["A title", "one", "two https://a.example"])
    }

    @Test func aTextInAFileOrInNoFormThatIsKnown() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = try write("text", Data("three".utf8))
        let text = UTType.plainText.identifier
        #expect(await read(NSItemProvider(item: file as NSURL, typeIdentifier: text)).texts == ["three"])
        #expect(await read(NSItemProvider(item: 3 as NSNumber, typeIdentifier: text)).texts.isEmpty)
    }

    @Test func aSentenceWithLinksIsNoAddress() async {
        let two = "https://a.example/one https://b.example/two"
        let string = NSItemProvider(object: two as NSString)
        let types = string.registeredTypeIdentifiers
        #expect(await read(string).texts == [two], "\(types)")
        let both = await read(provider(.url, .utf8PlainText, bytes: Data(two.utf8)))
        #expect(both.texts == [two] && both.addresses.isEmpty)
        let page = NSItemProvider(object: NSURL(string: "https://a.example")!)
        page.registerObject("https://a.example" as NSString, visibility: .all)
        #expect(await read(page).addresses == ["https://a.example"])
    }

    @Test func aLongTextIsReadInPart() async {
        let long = String(repeating: "a", count: SharedItems.longestText * 2)
        #expect(await read(NSItemProvider(object: long as NSString)).texts.map(\.count) == [SharedItems.longestText])
        #expect(await read(NSItemProvider(object: "" as NSString)).texts == [""])
    }

    @Test func html() async {
        let html = "<a href=\"https://a.example\">x</a>"
        #expect(await read(provider(.html, bytes: Data(html.utf8))).html == html)
        #expect(await read(provider(.html, bytes: nil)).html == nil)
    }

    @Test func whatTheAppDoesNotGiveIsLeftOut() async {
        let content = await read(provider(.url, bytes: nil), provider(.utf8PlainText, bytes: nil))
        #expect(content.addresses.isEmpty && content.texts.isEmpty && content.files.isEmpty)
    }

    @Test func aPhotoIsCopiedOnlyWhenItIsAsked() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let content = await read(provider(.heic, name: "IMG_1234", bytes: Data("picture".utf8)))
        let file = try #require(content.files.first)
        #expect(file.name == "IMG_1234" && file.mime == "image/heic" && file.kind == .photo && file.size == nil)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        let one = try await file.copy(folder)
        let other = try await file.copy(folder)
        #expect(try Data(contentsOf: one) == Data("picture".utf8))
        #expect(one != other)
    }

    @Test func theOrdinaryPictureOfARawOne() async throws {
        let raw = try #require(UTType("com.adobe.raw-image"))
        #expect(await read(provider(raw, .jpeg, bytes: Data())).files.first?.mime == "image/jpeg")
        #expect(await read(provider(raw, bytes: Data())).files.first?.kind == .photo)
    }

    @Test func aFileOfTheFilesApp() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try write("Alpine Light.mov")
        let content = await read(try #require(NSItemProvider(contentsOf: url)))
        let file = try #require(content.files.first)
        #expect(file.name == "Alpine Light.mov" && file.mime == "video/quicktime" && file.kind == .video)
        #expect(try Data(contentsOf: await file.copy(folder)) == Data("bytes".utf8))
        #expect(FileManager.default.fileExists(atPath: url.path), "theirs stays")
    }

    /// Only the address of the file: its name says what it is.
    @Test func aBareFileAddress() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let song = try write("song.mp3")
        let content = await read(NSItemProvider(object: song as NSURL))
        let file = try #require(content.files.first)
        #expect(file.name == "song.mp3" && file.mime == "audio/mpeg" && file.kind == .audio && file.size == 5)
        let copy = try await file.copy(folder)
        #expect(copy.lastPathComponent == "song.mp3" && copy != song)
        #expect(try Data(contentsOf: copy) == Data("bytes".utf8))
        #expect(content.addresses.isEmpty, "a file on this device is no web address")
    }

    @Test func whatATVDoesNotPlay() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let paper = try #require(NSItemProvider(contentsOf: try write("paper.pdf")))
        let notes = try #require(NSItemProvider(contentsOf: try write("notes.txt")))
        let content = await read(paper, notes, provider(.vCard, name: "Ada", bytes: Data()), NSItemProvider())
        #expect(content.files.map(\.kind) == [.other, .other, .other, .other])
        #expect(content.files.map(\.name) == ["paper.pdf", "notes.txt", "Ada", nil])
        await #expect(throws: ShareUnreadable()) { try await content.files[2].copy(folder) }
        guard case .refused(.unsupported) = ShareIntake.evaluate(content) else {
            Issue.record("a document is refused")
            return
        }
    }

    @Test func anAppThatDoesNotHandItsFileOver() async throws {
        let file = try #require(await read(provider(.mpeg4Movie, bytes: nil)).files.first)
        await #expect(throws: (any Error).self) { try await file.copy(folder) }
        let gone = NSItemProvider(object: folder.appendingPathComponent("gone.png") as NSURL)
        let missing = try #require(await read(gone).files.first)
        #expect(missing.kind == .photo && missing.size == nil)
        await #expect(throws: (any Error).self) { try await missing.copy(folder) }
    }

    /// Photos may first have to load it from iCloud, for as long as that takes.
    @Test func givingUpOnAnAppThatNeverAnswers() async throws {
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: UTType.png.identifier, visibility: .all) { _ in
            Progress(totalUnitCount: 1)
        }
        let file = try #require(await read(provider).files.first)
        let copying = Task { try await file.copy(folder) }
        try await Task.sleep(for: .milliseconds(50))
        copying.cancel()
        await #expect(throws: CancellationError.self) { try await copying.value }
    }

    @Test func nothingAtAll() async {
        #expect(await SharedItems([NSExtensionItem()]).content().files.isEmpty)
        #expect(await SharedItems([]).content().texts.isEmpty)
    }
}
