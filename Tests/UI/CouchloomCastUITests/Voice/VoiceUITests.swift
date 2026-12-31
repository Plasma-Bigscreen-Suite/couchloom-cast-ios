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
    private func optIn(_ app: XCUIApplication) throws {
        app.tap(button: Self.talk)
        app.assertTitle("Assistant")
        try app.sees(
            "’s microphone for the assistant?", "your voice goes to \(tv.name) and from there to Home Assistant",
            "nothing is recorded to a file", "Type instead")
        app.tap(button: "Use the microphone")
        try app.sees("Ask the assistant", "Tap to speak, or hold the button while you talk.")
    }

    private func sent(_ turn: Int) -> [JSON] { tv.voiceTurns[turn].messages.map { $0["type"] } }

    func testSpeaking() async throws {
        tv.offerAssist()
        let app = launch(.paired(tv))
        try optIn(app)
        XCTAssertTrue(tv.voiceTurns.isEmpty, "it spoke before it was asked to")

        // A tap, and another to send: this flow waits for it.
        tv.playVoice("hold")
        app.tap(button: "Speak")
        try app.sees("Listening…", "This phone’s microphone", "Answer on the TV", "Tap the button to send now.")
        app.tap(button: "Send what you said")
        try app.sees("You asked", "turn off the hallway light", "Assistant", "Turned off the light", "Ask again")
        XCTAssertEqual(sent(0), ["start", "audio_end"])
        XCTAssertEqual(tv.voiceTurns[0].messages[0]["mode"], "tap")
        app.tap(button: "Start a new conversation")
        try app.sees("Ask the assistant")
        app.close()
        XCTAssertTrue(app.navigationBars["Assistant"].waitForNonExistence(timeout: 20))

        // Holding the tile: the panel opens over the finger and does not take the press away.
        app.button(Self.talk).press(forDuration: 3)
        try app.sees("turn off the hallway light", "Turned off the light")
        XCTAssertEqual(sent(1), ["start", "audio_end"])
        XCTAssertEqual(tv.voiceTurns[1].messages[0]["mode"], "hold")
        XCTAssertEqual(tv.voiceTurns[1].messages[0]["new_conversation"], true)
        XCTAssertGreaterThan(tv.voiceTurns[1].audio.count, 32000, "a second of the hold")
        app.close()
        XCTAssertTrue(app.navigationBars["Assistant"].waitForNonExistence(timeout: 20))

        // A tap on the remote's button.
        app.go(to: "Remote")
        app.assertTitle("Remote")
        tv.playVoice("hold")
        app.tap(button: Self.talk)
        app.tap(button: "Send what you said")
        try app.sees("Turned off the light")
        XCTAssertEqual(tv.voiceTurns[2].messages[0]["mode"], "tap")
    }

    func testCancelAnswerBackAndProblems() async throws {
        tv.offerAssist()
        let app = launch(.paired(tv))
        try optIn(app)
        tv.playVoice("hold", "hold")
        app.tap(button: "Speak")
        try app.sees("Listening…")
        app.tap(button: "Cancel")
        XCTAssertTrue(app.navigationBars["Assistant"].waitForNonExistence(timeout: 20))
        try await eventually("the TV was told") { self.sent(0) == ["start", "cancel"] }

        // Leaving the app ends the speech.
        app.tap(button: Self.talk)
        try app.sees("Listening…")
        XCUIDevice.shared.press(.home)
        try await eventually("the TV was told") { self.sent(1).last == "cancel" }
        app.activate()
        try app.sees("Request stopped", "You were interrupted before you finished, so nothing was carried out.")

        // Here the TV hears the end of the speech by itself.
        let flow = JSON.fixture("voice/flows/follow-up.json").array.map { $0["message"] }
        try speak("Ask again", flow[1], flow[4], flow[6], app)
        try app.sees("Your answer?", "The assistant asked you something.", "set a timer", "For how long?")
        try speak("Tap to answer", flow[9], flow[12], flow[14], app)
        try app.sees("ten minutes", "Timer set for ten minutes")
        tv.answerVoice(nil)
        tv.playVoice("busy")
        app.tap(button: "Ask again")
        try app.sees("The assistant is in use", "Someone else is talking to it. Try again in a moment.", "Ask again")

        // The TV removes the phone: that comes before the panel.
        tv.revoke()
        app.assertTitle("Removed from TV")
        XCTAssertFalse(app.navigationBars["Assistant"].exists)
    }

    /// One spoken request. The TV takes its time to think, as a real one does: sound that is still on its way
    /// when the socket closes can cost the phone the TV's last messages.
    private func speak(
        _ button: String, _ ready: JSON, _ processing: JSON, _ result: JSON, _ app: XCUIApplication
    ) throws {
        let turn = Script([ready, processing, result])
        tv.answerVoice(turn.play)
        app.tap(button: button)
        try app.sees("Listening…")
        turn.goOn()
        try app.sees("Thinking…")
        turn.goOn()
    }

    func testTyping() async throws {
        tv.offerAssist()
        let app = launch(.paired(tv))
        app.tap(button: Self.talk)
        app.tap(button: "Type instead")
        try app.sees("Type to the assistant", "0 of 500 characters", "Speak instead")
        XCTAssertFalse(app.button("Send").isEnabled)
        app.flip("Answer on the TV")
        try app.sees("Only as text on this phone")

        let answer = JSON.fixture("voice/flows/text.json").array.filter { $0["from"] == "tv" }.map { $0["message"] }
        let first = Script([answer[0], ["type": "state", "state": "responding"], answer[1], answer[3]])
        tv.answerVoice(first.play)
        try send("turn off the hallway light", app)
        try app.sees("Thinking…", "Typed", "Answer on this phone only", "You asked", "turn off the hallway light")
        first.goOn()
        try app.sees("Answering…")
        first.goOn()
        try app.sees("Turned off")
        first.goOn()
        try app.sees("Turned off the light", "Start a new conversation")

        // The answer asks something, and the next request is cancelled too late.
        let question = JSON.fixture("voice/flows/follow-up.json").array[6]["message"]
        let second = Script([answer[0], question])
        tv.answerVoice(second.play)
        app.tap(button: "Type a request")
        try send("set a timer", app)
        try app.sees("Thinking…")
        second.goOn()
        try app.sees("Your answer?", "For how long?")
        let third = Script([answer[0]])
        tv.answerVoice(third.play)
        app.tap(button: "Type your answer")
        try send("ten minutes", app)
        try app.sees("Thinking…")
        app.tap(button: "Cancel")
        try app.sees("Canceled. If the assistant already had the request, it may still be carried out.")
    }

    private func send(_ text: String, _ app: XCUIApplication) throws {
        let name = NSPredicate(format: "label == %@", "Your request")
        // A field of several lines is a text view to iOS.
        let view = app.textViews.matching(name).firstMatch
        let field = app.textFields.matching(name).firstMatch
        let request = view.waitForExistence(timeout: 3) ? view : field
        XCTAssertTrue(request.exists, "no field for the request\n\(app.debugDescription)")
        request.tap()
        request.typeText(text)
        try app.sees("\(text.count) of 500 characters")
        app.tap(button: "Send")
    }

    func testWhenItCannotBeUsed() async throws {
        tv.offerAssist(allowed: false)
        let app = launch(.paired(tv))
        app.tap(button: Self.talk)
        app.assertTitle("Assistant")
        try app.sees("Not allowed for this phone", "choose Phones, then this phone")
        app.close()
        app.go(to: "More")
        tv.offerAssist(status: "assist-status-unavailable.json")
        app.tap(button: "No assistant on this TV")
        app.assertTitle("Assistant")
        try app.sees("Couchloom Assist isn’t installed on \(tv.name).")

        // The panel follows what happens to the TV.
        tv.cut("GET /events", times: .max)
        tv.dropSockets()
        try app.sees("Not connected to \(tv.name)", "Check that the TV is on")
        app.close()
    }

    /// The switch in the app is on, and iOS has not asked: after a move to a new phone, for example.
    func testIOSHasNotAskedYet() async throws {
        tv.offerAssist()
        var scenario = UITestScenario.paired(tv)
        scenario.microphoneTurnedOn = true
        scenario.microphoneAsked = false
        var app = launch(scenario)
        app.tap(button: Self.talk)
        app.assertTitle("Assistant")
        try app.sees("iOS asks once whether Couchloom Cast may use it.", "Type instead")
        app.tap(button: "Allow the microphone")
        try app.sees("Ask the assistant", "Tap to speak, or hold the button while you talk.")
        XCTAssertTrue(tv.voiceTurns.isEmpty, "the answer to iOS is not yet a request")

        scenario.microphoneAllowed = false
        app = launch(scenario)
        app.tap(button: Self.talk)
        app.tap(button: "Allow the microphone")
        try app.sees("Microphone not allowed", "Open Settings", "Type instead")
        XCTAssertTrue(tv.voiceTurns.isEmpty)
    }

    func testTheMicrophoneIsNotAllowed() async throws {
        tv.offerAssist()
        var scenario = UITestScenario.paired(tv)
        scenario.microphoneAllowed = false
        let app = launch(scenario)
        app.go(to: "More")
        try app.sees(
            "Ask with your voice or type", "Off: requests can only be typed",
            "Answers are spoken on the TV or not at all, never on this phone.",
            "a film on the TV keeps playing, turned down")
        app.flip("Use this")
        try app.sees("On only while you speak.", "Microphone not allowed")
        app.tap(button: "Microphone not allowed")
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        XCTAssertTrue(settings.wait(for: .runningForeground, timeout: 30), "the Settings app did not open")
        app.activate()
        app.flip("Answer on the TV")
        try app.sees("Only as text on this phone")
        app.tap(button: Self.talk)
        app.assertTitle("Assistant")
        try app.sees("iOS isn’t letting Couchloom Cast use the microphone.", "Open Settings", "Type instead")
        app.close()
        XCTAssertTrue(tv.voiceTurns.isEmpty)
    }
}

/// The TV's side of one voice socket, a message at a time: the first when the phone starts, each other when
/// the test says so. It reads on meanwhile, which answers the phone's pings, until the phone ends the socket.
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
            let telling = Task {
                var waits = steps.makeAsyncIterator()
                for (index, message) in messages.enumerated() {
                    if index > 0, await waits.next() == nil { return }
                    await socket.send(text: message)
                }
            }
            while let frame = await socket.receive() { if case .close = frame { break } }
            telling.cancel()
            await socket.close(code: 1000)
        }
    }
}

private struct NotThere: Error {}

@MainActor extension XCUIApplication {
    /// Like `assertSays`, quicker for what is there already. It ends the test when something is missing: a
    /// failed assertion does not end an `async` test, and what follows would only fail slowly.
    fileprivate func sees(_ texts: String..., file: StaticString = #filePath, line: UInt = #line) throws {
        for text in texts where !thing(text).exists {
            assertSays(text, file: file, line: line)
            guard thing(text).exists else { throw NotThere() }
        }
    }
}
