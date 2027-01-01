import CouchloomTestSupport
import XCTest

/// The remote, the controls of what plays, the queue and the history.
final class ControlUITests: ReceiverUITestCase {
    // MARK: The remote

    func testTheKeys() async throws {
        let app = try await start()
        app.go(to: "Remote")
        app.assertTitle("Remote")
        app.says("Alpine Light", "/ 45:07")
        let keys = ["Up", "Down", "Left", "Right", "OK", "Back"]
        for key in keys { app.press(key, exactly: true) }
        try await asked("POST /remote", keys.count)
        XCTAssertEqual(tv.bodies(of: "POST /remote").compactMap { $0["key"].string }, keys.map { $0.lowercased() })
        app.press("Forward 10 seconds")
        app.press("Back 10 seconds")
        try await asked("POST /control", 2)
        tv.permit(["remote": false])
        app.says("Remote control isn’t allowed for this phone.")
        XCTAssertFalse(app.button("OK").isEnabled)
    }

    func testTypingAndPower() async throws {
        let app = try await start()
        app.go(to: "Remote")
        app.press("Type on TV")
        let question = app.alerts["Type on TV"]
        XCTAssertTrue(question.waitForExistence(timeout: 20))
        question.textFields.firstMatch.typeText("alpine")
        question.buttons["Send"].tap()
        try await asked("POST /remote/text")
        XCTAssertEqual(body("POST /remote/text")["text"], "alpine")
        app.press("TV power")
        app.says("Turn off Living Room TV?", "Whatever is playing stops.")
        app.alerts.buttons["Turn off"].tap()
        try await asked("POST /remote/power")
        XCTAssertEqual(body("POST /remote/power")["on"], false)
        tv.permit(["wake": true])
        change("receiver") { $0["cec"]["tv_power"] = "standby" }
        app.press("More remote options")
        app.press("Turn TV on")
        try await asked("POST /remote/power", 2)
        change("text_input") { $0["focused"] = false }
        app.says("Typing is available when the TV shows a text field")
    }

    func testVolumeAndMore() async throws {
        let app = try await start()
        app.go(to: "Remote")
        app.slide("Volume on Living Room TV", to: 0.8)
        try await asked("POST /control")
        XCTAssertEqual(body("POST /control")["action"], "volume_set")
        app.press("Mute")
        try await asked("POST /control", 2)
        XCTAssertTrue(app.button("Unmute").waitForExistence(timeout: 20))
        change("now_playing") {
            $0["volume"] = ["mode": "step", "level": nil, "muted": false, "target": "Soundbar"]
            $0["capabilities"] = ["play", "pause", "stop", "next"]
        }
        app.says("Soundbar", "Step volume")
        app.press("Volume up")
        app.press("Volume down")
        try await asked("POST /control", 4)
        for (index, choice) in ["Next", "Mute", "Stop"].enumerated() {
            app.press("More remote options")
            app.press(choice)
            try await asked("POST /control", 5 + index)
        }
    }

    // MARK: Music and pictures

    func testMusic() async throws {
        change("now_playing") {
            $0["media"]["type"] = "music_track"
            $0["media"]["title"] = "Violet Hour"
            $0["media"]["subtitle"] = "June Vale"
            $0["capabilities"] = ["play", "pause", "seek", "next", "previous", "shuffle", "repeat"]
        }
        let app = try await start()
        app.press("Violet Hour")
        app.assertTitle("Now playing")
        app.says("Violet Hour", "June Vale", "45:07", "Playing on Living Room TV")
        app.slide("Seek", to: 0.5)
        try await asked("POST /control")
        XCTAssertEqual(body("POST /control")["action"], "seek")
        for (index, name) in ["Previous", "Next", "Shuffle", "Repeat", "Pause"].enumerated() {
            app.press(name)
            try await asked("POST /control", 2 + index)
        }
        // Its answers are shown over the sheet too.
        tv.refuse("POST /control", "conflict", message: "Something else is on the TV now")
        app.press("Play")
        app.says("Something else is on the TV now")
        app.close()
        app.go(to: "Remote")
        app.press("Violet Hour")
        app.assertTitle("Now playing")
        app.press("Queue")
        app.assertTitle("Queue")
    }

