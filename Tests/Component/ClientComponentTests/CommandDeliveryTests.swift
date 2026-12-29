import CouchloomClient
import CouchloomCore
import CouchloomProtocol
import CouchloomTestSupport
import Foundation
import Testing

@Suite struct CommandDeliveryTests {
    /// A phone that may play at once, on a TV where its app then opens.
    private func with(
        _ waits: Waits = Waits(holding: .seconds(5), .seconds(1)), rule: String = "play_now",
        starts: String = "opening",
        _ body: (Pair, CommandDelivery, String) async throws -> Void
    ) async throws {
        let pair = try await Pair(waits)
        defer { pair.stop() }
        pair.tv.permit(["interrupt": .string(rule)])
        pair.tv.startCasts(as: starts)
        let events = pair.events()
        let command = try await pair.cast()
        let delivery = CommandDelivery(command: command, client: pair.client, events: events, timing: waits.timing)
        try await body(pair, delivery, command.commandID)
        await delivery.stop()
        events.suspend()
    }

    private func reach(_ delivery: CommandDelivery, _ stage: CastStage) async throws {
        _ = try await delivery.states().reach { $0.stage == stage }
    }

    @Test func fromTheTapToTheEnd() async throws {
        try await with { pair, delivery, id in
            #expect(await delivery.outgoing.stage == .sending)
            await delivery.start()
            await delivery.start()
            try await reach(delivery, .opening)
            // The TV answers before it is known that the events arrive.
            try await eventually { pair.tv.openSockets == 1 }
            pair.tv.report(id, "opening", detail: ["code": "searching", "message": "", "phase": "searching"])
            try await reach(delivery, .searching)
            pair.tv.report(id, "playing")
            try await reach(delivery, .playing)
            pair.tv.report(id, "ended")
            try await reach(delivery, .ended)
            #expect(pair.tv.count(of: "POST /commands") == 1)
            await delivery.resend()
            #expect(pair.tv.count(of: "POST /commands") == 1)
        }
    }

    @Test func aLostAnswerIsAskedFor() async throws {
        try await with { pair, delivery, id in
            pair.tv.loseAnswer("POST /commands", times: 2)
            await delivery.start()
            let stage = await delivery.outgoing.stage
            #expect([.checking, .opening].contains(stage), "news on the socket may have come already")
            pair.waits.finish(.seconds(5))
            try await reach(delivery, .opening)
            #expect(pair.tv.commandIDs == [id])
        }
    }

    @Test func whatNeverArrivedIsOnlySentAgainByThePerson() async throws {
        try await with { pair, delivery, id in
            pair.tv.cut("POST /commands", times: 2)
            await delivery.start()
            pair.waits.finish(.seconds(5))
            try await reach(delivery, .notReceived)
            try await Task.sleep(for: .milliseconds(50))
            #expect(pair.tv.commandIDs.isEmpty)
            await delivery.resend()
            try await reach(delivery, .opening)
            #expect(pair.tv.commandIDs == [id])
        }
    }

    @Test func newsThatWasMissedWhileAway() async throws {
        try await with { pair, delivery, id in
            await delivery.start()
            try await eventually { pair.tv.openSockets == 1 }
            pair.tv.dropSockets()
            pair.tv.keepSilent()
            pair.tv.report(id, "playing")
            pair.waits.finish(.seconds(1))
            try await reach(delivery, .playing)
        }
    }

    @Test func aTVThatSaysNothingIsAsked() async throws {
        try await with { pair, delivery, id in
            await delivery.start()
            pair.tv.keepSilent()
            pair.tv.report(id, "playing")
            pair.waits.finish(.seconds(5))
            try await reach(delivery, .playing)
        }
    }

    @Test func afterAMinuteItIsUnconfirmed() async throws {
        let waits = Waits()
        try await with(waits) { pair, delivery, id in
            await delivery.start()
            try await reach(delivery, .unconfirmed)
            #expect(waits.recorded.filter { $0 == .seconds(5) }.count == 12)
            try await eventually { pair.tv.openSockets == 1 }
            pair.tv.report(id, "playing")
            try await reach(delivery, .playing)
        }
    }

    @Test func aPersonGetsMoreTime() async throws {
        let waits = Waits()
        try await with(waits, rule: "ask") { _, delivery, _ in
            await delivery.start()
            try await reach(delivery, .unconfirmed)
            #expect(waits.recorded.filter { $0 == .seconds(5) }.count == 66)
        }
    }

    @Test func aRefusal() async throws {
        try await with(rule: "block") { pair, delivery, _ in
            await delivery.start()
            #expect(await delivery.outgoing.phase == .rejected)
            #expect(await delivery.outgoing.refusal?.code == .forbidden)
            await delivery.resend()
            #expect(pair.tv.count(of: "POST /commands") == 1)
        }
    }

    @Test func whatThePersonCanDo() async throws {
        try await with(rule: "ask") { pair, delivery, id in
            await delivery.start()
            #expect(await delivery.outgoing.stage == .awaitingApproval)
            try await delivery.moveToQueue()
            #expect(await delivery.outgoing.stage == .queued)
            try await delivery.cancel()
            #expect(await delivery.outgoing.stage == .canceled)
            #expect(pair.tv.command(id)["status"] == "canceled")
        }
        try await with(starts: "playing") { pair, delivery, id in
            await delivery.start()
            try await eventually { pair.tv.openSockets == 1 }
            let partial: JSON = ["code": "ui_not_opened", "message": "", "retry": "show"]
            pair.tv.report(id, "playing", detail: ["code": "playing", "message": "", "partial": partial])
            try await reach(delivery, .partial)
            try await delivery.show()
            #expect(await delivery.outgoing.stage == .playing)
            pair.tv.keepSilent()
            pair.tv.report(id, "paused")
            await #expect(throws: ReceiverError.self) { try await delivery.cancel() }
            #expect(await delivery.outgoing.stage == .paused, "the refusal says how it stands")
        }
    }

    @Test func aCastForAnotherTVIsNotSent() async throws {
        let pair = try await Pair()
        defer { pair.stop() }
        let command = CastCommand(tvID: "another", previewID: "pv-1", action: .playNow)
        let delivery = CommandDelivery(command: command, client: pair.client, events: pair.events())
        await delivery.start()
        #expect(await delivery.outgoing.refusal?.code == .conflict)
        #expect(pair.tv.requests.isEmpty)
    }

    @Test func itLetsTheConnectionGo() async throws {
        let waits = Waits()
        let pair = try await Pair(waits)
        defer { pair.stop() }
        let events = pair.events()
        let command = try await pair.cast()
        do {
            let delivery = CommandDelivery(command: command, client: pair.client, events: events, timing: waits.timing)
            await delivery.start()
            for await _ in await delivery.states() { break }
        }
        _ = try await events.states().reach { $0.connection == .idle }
    }
}
