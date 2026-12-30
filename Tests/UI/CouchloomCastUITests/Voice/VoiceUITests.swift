import CouchloomTestSupport
import XCTest

/// The assistant on Home, on the remote and in More, with a TV that plays the voice flows of the contract.
/// The microphone is the scenario's; nothing here asks iOS for one.
final class VoiceUITests: CastUITestCase {
    private static let talk = "Talk to the assistant"
    private var tv = FakeReceiver()

    override func setUp() async throws {
        try await super.setUp()
        tv = try await FakeReceiver.paired()
    }

    override func tearDown() async throws {
        tv.stop()
        try await super.tearDown()
    }

    /// Turns the microphone on where the app asks for it, and leaves the panel open.
    private func optIn(_ app: XCUIApplication) {
        app.tap(button: Self.talk)
        app.assertTitle("Assistant")
        app.assertSays(
            "’s microphone for the assistant?", "your voice goes to \(tv.name) and from there to Home Assistant",
            "nothing is recorded to a file", "Type instead")
        app.tap(button: "Use the microphone")
        app.assertSays("Ask the assistant", "Tap to speak, or hold the button while you talk.")
    }

    private func sent(_ turn: Int) -> [JSON] { tv.voiceTurns[turn].messages.map { $0["type"] } }

    func testSpeaking() async throws {
        tv.offerAssist()
        let app = launch(.paired(tv))
        optIn(app)
        XCTAssertTrue(tv.voiceTurns.isEmpty, "it spoke before it was asked to")

        // A tap, and another to send: this flow waits for it.
        tv.playVoice("hold")
        app.tap(button: "Speak")
        app.assertSays("Listening…", "This phone’s microphone", "Answer on the TV", "Tap the button to send now.")
        app.tap(button: "Send what you said")
        app.assertSays("You asked", "turn off the hallway light", "Assistant", "Turned off the light", "Ask again")
        XCTAssertEqual(sent(0), ["start", "audio_end"])
        XCTAssertEqual(tv.voiceTurns[0].messages[0]["mode"], "tap")
        app.tap(button: "Start a new conversation")
        app.assertSays("Ask the assistant")
        app.close()
        XCTAssertTrue(app.navigationBars["Assistant"].waitForNonExistence(timeout: 20))

        // Holding the tile: the panel opens over the finger and does not take the press away.
        app.button(Self.talk).press(forDuration: 3)
        app.assertSays("turn off the hallway light", "Turned off the light")
        XCTAssertEqual(sent(1), ["start", "audio_end"])
        XCTAssertEqual(tv.voiceTurns[1].messages[0]["mode"], "hold")
        XCTAssertEqual(tv.voiceTurns[1].messages[0]["new_conversation"], true)
        XCTAssertGreaterThan(tv.voiceTurns[1].audio.count, 32000, "a second of the hold")
        app.close()
        XCTAssertTrue(app.navigationBars["Assistant"].waitForNonExistence(timeout: 20))

        // A tap on the remote's button.
        app.go(to: "Remote")
        app.assertTitle("Remote")
        app.tap(button: Self.talk)
        app.assertSays("Turned off the light")
        XCTAssertEqual(tv.voiceTurns[2].messages[0]["mode"], "tap")
    }

    func testCancelAnswerBackAndProblems() async throws {
        tv.offerAssist()
        let app = launch(.paired(tv))
        optIn(app)
        tv.playVoice("hold", "hold", "follow-up", "busy")
        app.tap(button: "Speak")
        app.assertSays("Listening…")
        app.tap(button: "Cancel")
        XCTAssertTrue(app.navigationBars["Assistant"].waitForNonExistence(timeout: 20))
        try await eventually("the TV was told") { self.sent(0) == ["start", "cancel"] }

        // Leaving the app ends the speech.
        app.tap(button: Self.talk)
        app.assertSays("Listening…")
        XCUIDevice.shared.press(.home)
        try await eventually("the TV was told") { self.sent(1).last == "cancel" }
        app.activate()
        app.assertSays("Request stopped", "You were interrupted before you finished, so nothing was carried out.")

        app.tap(button: "Ask again")
        app.assertSays("Your answer?", "The assistant asked you something.", "set a timer", "For how long?")
        app.tap(button: "Tap to answer")
        app.assertSays("ten minutes", "Timer set for ten minutes")
        app.tap(button: "Ask again")
        app.assertSays("The assistant is in use", "Someone else is talking to it. Try again in a moment.", "Ask again")

        // The TV removes the phone: that comes before the panel.
        tv.revoke()
        app.assertTitle("Removed from TV")
        XCTAssertFalse(app.navigationBars["Assistant"].exists)
    }

