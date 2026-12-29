import XCTest

final class LaunchUITests: XCTestCase {
    @MainActor
    func testAnAppWithNoTVShowsTheWelcomeScreen() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["Cast from your phone"].waitForExistence(timeout: 30))
        XCTAssertTrue(
            app.staticTexts["Share a link, show your photos or use your phone as the TV remote."].exists)
    }
}