    func testTheSlideshow() async throws {
        tv.showPhotos()
        let app = try await start()
        app.press("Alpine Light")
        app.assertTitle("Italian summer")
        app.says(
            "Vernazza", "Swipe to change the photo on TV", "Slideshow · 8 seconds · Crossfade")
        app.images["Photo 1 of 4, Vernazza"].swipeLeft()
        try await asked("POST /photos/control")
        XCTAssertEqual(body("POST /photos/control")["action"], "next")
        app.press("Show photo 3")
        try await asked("POST /photos/control", 2)
        XCTAssertEqual(body("POST /photos/control")["index"], 2)
        app.says("Manarola")
        for (index, name) in ["Previous photo", "Next photo", "Pause slideshow"].enumerated() {
            app.press(name)
            try await asked("POST /photos/control", 3 + index)
        }
        app.press("Slideshow ·")
        app.says("Slideshow options are on the TV for now.")
        // The controls go away with the pictures.
        tv.set("photos", to: nil)
        app.assertTitle("Home")
    }

    // MARK: The queue

    private func item(_ name: String) -> JSON {
        var item = JSON.fixture("responses/snapshot-device.json")["queue"]["items"][0]
        item["item_id"] = .string("i-\(name.filter(\.isLetter))")
        item["media"]["title"] = .string(name)
        return item
    }

    private var order: [String] { tv.snapshot["queue"]["items"].array.compactMap { $0["media"]["title"].string } }

    func testTheQueue() async throws {
        tv.set("now_playing", to: nil)
        tv.setQueue([item("Coast by Rail"), item("Harbour Lights")])
        let app = try await start()
        app.go(to: "Queue")
        app.says(
            "Shared queue", "Living Room TV · 1 person", "Up next", "2 items", "VacuumTube · Alex’s Pixel · 18:32")
        app.press("Options for Coast by Rail")
        app.press("Move down")
        try await eventually("moved") { self.order == ["Harbour Lights", "Coast by Rail"] }
        app.press("Options for Coast by Rail")
        app.press("Move up")
        try await eventually("moved back") { self.order == ["Coast by Rail", "Harbour Lights"] }
        app.press("Who added what")
        app.says("Added by Alex’s Pixel")
        var queue = tv.snapshot["queue"]
        queue["revision"] = JSON(tv.revision + 1)
        tv.refuse(
            "POST /queue/move", "stale_revision", extra: ["queue": queue, "revision": queue["revision"]], times: 1)
        app.press("Options for Coast by Rail")
        app.press("Move down")
        app.says("The queue changed on the TV. Showing the latest order.")
        app.press("Options for Harbour Lights")
        app.press("Remove from queue")
        try await eventually("removed") { self.order == ["Coast by Rail"] }
        tv.setQueue([])
        app.says("Nothing queued. Share something and choose Add to queue.")
        app.press("Add a link")
        app.assertTitle("Send a link")
    }

    // MARK: The history

    func testTheHistory() async throws {
        let app = try await start()
        app.press("View all")
        app.assertTitle("Cast history")
        app.says(
            "Private session", "New casts won’t appear in history.", "Alpine Light",
            "Tap a title for options. Replay opens a preview before sending it to the TV.")
        app.flip("Private session")
        try await asked("PUT /session/private")
        app.press("Alpine Light")
        app.says("Replay opens a preview first. Remove deletes it from history on Living Room TV.")
        app.alerts.buttons["Replay"].tap()
        app.assertTitle("Preview")
        app.goBack(from: "Preview")
        app.press("Alpine Light")
        app.alerts.buttons["Cancel"].tap()
        app.press("Clear all")
        app.says(
            "Clear cast history?",
            "This removes every item in your history on Living Room TV. It can’t be undone.")
        app.alerts.buttons["Cancel"].tap()
        app.press("Alpine Light")
        app.alerts.buttons["Remove"].tap()
        try await asked("DELETE /history/*")
        app.says("Nothing yet. Things you cast appear here.")
    }

    func testClearingTheHistory() async throws {
        let app = try await start()
        app.press("View all")
        app.press("Clear all")
        app.alerts.buttons["Clear all"].tap()
        try await asked("DELETE /history")
        app.says("Nothing yet. Things you cast appear here.")
    }
}
