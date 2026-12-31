import CouchloomCore
import CouchloomProtocol
import CouchloomTestSupport
import Foundation
import Testing

@testable import CouchloomFeatures

private let page = "https://www.imdb.com/title/tt0000001/"

/// A shared link on its way to a receiver over TLS.
@MainActor @Suite struct QuickShareFlowTests {
    /// A TV that finds one film for every link and lets this phone play it at once.
    private func with(
        _ answer: String = "resolve-matched.json", _ body: (FakeReceiver, Phone) async throws -> Void
    ) async throws {
        let tv = try await FakeReceiver.paired()
        defer { tv.stop() }
        tv.permit(["interrupt": "play_now"])
        tv.resolve(to: answer)
        try await body(tv, Phone(tv.pairedTV))
    }

    @Test func aLinkPlaysWithoutAQuestion() async throws {
        try await with { tv, phone in
            let sheet = await phone.share(page)
            let quick = try await sheet.says("Playing in Stremio TV.")
            #expect(quick.words.title == "Alpine Light (2025)" && quick.words.note == "On \(tv.name)")
            #expect(tv.bodies(of: "POST /resolve").map { $0["input"]["url"].string } == [page])
            let sent = try #require(tv.bodies(of: "POST /commands").first)
            #expect(sent["action"] == "play_now" && sent["player"] == "stremio" && sent["candidate"] == 0)
            #expect(sent["tv_id"].string == tv.tvID && sent["private"] == false)
            #expect(sheet.previews.isEmpty)
            await sheet.start()
            #expect(tv.count(of: "POST /commands") == 1, "the sheet may appear again")
            await sheet.close()
            try await eventually("the sockets end") { tv.openSockets == 0 }
        }
    }

    @Test func whatHasAChoiceIsPreviewed() async throws {
        try await with("resolve-choices.json") { tv, phone in
            let sheet = await phone.share(page)
            try await eventually { sheet.link == page }
            #expect(sheet.previews == [.url(page)])
            #expect(tv.count(of: "POST /commands") == 0)
            sheet.app.navigator.back()
            sheet.openPreview()
            #expect(sheet.previews == [.url(page)])
        }
    }

    @Test func withQuickShareOffEverythingIsPreviewed() async throws {
        try await with { tv, phone in
            await phone.storage.set(value: false, forKey: SettingKey.quickShare)
            let sheet = await phone.share(page)
            #expect(sheet.link == page && sheet.previews == [.url(page)])
            #expect(tv.count(of: "POST /resolve") == 0)
            sheet.openPreview()
            await sheet.close()
        }
    }

    @Test func whatTheTVCannotOpen() async throws {
        try await with("resolve-uncontrollable.json") { tv, phone in
            let sheet = await phone.share(page)
            let quick = try await sheet.says("Can’t open this on \(tv.name)")
            #expect(quick.words.note == "Stremio TV is installed but cannot be controlled; its control hook is missing")
            quick.press(.change)
            try await eventually { sheet.previews == [.url(page)] }
        }
    }

    // MARK: Taking it back

    @Test func whatPlaysIsStopped() async throws {
        try await with { tv, phone in
            let quick = try await phone.share(page).says("Playing in Stremio TV.")
            quick.press(.undo)
            try await eventually { quick.step == .undone(stopped: true) }
            #expect(tv.bodies(of: "POST /control").map { $0["action"] } == ["stop"])
            #expect(tv.snapshot["now_playing"] == .null)
            quick.press(.undo)
            try await Task.sleep(for: .milliseconds(50))
            #expect(quick.step == .undone(stopped: true))
        }
    }

    @Test func whatWaitsIsCanceled() async throws {
        try await with("resolve.json") { tv, phone in
            tv.permit(["interrupt": "ask"])
            let quick = try await phone.share(page).says("Waiting for approval on the TV.")
            #expect(quick.words.actions == [.undo, .change])
            quick.press(.undo)
            try await eventually { quick.step == .undone(stopped: false) }
            #expect(tv.command(tv.commandIDs[0])["status"] == "canceled")
        }
    }

    @Test func changingYourMindCancelsAndPreviews() async throws {
        try await with("resolve.json") { tv, phone in
            tv.permit(["interrupt": "ask"])
            let sheet = await phone.share(page)
            let quick = try await sheet.says("Waiting for approval on the TV.")
            quick.press(.change)
            try await eventually { sheet.link == page }
            #expect(sheet.previews == [.url(page)])
            #expect(tv.command(tv.commandIDs[0])["status"] == "canceled")
        }
    }

    @Test func whileItIsBeingSentUndoWaitsForTheAnswer() async throws {
        try await with { tv, phone in
            tv.delay("POST /commands", by: .milliseconds(200))
            let quick = try await phone.share(page).says("Sending to \(tv.name)…")
            quick.press(.undo)
            try await eventually { quick.step == .undoing }
            try await eventually { quick.step == .undone(stopped: true) }
        }
    }

    @Test func whatIsOpeningCannotBeTakenBack() async throws {
        try await with { tv, phone in
            tv.startCasts(as: "opening")
            let sheet = await phone.share(page)
            let quick = try await sheet.says("Opening in Stremio TV…")
            tv.set("now_playing", to: nil)
            quick.press(.undo)
            try await eventually { quick.step == .cannotUndo }
            quick.press(.remote)
            #expect(sheet.app.navigator.tab == .remote)
            quick.press(.done)
        }
    }

