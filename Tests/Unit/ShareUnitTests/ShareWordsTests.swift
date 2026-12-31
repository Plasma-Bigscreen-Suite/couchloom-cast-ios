@testable import CouchloomClient
import CouchloomProtocol
import CouchloomShare
import Testing

@testable import CouchloomFeatures

/// What the share sheet and Send a file say, state by state.
@MainActor @Suite struct ShareWordsTests {
    private let command = CastCommand(tvID: "tv", previewID: "p", action: .playNow)

    private func words(_ step: QuickShareModel.Step, _ outgoing: OutgoingCommand? = nil) -> QuickShareWords {
        QuickShareWords(step, outgoing, tv: "Den TV", player: "Stremio TV", title: "Alpine Light")
    }

    /// The words for a cast the TV says this about.
    private func said(_ status: CastStatus, _ detail: CastDetail? = nil, player: String? = "Stremio TV")
        -> QuickShareWords
    {
        var outgoing = OutgoingCommand(command: command)
        outgoing.answered(CommandResult(commandID: command.commandID, status: status, revision: 1, detail: detail))
        return QuickShareWords(.casting, outgoing, tv: "Den TV", player: player, title: nil)
    }

    private func check(
        _ words: QuickShareWords, _ look: QuickShareWords.Look, _ heading: String, _ note: String?,
        _ actions: [QuickShareWords.Action], sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(words.look == look, sourceLocation: sourceLocation)
        #expect(words.heading == heading, sourceLocation: sourceLocation)
        #expect(words.note == note, sourceLocation: sourceLocation)
        #expect(words.actions == actions, sourceLocation: sourceLocation)
        #expect(words.closesByItself == (look == .success), sourceLocation: sourceLocation)
    }

    @Test func beforeItIsSent() {
        check(words(.connecting), .working, "Connecting to Den TV…", nil, [.cancel])
        check(words(.resolving), .working, "Checking where this opens…", "On Den TV", [.cancel])
        check(
            words(.offline), .caution, "Den TV didn’t answer",
            "Nothing was sent. Check that the TV is on and on the same network.", [.again, .change])
        check(words(.trouble("Why.")), .caution, "Nothing was sent", "Why.", [.again, .close])
        check(words(.blocked("Why.")), .caution, "Can’t open this on Den TV", "Why.", [.change, .done])
        #expect(words(.connecting).title == "Alpine Light")
    }

    @Test func takenBack() {
        check(words(.undoing), .working, "Undoing…", "On Den TV", [])
        check(
            words(.undone(stopped: false)), .success, "Canceled on Den TV", "Nothing plays from this share.", [.done])
        check(words(.undone(stopped: true)), .success, "Stopped on Den TV", "Playback stopped.", [.done])
        check(
            words(.cannotUndo), .caution, "Can’t undo this one",
            "It’s already open or opening on Den TV. Use the remote to go back.", [.remote, .done])
    }

    @Test func onItsWay() {
        check(words(.casting), .working, "Sending to Den TV…", nil, [.undo])
        var lost = OutgoingCommand(command: command)
        check(words(.casting, lost), .working, "Sending to Den TV…", nil, [.undo])
        lost.failed(.unreachable)
        check(
            words(.casting, lost), .working, "Checking with Den TV…",
            "It may already be there, so it isn’t sent again.", [.close])
        lost.lookupFailed(.refused(Refusal(code: .notFound, status: 404)))
        check(
            words(.casting, lost), .caution, "Den TV doesn’t have this cast",
            "It probably never arrived. You can send it again: the TV won’t open it twice.", [.again, .change])
        lost.givenUp()
        check(
            words(.casting, lost), .caution, "Den TV hasn’t confirmed this",
            "Look at the TV before you send it again: it may have opened.", [.remote, .done])
    }

    @Test func whileTheTVOpensIt() {
        let sent: [QuickShareWords.Action] = [.undo, .change]
        check(said(.awaitingApproval), .working, "Waiting for approval on the TV.", "On Den TV", sent)
        check(
            said(.awaitingApproval, CastDetail(code: "choose_match", message: "")), .working,
            "Choose the right title on the TV.", "On Den TV", sent)
        func opening(_ phase: CastPhase) -> QuickShareWords {
            said(.opening, CastDetail(code: "opening_app", message: "", phase: phase))
        }
        check(opening(.resolving), .working, "Finding it on Den TV…", nil, sent)
        check(said(.opening), .working, "Opening in Stremio TV…", "On Den TV", sent)
        check(said(.opening, player: nil), .working, "Opening in the TV app…", "On Den TV", sent)
        check(
            opening(.searching), .working, "Searching in Stremio TV…", "Pick the right result on the TV.", sent)
    }

    @Test func itWorked() {
        let sent: [QuickShareWords.Action] = [.undo, .change]
        check(said(.queued), .success, "Added to the queue on Den TV.", nil, sent)
        check(
            said(.queued, CastDetail(code: "tv_off", message: "The TV is off.")), .success,
            "Added to the queue on Den TV.", "The TV is off.", sent)
        check(said(.playing), .success, "Playing in Stremio TV.", "On Den TV", sent)
        check(said(.paused), .success, "Paused in Stremio TV.", "On Den TV", sent)
        func shown(_ thing: ShownThing) -> QuickShareWords {
            said(.ready, CastDetail(code: "shown", message: "", shown: thing))
        }
        check(shown(.item), .success, "Opened in Stremio TV.", "On Den TV", sent)
        check(shown(.app), .success, "Opened Stremio TV.", "On Den TV", sent)
        check(shown(.search), .success, "Searching in Stremio TV.", "Pick the right result on the TV.", sent)
    }

