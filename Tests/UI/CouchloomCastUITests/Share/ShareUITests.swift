import CouchloomCore
import CouchloomTestSupport
import XCTest

/// The share sheet's screens, shown inside the app (`UITestScenario.shared`), with a TV in the test's
/// process.
final class ShareUITests: CastUITestCase {
    private var tv = FakeReceiver()
    private let page = "https://www.imdb.com/title/tt0000001/"

    override func setUp() async throws {
        try await super.setUp()
        tv = try await FakeReceiver.paired()
        tv.permit(["interrupt": "play_now"])
        tv.resolve(to: "resolve-matched.json")
    }

    override func tearDown() async throws {
        tv.stop()
        try await super.tearDown()
    }

    private func shared(_ change: (inout UITestScenario.Shared) -> Void) -> UITestScenario {
        var scenario = UITestScenario.paired(tv)
        var shared = UITestScenario.Shared()
        change(&shared)
        scenario.shared = shared
        return scenario
    }

    private func sharedLink() -> UITestScenario { shared { $0.addresses = [page] } }

    /// Another paired TV, which answers nobody.
    private func bedroom(_ change: (inout PairedTV) -> Void = { _ in }) -> PairedTV {
        var other = PairedTV(
            id: "bedroom", name: "Bedroom TV", endpoint: ReceiverEndpoint(host: "127.0.0.1", port: 1),
            pin: TestIdentity.tvB.pin, deviceID: "device")
        change(&other)
        return other
    }

    private func assertClosed(_ app: XCUIApplication) { app.assertSays("The share sheet is closed") }

    // MARK: A link

    func testALinkPlaysAndIsStopped() async throws {
        let app = launch(sharedLink())
        app.assertTitle("Cast to TV")
        // It stays for eight seconds.
        app.assertSays("Playing in Stremio TV.")
        app.tap(button: "Undo")
        app.assertSays("Stopped on \(tv.name)", "Playback stopped.", "Done")
        XCTAssertEqual(tv.snapshot["now_playing"], .null)
        // Good news goes away by itself.
        assertClosed(app)
        try await eventually("it lets go of the TV") { self.tv.openSockets == 0 }
    }

    func testALinkThatHasToBeAllowedIsCanceledAndPreviewed() async throws {
        tv.permit(["interrupt": "ask"])
        tv.resolve(to: "resolve.json")
        let app = launch(sharedLink())
        app.assertSays("Waiting for approval on the TV.", "Alpine Light", "On \(tv.name)", "Undo")
        app.tap(button: "Change")
        app.assertTitle("Preview")
        XCTAssertEqual(tv.command(tv.commandIDs[0])["status"], "canceled")
    }

    func testOneOfSeveralLinksIsPreviewed() {
        let app = launch(shared { $0.texts = ["Look: \(page) or https://example.com/two"] })
        app.assertSays("Choose a link", "The shared text has 2 links.", "https://example.com/two")
        app.tap(button: page)
        app.assertTitle("Preview")
        app.goBack(from: "Preview")
        app.assertTitle("Cast to TV")
        app.assertSays(page)
        app.tap(button: "Preview")
        app.assertTitle("Preview")
        app.goBack(from: "Preview")
        app.tap(button: "Done")
        assertClosed(app)
        XCTAssertEqual(tv.commandIDs, [])
    }

    func testWhatCannotBeTakenBack() {
        tv.startCasts(as: "ready")
        let app = launch(sharedLink())
        app.assertSays("Opened in Stremio TV.")
        tv.set("now_playing", to: nil)
        app.tap(button: "Undo")
        app.assertSays("Can’t undo this one", "It’s already open or opening on \(tv.name). Use the remote to go back.")
        app.tap(button: "Open remote")
        app.assertTitle("Remote")
        app.close()
        assertClosed(app)
    }

