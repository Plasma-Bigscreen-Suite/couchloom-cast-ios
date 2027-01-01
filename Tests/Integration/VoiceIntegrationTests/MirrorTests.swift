import CouchloomProtocol
import CouchloomTestSupport
import Testing

@testable import CouchloomFeatures

/// The TV's AirPlay as the mirroring screen sees it, and ending a session.
@MainActor @Suite struct MirrorTests {
    private static let session: JSON = [
        "mirror_id": "m-air", "sender": ["id": nil, "name": "Ada’s iPhone", "role": "guest", "device": nil],
        "kind": "airplay", "state": "live", "width": nil, "height": nil, "content": "screen",
    ]

    private func withModel(_ body: (MirrorModel, FakeReceiver, Phone) async throws -> Void) async throws {
        let tv = try await FakeReceiver.paired()
        defer { tv.stop() }
        let phone = try await Phone(tv)
        try await body(MirrorModel(phone.context), tv, phone)
    }

    private func airplay(_ tv: FakeReceiver, _ state: JSON) {
        tv.set("receiver", to: tv.snapshot["receiver"].merging(["airplay": state]))
    }

    @Test func itFollowsTheTV() async throws {
        try await withModel { model, tv, _ in
            #expect(model.standing == .off)
            #expect(model.airPlayName == "Living Room TV")
            airplay(tv, ["enabled": true, "reachable": true, "name": "Den", "access": "pin", "active": false])
            try await eventually { model.standing == .ready }
            #expect(model.airPlayName == "Den")
            #expect(model.access == .pin)
            tv.cut("GET /events", times: .max)
            tv.dropSockets()
            try await eventually { model.standing == .unknown }
            #expect(model.session == nil)
            #expect(model.airPlayName == "Den", "the name is still good to know")
        }
    }

    @Test func stoppingASession() async throws {
        try await withModel { model, tv, phone in
            tv.set("mirror", to: Self.session)
            try await eventually { model.session != nil }
            let session = try #require(model.session)
            #expect(session == .init(id: "m-air", sender: "Ada’s iPhone", isVideo: false, isAirPlay: true))
            await model.stop(session)
            #expect(tv.count(of: "DELETE /mirror/m-air") == 1)
            try await eventually { model.session == nil }
            await model.stop(session)
            #expect(phone.app.navigator.notice == nil, "it was over already")
            tv.refuse("DELETE /mirror/*", "unavailable", message: "Not now")
            await model.stop(session)
            #expect(phone.app.navigator.notice?.text == "Not now")
            #expect(!model.isStopping)
        }
    }
}