    @Test func aCastThatIsOverIsNotUndone() async throws {
        try await with { tv, phone in
            let quick = try await phone.share(page).says("Playing in Stremio TV.")
            tv.report(tv.commandIDs[0], "ended")
            try await eventually { quick.words.heading == "Finished on \(tv.name)." }
            quick.press(.undo)
            try await eventually { quick.step == .casting }
            #expect(tv.count(of: "POST /control") == 0)
        }
    }

    // MARK: When something is wrong

    @Test func aTVThatIsAway() async throws {
        let phone = Phone(.away(), isPatient: false)
        let sheet = await phone.share(page)
        let quick = try await sheet.says("Bedroom TV didn’t answer")
        quick.press(.again)
        try await eventually { quick.step == .connecting }
        try await eventually { quick.step == .offline }
        await sheet.close()
    }

    @Test func aCredentialThatCannotBeRead() async throws {
        let tv = try await FakeReceiver.paired()
        defer { tv.stop() }
        let quick = try await Phone(tv.pairedTV, hasTokens: false).share(page).says("Nothing was sent")
        #expect(quick.words.note?.hasPrefix("The pairing with this TV can’t be read right now.") == true)
        #expect(tv.requests.isEmpty)
    }

    @Test func aTVOfAnotherVersion() async throws {
        try await with { tv, phone in
            tv.changeQuietly { $0["protocol"] = 2 }
            tv.changeInfo(["protocol": 2])
            let quick = try await phone.share(page).says("Nothing was sent")
            #expect(quick.words.note?.contains("different versions") == true)
        }
    }

    @Test func aTVInTrouble() async throws {
        try await with { tv, phone in
            tv.refuse("GET /events", "internal", message: "Out of order")
            let quick = try await phone.share(page).says("Nothing was sent")
            #expect(quick.words.note == "Your TV answered, but can’t be used right now. Try again in a moment.")
        }
    }

    @Test func theTVRefusesToLook() async throws {
        try await with { tv, phone in
            tv.refuse("POST /resolve", "rate_limited", message: "Too fast")
            let quick = try await phone.share(page).says("Nothing was sent")
            #expect(quick.words.note == "Slow down a moment, then try again.")
        }
    }

    @Test func theLinkBreaksWhileTheTVLooks() async throws {
        try await with { tv, phone in
            tv.cut("POST /resolve", times: .max)
            let quick = try await phone.share(page).says("\(tv.name) didn’t answer")
            tv.clearFaults()
            quick.press(.again)
            try await eventually { quick.words.heading == "Playing in Stremio TV." }
        }
    }

    @Test func aCastThatNeverArrivedIsSentAgain() async throws {
        try await with { tv, phone in
            tv.cut("POST /commands", times: .max)
            let quick = try await phone.share(page).says("\(tv.name) doesn’t have this cast")
            #expect(tv.commandIDs.isEmpty)
            let id = quick.outgoing?.command.commandID
            quick.press(.undo)
            try await eventually { quick.step == .undone(stopped: false) }
            tv.clearFaults()
            #expect(id != nil)
        }
    }

    @Test func tryingAgainKeepsItsID() async throws {
        try await with { tv, phone in
            tv.cut("POST /commands", times: .max)
            let quick = try await phone.share(page).says("\(tv.name) doesn’t have this cast")
            tv.clearFaults()
            quick.press(.again)
            try await eventually { quick.words.heading == "Playing in Stremio TV." }
            #expect(tv.commandIDs == [quick.outgoing?.command.commandID])
            #expect(tv.count(of: "POST /resolve") == 1)
        }
    }

    @Test func theAppsScreenIsAskedForAgain() async throws {
        try await with { tv, phone in
            let quick = try await phone.share(page).says("Playing in Stremio TV.")
            let partly: JSON = [
                "code": "shown", "message": "", "player": "stremio", "player_name": "Stremio TV",
                "partial": ["code": "not_shown", "message": "Its page did not open.", "retry": "show"],
            ]
            tv.report(tv.commandIDs[0], "playing", detail: partly)
            try await eventually { quick.words.note == "Its page did not open." }
            tv.refuse("POST /commands/*/show", "unavailable", message: "No", times: 1)
            tv.delay("POST /commands/*/show", by: .milliseconds(100), times: 1)
            quick.press(.show)
            try await eventually { quick.words.note == "Asking \(tv.name) again…" }
            try await eventually { quick.words.note == "Stremio TV still could not open. What plays goes on." }
            quick.press(.show)
            try await eventually { quick.words.heading == "Playing in Stremio TV." }
        }
    }

    // MARK: Trust

    @Test func aTVWithAnotherIdentityGetsNothing() async throws {
        let tv = try await FakeReceiver.paired(identity: .tvB)
        defer { tv.stop() }
        let phone = Phone(tv.pairedTV.with { $0.pin = TestIdentity.tvA.pin })
        let sheet = await phone.share(page)
        try await eventually { sheet.app.navigator.sheet == .trust }
        await sheet.follow()
        try await eventually { sheet.waiting == .untrusted(name: tv.name, removed: false) }
        #expect(tv.requests.isEmpty)
        #expect(await phone.storage.tvs.first?.identityChanged == true)
        await sheet.follow()
        #expect(sheet.waiting != nil)
    }

    @Test func aTVThatRemovedThisPhone() async throws {
        try await with { tv, phone in
            tv.refuse("POST /resolve", "unauthorized", message: "Pair first")
            let sheet = await phone.share(page)
            try await eventually { sheet.app.navigator.sheet == .trust }
            await sheet.follow()
            try await eventually { sheet.waiting != nil }
        }
    }
}
