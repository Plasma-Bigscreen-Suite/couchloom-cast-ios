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

    /// Starts the app and waits until it is connected.
    func start() async throws -> XCUIApplication {
        let app = launch(.paired(tv))
        try await eventually("connected") { self.tv.openSockets == 1 }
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
        app.tap(button: "Link")
        app.assertTitle("Send a link")
        let field = app.field("Link")
        field.tap()
        field.typeText(link)
        app.tap(button: "Preview on phone")
    }
}

@MainActor extension XCUIApplication {
    /// Moves a slider to a part of its length.
    func slide(_ name: String, to place: CGFloat, file: StaticString = #filePath, line: UInt = #line) {
        let slider = sliders[name]
        XCTAssertTrue(slider.waitForExistence(timeout: 20), "no slider: \(name)", file: file, line: line)
        slider.adjust(toNormalizedSliderPosition: place)
    }
}
