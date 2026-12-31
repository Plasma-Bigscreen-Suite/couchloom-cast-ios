import CouchloomTestSupport
import XCTest

final class LaunchUITests: CastUITestCase {
    func testAnAppWithNoTVShowsTheWelcomeScreen() {
        assertWelcome(launch())
    }

    /// Without a scenario: the real stores, on a simulator where nothing is paired.
    func testTheAppStartsWithItsRealStores() {
        let app = XCUIApplication()
        app.launch()
        assertWelcome(app)
    }

    /// The way every later UI test talks to its receiver: over TLS from the app's process to the test's.
    func testTheAppReachesAReceiverInsideTheTest() async throws {
        let port = try await startReceiver { request in
            guard request.path == "/api/v1/info", let info = try? ContractFixtures.value("responses/info.json")
            else { return .http(status: 404) }
            return .http(status: 200, headers: ["Content-Type": "application/json"], body: info)
        }
        var scenario = UITestScenario()
        scenario.announced = [.init(id: "tv-a", name: "Living Room TV", port: port)]
        scenario.showsProbe = true
        let answer = launch(scenario).staticTexts["200 \(TestIdentity.tvA.pin.prefix)"]
        XCTAssertTrue(answer.waitForExistence(timeout: 30))
    }

    func testADeclinedCameraSaysWhatToDoAndLeavesTheCode() {
        var scenario = UITestScenario()
        scenario.scannedCode = "https://example.org/menu"
        scenario.cameraAllowed = false
        let app = launch(scenario)
        app.tap(button: "Scan the TV code")
        app.assertTitle("Scan the TV code")
        app.assertSays("Camera access is off. Allow it to scan, or type the code shown on the TV.")
        XCTAssertTrue(app.button("Allow camera").exists)
        XCTAssertFalse(app.thing("Camera viewfinder").exists)
        XCTAssertFalse(app.thing("That isn’t a Couchloom Cast pairing code.").exists, "nothing was read")
        app.tap(button: "Enter the code instead")
        app.assertTitle("Find a TV")
    }

    private func assertWelcome(_ app: XCUIApplication) {
        XCTAssertTrue(app.staticTexts["Cast from your phone"].waitForExistence(timeout: 30))
        XCTAssertTrue(
            app.staticTexts["Share a link, show your photos or use your phone as the TV remote."].exists)
    }
}
