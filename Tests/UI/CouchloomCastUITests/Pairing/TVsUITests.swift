import CouchloomTestSupport
import XCTest

/// The app with a paired TV: its sections, More, Your TVs, and what it says when something is wrong.
final class TVsUITests: CastUITestCase {
    private var tv = FakeReceiver()

    override func setUp() async throws {
        try await super.setUp()
        tv = try await FakeReceiver.paired()
    }

    override func tearDown() async throws {
        tv.stop()
        try await super.tearDown()
    }

    func testTheSectionsAndWhatMoreOpens() {
        let app = launch(.paired(tv))
        for section in ["Remote", "Queue", "Home", "More"] {
            app.go(to: section)
            app.assertTitle(section)
        }
        app.assertSays("Privacy & controls", "Keep new casts out of history", "Find TVs on this network")
        XCTAssertTrue(app.buttons["App permissions in Settings"].exists)
        for title in ["Cast history", "Mirror screen"] {
            app.tap(button: title)
            app.assertTitle(title)
            app.goBack(from: title)
        }
        app.tap(button: "Phone setup & shortcuts")
        app.assertTitle("Phone setup & shortcuts")
        app.assertSays(
            "Touch and hold the Couchloom Cast icon", "choose Cast to TV", "Pairing is approved on the TV.",
            "Local Network permission", "If your Wi-Fi isolates devices", "Couchloom Cast 0.1.0")
    }

    func testThePrivateSessionAndNearbyDiscovery() async throws {
        let app = launch(.paired(tv))
        app.go(to: "More")
        try await eventually("connected") { self.tv.openSockets == 1 }
        app.flip("Private session")
        try await eventually("asked for") { self.tv.count(of: "PUT /session/private") == 1 }
        tv.refuse("PUT /session/private", "forbidden")
        app.flip("Private session")
        app.assertSays("This phone doesn’t have permission for that on this TV.")
        app.flip("Nearby discovery")
        app.tap(button: "Your TVs")
        app.tap(button: "Pair another TV")
        app.assertTitle("Find a TV")
        app.assertSays("Nearby discovery is off in More. Use the code or address below, or turn it on.")
        app.tap(button: "Allow nearby discovery")
        app.assertSays("Paired")
        app.close()
    }

    func testYourTVs() async throws {
        let other = try await FakeReceiver.paired(identity: .tvB)
        defer { other.stop() }
        var scenario = UITestScenario.paired(tv)
        var second = other.pairedTV
        second.id = "another"
        second.name = "Bedroom TV"
        second.preferred = false
        scenario.paired.append(second)
        let app = launch(scenario)
        app.go(to: "More")
        app.assertSays("\(tv.name) and 1 more")
        app.tap(button: "Your TVs")
        app.assertTitle("Your TVs")
        app.assertSays(
            "Paired TVs", "Connected · Preferred TV", "Wake TV when casting", "Preferred TV", "Use for shortcuts",
            "Pair another TV", "Forget this TV")
        // Without its credential nothing is sent to it.
        app.tap(button: "Bedroom TV")
        app.assertSays("Not connected")
        app.flip("Preferred TV")
        app.tap(button: "Forget this TV")
        app.assertSays("Forget Bedroom TV?", "To use it again, you pair again and someone at the TV approves.")
        confirmForgetting(app)
        try await eventually("back to the first one") { self.tv.openSockets == 1 }
        XCTAssertTrue(other.requests.isEmpty)
    }

    func testTheConnectionIsLostAndComesBack() async throws {
        let app = launch(.paired(tv))
        app.go(to: "More")
        app.tap(button: "Your TVs")
        app.assertTitle("Your TVs")
        try await eventually("connected") { self.tv.openSockets == 1 }
        tv.cut("GET /events", times: .max)
        tv.dropSockets()
        XCTAssertTrue(app.button("\(tv.name) is offline").waitForExistence(timeout: 30))
        XCTAssertTrue(app.navigationBars["Your TVs"].buttons.firstMatch.isHittable, "the way back is covered")
        app.goBack(from: "Your TVs")
        app.assertTitle("More")
        app.tap(button: "\(tv.name) is offline")
        app.assertTitle("Connection lost")
        app.assertSays("Check that your TV is on and connected to the same Wi-Fi network as this phone.")
        app.tap(button: "Choose another TV")
        app.assertTitle("Choose a TV")
        app.assertSays("Pair another TV")
        app.tap(button: tv.name + ", ")
        app.tap(button: "\(tv.name) is offline")
        app.assertTitle("Connection lost")
        tv.clearFaults()
        try await eventually("connected again") { self.tv.openSockets == 1 }
        XCTAssertTrue(app.navigationBars["Connection lost"].waitForNonExistence(timeout: 20))
        XCTAssertFalse(app.button("\(tv.name) is offline").exists)
    }

    func testAnotherIdentity() async throws {
        let imposter = try await FakeReceiver.paired(identity: .tvB)
        defer { imposter.stop() }
        var scenario = UITestScenario.paired(imposter)
        scenario.paired[0].pin = tv.pin
        let app = launch(scenario)
        app.assertTitle("TV identity changed")
        app.assertSays(
            "\(tv.name) answered with a different identity than the one you approved.", "Nothing was sent.",
            "Pair again and check the code on the TV.", "Forget \(tv.name)")
        app.close()
        app.tap(button: "TV identity changed")
        app.tap(button: "Forget \(tv.name)")
        app.assertSays("Cast from your phone")
        XCTAssertTrue(imposter.requests.isEmpty)
    }

    func testRemovedAndPairedAgain() async throws {
        let app = launch(.paired(tv))
        try await eventually("connected") { self.tv.openSockets == 1 }
        tv.revoke()
        app.assertTitle("Removed from TV")
        app.assertSays("\(tv.name) removed this phone. Nothing more will be sent until you pair again")
        app.close()
        XCTAssertTrue(app.button("Removed from TV").waitForExistence(timeout: 20))
        app.go(to: "More")
        app.tap(button: "Your TVs")
        app.assertSays("Removed this phone")
        tv.approveByItself()
        app.tap(button: "Pair again")
        app.assertTitle("Find a TV")
        app.tap(button: "Enter pairing code")
        app.tap(button: "Continue")
        let field = app.field("Pairing code")
        field.tap()
        field.typeText("7kq4mxd2")
        app.tap(button: "Pair with \(tv.name)")
        try await eventually("connected again") { self.tv.openSockets == 1 }
        XCTAssertFalse(app.button("Removed from TV").exists)
    }
}
