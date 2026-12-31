import CouchloomTestSupport
import XCTest

/// The Mirror screen: iOS does the mirroring, the app explains it, shows how the TV's AirPlay stands and stops it.
final class MirrorUITests: CastUITestCase {
    private var tv = FakeReceiver()

    override func setUp() async throws {
        try await super.setUp()
        tv = try await FakeReceiver.paired()
    }

    override func tearDown() async throws {
        tv.stop()
        try await super.tearDown()
    }

    private func airplay(_ state: JSON) {
        tv.set("receiver", to: tv.snapshot["receiver"].merging(["airplay": state]))
    }

    private func mirror(_ kind: JSON) {
        tv.set(
            "mirror",
            to: [
                "mirror_id": "m-1", "sender": ["id": nil, "name": "Ada’s phone", "role": "guest", "device": nil],
                "kind": kind, "state": "live", "width": nil, "height": nil, "content": "screen",
            ])
    }

    func testTheExplanationTheStateAndStop() async throws {
        let app = launch(.paired(tv))
        app.go(to: "More")
        app.tap(button: "Mirror screen")
        app.assertTitle("Mirror screen")
        // This TV has no assistant, so More has shown nothing about one.
        XCTAssertFalse(app.button("Talk to the assistant").exists)
        app.assertSays("AirPlay is off", "Turn it on at \(tv.name), in Couchloom Cast’s Receiver settings.")
        airplay(["enabled": true, "reachable": true, "name": "Den", "access": "pin", "active": false])
        app.assertSays(
            "AirPlay is on", "\(tv.name) is ready to show your screen.", "Open Control Center", "Tap Screen Mirroring.",
            "Choose Den.", "The first time, enter the PIN the TV shows.", "Good to know",
            "Both have to be on the same network.", "Pressing Home on the TV ends mirroring.",
            "Turn the TV on first")

        app.goBack(from: "Mirror screen")
        mirror("webrtc")
        app.tap(button: "Mirror screen")
        app.assertSays("Ada’s phone is mirroring", "With the Android app. One screen at a time.")
        XCTAssertFalse(app.button("Stop mirroring").exists)
        mirror("airplay")
        app.assertSays("With AirPlay")
        app.tap(button: "Stop mirroring")
        try await eventually("stopped") { self.tv.count(of: "DELETE /mirror/m-1") == 1 }
        XCTAssertTrue(app.button("Stop mirroring").waitForNonExistence(timeout: 20))
    }
}
