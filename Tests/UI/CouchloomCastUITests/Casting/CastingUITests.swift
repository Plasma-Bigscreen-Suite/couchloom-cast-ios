import CouchloomTestSupport
import XCTest

/// Home, sending something, and what the TV says became of it.
final class CastingUITests: ReceiverUITestCase {
    func testHome() async throws {
        let app = try await start()
        app.assertSays(
            "Living Room TV", "Now playing", "Alpine Light", "VacuumTube · Alex’s Pixel", "Send to TV", "Photos",
            "File", "Recent casts", "Casts appear here when history is on for this TV.")
        app.tap(button: "Pause")
        app.assertSays("Paused")
        XCTAssertEqual(body("POST /control")["action"], "pause")
        app.tap(button: "Living Room TV")
        app.assertTitle("Choose a TV")
        app.close()
        // The card opens the remote for a video.
        app.tap(button: "Alpine Light")
        app.assertTitle("Remote")
        app.go(to: "Home")
        tv.set("now_playing", to: nil)
        app.assertSays(
            "Nothing on the TV yet", "Share a link from any app, or pick photos or a file below.", "Alpine Light")
        app.tap(button: "Replay Alpine Light")
        app.assertTitle("Preview")
        XCTAssertEqual(body("POST /resolve")["input"]["kind"], "history")
        app.goBack(from: "Preview")
        tv.hideFromPhone()
        app.assertSays("Private", "Someone is using the TV in a private session.")
        app.tap(button: "View all")
        app.assertTitle("Cast history")
    }

    func testALinkGoesIntoTheQueue() async throws {
        let app = try await start()
        app.tap(button: "Link")
        app.assertTitle("Send a link")
        app.assertSays(
            "Paste a video, song, movie or public stream. You’ll see where it will open before you cast.",
            "Previewing never starts playback. Private pages may need a sign-in on the TV.")
        let field = app.field("Link")
        field.tap()
        field.typeText("nothing")
        app.tap(button: "Preview on phone")
        app.assertSays("That doesn’t look like a web link.")
        app.tap(button: "Clear")
        field.tap()
        field.typeText("https://youtu.be/ALPINELIGHT\n")
        app.assertTitle("Preview")
        app.assertSays(
            "Alpine Light", "YouTube · Nature documentary", "45:07", "Cast to", "Open with", "Start at 12:14",
            "Time included in the link")
        XCTAssertTrue(app.button("Ask on TV").exists)
        app.flip("Start at 12:14")
        app.tap(button: "Add to queue")
        app.assertSays("Shared queue", "2 items")
        app.assertTitle("Queue")
        XCTAssertEqual(body("POST /commands")["start_time"], .null)
    }

    func testOfSeveralLinksOneIsChosen() async throws {
        let app = try await start()
        preview(app, "https://a.example/1 https://b.example/2")
        app.assertTitle("Choose a link")
        app.assertSays("The shared text has 2 links.")
        app.tap(button: "https://b.example/2")
        app.assertTitle("Preview")
        XCTAssertEqual(body("POST /resolve")["input"]["url"], "https://b.example/2")
    }

    func testAskingAtTheTV() async throws {
        let app = try await start()
        preview(app)
        app.tap(button: "Ask on TV")
        app.assertTitle("Cast to Living Room TV")
        app.assertSays(
            "Waiting for approval on the TV.", "Someone at the TV can play this now, queue it or decline.")
        XCTAssertTrue(app.button("Add to queue instead").exists)
        app.tap(button: "Cancel request")
        app.assertSays("Canceled on Living Room TV.")
        app.tap(button: "Done")
        app.assertTitle("Home")
    }

    func testAnotherAppOpensIt() async throws {
        tv.permit(["interrupt": "play_now"])
        var answer = JSON.fixture("responses/resolve.json")
        var candidate = answer["candidates"][0]
        let player = candidate["players"][0]
        candidate["players"] = [
            player, player.merging(["id": "browser", "name": "Web browser", "verified": false, "default": false]),
        ]
        candidate["actions"] = ["play_now", "queue"]
        answer["candidates"] = [candidate]
        tv.resolve(to: answer)
        let app = try await start()
        preview(app)
        app.tap(button: "Open with")
        app.assertTitle("Open with")
        app.assertSays(
            "Available on this TV", "Current default", "Opens the page; playback isn’t confirmed",
            "Always use this app", "For YouTube on Living Room TV",
            "Only compatible apps installed on this TV are shown.")
        app.tap(button: "Web browser")
        app.tap(button: "Use Web browser")
        app.assertSays("Web browser")
        app.tap(button: "Play now")
        try await asked("POST /commands")
        app.assertTitle("Home")
        app.assertSays("Now playing")
        XCTAssertEqual(body("POST /commands")["player"], "browser")
    }