    @Test func onlyPartOfItWorked() {
        func partly(_ message: String, retry: String?) -> CastDetail {
            CastDetail(code: "x", message: "", partial: .init(code: "x", message: message, retry: retry))
        }
        check(
            said(.playing, partly("It plays without its page.", retry: "show")), .caution, "Partly opened on Den TV",
            "It plays without its page.", [.show, .done])
        let words = said(.playing, partly("", retry: nil), player: nil)
        check(
            words, .caution, "Partly opened on Den TV", "It is playing, but the TV app could not open.",
            [.remote, .done])
        var outgoing = OutgoingCommand(command: command)
        outgoing.answered(
            CommandResult(
                commandID: command.commandID, status: .playing, revision: 1, detail: partly("Part.", retry: "show")))
        func after(isShowing: Bool, showFailed: Bool) -> QuickShareWords {
            QuickShareWords(
                .casting, outgoing, tv: "Den TV", player: nil, title: nil, isShowing: isShowing,
                showFailed: showFailed)
        }
        check(
            after(isShowing: true, showFailed: false), .working, "Partly opened on Den TV", "Asking Den TV again…", [])
        check(
            after(isShowing: false, showFailed: true), .caution, "Partly opened on Den TV",
            "The TV app still could not open. What plays goes on.", [.show, .done])
    }

    @Test func itIsOver() {
        check(said(.ended), .neutral, "Finished on Den TV.", nil, [.done])
        check(said(.declined), .neutral, "Declined on Den TV.", nil, [.done])
        check(said(.expired), .neutral, "Nobody answered on Den TV in time.", nil, [.done])
        check(said(.canceled), .neutral, "Canceled on Den TV.", nil, [.done])
        check(said(.failed), .caution, "Couldn’t open on Den TV", "Stremio TV couldn’t open this.", [.change, .done])
        var refused = OutgoingCommand(command: command)
        refused.failed(.refused(Refusal(code: .expired, message: "The preview has expired", status: 410)))
        check(
            words(.casting, refused), .caution, "Couldn’t open on Den TV", "The preview has expired",
            [.change, .done])
    }

    // MARK: Files

    @Test func aboutAFile() {
        #expect(SendFilesWords.about("image/heic", size: 2_400_000) == "Photo  ·  2 MB")
        #expect(SendFilesWords.about("video/mp4", size: 1_288_490_189) == "Video  ·  1.2 GB")
        #expect(SendFilesWords.about("audio/mpeg", size: 2048) == "Audio  ·  2 KB")
        #expect(SendFilesWords.about(nil, size: 12) == "File  ·  12 B")
        #expect(SendFilesWords.about("application/pdf", size: nil) == "File  ·  Unknown size")
    }

    @Test func theStagesOfATransfer() {
        let stages: [SendFilesModel.Stage] = [.preparing, .sending(0.5), .checking, .ready, .failed(""), .canceled]
        #expect(
            stages.map(SendFilesWords.label) == [
                "Preparing", "Sending to TV", "The TV is checking the file", "Ready on the TV", "Not sent", "Canceled",
            ])
        #expect(SendFilesWords.percent(0.409) == "40%")
    }

    @Test func whyAFileDidNotArrive() {
        func refused(_ code: ErrorCode, _ message: String = "") -> ReceiverError {
            .refused(Refusal(code: code, message: message, status: 400))
        }
        let cases: [(SendFailure, Double, String)] = [
            (.unreadable, 0, "That app shared a file Couchloom Cast isn’t allowed to read."),
            (.upload(.empty), 0, "This file is empty."),
            (.upload(.sourceUnavailable), 0, "The file is no longer available on this phone."),
            (.upload(.sourceUnavailable), 0.5, "The file changed or was removed while sending."),
            (.upload(.rejected), 1, "The TV couldn’t play this file."),
            (.upload(.receiver(refused(.tooLarge))), 0, "The TV doesn’t have enough space for this file."),
            (.upload(.receiver(refused(.unavailable))), 0, "The TV is low on space or busy. Try again later."),
            (.upload(.receiver(refused(.forbidden))), 0, "This phone can’t send files to this TV."),
            (.upload(.receiver(refused(.conflict, "Offset 3 expected"))), 0.5, "Offset 3 expected"),
            (.upload(.receiver(.unreachable)), 0, "Couldn’t reach the TV."),
            (.upload(.receiver(.unreachable)), 0.416, "The connection dropped at 41%."),
            (.upload(.receiver(.timedOut)), 1, "The TV is still checking the file. Try again."),
        ]
        for (failure, sent, sentence) in cases {
            #expect(SendFilesWords.failure(failure, sent: sent) == sentence)
        }
    }

    // MARK: Link or files

    @Test func theChoice() {
        func files(_ kinds: SharedFile.Kind...) -> String { ShareChoice(files: kinds).files }
        #expect(files(.photo) == "Send the picture")
        #expect(files(.photo, .photo, .photo) == "Send the 3 pictures")
        #expect(files(.video) == "Send the video")
        #expect(files(.audio) == "Send the file")
        #expect(files(.photo, .video) == "Send the 2 files")
        #expect(ShareChoice(files: [.photo]).text == "This share has a link and a file.")
        #expect(ShareChoice(files: [.photo, .photo]).text == "This share has a link and files.")
    }
}
