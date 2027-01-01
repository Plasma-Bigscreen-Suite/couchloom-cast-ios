import CouchloomClient
import CouchloomProtocol
import CouchloomTestSupport
import Foundation
import Testing

@testable import CouchloomFeatures

/// From "Play now" to what the TV says became of it.
@MainActor @Suite(.serialized) struct CastTests {
    /// A phone that may play at once, looking at something it can play.
    private func withPreview(
        _ fixture: String = "resolve-matched.json", _ body: (FakeReceiver, Phone, PreviewModel) async throws -> Void
    ) async throws {
        try await withPhone { tv, phone in
            tv.permit(["interrupt": "play_now"])
            tv.resolve(to: fixture)
            let model = try await phone.preview()
            try await eventually { model.primary == .playNow }
            try await body(tv, phone, model)
        }
    }

    @Test func playingGoesHome() async throws {
        try await withPreview { tv, phone, model in
            phone.navigator.open(.sendLink, in: .home)
            phone.navigator.open(.preview(model.request))
            model.send(.playNow)
            #expect(model.stage == .sending)
            try await eventually { phone.navigator.paths[.home]?.isEmpty == true }
            #expect(phone.navigator.tab == .home)
            #expect(phone.feedback.last == .confirm)
            #expect(model.stage == .playing)
            model.send(.playNow)
            #expect(tv.count(of: "POST /commands") == 1)
        }
    }

    /// The person went on meanwhile and is not taken away from there.
    @Test func whoLooksElsewhereStaysThere() async throws {
        try await withPreview { tv, phone, model in
            tv.delay("POST /commands", by: .milliseconds(100))
            model.send(.playNow)
            phone.navigator.open(.history, in: .more)
            try await model.reach(.playing)
            #expect(phone.navigator.tab == .more)
            #expect(phone.navigator.paths[.more] == [.history])
        }
    }

    @Test func addingToTheQueueShowsIt() async throws {
        try await withPreview { tv, phone, model in
            model.send(.queue)
            try await phone.hears("Added to the queue on Living Room TV.")
            #expect(phone.navigator.tab == .queue)
            #expect(tv.snapshot["queue"]["items"].array.count == 2)
        }
    }

    @Test func askingWaitsForThePersonAtTheTV() async throws {
        try await withPhone { tv, phone in
            let model = try await phone.preview()
            model.send(.ask)
            try await model.reach(.awaitingApproval)
            #expect(tv.bodies(of: "POST /commands")[0]["start_time"] == 734)
            tv.decide(tv.commandIDs[0], "decline")
            try await model.reach(.declined)
            #expect(phone.feedback.last == .reject)
            model.done()
            #expect(phone.navigator.paths[.home]?.isEmpty == true)
        }
    }

    @Test func aRequestCanBeCanceledOrQueued() async throws {
        try await withPhone { tv, phone in
            let first = try await phone.preview()
            first.send(.ask)
            try await first.reach(.awaitingApproval)
            first.moveToQueue()
            try await first.reach(.queued)
            #expect(phone.navigator.tab == .home, "it was not added with the button that opens the queue")
            let second = try await phone.preview()
            second.send(.ask)
            try await second.reach(.awaitingApproval)
            second.cancel()
            try await second.reach(.canceled)
        }
    }

    @Test func aFilmWaitsForThePersonAtTheTV() async throws {
        try await withPreview { tv, phone, model in
            tv.startCasts(as: "ready")
            #expect(!model.isReadyInApp)
            model.send(.playNow)
            try await model.reach(.ready)
            #expect(model.isReadyInApp)
            #expect(model.playerName == "Stremio TV")
            #expect(phone.navigator.paths[.home]?.last == .preview(model.request))
            let id = tv.commandIDs[0]
            // Somebody chose another match at the TV.
            var playing = tv.snapshot["now_playing"]
            playing["media"]["title"] = "Alpine Light Stories"
            tv.set("now_playing", to: playing)
            try await eventually { model.media?.title == "Alpine Light Stories" }
            tv.report(id, "ready", detail: ["code": "shown", "message": "", "shown": "search"])
            try await eventually { !model.isReadyInApp }
        }
    }

    @Test func theTVNamesTheAppItUses() async throws {
        try await withPreview("resolve-uncontrollable.json") { tv, _, model in
            #expect(model.playerName == "the TV app")
            model.choose(0)
            tv.answer(
                "POST /commands",
                with: [
                    "ok": true, "command_id": "x", "status": "opening", "item_id": nil, "request_id": nil,
                    "revision": 99,
                    "detail": ["code": "opening_app", "message": "", "player": "new", "player_name": "New Player"],
                ])
            model.send(.playNow)
            try await model.reach(.opening)
            #expect(model.playerName == "New Player")
        }
    }

