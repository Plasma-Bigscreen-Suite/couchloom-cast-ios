import CouchloomClient
import CouchloomProtocol
import CouchloomTestSupport
import Foundation
import Testing

@testable import CouchloomFeatures
@testable import CouchloomUI

private func players(_ change: (inout JSON) -> Void = { _ in }) throws -> PlayerChoice {
    var player: JSON = ["id": "stremio", "name": "Stremio TV", "verified": true, "default": false, "note": nil]
    change(&player)
    return try JSONDecoder().decode(PlayerChoice.self, from: player.data)
}

@Suite struct CastWordsTests {
    private func words(_ stage: CastStage, _ detail: CastDetail? = nil, player: String = "the TV app") -> CastWords {
        CastWords(stage: stage, detail: detail, tv: "Living Room TV", player: player)
    }

    @Test func everyStageSaysSomethingElse() {
        #expect(Set(CastStage.allCases.map { words($0).headline }).count == CastStage.allCases.count)
    }

    /// Success is said only for what the TV has confirmed.
    @Test func onlyWhatTheTVConfirmedSoundsLikeSuccess() {
        #expect(words(.sending).headline == "Sending to Living Room TV…")
        #expect(words(.opening, player: "VacuumTube").headline == "Opening in VacuumTube…")
        #expect(words(.playing, player: "VacuumTube").headline == "Playing in VacuumTube.")
        for stage in CastStage.allCases {
            #expect(words(stage).isCaution == (!stage.isPending && !stage.isSuccess), "\(stage)")
        }
    }

    @Test func theHeadlineFollowsTheDetail() {
        let choose = CastDetail(code: "choose_match", message: "")
        #expect(words(.awaitingApproval, choose).headline == "Choose the right title on the TV.")
        #expect(words(.awaitingApproval).headline == "Waiting for approval on the TV.")
        let search = CastDetail(code: "shown", message: "", shown: .search)
        #expect(words(.ready, search, player: "Couchside").headline == "Searching in Couchside.")
        #expect(words(.ready, search).note == "Pick the right result on the TV.")
        let app = CastDetail(code: "shown", message: "", shown: .app)
        #expect(words(.ready, app, player: "Couchside").headline == "Opened Couchside.")
        #expect(words(.ready, player: "Couchside").headline == "Opened in Couchside.")
        #expect(words(.ready).note == nil)
    }

    @Test func theNoteIsTheTVsOwnWhenThereIsOne() {
        let said = CastDetail(code: "failed", message: "The file is broken.")
        #expect(words(.failed, said).note == "The file is broken.")
        #expect(words(.failed).note == "The TV app couldn’t open this.")
        #expect(words(.queued, said).note == "The file is broken.")
        #expect(words(.queued).note == "It will play when its turn comes.")
        let partial = CastDetail(
            code: "partial", message: "", partial: .init(code: "app", message: "The app did not open.", retry: "show"))
        #expect(words(.partial, partial).note == "The app did not open.")
        let silent = CastDetail(code: "partial", message: "", partial: .init(code: "app", message: ""))
        #expect(words(.partial, silent).note == "It is playing, but the TV app could not open.")
        for stage in [CastStage.checking, .awaitingApproval, .searching, .notReceived, .unconfirmed] {
            #expect(words(stage).note != nil, "\(stage)")
        }
        #expect(words(.playing).note == nil)
    }
}

@Suite struct PreviewWordsTests {
    @Test func whereSomethingComesFrom() {
        let video = Media(type: .youtubeVideo, title: "Alpine Light", subtitle: "Nature · 2025", source: "YouTube")
        #expect(PreviewWords.line(video, "VacuumTube") == "YouTube · Nature")
        #expect(PreviewWords.label(video) == "Alpine Light")
        let search = Media(
            type: .musicSearch, ref: ["query": .string("June Vale")], title: "Violet Hour", subtitle: "June Vale",
            source: "Spotify")
        #expect(PreviewWords.line(search, "Couchside") == "Search in Couchside · Spotify")
        #expect(PreviewWords.source(search, nil) == "Search · Spotify")
        #expect(PreviewWords.label(search) == "June Vale")
        #expect(PreviewWords.label(Media(type: .file)) == "Untitled")
    }

