import CouchloomTestSupport
import XCTest

/// A UI test of the app with one paired TV that the test plays.
@MainActor class ReceiverUITestCase: CastUITestCase {
    private(set) var tv = FakeReceiver()

    override func setUp() async throws {
        try await super.setUp()
        tv = try await FakeReceiver.paired()
    }

    override func tearDown() async throws {
        tv.stop()
        try await super.tearDown()
    }

    /// Starts the app and waits until it is connected and shows what the TV said: with the first answer
    /// Home gets the card of what plays, and everything below it moves.
    func start() async throws -> XCUIApplication {
        let app = launch(.paired(tv))
        try await eventually("connected") { self.tv.openSockets == 1 }
        let connected = NSPredicate(format: "label == %@ AND value == %@", tv.name, "Connected")
        XCTAssertTrue(
            app.buttons.matching(connected).firstMatch.waitForExistence(timeout: 20), "Home does not say Connected")
        return app
    }

    func change(_ block: String, _ body: (inout JSON) -> Void) {
        var value = tv.snapshot[block]
        body(&value)
        tv.set(block, to: value)
    }

    func asked(_ route: String, _ count: Int = 1, line: UInt = #line) async throws {
        try await eventually("\(route) \(count) times", line: line) { self.tv.count(of: route) == count }
    }

    /// The last body the TV got on a route.
    func body(_ route: String) -> JSON { tv.bodies(of: route).last ?? .null }

    /// From Home to the preview of a link, as a person types it.
    func preview(_ app: XCUIApplication, _ link: String = "https://youtu.be/ALPINELIGHT") {
        app.press("Link")
        app.assertTitle("Send a link")
        let field = app.field("Link")
        field.tap()
        field.typeText(link)
        app.press("Preview on phone")
    }
}

@MainActor extension XCUIApplication {
    /// `assertSays`, without its waits for what is there already: each takes a second or two.
    func says(_ texts: String..., file: StaticString = #filePath, line: UInt = #line) {
        for text in texts where !thing(text).exists { assertSays(text, file: file, line: line) }
    }

    /// `tap(button:)`, at once when the button is there. `exactly`: its whole name, not how it begins.
    func press(_ text: String, exactly: Bool = false, file: StaticString = #filePath, line: UInt = #line) {
        let name = NSPredicate(format: exactly ? "label == %@" : "label BEGINSWITH %@", text)
        if let front = buttons.matching(name).allElementsBoundByIndex.last(where: \.isHittable) {
            front.tap()
        } else if exactly {
            let button = buttons.matching(name).firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 20), "no button: \(text)", file: file, line: line)
            button.tap()
        } else {
            tap(button: text, file: file, line: line)
        }
    }

    /// Moves a slider to a part of its length.
    func slide(_ name: String, to place: CGFloat, file: StaticString = #filePath, line: UInt = #line) {
        let slider = sliders[name]
        XCTAssertTrue(slider.waitForExistence(timeout: 20), "no slider: \(name)", file: file, line: line)
        slider.adjust(toNormalizedSliderPosition: place)
    }
}
