import CouchloomProtocol
import CouchloomTestSupport
import Foundation
import Testing

@testable import CouchloomClient

@Suite struct SnapshotReducerTests {
    static let start = JSON.fixture("responses/snapshot-device-assist.json")

    private func snapshot() throws -> Snapshot { try WireJSON.decode(Snapshot.self, from: Self.start.data) }

    private func event(_ name: String, _ data: JSON, revision: Int = 27, session: JSON = nil) throws -> Event {
        let json: JSON = [
            "revision": JSON(revision), "event": .string(name), "data": data, "session_id": session,
        ]
        return try WireJSON.decode(Event.self, from: json.data)
    }

    /// The snapshot after some events, each with the next revision.
    private func after(_ events: (String, JSON)...) throws -> Snapshot {
        var snapshot = try snapshot()
        for (index, (name, data)) in events.enumerated() {
            let result = SnapshotReducer.reduce(snapshot, try event(name, data, revision: 27 + index))
            guard case .updated(let next) = result else {
                Issue.record("\(name): \(result)")
                return snapshot
            }
            #expect(next.revision == 27 + index)
            snapshot = next
        }
        return snapshot
    }

    @Test func blocksAreReplaced() throws {
        #expect(try after(("now_playing", nil)).nowPlaying == nil)
        let queue = try after(("queue", ["items": [], "contributors": 0, "paused_reason": "tv_in_use"])).queue
        #expect(queue.items.isEmpty && queue.pausedReason == .tvInUse)
        #expect(try after(("photos", ["private": true])).photos == .hidden)
        let mirror: JSON = [
            "mirror_id": "m", "sender": ["name": nil, "role": "device"], "kind": "webrtc", "state": "live",
        ]
        #expect(try after(("mirror", mirror)).mirror?.mirrorID == "m")
        #expect(try after(("mirror", mirror), ("mirror", nil)).mirror == nil)
        var receiver = Self.start["receiver"]
        receiver["state"] = "degraded"
        #expect(try after(("receiver", receiver)).receiver.state == "degraded")
        #expect(try after(("text_input", ["focused": false, "authorized": false])).textInput?.focused == false)
        #expect(try after(("assist", ["available": false, "reason": "locked"])).assist?.reason == .locked)
        #expect(try after(("revision", [:])) != snapshot(), "only the revision")
    }

    @Test func filesComeAndGoOn() throws {
        func file(_ id: String, _ received: Int) -> JSON {
            ["transfer_id": .string(id), "name": "n", "size": 9, "received": JSON(received), "state": "receiving"]
        }
        let all = try after(("transfer", file("a", 1)), ("transfer", file("b", 1)), ("transfer", file("a", 5)))
            .transfers
        #expect(all.map(\.transferID) == ["a", "b"] && all.map(\.received) == [5, 1])
    }

    @Test func requestsComeChangeAndGo() throws {
        let asked = JSON.fixture("responses/event-request-allow.json")["data"]
        var changed = asked
        changed["request"]["note"] = "Another note"
        let gone: JSON = ["request_id": "r-airplay", "state": "declined", "request": nil]
        #expect(try after(("request", asked), ("request", changed)).requests.map(\.note) == ["Another note"])
        #expect(try after(("request", asked), ("request", gone)).requests.isEmpty)
        #expect(try after(("request", gone)).requests.isEmpty)
    }

    @Test func theAssistantGoesWithItsPermission() throws {
        #expect(try after(("permissions", ["permissions": ["assist_use": false]])).assist == nil)
        #expect(try after(("permissions", ["permissions": ["assist_use": true]])).assist != nil)
    }

    @Test func revisions() throws {
        let now = try snapshot()
        #expect(SnapshotReducer.reduce(now, try event("queue", Self.start["queue"], revision: 26)) == .ignored)
        #expect(SnapshotReducer.reduce(now, try event("queue", Self.start["queue"], revision: 28)) == .gap)
        #expect(SnapshotReducer.reduce(now, try event("revision", [:], session: "another")) == .gap)
        #expect(SnapshotReducer.reduce(now, try event("revoked", [:], revision: 26)) == .revoked)
        var next = now
        next.revision = 27
        #expect(
            SnapshotReducer.reduce(now, try event("revision", [:], session: .string(now.sessionID))) == .updated(next))
        let news = CommandUpdate(change: CommandChange(commandID: "c", status: .playing), revision: 27)
        #expect(
            SnapshotReducer.reduce(now, try event("command", ["command_id": "c", "status": "playing"]))
                == .command(next, news))
    }

    // MARK: The socket's beginning

    private func stream(_ script: StubTransport.Script...) -> (EventStream, StubTransport) {
        let transport = StubTransport(sockets: [script])
        let timing = ClientTiming(sleep: { try await Task.sleep(for: $0) })
        return (
            EventStream(
                client: HTTPReceiverClient(transport: transport), tvID: Self.start["tv"]["id"].string ?? "",
                timing: timing), transport
        )
    }

    @Test func whatComesBeforeTheSnapshotCountsForNothing() async throws {
        let queue: JSON = ["type": "event", "revision": 3, "event": "queue", "data": Self.start["queue"]]
        let (events, transport) = stream(
            .message(.binary(Data())), .json(queue), .json(["type": "pong"]), .json(Self.start), .wait)
        let hold = events.hold()
        let state = await events.states().first { $0.connection == .connected }
        #expect(state?.snapshot?.revision == 26 && transport.requests.count == 1)
        hold.release()
        events.suspend()
    }

    @Test func removedBeforeTheSnapshot() async throws {
        let (events, _) = stream(.json(["type": "event", "revision": 3, "event": "revoked", "data": [:]]), .wait)
        let hold = events.hold()
        _ = await events.states().first { $0.connection == .revoked }
        #expect(events.current == TVState(connection: .revoked))
        hold.release()
    }

    @Test func streamsEndWithTheirSource() async {
        var events: EventStream? = stream(.wait).0
        let states = events?.states()
        let news = events?.commandChanges()
        events = nil
        var count = 0
        if let states { for await _ in states { count += 1 } }
        if let news { for await _ in news { count += 1 } }
        #expect(count == 1)
    }
}