    func testTyping() async throws {
        tv.offerAssist()
        let app = launch(.paired(tv))
        app.tap(button: Self.talk)
        app.tap(button: "Type instead")
        app.assertSays("Type to the assistant", "0 of 500 characters", "Speak instead")
        XCTAssertFalse(app.button("Send").isEnabled)
        app.flip("Answer on the TV")
        app.assertSays("Only as text on this phone")

        let answer = JSON.fixture("voice/flows/text.json").array.filter { $0["from"] == "tv" }.map { $0["message"] }
        let first = Script(Array(answer.prefix(4)))
        tv.answerVoice(first.play)
        send("turn off the hallway light", app)
        app.assertSays("Thinking…", "Typed", "Answer on this phone only", "You asked", "turn off the hallway light")
        first.goOn()
        app.assertSays("Answering…", "Turned off")
        first.goOn()
        first.goOn()
        app.assertSays("Turned off the light", "Start a new conversation")

        // The answer asks something, and the next request is cancelled too late.
        let question = JSON.fixture("voice/flows/follow-up.json").array[6]["message"]
        let second = Script([answer[0], question])
        tv.answerVoice(second.play)
        app.tap(button: "Type a request")
        send("set a timer", app)
        app.assertSays("Thinking…")
        second.goOn()
        app.assertSays("Your answer?", "For how long?")
        let third = Script([answer[0]])
        tv.answerVoice(third.play)
        app.tap(button: "Type your answer")
        send("ten minutes", app)
        app.assertSays("Thinking…")
        app.tap(button: "Cancel")
        app.assertSays("Canceled. If the assistant already had the request, it may still be carried out.")
        third.goOn()
    }

    private func send(_ text: String, _ app: XCUIApplication) {
        let name = NSPredicate(format: "label == %@", "Your request")
        // A field of several lines is a text view to iOS.
        let view = app.textViews.matching(name).firstMatch
        let field = app.textFields.matching(name).firstMatch
        for _ in 0..<40 where !view.exists && !field.exists { usleep(500_000) }
        let request = view.exists ? view : field
        XCTAssertTrue(request.exists, "no field for the request\n\(app.debugDescription)")
        request.tap()
        request.typeText(text)
        app.assertSays("\(text.count) of 500 characters")
        app.tap(button: "Send")
    }

    func testWhenItCannotBeUsed() async throws {
        let app = launch(.paired(tv))
        try await eventually("asked") { self.tv.count(of: "GET /info") > 0 && self.tv.openSockets == 1 }
        XCTAssertFalse(app.button(Self.talk).exists, "a TV without an assistant")

        tv.offerAssist(allowed: false)
        app.tap(button: Self.talk)
        app.assertTitle("Assistant")
        app.assertSays("Not allowed for this phone", "choose Phones, then this phone")
        app.close()
        app.go(to: "More")
        tv.offerAssist(status: "assist-status-unavailable.json")
        app.tap(button: "No assistant on this TV")
        app.assertTitle("Assistant")
        app.assertSays("Couchloom Assist isn’t installed on \(tv.name).")

        // The panel follows what happens to the TV.
        tv.cut("GET /events", times: .max)
        tv.dropSockets()
        app.assertSays("Not connected to \(tv.name)", "Check that the TV is on")
        app.close()
    }

    func testTheMicrophoneIsNotAllowed() async throws {
        tv.offerAssist()
        var scenario = UITestScenario.paired(tv)
        scenario.microphoneAllowed = false
        let app = launch(scenario)
        app.go(to: "More")
        app.assertSays(
            "Ask with your voice or type", "Off: requests can only be typed",
            "Answers are spoken on the TV or not at all, never on this phone.",
            "a film on the TV keeps playing, turned down")
        app.flip("Use this")
        app.assertSays("On only while you speak.", "Microphone not allowed")
        app.tap(button: "Microphone not allowed")
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        XCTAssertTrue(settings.wait(for: .runningForeground, timeout: 30), "the Settings app did not open")
        app.activate()
        app.flip("Answer on the TV")
        app.assertSays("Only as text on this phone")
        app.tap(button: Self.talk)
        app.assertTitle("Assistant")
        app.assertSays("iOS isn’t letting Couchloom Cast use the microphone.", "Open Settings", "Type instead")
        app.close()
        XCTAssertTrue(tv.voiceTurns.isEmpty)
    }
}

/// The TV's side of one voice socket, a message at a time: the first when the phone starts, each other when
/// the test says so. The socket ends after the last.
private struct Script {
    private let messages: [String]
    private let steps: AsyncStream<Void>
    private let step: AsyncStream<Void>.Continuation

    init(_ messages: [JSON]) {
        self.messages = messages.map(\.text)
        (steps, step) = AsyncStream.makeStream()
    }

    func goOn() { step.yield() }

    var play: @Sendable (ServerSocket) async -> Void {
        { [messages, steps] socket in
            _ = await socket.receive()
            var waits = steps.makeAsyncIterator()
            for (index, message) in messages.enumerated() {
                if index > 0 { _ = await waits.next() }
                await socket.send(text: message)
            }
            if messages.count == 1 { _ = await waits.next() }
            await socket.close(code: 1000)
        }
    }
}