    func testAFilmIsReadyInItsApp() async throws {
        tv.permit(["interrupt": "play_now"])
        tv.resolve(to: "resolve-matched.json")
        tv.startCasts(as: "ready")
        let app = try await start()
        preview(app)
        app.tap(button: "Play now")
        app.assertTitle("Movie details")
        app.assertSays("Ready in Stremio TV", "Choose a source on Living Room TV to start the movie.")
        app.tap(button: "Choose another match")
        app.assertSays("Choose the match on the TV, or share the link again.")
        app.tap(button: "Open remote")
        app.assertTitle("Remote")
        app.go(to: "Home")
        // The card opens the same page, for as long as it does not play.
        app.tap(button: "Alpine Light")
        app.assertTitle("Movie details")
        app.tap(button: "Open remote")
        app.assertTitle("Remote")
    }

    func testTheTVOffersSomethingElse() async throws {
        tv.permit(["interrupt": "play_now"])
        tv.resolve(to: "resolve-choices.json")
        let app = try await start()
        preview(app)
        app.assertSays(
            "Stremio TV has no exact match for Alpine Light (2025)",
            "Nothing was sent. Choose what to open on Living Room TV.", "Choose one", "Alpine Light Stories",
            "Matched by title only; check it is the right one")
        app.tap(button: "Alpine Light Stories")
        XCTAssertTrue(app.button("Play now").waitForExistence(timeout: 20))
    }

    func testASearchOpens() async throws {
        tv.permit(["interrupt": "play_now"])
        tv.resolve(to: "resolve-music-search.json")
        tv.startCasts(as: "opening")
        let app = try await start()
        preview(app)
        app.assertSays("June Vale Violet Hour", "Search in Couchside · Spotify", "Or choose another")
        app.tap(button: "Open search")
        app.assertSays("Opening in Couchside…")
        tv.report(tv.commandIDs[0], "failed")
        app.assertSays("Couldn’t open on Living Room TV", "Couchside couldn’t open this.")
        app.tap(button: "Done")
        app.assertTitle("Home")
    }

    func testWhatCannotBeCast() async throws {
        var answer = JSON.fixture("responses/resolve-choices.json")
        answer["candidates"] = []
        tv.resolve(to: answer)
        let app = try await start()
        preview(app)
        app.assertSays(
            "Stremio TV has no exact match for Alpine Light (2025)",
            "Nothing was sent. What’s playing on Living Room TV keeps playing.")
        app.goBack(from: "Preview")
        tv.cut("POST /resolve", times: .max)
        app.tap(button: "Preview on phone")
        app.assertSays("Couldn’t reach Living Room TV.")
        tv.clearFaults()
        tv.resolve(to: "resolve.json")
        app.tap(button: "Try again")
        XCTAssertTrue(app.button("Ask on TV").waitForExistence(timeout: 20))
    }

    func testAlbumsOfTheTV() async throws {
        let app = try await start()
        app.tap(button: "Photos")
        app.assertTitle("Photos and files")
        app.assertSays(
            "From this phone", "Photos. Only what you pick is shared.", "From Immich on the TV",
            "Albums the TV can show. Nothing is uploaded.")
        app.tap(button: "From Immich on the TV")
        app.assertTitle("Photos")
        app.assertSays("Immich on your TV", "9 items", "Red bicycle")
        app.tap(button: "Italian summer")
        app.assertTitle("Italian summer")
        app.assertSays("Immich · 4 items", "Display only", "Choose photos to show", "Only for the whole album")
        app.tap(button: "Photo 2 of 4")
        app.tap(button: "Ask to show 1 photo on TV")
        app.assertTitle("Preview")
        XCTAssertEqual(body("POST /resolve")["input"]["asset_ids"], ["a-italian-02"])
        app.goBack(from: "Preview")
        app.tap(button: "From Immich on the TV")
        app.tap(button: "Italian summer")
        app.tap(button: "Show the whole album as a slideshow")
        app.assertTitle("Preview")
        XCTAssertEqual(body("POST /resolve")["input"]["album_id"], "al-italian-summer")
        app.goBack(from: "Preview")
        app.tap(button: "From Immich on the TV")
        app.assertTitle("Photos")
        app.close()
        app.assertTitle("Photos and files")
    }
}
