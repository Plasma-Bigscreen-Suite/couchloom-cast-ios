import CouchloomClient
import CouchloomProtocol
import CouchloomTestSupport
import Foundation
import Testing

@testable import CouchloomFeatures

/// Files on their way to a receiver over TLS.
@MainActor @Suite struct SendFilesTests {
    /// The app on a phone, connected to a TV that takes files in pieces of 64 KiB.
    private func with(_ body: (FakeReceiver, Phone, FeatureContext) async throws -> Void) async throws {
        let tv = try await FakeReceiver.paired()
        defer { tv.stop() }
        let phone = Phone(tv.pairedTV)
        let app = try await phone.app()
        try await body(tv, phone, try #require(app.context))
        app.setActive(false)
    }

    private func picked(_ url: URL, mime: String = "video/mp4") -> FileOffer {
        FileOffer(PickedFile(url: url, name: url.lastPathComponent, mime: mime))
    }

    @Test func aFileIsSentAndPreviewed() async throws {
        try await with { tv, phone, context in
            let url = try phone.file("clip.mp4")
            let model = SendFilesModel(context, offers: [picked(url)])
            #expect(model.size == 200_000 && model.count == 1 && !model.hasNext && model.stage == .preparing)
            model.review()
            model.start()
            model.start()
            try await eventually { model.stage == .ready }
            #expect(tv.file("t-1") == (try Data(contentsOf: url)))
            #expect(tv.count(of: "POST /transfers") == 1)
            #expect(tv.bodies(of: "POST /transfers")[0]["mime"] == "video/mp4")
            #expect(context.navigator.previews == [.transfer(id: "t-1")], "opened by itself, once")
            model.again()
            model.next()
            await model.cancel()
            #expect(model.stage == .ready)
        }
    }

    @Test func oneAfterAnother() async throws {
        try await with { tv, phone, context in
            let files = [try phone.file("one.mp4", 10), try phone.file("two.jpg", 20)]
            let model = SendFilesModel(context, offers: files.map { picked($0) })
            model.start()
            model.next()
            #expect(model.index == 0, "not while the first is on its way")
            try await eventually { model.stage == .ready }
            #expect(model.hasNext && tv.count(of: "POST /transfers") == 1)
            model.next()
            #expect(model.index == 1 && model.size == 20)
            try await eventually { model.stage == .ready }
            #expect(tv.file("t-2")?.count == 20 && !model.hasNext)
            #expect(context.navigator.previews == [.transfer(id: "t-1"), .transfer(id: "t-2")])
        }
    }

    @Test func itsProgressAndItsEnd() async throws {
        try await with { tv, phone, context in
            tv.delay("PUT /transfers/*", by: .milliseconds(60))
            tv.takeFiles(end: "validating")
            let model = SendFilesModel(context, offers: [picked(try phone.file("clip.mp4"))])
            model.start()
            try await eventually { if case .sending(let share) = model.stage { share > 0 && share < 1 } else { false } }
            try await eventually { model.stage == .checking }
            #expect(model.isRunning)
            await model.cancel()
            #expect(model.stage == .canceled && tv.count(of: "DELETE /transfers/*") == 1)
            tv.takeFiles()
            model.again()
            try await eventually { model.stage == .ready }
        }
    }

    @Test func leavingEndsTheTransfer() async throws {
        try await with { tv, phone, context in
            tv.delay("PUT /transfers/*", by: .milliseconds(100))
            var model: SendFilesModel? = SendFilesModel(context, offers: [picked(try phone.file("clip.mp4"))])
            model?.start()
            try await eventually { tv.count(of: "PUT /transfers/*") > 0 }
            model = nil
            try await eventually("the TV forgets it") { tv.count(of: "DELETE /transfers/*") == 1 }
            #expect(tv.count(of: "PUT /transfers/*") < 4)
        }
    }

    @Test func whatGoesWrong() async throws {
        try await with { tv, phone, context in
            let model = SendFilesModel(context, offers: [picked(try phone.file("clip.mp4"))])
            tv.refuse("POST /transfers", "too_large", message: "No", times: 1)
            model.start()
            try await eventually { model.stage == .failed("The TV doesn’t have enough space for this file.") }
            tv.takeFiles(end: "failed")
            model.again()
            try await eventually { model.stage == .failed("The TV couldn’t play this file.") }
            tv.delay("PUT /transfers/*", by: .milliseconds(50))
            model.again()
            try await eventually { if case .sending(let share) = model.stage { share > 0 } else { false } }
            tv.cut("PUT /transfers/*", times: .max)
            try await eventually {
                if case .failed(let why) = model.stage { why.hasPrefix("The connection dropped at ") } else { false }
            }
            let gone = SendFilesModel(context, offers: [picked(phone.folder.appendingPathComponent("gone.mp4"))])
            #expect(gone.size == nil)
            gone.start()
            try await eventually { gone.stage == .failed("The file is no longer available on this phone.") }
        }
    }

    @Test func theNameKeepsItsEnding() {
        func name(_ name: String?, _ path: String) -> String {
            var offer = FileOffer(PickedFile(url: URL(fileURLWithPath: path), name: "", mime: ""))
            offer.name = name
            return offer.fullName(at: URL(fileURLWithPath: path))
        }
        #expect(name("IMG_1234", "/a/IMG_1234.heic") == "IMG_1234.heic")
        #expect(name("Alpine Light.mov", "/a/x.mp4") == "Alpine Light.mov")
        #expect(name(nil, "/a/x.mp4") == "x.mp4")
        #expect(name("plain", "/a/plain") == "plain")
    }
}