    func testATVThatDoesNotAnswer() {
        var scenario = sharedLink()
        scenario.paired = [bedroom()]
        scenario.tokens = ["bedroom": "token"]
        let app = launch(scenario)
        app.assertSays(
            "Bedroom TV didn’t answer", "Nothing was sent. Check that the TV is on and on the same network.",
            "Try again")
        app.tap(button: "Change")
        app.assertTitle("Preview")
        app.goBack(from: "Preview")
        app.tap(button: "Done")
        assertClosed(app)
    }

    // MARK: Files

    func testTheFileOfAShareWithALink() {
        let app = launch(
            shared {
                $0.addresses = ["https://example.com/article"]
                $0.files = [.init(name: "clip.mp4")]
            })
        app.assertSays("What do you want to cast?", "This share has a link and a file.", "Open the link")
        app.tap(button: "Send the video")
        // It opens by itself when the TV has the file.
        app.assertTitle("Preview")
        XCTAssertEqual(tv.file("t-1")?.count, 100_000)
        app.goBack(from: "Preview")
        app.assertTitle("Send a file")
        app.assertSays(
            tv.name, "clip.mp4", "Video  ·  98 KB", "Ready on the TV",
            "The TV keeps a temporary copy for playback. Nothing is saved to Immich.")
        app.tap(button: "Review on phone")
        app.assertTitle("Preview")
        app.goBack(from: "Preview")
        app.tap(button: "Done")
        assertClosed(app)
    }

    func testTheLinkOfAShareWithAFile() {
        let app = launch(
            shared {
                $0.addresses = ["https://example.com/article"]
                $0.files = [.init(name: "one.png"), .init(name: "two.png")]
            })
        app.assertSays("Send the 2 pictures")
        app.tap(button: "Open the link")
        app.assertSays("Playing in Stremio TV.")
        app.close()
        assertClosed(app)
    }

    func testFilesAreCanceledAndSentOneAfterAnother() async throws {
        tv.delay("PUT /transfers/*", by: .seconds(8), times: 1)
        let app = launch(shared { $0.files = [.init(name: "one.mp4"), .init(name: "two.mp4")] })
        app.assertSays("Sending to TV", "1 of 2 shared items")
        app.tap(button: "Cancel transfer")
        app.assertSays("Canceled", "Send the next of 2 shared items")
        XCTAssertEqual(tv.count(of: "DELETE /transfers/*"), 1)
        app.tap(button: "Try again")
        app.assertTitle("Preview")
        app.goBack(from: "Preview")
        app.tap(button: "Send the next of 2 shared items")
        app.assertTitle("Preview")
        app.goBack(from: "Preview")
        app.assertSays("2 of 2 shared items", "two.mp4")
        try await eventually("three transfers") { self.tv.count(of: "POST /transfers") == 3 }
        app.tap(button: "Done")
        assertClosed(app)
    }

    func testClosingEndsATransfer() async throws {
        // Longer than a tap takes on a slow machine: the file must still be on its way.
        tv.delay("PUT /transfers/*", by: .seconds(30))
        let app = launch(shared { $0.files = [.init(name: "one.mp4")] })
        app.assertSays("Sending to TV")
        app.close()
        assertClosed(app)
        try await eventually("the TV forgets it") { self.tv.count(of: "DELETE /transfers/*") == 1 }
    }

    func testAFileThatIsNotSent() {
        tv.refuse("POST /transfers", "too_large", message: "No")
        let app = launch(shared { $0.files = [.init(name: "one.mp4")] })
        app.assertSays("Not sent", "The TV doesn’t have enough space for this file.", "Try again")
        app.tap(button: "Close")
        assertClosed(app)
    }

    func testADocumentIsRefused() {
        let app = launch(shared { $0.files = [.init(name: "paper.pdf")] })
        app.assertSays("Can’t send this", "Couchloom Cast can send photos, videos, music and links.")
        app.tap(button: "Close")
        assertClosed(app)
        XCTAssertEqual(tv.requests, [])
    }

    // MARK: Which TV

