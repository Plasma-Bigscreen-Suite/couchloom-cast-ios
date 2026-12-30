import CouchloomClient
import CouchloomProtocol
import CouchloomTestSupport
import Foundation
import Testing

@testable import CouchloomFeatures

@MainActor @Suite(.serialized) struct QueueTests {
    private func withQueue(
        _ items: [JSON] = JSON.queueItems("a", "b", "c"), _ body: (FakeReceiver, Phone, QueueModel) async throws -> Void
    ) async throws {
        try await withPhone { tv, phone in
            tv.setQueue(items)
            let model = QueueModel(phone.context)
            try await eventually { model.rows.count == items.count }
            try await body(tv, phone, model)
        }
    }

    private func order(_ model: QueueModel) -> [String] { model.rows.map(\.id) }
    private func order(_ tv: FakeReceiver) -> [String] {
        tv.snapshot["queue"]["items"].array.map { $0["item_id"].string ?? "private" }
    }

    @Test func aMoveShowsAtOnceAndTheTVConfirmsIt() async throws {
        try await withQueue { tv, _, model in
            tv.delay("POST /queue/move", by: .milliseconds(100))
            model.move(IndexSet(integer: 2), 0)
            #expect(order(model) == ["c", "a", "b"])
            #expect(model.movingID == "c")
            #expect(!model.canMove(model.rows[1]), "one after the other")
            try await eventually { model.movingID == nil }
            #expect(order(model) == ["c", "a", "b"])
            #expect(order(tv) == ["c", "a", "b"])
        }
    }

    @Test func upDownAndToTheEnd() async throws {
        try await withQueue { tv, _, model in
            #expect(!model.canMoveUp(model.rows[0]) && !model.canMoveDown(model.rows[2]))
            #expect(model.canMoveUp(model.rows[1]) && model.canMoveDown(model.rows[1]))
            model.moveDown("a")
            try await eventually { order(tv) == ["b", "a", "c"] && model.movingID == nil }
            model.moveUp("a")
            try await eventually { order(tv) == ["a", "b", "c"] && model.movingID == nil }
            model.move(IndexSet(integer: 0), 3)
            try await eventually { order(tv) == ["b", "c", "a"] && model.movingID == nil }
            #expect(tv.bodies(of: "POST /queue/move").last?["before"] == .null)
            model.moveUp("b")
            model.moveDown("gone")
            model.move(IndexSet(), 0)
            model.move(IndexSet(integer: 0), 1)
            #expect(model.movingID == nil)
            #expect(tv.count(of: "POST /queue/move") == 3)
        }
    }

    @Test func aPrivateItemHasAPlaceAndNoName() async throws {
        var items = JSON.queueItems("a", "b")
        items.insert(["private": true, "item_id": nil], at: 1)
        try await withQueue(items) { tv, _, model in
            #expect(model.rows[1].item == nil)
            #expect(!model.canMove(model.rows[1]))
            #expect(model.people == ["Alex’s Pixel"])
            model.moveUp("b")
            #expect(order(model) == ["b", "a", "private-1"])
        }
    }

    @Test func whenTheQueueChangedMeanwhileTheTVsOrderWins() async throws {
        try await withQueue { tv, phone, model in
            var queue = tv.snapshot["queue"]
            queue["items"] = .array(JSON.queueItems("b", "a", "c"))
            queue["revision"] = JSON(tv.revision + 5)
            tv.refuse(
                "POST /queue/move", "stale_revision", extra: ["queue": queue, "revision": queue["revision"]], times: 1)
            model.moveDown("a")
            try await eventually { model.notice != nil }
            #expect(model.notice == "The queue changed on the TV. Showing the latest order.")
            #expect(order(model) == ["b", "a", "c"])
            #expect(phone.notice == nil)
        }
    }

    @Test func movesThatFail() async throws {
        try await withQueue { tv, phone, model in
            tv.refuse("POST /queue/move", "not_found", times: 1)
            model.moveDown("a")
            try await eventually { model.notice == "That item left the queue on the TV." }
            tv.refuse("POST /queue/move", "forbidden", times: 1)
            model.moveDown("a")
            #expect(model.notice == nil)
            try await phone.hears("This phone doesn’t have permission for that on this TV.")
            #expect(order(model) == ["a", "b", "c"])
        }
    }

