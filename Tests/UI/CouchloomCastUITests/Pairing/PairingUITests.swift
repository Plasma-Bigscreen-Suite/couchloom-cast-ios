import CouchloomTestSupport
import XCTest

/// Pairing on the screens, with a TV in the test's process that speaks the contract.
final class PairingUITests: CastUITestCase {
    private var tv = FakeReceiver()

    override func setUp() async throws {
        try await super.setUp()
        tv = FakeReceiver()
        try await tv.start()
    }

    override func tearDown() async throws {
        tv.stop()
        try await super.tearDown()
    }

    private func announced() -> UITestScenario {
        var scenario = UITestScenario()
        scenario.announced = [.init(tv)]
        return scenario
    }

    /// From Find a TV to where the code is typed.
    private func toCode(_ app: XCUIApplication) {
        app.tap(button: tv.name)
        app.assertTitle("Is this your TV?")
        app.tap(button: "Continue")
        app.assertTitle("Enter pairing code")
    }

    private func type(_ code: String, _ app: XCUIApplication) {
        let field = app.textFields["Pairing code"]
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.tap()
        field.typeText(code)
        app.tap(button: "Pair with \(tv.name)")
    }

    func testPairingByCodeSurvivesARelaunch() async throws {
        var scenario = announced()
        scenario.storage = UUID().uuidString
        let app = launch(scenario)
        app.assertSays(
            "Cast from your phone", "Share a link, show your photos or use your phone as the TV remote.")
        app.tap(button: "Find your TV")
        app.assertTitle("Find a TV")
        app.assertSays(
            "Choose your TV", "Keep your phone and TV on the same Wi-Fi network.", "Nearby", "Ready to pair",
            "Other ways to connect", "Scan the TV code", "Enter pairing code", "Enter TV address",
            "On your TV, open Couchloom Cast and select Pair a phone.")
        app.tap(button: tv.name)
        app.assertTitle("Is this your TV?")
        let prefix = tv.pin.prefix
        let first = String(prefix.prefix(4))
        app.assertSays(
            tv.name, "127.0.0.1:\(tv.port)", "TV identity", first, "Matches the TV found on this network.")
        app.tap(button: "Continue")
        app.assertTitle("Enter pairing code")
        app.assertSays("On \(tv.name), open Pair a phone and type the code you see.")
        type("2222-2222", app)
        app.assertSays("That code didn’t match. Check the TV and try again.")
        let field = app.textFields["Pairing code"]
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12))
        type(tv.pairingCode, app)
        app.assertTitle("Pair a phone")
        app.assertSays(
            "Check your TV", "on \(tv.name). Make sure both screens show this code.", "Expires in", "Cancel pairing")
        XCTAssertFalse(app.thing(tv.pairingCode).exists, "the confirm code is another one")
        tv.approve()
        app.go(to: "More")
        app.assertSays(tv.name)
        try await eventually("connected") { self.tv.openSockets == 1 }

        app.terminate()
        try await eventually("gone") { self.tv.openSockets == 0 }
        let again = launch(scenario)
        again.go(to: "More")
        again.tap(button: "Your TVs")
        again.assertTitle("Your TVs")
        again.assertSays(tv.name, "Connected · Preferred TV")
        // Nothing of it stays behind on the simulator.
        again.tap(button: "Forget this TV")
        again.assertSays("Forget \(tv.name)?")
        confirmForgetting(again)
        again.assertSays("Cast from your phone")
    }

    func testPairingByAQRCode() {
        var scenario = announced()
        scenario.scannedCode = tv.pairingQR
        let app = launch(scenario)
        app.tap(button: "Find your TV")
        app.assertSays("Ready to pair")
        app.tap(button: "Scan the TV code")
        app.assertSays("Check your TV")
        tv.approve()
        app.go(to: "Home")
        app.assertTitle("Home")
        XCTAssertEqual(tv.count(of: "POST /pair/start"), 1)
    }

    func testAnotherCodeAndTheOtherWaysToConnect() {
        var scenario = UITestScenario()
        scenario.scannedCode = "https://example.org/menu"
        let app = launch(scenario)
        app.tap(button: "How pairing works")
        app.assertTitle("Phone setup & shortcuts")
        app.goBack(from: "Phone setup & shortcuts")
        app.tap(button: "Scan the TV code")
        app.assertTitle("Scan the TV code")
        app.assertSays(
            "On the TV, open Pair a phone and point your camera at the code.", "Camera viewfinder",
            "That isn’t a Couchloom Cast pairing code. On the TV choose Pair a phone.")
        app.tap(button: "Enter the code instead")
        app.assertTitle("Find a TV")
        app.assertSays("No TVs found. Try the code or address below.")
        app.tap(button: "Search again")
        app.assertSays("Looking for TVs on this network…", "iOS asks once whether Couchloom Cast may find devices")
        // No TV is there to be asked about its code.
        app.tap(button: "Enter pairing code")
        app.assertTitle("Enter TV address")
        app.assertSays("The TV shows its address under Pair a phone.")
        let field = app.textFields["Address"]
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.tap()
        field.typeText("tv?\n")
        app.assertSays("Use an address like 192.168.1.20 or tv.home.arpa")
        field.tap()
        field.typeText(XCUIKeyboardKey.delete.rawValue + XCUIKeyboardKey.delete.rawValue)
        field.typeText(XCUIKeyboardKey.delete.rawValue + "127.0.0.1:\(tv.port)")
        app.tap(button: "Connect")
        app.assertTitle("Is this your TV?")
        app.assertSays("Next, type the code shown on the TV. Pairing only completes if both screens then show")
        app.tap(button: "Cancel")
        app.assertTitle("Enter TV address")
        app.goBack(from: "Enter TV address")
        app.close()
        app.assertSays("Cast from your phone")
    }

    func testSeveralTVsNearby() {
        var scenario = announced()
        scenario.announced.append(.init(id: "another", name: "Bedroom TV", port: 1))
        let app = launch(scenario)
        app.tap(button: "Find your TV")
        app.assertSays("Bedroom TV")
        app.tap(button: "Enter pairing code")
        app.assertSays("Choose your TV above first, then type its code.")
        app.tap(button: "Bedroom TV")
        app.assertTitle("Not paired")
        app.assertSays("Couldn’t reach the TV. Check that both are on the same Wi-Fi, or enter the TV’s address.")
        app.close()
        app.assertTitle("Find a TV")
    }

    func testDeclinedThenClosedThenCanceled() async throws {
        let app = launch(announced())
        app.tap(button: "Find your TV")
        toCode(app)
        type(tv.pairingCode, app)
        app.assertSays("Check your TV")
        tv.decline()
        app.assertTitle("Not paired")
        app.assertSays("Pairing was declined on \(tv.name). Nothing was shared.")
        tv.showPairing(false)
        app.tap(button: "Try again")
        app.assertSays("\(tv.name) isn’t accepting new phones right now. On the TV, open Pair a phone.")
        tv.showPairing(true)
        app.tap(button: "Try again")
        app.assertTitle("Is this your TV?")
        app.tap(button: "Continue")
        type(tv.pairingCode, app)
        app.tap(button: "Cancel pairing")
        app.assertTitle("Find a TV")
        try await eventually("taken back at the TV") { self.tv.pairingStates.contains("canceled") }
    }

    /// The code is of one TV, and another one answers at its address.
    func testTheIdentityDoesNotMatch() async throws {
        let other = FakeReceiver(identity: .tvB)
        try await other.start()
        defer { other.stop() }
        var scenario = UITestScenario()
        scenario.announced = [.init(id: tv.tvID, name: tv.name, port: other.port)]
        scenario.scannedCode = tv.pairingQR
        let app = launch(scenario)
        app.tap(button: "Find your TV")
        app.assertSays("Ready to pair")
        app.tap(button: "Scan the TV code")
        app.assertTitle("Identity doesn’t match")
        app.assertSays("The device at 127.0.0.1 didn’t prove it is \(tv.name). Nothing was sent.")
        XCTAssertTrue(app.button("Scan again").exists)
        XCTAssertTrue(other.requests.isEmpty)
    }

    func testWithoutTheLocalNetwork() {
        var scenario = UITestScenario()
        scenario.localNetworkDenied = true
        let app = launch(scenario)
        app.tap(button: "Find your TV")
        app.assertSays("iOS isn’t letting Couchloom Cast use your local network", "Open Settings")
        app.tap(button: "Enter TV address")
        let field = app.textFields["Address"]
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.tap()
        field.typeText("127.0.0.1:1\n")
        app.assertTitle("Not paired")
        app.assertSays("In Settings, turn on Local Network for Couchloom Cast.", "Open Settings")
    }
}

@MainActor extension XCTestCase {
    /// The question after "Forget this TV": its button is the last of that name.
    func confirmForgetting(_ app: XCUIApplication) {
        let buttons = app.buttons.matching(NSPredicate(format: "label == %@", "Forget this TV"))
        _ = buttons.element(boundBy: 1).waitForExistence(timeout: 10)
        buttons.element(boundBy: buttons.count - 1).tap()
    }
}
