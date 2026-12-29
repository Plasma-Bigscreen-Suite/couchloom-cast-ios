import CouchloomTestSupport
import Foundation
import Testing

@testable import CouchloomProtocol

@Suite struct ModelTests {
    private func decode<Value: Decodable>(_ type: Value.Type, _ json: JSON) throws -> Value {
        try WireJSON.decode(type, from: json.data)
    }

    private func event(_ name: String, _ data: JSON, session: JSON = nil) throws -> Event {
        let message = try decode(
            EventMessage.self,
            ["type": "event", "revision": 7, "session_id": session, "event": .string(name), "data": data])
        guard case .event(let event) = message else { throw CocoaError(.coderInvalidValue) }
        return event
    }

    // MARK: JSON

    @Test func anyJSONSurvives() throws {
        let json: JSON = ["a": [1, 2.5, "x", true, nil, ["b": []]]]
        let value = try decode(JSONValue.self, json)
        #expect(
            value
                == .object([
                    "a": .array([
                        .number(1), .number(2.5), .string("x"), .bool(true), .null, .object(["b": .array([])]),
                    ])
                ]))
        #expect(try JSON(parsing: WireJSON.encode(value)) == json)
        #expect(JSONValue.string("x").string == "x" && JSONValue.null.string == nil)
    }

    @Test(arguments: [
        "2026-12-21T20:42:00Z", "2026-12-21T20:42:00", "2026-12-21T20:42:00.000Z", "2026-12-21T20:42:00.000",
    ])
    func instants(_ text: String) {
        #expect(WireJSON.instant(text) == Date(timeIntervalSince1970: 1_797_885_720))
    }

    @Test func fractionsOfASecondCount() throws {
        let date = try #require(WireJSON.instant("2026-12-21T20:42:00.250Z"))
        #expect(abs(date.timeIntervalSince1970 - 1_797_885_720.25) < 0.001)
    }

    @Test func whatIsNoInstantIsRefused() {
        #expect(throws: DecodingError.self) {
            try decode(PairStarted.self, ["pairing_id": "p", "confirm_code": "c", "expires_at": "tomorrow"])
        }
    }

    // MARK: Names

    @Test func aNameFromANewerTVIsKept() throws {
        let result = try decode(CommandResult.self, ["command_id": "c", "status": "levitating", "revision": 1])
        #expect(result.status.rawValue == "levitating" && result.status != .opening && !result.status.isTerminal)
        #expect(result.detail == nil && result.itemID == nil)
    }

    @Test(arguments: [
        (400, ErrorCode.invalidRequest), (401, .unauthorized), (403, .forbidden), (404, .notFound), (409, .conflict),
        (410, .expired), (413, .tooLarge), (422, .unsupported), (429, .rateLimited), (503, .unavailable),
        (500, .internalError), (502, .internalError),
    ])
    func codesOfStatuses(_ status: Int, _ code: ErrorCode) { #expect(ErrorCode(status: status) == code) }

    @Test func anErrorIsReadWhateverIsAroundIt() throws {
        let body = try decode(
            ErrorBody.self,
            ["ok": false, "error": ["code": "conflict", "message": "m"], "command": "?", "queue": 3, "problem": []])
        #expect(body.error.code == .conflict && body.command == nil && body.queue == nil && body.problem == nil)
    }

    // MARK: Events

    @Test func events() throws {
        let snapshot = JSON.fixture("responses/snapshot-device.json")
        #expect(try event("now_playing", nil).change == .nowPlaying(nil))
        #expect(try event("now_playing", ["private": true]).change == .nowPlaying(.hidden))
        #expect(
            try event("queue", snapshot["queue"]).change == .queue(decode(PlayQueue.self, snapshot["queue"])))
        #expect(try event("photos", nil).change == .photos(nil))
        #expect(try event("mirror", nil).change == .mirror(nil))
        #expect(
            try event("receiver", snapshot["receiver"]).change
                == .receiver(decode(ReceiverState.self, snapshot["receiver"])))
        #expect(
            try event("permissions", ["permissions": ["interrupt": "block"]]).change
                == .permissions(decode(Permissions.self, [:])))
        #expect(
            try event("command", ["command_id": "c", "status": "opening", "detail": nil]).change
                == .command(CommandChange(commandID: "c", status: .opening)))
        #expect(try event("request", ["request_id": "r", "state": "declined"], session: "s").sessionID == "s")
        #expect(try event("revoked", ["reason": "revoked"]).change == .revoked(reason: "revoked"))
        #expect(try event("revoked", nil).change == .revoked(reason: nil))
        #expect(try event("revision", [:]).change == .other("revision"))
        let transfer: JSON = ["transfer_id": "t", "name": "n", "size": 5_000_000_000, "received": 1, "state": "ready"]
        #expect(try event("transfer", transfer).change == .transfer(decode(Transfer.self, transfer)))
    }

    @Test func anUnknownMessageIsNoError() throws {
        #expect(try decode(EventMessage.self, ["type": "pong"]) == .other("pong"))
    }

    // MARK: Values that move or are worked out

    @Test func aPositionGoesOn() throws {
        var json = JSON.fixture("responses/snapshot-device.json")["now_playing"]
        let start = try #require(WireJSON.instant("2026-12-21T19:47:43Z"))
        var playing = try decode(NowPlaying.self, json)
        #expect(playing.position(at: start.addingTimeInterval(10)) == 744)
        #expect(playing.position(at: start.addingTimeInterval(-10)) == 734, "never back, when the clocks differ")
        #expect(playing.position(at: start.addingTimeInterval(9999)) == 2707, "not past the end")
        json["rate"] = 0
        playing = try decode(NowPlaying.self, json)
        #expect(playing.position(at: start.addingTimeInterval(10)) == 734)
        playing.rate = nil
        playing.duration = nil
        #expect(playing.position(at: start.addingTimeInterval(9999)) == 10733)
        playing.positionAt = nil
        #expect(playing.position(at: start) == 734)
        playing.position = nil
        #expect(playing.position(at: start) == nil)
    }

    @Test func labels() {
        #expect(Media(type: .musicSearch, ref: ["query": .string("")], title: "T").label == "T")
        #expect(Media(type: .movie).label == nil)
        #expect(PlayerRef(id: "a", name: "A") == PlayerRef(id: "a", name: "A"))
        #expect(Sender(name: "Ada").role == .device)
        let detail = CastDetail(code: "shown", message: "", playerName: "Stremio TV", phase: .shown, shown: .item)
        #expect(detail.shown == .item && detail.partial == nil)
        #expect(!CastDetail.Partial(code: "ui_not_opened", message: "").canShow)
    }

    @Test func aPhoneOnTheScreen() throws {
        let mirror = try decode(
            Mirror.self,
            [
                "mirror_id": "m", "sender": ["name": nil, "role": "device"], "kind": "airplay", "state": "live",
                "audio": "playing", "content": "video",
            ])
        #expect(mirror.kind == .airplay && mirror.audio == .playing && mirror.sender.name == nil)
        let airplay = try decode(
            AirPlayState.self, ["enabled": true, "reachable": false, "reason": "port_in_use", "access": "password"])
        #expect(airplay.access == .password && airplay.reason == .portInUse)
    }

    @Test func aVideoAmongPhotos() throws {
        #expect(try decode(PhotoItem.self, ["asset_id": "a", "kind": "video", "duration": 3]).isVideo)
        #expect(try !decode(PhotoItem.self, ["asset_id": "a", "kind": "photo"]).isVideo)
    }
}
