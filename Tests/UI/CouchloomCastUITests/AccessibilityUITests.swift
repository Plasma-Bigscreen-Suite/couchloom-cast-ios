import CouchloomTestSupport
import XCTest

/// The main flows with the largest text, on an iPhone and on an iPad, and what Apple's audit says of them.
final class AccessibilityUITests: ReceiverUITestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    func testPairing() async throws {
        let other = FakeReceiver()
        try await other.start()
        defer { other.stop() }
        var scenario = UITestScenario()
        scenario.announced = [.init(other)]
        let app = launchWithTheLargestText(scenario)
        app.assertSays("Cast from your phone")
        try audit(app, "Welcome")
        app.tap(button: "Find your TV")
        app.assertSays("Ready to pair")
        try audit(app, "Find a TV")
        app.assertInReach("Scan the TV code", "Enter pairing code", "Enter TV address")
        // Not further than needed: a swipe down at the top closes the sheet.
        for _ in 0..<3 where !(app.button(other.name).exists && app.button(other.name).isHittable) { app.swipeDown() }
        app.tap(button: other.name)
        app.assertTitle("Is this your TV?")
        try audit(app, "Is this your TV?")
        app.tap(button: "Continue")
        app.assertTitle("Enter pairing code")
        try audit(app, "Enter pairing code")
        let field = app.field("Pairing code")
        field.tap()
        field.typeText(other.pairingCode)
        app.tap(button: "Pair with \(other.name)")
        app.assertTitle("Pair a phone")
        try audit(app, "Pair a phone")
        app.assertInReach("Cancel pairing")
        other.approve()
        app.go(to: "Home")
        app.assertTitle("Home")
    }

    func testTheSections() async throws {
        let app = launchWithTheLargestText(.paired(tv))
        app.assertSays("Alpine Light")
        XCTAssertEqual(app.tabBars.firstMatch.exists, !isPad, "tabs on an iPhone, a sidebar on an iPad")
        XCTAssertGreaterThan(app.staticTexts["Send to TV"].frame.height, 40, "the text is not large")
        try audit(app, "Home")
        app.assertInReach("Link", "Photos", "File", "View all")
        app.go(to: "Remote")
        app.assertTitle("Remote")
        try audit(app, "Remote")
        app.assertInReach("OK", "TV power", "Pause", "Mute")
        app.go(to: "Queue")
        app.assertTitle("Queue")
        app.assertSays("Shared queue")
        try audit(app, "Queue")
        app.assertInReach("Add a link")
        app.go(to: "More")
        app.assertTitle("More")
        try audit(app, "More")
    }

    func testSendingALink() async throws {
        let app = launchWithTheLargestText(.paired(tv))
        app.assertSays("Alpine Light")
        app.press("Link")
        app.assertTitle("Send a link")
        try audit(app, "Send a link")
        let field = app.field("Link")
        field.tap()
        field.typeText("https://youtu.be/ALPINELIGHT\n")
        app.assertTitle("Preview")
        app.assertSays("45:07")
        try audit(app, "Preview")
        app.assertInReach("Cast to", "Ask on TV", "Add to queue")
        app.press("Ask on TV")
        try await asked("POST /commands")
    }

    func testTheShareSheet() async throws {
        var scenario = UITestScenario.paired(tv)
        var shared = UITestScenario.Shared()
        shared.texts = ["https://a.example/1 https://b.example/2"]
        scenario.shared = shared
        tv.permit(["interrupt": "ask"])
        tv.resolve(to: "resolve.json")
        let app = launchWithTheLargestText(scenario)
        app.assertSays("Choose a link")
        try audit(app, "Choose a link")
        app.tap(button: "https://b.example/2")
        app.assertTitle("Preview")
        app.assertInReach("Ask on TV")
        app.press("Ask on TV")
        app.assertSays("Waiting for approval on the TV.")
        try audit(app, "Waiting for approval")
    }

    func testTheAssistant() async throws {
        tv.offerAssist()
        let app = launchWithTheLargestText(.paired(tv))
        app.tap(button: "Talk to the assistant")
        app.assertTitle("Assistant")
        app.assertSays("’s microphone for the assistant?")
        try audit(app, "The question for the microphone")
        app.tap(button: "Use the microphone")
        app.assertSays("Ask the assistant")
        try audit(app, "Ask the assistant")
        tv.playVoice("hold")
        app.tap(button: "Speak")
        app.assertSays("Listening…")
        app.assertInReach("Cancel")
        app.tap(button: "Send what you said")
        app.assertSays("Turned off the light")
        try audit(app, "The answer")
        app.assertInReach("Ask again")
    }
}
