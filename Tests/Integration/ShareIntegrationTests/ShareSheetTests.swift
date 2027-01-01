import CouchloomCore
import CouchloomProtocol
import CouchloomShare
import CouchloomTestSupport
import Foundation
import Testing

@testable import CouchloomFeatures

private let page = "https://www.imdb.com/title/tt0000001/"
private let other = "https://example.com/two"

/// What the share sheet asks, which TV it takes, and what it leaves for the app.
@MainActor @Suite struct ShareSheetTests {
    private func with(_ body: (FakeReceiver, Phone) async throws -> Void) async throws {
        let tv = try await FakeReceiver.paired()
        defer { tv.stop() }
        try await body(tv, Phone(tv.pairedTV))
    }

    @Test func whatCannotBeSentIsRefused() async throws {
        try await with { tv, phone in
            let paper = SharedFile(name: "paper.pdf", mime: "application/pdf", kind: .other) { $0 }
            #expect(
                await phone.share(SharedContent(files: [paper])).refusal
                    == "Couchloom Cast can send photos, videos, music and links.")
            #expect(await phone.share(SharedContent()).refusal == "Nothing was shared.")
            let words = await phone.share(SharedContent(texts: ["no link"]))
            #expect(words.refusal == "There’s no web link in what you shared.")
            await words.follow()
            await words.close()
            #expect(tv.requests.isEmpty)
        }
    }

    @Test func whatTheShareSheetHandsOver() async throws {
        let phone = Phone()
        let item = NSExtensionItem()
        item.attachments = [NSItemProvider(object: page as NSString)]
        let sheet = ShareSheetModel(services: phone.services, folders: phone.folders, items: [item])
        await sheet.start()
        try await eventually { sheet.waiting == .noTV }
        #expect(await ShareInbox(settings: phone.storage).take(now: Date()) == .link(page))
    }

    @Test func oneOfSeveralLinks() async throws {
        try await with { tv, phone in
            let sheet = await phone.share(SharedContent(texts: ["\(page) and \(other)"]))
            guard case .chooseLink([page, other]) = sheet.stage else {
                Issue.record("it asks which one")
                return
            }
            await sheet.choose(link: "https://elsewhere.example")
            #expect(sheet.app.context == nil)
            await sheet.choose(link: other)
            #expect(sheet.link == other && sheet.previews == [.url(other)], "a chosen one is previewed")
        }
    }

    @Test func theLinkOrTheFile() async throws {
        try await with { tv, phone in
            let content = SharedContent(addresses: [other], files: [try phone.shared("clip.mp4", 100)])
            let sheet = await phone.share(content)
            guard case .choose(let choice) = sheet.stage else {
                Issue.record("it asks which is meant")
                return
            }
            #expect(choice.files == "Send the video")
            await sheet.chooseFiles()
            try await eventually { sheet.files?.stage == .ready }
            await sheet.close()

            await phone.storage.set(value: false, forKey: SettingKey.quickShare)
            let again = await phone.share(content)
            await again.chooseLinks()
            #expect(again.previews == [.url(other)])
        }
    }

    // MARK: Files

    @Test func filesAreCopiedOneAtATime() async throws {
        try await with { tv, phone in
            tv.delay("PUT /transfers/*", by: .milliseconds(60), times: 4)
            let sheet = await phone.share(
                SharedContent(files: [try phone.shared("one.mp4"), try phone.shared("two.mp4", 50)]))
            let model = try #require(sheet.files)
            try await eventually { phone.files(in: phone.sending) == ["one.mp4"] }
            try await eventually { model.stage == .ready }
            #expect(phone.files(in: phone.sending).isEmpty, "the TV has it")
            #expect(sheet.previews == [.transfer(id: "t-1")])
            model.next()
            try await eventually { model.stage == .ready }
            #expect(tv.file("t-2")?.count == 50)
        }
    }

    @Test func closingEndsATransfer() async throws {
        try await with { tv, phone in
            tv.delay("PUT /transfers/*", by: .milliseconds(100))
            let sheet = await phone.share(SharedContent(files: [try phone.shared("clip.mp4")]))
            try await eventually { tv.count(of: "PUT /transfers/*") > 0 }
            await sheet.close()
            // Closing waits two seconds for the TV and no longer; on a slow machine the TV hears of it later.
            try await eventually("the TV forgets it") { tv.count(of: "DELETE /transfers/*") == 1 }
            #expect(phone.files(in: phone.sending).isEmpty)
        }
    }

    /// The system can end the extension without a word.
    @Test func whatAKilledSheetLeftGoesAfterADay() throws {
        let phone = Phone()
        let left = phone.sending.appendingPathComponent("old/clip.mp4")
        try FileManager.default.createDirectory(
            at: left.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([1]).write(to: left)
        _ = phone.folders
        #expect(phone.files(in: phone.sending) == ["clip.mp4"])
        phone.clock.pass(ShareInbox.longest + 1)
        _ = phone.folders
        #expect(phone.files(in: phone.sending).isEmpty)
    }

    /// The sheet does not wait for a TV that does not answer.
    @Test func closingDoesNotWaitForever() async throws {
        try await with { tv, phone in
            tv.delay("PUT /transfers/*", by: .milliseconds(100))
            tv.delay("DELETE /transfers/*", by: .seconds(15))
            let sheet = await phone.share(SharedContent(files: [try phone.shared("clip.mp4")]))
            try await eventually { tv.count(of: "PUT /transfers/*") > 0 }
            let start = ContinuousClock.now
            await sheet.close()
            #expect(ContinuousClock.now - start < .seconds(10))
        }
    }

    // MARK: Which TV

    @Test func oneOfSeveralTVs() async throws {
        let tv = try await FakeReceiver.paired()
        defer { tv.stop() }
        let phone = Phone(tv.pairedTV, .away())
        let sheet = await phone.share(SharedContent(files: [try phone.shared("clip.mp4", 100)]))
        guard case .chooseTV = sheet.stage else {
            Issue.record("it asks which one")
            return
        }
        #expect(sheet.app.rows.map(\.name) == [tv.name, "Bedroom TV"])
        await sheet.choose(tv: "away")
        let first = try #require(sheet.files)
        try await eventually { first.stage == .failed("Couldn’t reach the TV.") }
        // As with the TV selector of the screen.
        await sheet.app.select(tv.tvID)
        await sheet.follow()
        await sheet.follow()
        try await eventually { sheet.files?.stage == .ready }
        #expect(sheet.files !== first)
    }

    @Test func theDefaultTV() async throws {
        let tv = try await FakeReceiver.paired()
        defer { tv.stop() }
        let phone = Phone(.away(), tv.pairedTV)
        await phone.storage.set(value: tv.tvID, forKey: SettingKey.shareTV)
        await phone.storage.set(value: false, forKey: SettingKey.quickShare)
        let sheet = await phone.share(page)
        #expect(sheet.app.context?.tv.tv.id == tv.tvID && sheet.link == page)
        // Another TV: the open preview is made again by its screen, not opened twice.
        await sheet.choose(tv: "away")
        #expect(sheet.previews == [.url(page)])
        #expect(sheet.app.context?.tv.tv.id == "away")
    }

    @Test func theStoredTVsCannotBeRead() async throws {
        let phone = Phone()
        await phone.storage.lock()
        #expect(
            await phone.share(page).refusal
                == "Your TVs can’t be read right now. Unlock this phone, then share again.")
    }

    // MARK: Without a TV

    /// Pairs a TV in the app by its code.
    private func pair(_ app: AppModel, with tv: FakeReceiver) async throws {
        let model = app.pairing(.find)
        model.appear()
        model.submit(address: "127.0.0.1:\(tv.port)")
        try await eventually("verify") { if case .verify = model.step { true } else { false } }
        model.confirmIdentity()
        try await eventually("code") { if case .enterCode = model.step { true } else { false } }
        model.submit(code: tv.pairingCode)
        try await eventually("connected") { app.context?.tv.status == .connected }
    }

    @Test func aLinkWaitsForTheFirstTV() async throws {
        let phone = Phone()
        let sheet = await phone.share(page)
        try await eventually { sheet.waiting == .noTV }
        await sheet.close()

        let app = AppModel(services: phone.services)
        await app.takeWaitingShare()
        await app.start()
        #expect(app.phase == .welcome)
        await app.takeWaitingShare()
        #expect(app.navigator.sheet == .connect(.find))
        let tv = FakeReceiver()
        try await tv.start()
        defer { tv.stop() }
        tv.approveByItself()
        try await pair(app, with: tv)
        #expect(app.navigator.previews == [.url(page)])
        await app.takeWaitingShare()
        #expect(app.navigator.previews.count == 1, "it is opened once")
    }

    @Test func filesWaitForATVThatIsPairedAgain() async throws {
        try await with { tv, _ in
            let phone = Phone(tv.pairedTV.with { $0.revoked = true })
            let sheet = await phone.share(
                SharedContent(files: [try phone.shared("one.mp4", 30), try phone.shared("two.jpg", 40, kind: .photo)]))
            try await eventually { sheet.waiting == .untrusted(name: tv.name, removed: true) }
            #expect(phone.files(in: phone.waiting) == ["one.mp4", "two.jpg"])

            await phone.storage.save(tv.pairedTV)
            let app = try await phone.app()
            await app.takeWaitingShare()
            guard case .sendFiles(let files)? = app.navigator.paths[.home]?.first else {
                Issue.record("Send a file opens")
                return
            }
            #expect(files.map(\.name) == ["one.mp4", "two.jpg"] && files.map(\.mime) == ["video/mp4", "image/jpeg"])
            let model = SendFilesModel(try #require(app.context), offers: files.map { FileOffer($0) })
            model.start()
            try await eventually { model.stage == .ready }
            #expect(tv.file("t-1")?.count == 30)
            #expect(phone.files(in: phone.waiting).count == 2, "they stay while the app may need them")
            phone.clock.pass(ShareInbox.longest + 1)
            await app.takeWaitingShare()
            #expect(phone.files(in: phone.waiting).isEmpty)
        }
    }

    @Test func aNewShareReplacesTheOldOne() async throws {
        let phone = Phone()
        let first = await phone.share(SharedContent(files: [try phone.shared("one.mp4", 30)]))
        try await eventually { first.waiting == .noTV }
        let second = await phone.share(page)
        try await eventually { second.waiting == .noTV }
        #expect(phone.files(in: phone.waiting).isEmpty)
        #expect(await ShareInbox(settings: phone.storage).take(now: Date()) == .link(page))
    }

    @Test func aShareFromYesterdayIsForgotten() async throws {
        let phone = Phone()
        let sheet = await phone.share(page)
        try await eventually { sheet.waiting == .noTV }
        phone.clock.pass(ShareInbox.longest + 1)
        let app = try await phone.app()
        await app.takeWaitingShare()
        #expect(app.navigator.sheet == nil)
    }

    @Test func aFileThatTheAppDoesNotHandOver() async throws {
        let sentence = "That app shared a file Couchloom Cast isn’t allowed to read."
        let locked = SharedFile(name: "a.mp4", mime: "video/mp4", kind: .video) { _ in throw ShareUnreadable() }
        let alone = await Phone().share(SharedContent(files: [locked]))
        try await eventually { alone.refusal == sentence }
        try await with { _, phone in
            let sheet = await phone.share(SharedContent(files: [locked]))
            try await eventually { sheet.files?.stage == .failed(sentence) }
        }
    }

    // MARK: Settings

    @Test func theSettingsOfSharing() async throws {
        let tv = try await FakeReceiver.paired()
        defer { tv.stop() }
        let phone = Phone(tv.pairedTV)
        let app = try await phone.app()
        let settings = ShareSettings(try #require(app.context))
        await settings.load()
        #expect(settings.isQuick && !settings.offersDefault && settings.summary == "Ask each time")
        await settings.setQuick(false)
        await settings.setDefault("gone")
        await settings.load()
        #expect(!settings.isQuick && settings.offersDefault)
        #expect(settings.summary == "The TV you chose is no longer paired")
        await settings.setDefault(tv.tvID)
        #expect(settings.summary == tv.name)
        app.roster.replace(.away())
        #expect(settings.offersDefault)
        await settings.setDefault(nil)
        #expect(settings.summary == "Ask each time")
        #expect(await phone.storage.data(forKey: SettingKey.shareTV) == nil)
    }

    @Test func theExtensionLooksForNothingAndHearsNothing() async throws {
        let services = Phone().services
        for await _ in services.discovery.browse() { Issue.record("no TV is looked for") }
        #expect(await services.microphone.authorization() == .denied)
        #expect(await services.microphone.requestAuthorization() == false)
        await #expect(throws: MicrophoneError.notAuthorized) { try await services.microphone.start() }
        await services.microphone.stop()
        services.feedback(.confirm)
    }
}