    @Test func removingAndTryingAgain() async throws {
        try await withQueue { tv, phone, model in
            model.retry("a")
            try await eventually { tv.count(of: "POST /queue/*/retry") == 1 }
            model.remove("a")
            try await eventually { order(model) == ["b", "c"] }
            tv.refuse("DELETE /queue/*", "not_found", message: "Gone")
            model.remove("b")
            try await phone.hears("Gone")
        }
    }

    @Test func whoAddedWhat() async throws {
        try await withQueue { tv, phone, model in
            #expect(model.contributors == 1)
            model.sayWhoAdded()
            #expect(phone.notice == "Added by Alex’s Pixel")
            tv.setQueue([])
            try await eventually { model.rows.isEmpty }
            model.sayWhoAdded()
            #expect(phone.notice == "No one yet")
        }
    }
}

@MainActor @Suite(.serialized) struct HistoryTests {
    @Test func theCastsOfThisPhone() async throws {
        try await withPhone { tv, phone in
            let model = HistoryModel(phone.context)
            #expect(model.occasion.first == "connected")
            #expect(!model.isLoaded)
            await model.load()
            #expect(model.isLoaded && model.isOn)
            #expect(model.rows.map(\.title) == ["Alpine Light"])
            #expect(model.recent(3).isEmpty, "it is what plays now")
            tv.set("now_playing", to: nil)
            try await eventually { model.recent(3).count == 1 }
            #expect(model.occasion == ["connected", ""])
            model.replay("h-1")
            guard case .preview(let request)? = phone.navigator.paths[.home]?.last else { return #expect(Bool(false)) }
            #expect(request.input == .history(id: "h-1"))
        }
    }

    @Test func removingAndClearing() async throws {
        try await withPhone { tv, phone in
            let model = HistoryModel(phone.context)
            await model.load()
            tv.refuse("DELETE /history/*", "not_found", message: "Gone", times: 1)
            model.remove(model.rows[0].historyID)
            try await phone.hears("Gone")
            #expect(model.rows.count == 1)
            model.remove(model.rows[0].historyID)
            try await eventually { model.rows.isEmpty }
            model.clear()
            try await eventually { tv.count(of: "GET /history") == 3 }
        }
    }

    @Test func whenThereIsNone() async throws {
        try await withPhone { tv, phone in
            let model = HistoryModel(phone.context)
            tv.refuse("GET /history", "unavailable", message: "The disk is full", times: 1)
            await model.load()
            #expect(model.problem == "The disk is full" && !model.isLoaded)
            tv.refuse("GET /history", "forbidden", times: 1)
            await model.load()
            #expect(!model.isOn && model.problem == nil)
            tv.permit(["history": false])
            try await eventually { phone.context.tv.snapshot?.you.permissions.history == false }
            let asked = tv.count(of: "GET /history")
            await model.load()
            #expect(!model.isOn && tv.count(of: "GET /history") == asked)
        }
    }

    @Test func nothingIsAskedWithoutTheTV() async throws {
        try await withPhone { tv, phone in
            let model = HistoryModel(phone.context)
            tv.cut("GET /events", times: .max)
            tv.dropSockets()
            try await eventually { model.occasion.isEmpty }
            await model.load()
            #expect(tv.count(of: "GET /history") == 0)
        }
    }

    @Test func thePrivateSession() async throws {
        try await withPhone { tv, phone in
            let model = HistoryModel(phone.context)
            #expect(!model.isPrivate)
            model.setPrivate(true)
            try await eventually { tv.snapshot["you"]["private_session"] == true }
            #expect(model.isPrivate)
            tv.refuse("PUT /session/private", "unavailable", message: "Not now")
            model.setPrivate(false)
            try await phone.hears("Not now")
            #expect(model.isPrivate)
        }
    }
}