    @Test func aRefusalGoesBackToThePreview() async throws {
        try await withPreview { tv, phone, model in
            tv.refuse("POST /commands", "conflict", message: "Not now", times: 1)
            model.send(.playNow)
            try await phone.hears("Not now")
            guard case .ready = model.step else { return #expect(Bool(false), "\(model.step)") }
            tv.refuse("POST /commands", "conflict", message: "", times: 1)
            model.send(.playNow)
            try await phone.hears("The TV refused this cast.")
            model.send(.playNow)
            try await eventually { model.stage == .playing }
            let ids = tv.bodies(of: "POST /commands").compactMap { $0["command_id"].string }
            #expect(Set(ids).count == 3, "each is a cast of its own")
        }
    }

    @Test func anOldPreviewIsAskedForAgain() async throws {
        try await withPreview { tv, phone, model in
            tv.refuse("POST /commands", "expired", message: "The preview has expired", times: 1)
            model.send(.playNow)
            try await phone.hears("The preview has expired")
            try await eventually { tv.count(of: "POST /resolve") == 2 }
            try await eventually { if case .ready = model.step { true } else { false } }
        }
    }

    // MARK: When the connection breaks

    @Test func whatNeverArrivedCanBeSentAgainUnderItsID() async throws {
        try await withPreview { tv, _, model in
            // The system tries once more by itself.
            tv.cut("POST /commands", times: 2)
            model.send(.playNow)
            try await model.reach(.notReceived)
            model.sendAgain()
            try await model.reach(.playing)
            let ids = tv.bodies(of: "POST /commands").compactMap { $0["command_id"].string }
            #expect(Set(ids).count == 1)
            #expect(tv.commandIDs.count == 1)
        }
    }

    @Test func aBrokenConnectionSaysWhatDidNotGetThrough() async throws {
        try await withPhone { tv, phone in
            let model = try await phone.preview()
            model.showConnectionLost()
            #expect(phone.navigator.sheet == nil)
            tv.cut("POST /commands", times: .max)
            tv.cut("GET /commands/*", times: .max)
            tv.cut("GET /events", times: .max)
            tv.cut("GET /state", times: .max)
            model.send(.ask)
            tv.dropSockets()
            try await eventually("lost") { model.isLost }
            model.showConnectionLost()
            #expect(
                phone.navigator.sheet
                    == .connectionLost(PendingCast(title: "Alpine Light", state: "Not confirmed · Start at 12:14")))
        }
    }

    @Test func nothingIsSentWithoutTheTV() async throws {
        try await withPhone { tv, phone in
            let model = try await phone.preview()
            tv.cut("GET /events", times: .max)
            tv.dropSockets()
            try await eventually { phone.context.tv.status != .connected }
            model.send(.ask)
            #expect(phone.notice == "Reconnect to Living Room TV first.")
            #expect(tv.count(of: "POST /commands") == 0)
        }
    }

    // MARK: Partly opened

    @Test func theAppCanBeOpenedAgainWithoutPlayingTwice() async throws {
        try await withPreview { tv, phone, model in
            tv.startCasts(as: "opening")
            model.send(.playNow)
            try await model.reach(.opening)
            let partial: JSON = [
                "code": "partial", "message": "",
                "partial": ["code": "app", "message": "The app did not open.", "retry": "show"],
            ]
            tv.report(tv.commandIDs[0], "playing", detail: partial)
            try await model.reach(.partial)
            tv.answer(
                "POST /commands/*/show",
                with: tv.command(tv.commandIDs[0]).merging(["ok": true, "revision": JSON(tv.revision + 1)]), times: 1)
            model.showAgain()
            #expect(phone.notice == "Asking Living Room TV again…")
            try await phone.hears("Stremio TV still could not open. What plays goes on.")
            model.showAgain()
            try await model.reach(.playing)
            #expect(tv.count(of: "POST /commands") == 1)
        }
    }

    @Test func whatIsNotSentCannotBeChanged() async throws {
        try await withPreview { tv, _, model in
            model.cancel()
            model.moveToQueue()
            model.sendAgain()
            #expect(tv.count(of: "POST /commands/*/cancel") == 0)
        }
    }

    @Test func aPrivateSessionIsSentAlong() async throws {
        try await withPreview { tv, phone, model in
            HistoryModel(phone.context).setPrivate(true)
            try await eventually { tv.snapshot["you"]["private_session"] == true }
            model.send(.playNow)
            try await eventually { tv.count(of: "POST /commands") == 1 }
            #expect(tv.bodies(of: "POST /commands")[0]["private"] == true)
        }
    }
}