    @Test func whatAnAppIs() throws {
        #expect(PreviewWords.about(try players()) == "Plays on the TV")
        #expect(PreviewWords.about(try players { $0["default"] = true }) == "Current default")
        #expect(
            PreviewWords.about(try players { $0["verified"] = false })
                == "Opens the page; playback isn’t confirmed")
        #expect(PreviewWords.about(try players { $0["note"] = "Said by the TV" }) == "Said by the TV")
        let problems = [
            "uncontrollable": "Stremio TV is installed but cannot be controlled.",
            "unreachable": "Stremio TV isn’t answering right now.",
            "missing": "Stremio TV isn’t installed on this TV.",
        ]
        for (state, sentence) in problems {
            #expect(PreviewWords.about(try players { $0["availability"] = .string(state) }) == sentence)
        }
        #expect(PreviewWords.problem(try players { $0["availability"] = "ready" }) == nil)
    }

    @Test func whatAChoiceIsKeptFor() {
        #expect(PreviewWords.kind(Media(type: .movie, source: "Stremio TV")) == "Stremio TV")
        #expect(PreviewWords.kind(Media(type: .youtubeVideo)) == "youtube video")
    }
}

@Suite struct PlaybackWordsTests {
    @Test func everyStatus() {
        let all: [(CastStatus, String)] = [
            (.playing, "Now playing"), (.paused, "Paused"), (.ready, "Ready"), (.opening, "Opening…"),
            (.queued, "Queued"), (.awaitingApproval, "Waiting for the TV"), (.ended, "Ended"),
            (.declined, "Declined on the TV"), (.expired, "Expired"), (.canceled, "Canceled"),
            (.failed, "Couldn’t play"), (CastStatus(rawValue: "new"), "new"),
        ]
        for (status, words) in all { #expect(PlaybackWords.status(status) == words) }
    }

    @Test func linesAndCounts() {
        #expect(PlaybackWords.line("VacuumTube", nil, "", "Ada") == "VacuumTube · Ada")
        #expect(PlaybackWords.count(1, "person", "people") == "1 person")
        #expect(PlaybackWords.count(0, "person", "people") == "0 people")
    }
}

@Suite struct TimeTextTests {
    @Test func secondsAsPeopleReadThem() {
        #expect(TimeText.of(734) == "12:14")
        #expect(TimeText.of(3723.9) == "1:02:03")
        #expect(TimeText.of(0) == "0:00")
        for none in [Double?.none, -1, .nan, .infinity] { #expect(TimeText.of(none) == "--:--") }
    }
}

@Suite struct HistoryDayTests {
    private func row(_ id: String, _ at: String, title: JSON = "Alpine Light") throws -> HistoryRow {
        var row = JSON.fixture("responses/history.json")["items"][0]
        row["history_id"] = .string(id)
        row["at"] = .string(at)
        row["title"] = title
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(HistoryRow.self, from: row.data)
    }

    @Test func theLatestDayAndTheLatestCastComeFirst() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let rows = [
            try row("a", "2026-12-20T08:00:00Z"), try row("b", "2026-12-21T08:00:00Z"),
            try row("c", "2026-12-21T09:00:00Z"),
        ]
        let days = HistoryDay.days(of: rows, in: calendar)
        #expect(days.map { $0.rows.map(\.historyID) } == [["c", "b"], ["a"]])
        #expect(days[0].id == days[0].day)
        #expect(HistoryDay.days(of: []).isEmpty)
    }

    @Test func daysHaveNamesWhileTheyAreNear() throws {
        let now = Date()
        #expect(HistoryWords.day(now) == "Today")
        #expect(HistoryWords.shortDay(now - 86_400) == "Yesterday")
        let old = Date(timeIntervalSince1970: 1_766_000_000)
        #expect(HistoryWords.day(old).contains("17") || HistoryWords.day(old).contains("18"))
        #expect(HistoryWords.shortDay(old).count < HistoryWords.day(old).count)
        #expect(!HistoryWords.time(old).isEmpty)
        #expect(HistoryWords.title(try row("a", "2026-12-20T08:00:00Z", title: nil)) == "Cast")
    }
}