    func testChoosingTheTVAndThenAnother() {
        var scenario = shared { $0.files = [.init(name: "one.mp4")] }
        scenario.paired.append(bedroom())
        scenario.tokens["bedroom"] = "token"
        let app = launch(scenario)
        app.assertSays("Choose a TV", tv.name, "Bedroom TV")
        app.tap(button: "Bedroom TV")
        app.assertSays("Not sent", "Couldn’t reach the TV.")
        app.tap(button: "Bedroom TV")
        app.assertSays("Choose a TV")
        app.tap(button: tv.name)
        app.assertTitle("Preview")
        XCTAssertEqual(tv.count(of: "POST /transfers"), 1)
        app.goBack(from: "Preview")
        app.close()
        assertClosed(app)
    }

    func testATVWithAnotherIdentityGetsNothing() {
        var scenario = sharedLink()
        scenario.paired[0].pin = TestIdentity.tvB.pin
        let app = launch(scenario)
        app.assertSays(
            "TV identity changed", "Nothing was sent. Pair again and check the code on the TV.",
            "What you shared is waiting there.")
        app.tap(button: "Done")
        assertClosed(app)
        XCTAssertEqual(tv.requests, [])
    }

    /// Two starts of the app stand for the two processes: what the sheet leaves, the app opens.
    func testAFileWaitsUntilATVIsPaired() async throws {
        tv.stop()
        tv = FakeReceiver()
        try await tv.start()
        tv.approveByItself()
        var scenario = shared { $0.files = [.init(name: "clip.mp4")] }
        scenario.paired = []
        scenario.storage = UUID().uuidString
        let sheet = launch(scenario)
        sheet.assertSays(
            "No TV is paired yet", "Open Couchloom Cast and pair with your TV. What you shared is waiting there.")
        sheet.tap(button: "Done")
        assertClosed(sheet)
        sheet.terminate()

        scenario.shared = nil
        let app = launch(scenario)
        app.assertTitle("Find a TV")
        app.tap(button: tv.name)
        app.assertTitle("Is this your TV?")
        app.tap(button: "Continue")
        let field = app.field("Pairing code")
        field.tap()
        field.typeText(tv.pairingCode)
        app.tap(button: "Pair with \(tv.name)")
        app.assertTitle("Preview")
        XCTAssertEqual(tv.file("t-1")?.count, 100_000)
        app.goBack(from: "Preview")
        app.assertTitle("Send a file")
        app.assertSays("clip.mp4", "Ready on the TV")
        app.tap(button: "Done")
        app.assertTitle("Home")
        // Nothing of it stays behind on the simulator.
        app.go(to: "More")
        app.tap(button: "Your TVs")
        app.tap(button: "Forget this TV")
        app.assertSays("Forget \(tv.name)?")
        confirmForgetting(app)
        app.assertSays("Cast from your phone")
    }

    // MARK: Settings

    func testTheSettingsOfSharing() {
        var scenario = UITestScenario.paired(tv)
        scenario.paired.append(bedroom { $0.revoked = true })
        let app = launch(scenario)
        app.go(to: "More")
        app.assertSays("Sharing", "Quick share", "Send shared links straight to the TV when there’s nothing to choose")
        app.flip("Quick share")
        let isOff = NSPredicate(format: "value == '0'")
        wait(for: [expectation(for: isOff, evaluatedWith: app.theSwitch("Quick share"))], timeout: 10)
        app.assertSays("Default TV for sharing, Ask each time")
        app.tap(button: "Default TV for sharing")
        app.assertTitle("Default TV for sharing")
        app.assertSays(
            "Links you share go straight to this TV when there’s nothing to choose.", "Ask each time",
            "Open the preview to pick a TV", "Needs pairing again", "Paired")
        app.tap(button: tv.name)
        app.goBack(from: "Default TV for sharing")
        app.assertSays("Default TV for sharing, \(tv.name)")
    }
}
