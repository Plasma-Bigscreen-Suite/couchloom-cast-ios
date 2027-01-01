import CouchloomCore
import Foundation
import Testing

@testable import CouchloomVoice

struct VoiceTurnMachineTests {
    private typealias Limit = VoiceTurnMachine.Limit

    // MARK: The button

    @Test func recordsAndConnectsFromThePressAndSendsTheFirstWordFirst() throws {
        var desk = TurnDesk()
        desk.on(.press)
        #expect(desk.effects == [.startMicrophone, .openSocket])
        #expect(desk.state.phase == .connecting)
        #expect(desk.state.isRecording)
        desk.on(.sound(Data(repeating: 1, count: 640)))
        desk.pass(100)
        desk.on(.release)
        desk.on(.sound(Data(repeating: 2, count: 640)))
        #expect(desk.said.isEmpty)
        desk.on(.socketOpen)
        #expect(desk.said == ["start"])
        #expect(desk.frames.isEmpty, "nothing before ready")
        try desk.hear("ready-listening")
        #expect(desk.state.phase == .listening)
        desk.on(.sound(Data(repeating: 3, count: 640)))
        #expect(desk.frames.map(\.first) == [1, 2, 3])
    }

    @Test func aPressBecomesAHoldAtFourHundredMilliseconds() throws {
        var desk = TurnDesk()
        desk.on(.press)
        desk.on(.socketOpen)
        desk.pass(399)
        #expect(desk.said.isEmpty)
        #expect(!desk.state.isHeld)
        desk.pass(1)
        #expect(desk.said == ["start"])
        #expect(desk.report.mode == .hold)
        #expect(desk.state.isHeld)

        var tap = TurnDesk()
        tap.on(.press)
        tap.pass(399)
        tap.on(.release)
        tap.pass(1000)
        #expect(tap.report.mode == .tap)
        #expect(!tap.state.isHeld)
        #expect(tap.state.isRecording, "a tap goes on listening")
    }

    /// The device was busy and its timer late: what counts is when the button went up.
    @Test func aLateReleaseIsAHoldEvenWhenTheTimerDidNotFire() {
        var machine = TurnDesk().machine
        _ = machine.handle(.press, at: .zero)
        _ = machine.handle(.release, at: .milliseconds(900))
        #expect(machine.report.mode == .hold)
        #expect(machine.deadline == .milliseconds(1100), "the end of the tail")
    }

    /// The finger was on the button for a moment, and the busy device said so late.
    @Test func aTapThatIsToldLateIsNoHold() throws {
        var desk = try TurnDesk.holdListening()
        #expect(desk.state.isHeld)
        desk.on(.tapped)
        #expect(!desk.state.isHeld)
        #expect(desk.report.mode == .tap)
        desk.speak(3000)
        #expect(desk.state.phase == .listening, "it goes on listening")
        #expect(desk.said == ["start"])
        // And ends like any other tap's.
        desk.on(.press)
        desk.on(.tapped)
        desk.pass(200)
        desk.on(.microphoneEnded(nil))
        #expect(desk.said == ["start", "audio_end"])
        desk.on(.tapped)
        #expect(desk.report.mode == .tap)
    }

    @Test func aTapThatIsToldBeforeTheTimerIsAskedIsToldToTheTV() throws {
        var machine = TurnDesk().machine
        _ = machine.handle(.press, at: .zero)
        _ = machine.handle(.socketOpen, at: .milliseconds(10))
        let effects = machine.handle(.tapped, at: .milliseconds(900))
        #expect(machine.report.mode == .tap)
        let messages = effects.compactMap { if case .send(.text(let text)) = $0 { text } else { nil } }
        #expect(try messages.map { try jsonObject($0)["mode"] as? String } == ["tap"])
    }

    @Test func aTapAfterTheEndOfAHoldChangesNothing() throws {
        var desk = try TurnDesk.holdListening()
        desk.on(.release)
        desk.on(.tapped)
        desk.pass(200)
        desk.on(.microphoneEnded(nil))
        #expect(desk.said == ["start", "audio_end"])
        #expect(desk.report.mode == .hold)
    }

    @Test func lettingGoKeepsTheLastSyllable() throws {
        var desk = try TurnDesk.holdListening()
        desk.speak(200)
        desk.on(.release)
        #expect(!desk.state.isHeld)
        #expect(desk.state.isRecording)
        desk.speak(180)
        desk.pass(20)
        #expect(!desk.state.isRecording)
        #expect(desk.effects.contains(.stopMicrophone))
        #expect(desk.said == ["start"], "the recorder still has something")
        desk.on(.sound(Data(repeating: 9, count: 10)))
        desk.on(.microphoneEnded(nil))
        #expect(desk.said == ["start", "audio_end"])
        #expect(desk.effects.last == .send(.text(#"{"type":"audio_end"}"#)))
        #expect(desk.frames.count == 20)
        #expect(desk.frames.last == Data(repeating: 9, count: 10) + Data(repeating: 0, count: 310))
        #expect(desk.state.phase == .processing)
        #expect(desk.state.mayBeCarriedOut)
    }

    @Test func aRecorderThatDoesNotFinishIsNotWaitedFor() throws {
        var desk = try TurnDesk.holdListening()
        desk.on(.release)
        desk.pass(200 + 499)
        #expect(desk.said == ["start"])
        desk.pass(1)
        #expect(desk.said == ["start", "audio_end"])
        desk.on(.sound(Data(repeating: 1, count: 640)))
        desk.on(.microphoneEnded(nil))
        #expect(desk.frames.isEmpty)
        #expect(desk.said == ["start", "audio_end"])
    }

    @Test func aSecondTapSendsWhatWasSaid() throws {
        var desk = try TurnDesk.tapListening()
        desk.speak(1000)
        desk.on(.press)
        desk.on(.release)
        desk.on(.press)
        desk.pass(200)
        desk.on(.microphoneEnded(nil))
        #expect(desk.said == ["start", "audio_end"])
        #expect(desk.count { $0 == .stopMicrophone } == 1)
        desk.on(.press)
        desk.on(.release)
        #expect(desk.said == ["start", "audio_end"], "once")
    }

    @Test func aPressDuringAHoldChangesNothing() throws {
        var desk = try TurnDesk.holdListening()
        let before = desk.effects
        desk.on(.press)
        #expect(desk.effects == before)
        #expect(desk.state.isHeld)
    }

    @Test(arguments: [true, false])
    func lettingGoBeforeTheTVIsReadyLosesNothing(_ hold: Bool) throws {
        var desk = TurnDesk()
        desk.on(.press)
        desk.speak(hold ? 600 : 100)
        desk.on(.release)
        if !hold { desk.on(.press) }
        desk.pass(200)
        desk.on(.microphoneEnded(nil))
        #expect(!desk.state.isRecording)
        #expect(desk.state.phase == .connecting)
        #expect(!desk.state.mayBeCarriedOut)
        desk.on(.socketOpen)
        desk.pass(1000)
        #expect(desk.said == ["start"])
        try desk.hear("ready-listening")
        #expect(desk.said == ["start", "audio_end"])
        #expect(desk.frames.count == (hold ? 30 : 5))
        #expect(desk.state.phase == .processing)
    }

    @Test func inputsThatMakeNoSenseChangeNothing() throws {
        var desk = TurnDesk()
        desk.on(.release)
        desk.on(.leftForeground)
        desk.on(.microphoneWithdrawn(.microphoneNotOptedIn))
        #expect(desk.effects.isEmpty)
        #expect(desk.state == VoiceTurnState())
        desk.on(.press)
        desk.on(.text(try VoiceRequestText("lights off")))
        #expect(!desk.report.isText, "the first input decides")
        var text = try TurnDesk.text()
        text.on(.press)
        text.on(.release)
        #expect(!text.effects.contains(.startMicrophone))
    }

    @Test func withoutTheSwitchNothingIsRecordedOrSent() {
        var desk = TurnDesk(optIn: false)
        desk.on(.press)
        #expect(desk.problem == VoiceProblem(.microphoneNotOptedIn))
        #expect(desk.count { $0 == .startMicrophone || $0 == .openSocket } == 0)
        #expect(desk.isFinished)
    }

    // MARK: Limits

    @Test func aTVThatIsNotReadyWithinTwoSecondsOfSpeechDidNotAnswer() {
        var desk = TurnDesk.tapped()
        desk.on(.socketOpen)
        desk.speak(2000)
        #expect(desk.problem == nil, "two seconds fit")
        desk.speak(20)
        #expect(desk.problem == VoiceProblem(.offline))
        #expect(desk.frames.isEmpty, "not half a sentence")
        #expect(desk.effects.contains(.stopMicrophone))
        #expect(desk.said == ["start", "cancel"])
    }

    @Test func aFullStartBufferGoesOutWhole() throws {
        var desk = TurnDesk.tapped()
        desk.on(.socketOpen)
        desk.speak(2000)
        try desk.hear("ready-listening")
        #expect(desk.frames.count == 100)
        #expect(desk.report.mostWaitingBytes == 64_000)
        #expect(desk.problem == nil)
    }

    @Test func aHoldEndsAtTheTVsLimit() throws {
        var desk = try TurnDesk.holdListening()
        desk.speak(29_980)
        #expect(desk.state.isRecording)
        desk.speak(20)
        #expect(!desk.state.isRecording)
        desk.on(.microphoneEnded(nil))
        #expect(desk.said == ["start", "audio_end"])
        #expect(desk.frames.count == 1500)
        desk.on(.release)
        desk.pass(500)
        #expect(desk.said == ["start", "audio_end"])
    }

    @Test func theLimitAlsoEndsATailThatRuns() throws {
        var desk = try TurnDesk.holdListening()
        desk.speak(29_900)
        desk.on(.release)
        desk.speak(100)
        #expect(!desk.state.isRecording)
    }

    @Test func aTapThatNobodyEndsStopsBeforeTheTVRefusesMore() throws {
        var desk = try TurnDesk.tapListening()
        desk.speak(73_000)
        #expect(!desk.state.isRecording)
        desk.on(.microphoneEnded(nil))
        #expect(desk.said == ["start", "audio_end"])
        #expect(desk.frames.count == 73_000 / 20)
    }

    @Test func noTVGetsMoreThanTheContractAllows() throws {
        var desk = TurnDesk()
        desk.on(.press)
        desk.on(.socketOpen)
        desk.pass(400)
        desk.on(.received(#"{"type":"ready","state":"listening","limits":{"listen_seconds":500,"hold_seconds":500}}"#))
        desk.speak(88_000)
        #expect(!desk.state.isRecording)
        #expect(desk.report.sentBytes == 88 * 32_000)
    }

    @Test func aShortLimitCountsWhatWasSaidBeforeReady() throws {
        var desk = TurnDesk()
        desk.on(.press)
        desk.on(.socketOpen)
        desk.speak(1500)
        desk.on(.received(#"{"type":"ready","state":"listening","limits":{"listen_seconds":1,"hold_seconds":1}}"#))
        #expect(!desk.state.isRecording)
        desk.on(.microphoneEnded(nil))
        #expect(desk.said == ["start", "audio_end"])
        #expect(desk.frames.count == 75, "nothing dropped")
    }

    @Test func speechThatCannotGetOutIsNotSentLate() throws {
        var desk = try TurnDesk.tapListening()
        desk.speak(3000, sent: false)
        #expect(desk.problem == nil)
        desk.speak(20, sent: false)
        #expect(desk.problem == VoiceProblem(.stalled))
        #expect(!desk.state.isRecording)
        #expect(desk.said == ["start"], "a cancel would wait behind the speech")
        #expect(desk.effects.contains(.closeSocket))
        #expect(desk.report.mostWaitingBytes == 96_640)
    }

    @Test func theLastPieceMayBeTheOneTooMuch() throws {
        var desk = try TurnDesk.tapListening()
        desk.speak(3000, sent: false)
        desk.on(.sound(Data(repeating: 1, count: 100)))
        desk.on(.press)
        desk.pass(200)
        desk.on(.microphoneEnded(nil))
        #expect(desk.problem == VoiceProblem(.stalled))
        #expect(desk.said == ["start"])
    }

    @Test func whatTheNetworkTookNoLongerWaits() throws {
        var desk = try TurnDesk.tapListening()
        desk.speak(2000, sent: false)
        desk.on(.sent(64_000))
        desk.speak(2900, sent: false)
        #expect(desk.problem == nil)
    }

    // MARK: What the TV says

    @Test func theTVEndsTheSpeechAndTheRecorderStopsAtOnce() throws {
        var desk = try TurnDesk.tapListening()
        desk.speak(100)
        desk.on(.sound(Data(repeating: 1, count: 100)))
        try desk.hear("transcript-partial")
        #expect(desk.state.transcript == "turn off the")
        #expect(!desk.state.transcriptIsFinal)
        desk.on(.received(#"{"type":"state","state":"listening"}"#))
        #expect(desk.state.phase == .listening)
        try desk.hear("state")
        #expect(desk.state.phase == .processing)
        #expect(!desk.state.isRecording)
        #expect(desk.state.level == 0)
        #expect(desk.state.mayBeCarriedOut)
        #expect(desk.effects.last == .stopMicrophone)
        desk.on(.sound(Data(repeating: 2, count: 640)))
        desk.on(.microphoneEnded(nil))
        desk.on(.press)
        #expect(desk.frames.count == 5, "what was not sent yet is dropped")
        #expect(desk.said == ["start"], "audio_end would come too late")
        try desk.hear("transcript-final")
        #expect(desk.state.transcriptIsFinal)
        desk.on(.received(#"{"type":"state","state":"executing"}"#))
        #expect(desk.state.phase == .executing)
        desk.on(.received(#"{"type":"state","state":"responding"}"#))
        #expect(desk.state.phase == .responding)
        try desk.hear("response")
        #expect(desk.state.response == "Turned off")
        desk.on(.received(#"{"type":"state","state":"listening"}"#))
        #expect(desk.state.phase == .responding, "never back to the microphone")
        #expect(desk.count { $0 == .startMicrophone } == 1)
    }

    /// The end of listening and the end of the speech cross: one of them is enough.
    @Test func theTVEndsTheSpeechWhileTheRecorderFinishes() throws {
        var desk = try TurnDesk.tapListening()
        desk.on(.press)
        desk.pass(200)
        try desk.hear("state")
        desk.on(.sound(Data(repeating: 2, count: 640)))
        desk.on(.microphoneEnded(nil))
        desk.pass(1000)
        #expect(desk.frames.isEmpty)
        #expect(desk.said == ["start"])
        #expect(desk.count { $0 == .stopMicrophone } == 1)
        #expect(desk.state.phase == .processing)
    }

    @Test func aTVThatIsReadyWithoutListeningGetsNoSound() {
        var desk = TurnDesk.tapped()
        desk.on(.socketOpen)
        desk.speak(100)
        desk.on(.received(#"{"type":"ready","state":"processing"}"#))
        #expect(desk.frames.isEmpty)
        #expect(!desk.state.isRecording)
        #expect(desk.state.phase == .processing)
    }

    @Test func whatThisAppDoesNotKnowIsIgnored() throws {
        var desk = TurnDesk.tapped()
        desk.on(.socketOpen)
        try desk.hear("state")
        #expect(desk.state.phase == .connecting, "nothing before ready")
        desk.on(.received(try voiceMessageWithUnknownKey("ready-listening")))
        let before = desk.effects
        desk.on(.received(#"{"type":"weather"}"#))
        desk.on(.received("nonsense"))
        try desk.hear("ready-listening")
        #expect(desk.effects == before)
        #expect(desk.state.phase == .listening)
        desk.on(.received(#"{"type":"state","state":"pondering"}"#))
        #expect(desk.state.phase == .processing, "whatever it is, it is not listening")
        #expect(!desk.state.isRecording)
    }

    @Test func aResultWithoutTextKeepsWhatCameBefore() throws {
        var desk = try TurnDesk.speechSent()
        try desk.hear("transcript-final")
        try desk.hear("response")
        desk.on(.received(#"{"type":"result","transcript":"","action":true}"#))
        #expect(
            desk.state.outcome
                == .answered(
                    VoiceAnswer(transcript: "turn off the hallway light", response: "Turned off", action: true)))
    }

    @Test(arguments: [("cancelled-tv", VoiceProblem.Code.stoppedOnTV), ("cancelled-permission", .notAllowed)])
    func theTVCancelsAndTheMessageSaysWhy(_ fixture: String, _ code: VoiceProblem.Code) throws {
        var early = try TurnDesk.tapListening()
        try early.hear(fixture)
        #expect(early.problem == VoiceProblem(code))
        #expect(early.said == ["start"], "the TV knows")
        early.on(.socketClosed(4401))
        #expect(early.problem == VoiceProblem(code), "the message wins over the close code")
        var late = try TurnDesk.speechSent()
        try late.hear(fixture)
        #expect(late.problem == VoiceProblem(code, mayHaveBeenCarriedOut: true))
    }

    @Test func aTurnTheTVCallsCancelledFromHereIsCancelled() throws {
        var early = try TurnDesk.tapListening()
        try early.hear("cancelled-client")
        #expect(early.state.outcome == .cancelled(mayHaveBeenCarriedOut: false))
        var late = try TurnDesk.speechSent()
        try late.hear("cancelled-client")
        #expect(late.state.outcome == .cancelled(mayHaveBeenCarriedOut: true))
    }

    @Test func theTVsErrorSaysWhetherSomethingMayHaveHappened() throws {
        var desk = try TurnDesk.speechSent()
        try desk.hear("error-no-speech")
        #expect(desk.problem == VoiceProblem(.noSpeech, message: "Nothing was heard"))
        desk = try TurnDesk.speechSent()
        try desk.hear("error-assist-gone")
        #expect(
            desk.problem
                == VoiceProblem(.assistantGone, mayHaveBeenCarriedOut: true, message: "The assistant stopped"))
    }

    // MARK: Cancelling

    @Test func cancellingIsImmediateAndNothingFollows() throws {
        var desk = try TurnDesk.tapListening()
        desk.speak(100)
        desk.on(.cancel)
        #expect(desk.state.outcome == .cancelled(mayHaveBeenCarriedOut: false))
        #expect(!desk.state.isRecording)
        #expect(desk.said == ["start", "cancel"])
        let states = desk.states.count
        desk.on(.sound(Data(repeating: 1, count: 640)))
        desk.on(.cancel)
        desk.on(.release)
        try desk.hear("result")
        #expect(desk.frames.count == 5)
        #expect(desk.said == ["start", "cancel"])
        #expect(desk.states.count == states)
        #expect(!desk.isFinished, "the TV has not let go yet")
        desk.on(.socketClosed(1000))
        #expect(desk.isFinished)
    }

    @Test func cancellingAfterTheSpeechCannotPromiseAnything() throws {
        var desk = try TurnDesk.speechSent()
        desk.on(.cancel)
        #expect(desk.state.outcome == .cancelled(mayHaveBeenCarriedOut: true))
        #expect(desk.said == ["start", "audio_end", "cancel"])
    }

    @Test func aTVThatDoesNotCloseIsNotWaitedFor() throws {
        var desk = try TurnDesk.speechSent()
        try desk.hear("result")
        desk.pass(1999)
        #expect(!desk.isFinished)
        #expect(!desk.effects.contains(.closeSocket))
        desk.pass(1)
        #expect(desk.isFinished)
        #expect(desk.effects.contains(.closeSocket))
        desk.on(.socketClosed(nil))
        #expect(desk.isFinished, "said once")
    }

    @Test func cancellingBeforeTheTVKnowsLeavesNoTrace() {
        var desk = TurnDesk()
        desk.on(.press)
        desk.on(.cancel)
        #expect(desk.said.isEmpty)
        #expect(desk.count { $0 == .closeSocket } == 1)
        // It opened all the same.
        desk.on(.socketOpen)
        #expect(desk.said.isEmpty)
        #expect(desk.count { $0 == .closeSocket } == 2)
        desk.on(.socketClosed(nil))
        #expect(desk.isFinished)

        var never = TurnDesk()
        never.on(.cancel)
        #expect(never.state.outcome == .cancelled(mayHaveBeenCarriedOut: false))
        #expect(never.isFinished)
    }

    // MARK: Leaving and consent

    @Test func leavingTheAppEndsTheSpeech() throws {
        var listening = try TurnDesk.tapListening()
        listening.on(.leftForeground)
        #expect(listening.state.outcome == .cancelled(mayHaveBeenCarriedOut: false))
        #expect(!listening.state.isRecording)
        #expect(listening.said == ["start", "cancel"])

        // Said, and waiting for the TV: it may not go out later, unseen.
        var waiting = TurnDesk.tapped()
        waiting.on(.press)
        waiting.pass(200)
        waiting.on(.microphoneEnded(nil))
        waiting.on(.leftForeground)
        #expect(waiting.state.outcome == .cancelled(mayHaveBeenCarriedOut: false))
        var typed = try TurnDesk.text()
        typed.on(.leftForeground)
        #expect(typed.state.outcome == .cancelled(mayHaveBeenCarriedOut: false))
    }

    @Test func aRequestThatIsOutRunsOn() throws {
        var speech = try TurnDesk.speechSent()
        speech.on(.leftForeground)
        speech.on(.microphoneWithdrawn(.microphoneNotPermitted))
        try speech.hear("ready-listening")
        #expect(speech.state.phase == .processing, "ready comes once")
        var typed = try TurnDesk.text()
        typed.on(.microphoneWithdrawn(.microphoneNotOptedIn))
        #expect(typed.state.phase == .connecting)
        typed.on(.socketOpen)
        typed.on(.leftForeground)
        #expect(typed.state.phase == .connecting)
    }

    @Test func takingBackTheConsentEndsTheSpeech() throws {
        var desk = try TurnDesk.holdListening()
        desk.on(.microphoneWithdrawn(.microphoneNotPermitted))
        #expect(desk.problem == VoiceProblem(.microphoneNotPermitted))
        #expect(desk.said == ["start", "cancel"])
        #expect(!desk.state.isRecording)
    }

    // MARK: The connection

    @Test func aLostConnectionWhileListeningMeansNothingWasAsked() throws {
        var desk = try TurnDesk.tapListening()
        desk.speak(100)
        desk.on(.socketClosed(nil))
        #expect(desk.problem == VoiceProblem(.connectionLost))
        #expect(desk.effects.contains(.stopMicrophone))
        #expect(desk.isFinished)
        desk.pass(300_000)
        #expect(desk.count { $0 == .openSocket } == 1)
        #expect(desk.said == ["start"], "never sent again")
    }

    @Test func aLostConnectionAfterTheSpeechMeansItMayHaveHappened() throws {
        var desk = try TurnDesk.speechSent()
        desk.on(.socketClosed(nil))
        #expect(desk.problem == VoiceProblem(.connectionLost, mayHaveBeenCarriedOut: true))
        #expect(desk.count { $0 == .openSocket } == 1)
        #expect(desk.said == ["start", "audio_end"])
    }

    @Test func aTypedRequestMayHaveHappenedOnceItLeft() throws {
        var before = try TurnDesk.text()
        before.on(.socketClosed(nil))
        #expect(before.problem == VoiceProblem(.connectionLost))
        var after = try TurnDesk.text()
        after.on(.socketOpen)
        #expect(after.state.mayBeCarriedOut)
        after.on(.socketClosed(nil))
        #expect(after.problem == VoiceProblem(.connectionLost, mayHaveBeenCarriedOut: true))
    }

    @Test func theCloseCodeSpeaksWhenNoMessageDid() throws {
        for (code, expected) in [(4401, VoiceProblem.Code.revoked), (4403, .notAllowed), (4409, .stalled)] {
            var desk = try TurnDesk.tapListening()
            desk.on(.socketClosed(code))
            #expect(desk.problem == VoiceProblem(expected))
        }
    }

    @Test func aRefusedSocketEndsTheTurn() {
        var desk = TurnDesk.tapped()
        desk.on(.socketFailed(TransportError.upgradeRefused(status: 429, retryAfter: 12)))
        #expect(desk.problem == VoiceProblem(.rateLimited, retryAfter: 12))
        #expect(!desk.state.isRecording)
        #expect(desk.said.isEmpty)
        #expect(desk.isFinished)
    }

    @Test func aDeadLinkIsNoticedWithinTenSeconds() throws {
        var desk = try TurnDesk.speechSent()
        #expect(desk.report.marks[.ready] == .milliseconds(100), "the last sign of life")
        #expect(desk.now == .milliseconds(400))
        desk.tvIsThere = false
        desk.pass(9_699)
        #expect(desk.count { $0 == .ping } == 1)
        #expect(desk.problem == nil)
        desk.pass(1)
        #expect(desk.problem == VoiceProblem(.connectionLost, mayHaveBeenCarriedOut: true))
        #expect(desk.said == ["start", "audio_end"], "no cancel: the request runs on")
        #expect(desk.effects.contains(.closeSocket))
        desk.on(.socketClosed(nil))
        #expect(desk.isFinished)
    }

    @Test func aLinkThatDiesWhileListeningMeansNothingWasAsked() throws {
        var desk = try TurnDesk.holdListening()
        desk.tvIsThere = false
        desk.speak(9_980)
        #expect(desk.problem == nil)
        desk.speak(20)
        #expect(desk.problem == VoiceProblem(.connectionLost))
        #expect(!desk.state.isRecording)
        #expect(desk.said == ["start"])
    }

    @Test func aTVThatAnswersIsWaitedForAndAskedAgain() throws {
        var desk = try TurnDesk.speechSent()
        desk.pass(60_000)
        #expect(desk.problem == nil)
        #expect(desk.count { $0 == .ping } == 12)
    }

    @Test func whateverTheTVSaysIsASignOfLife() throws {
        var desk = try TurnDesk.speechSent()
        desk.tvIsThere = false
        desk.pass(9_000)
        #expect(desk.count { $0 == .ping } == 1)
        try desk.hear("response")
        desk.pass(9_999)
        #expect(desk.count { $0 == .ping } == 2)
        #expect(desk.problem == nil)
        desk.on(.pong)
        desk.pass(9_999)
        #expect(desk.problem == nil)
        desk.pass(1)
        #expect(desk.problem == VoiceProblem(.connectionLost, mayHaveBeenCarriedOut: true))
    }

    /// iOS held the app; the answer waits to be read.
    @Test func anAppThatDidNotRunAsksAgain() throws {
        var machine = try TurnDesk.speechSent().machine
        #expect(machine.handle(.tick, at: .seconds(6)) == [.ping])
        #expect(machine.handle(.tick, at: .seconds(60)) == [.ping])
        #expect(machine.state.phase == .processing)
        _ = machine.handle(.tick, at: .seconds(65))
        #expect(machine.state.outcome == .failed(VoiceProblem(.connectionLost, mayHaveBeenCarriedOut: true)))
    }

    @Test func theTVIsAskedOnlyDuringTheTurn() throws {
        var early = try TurnDesk.text()
        early.on(.socketOpen)
        early.pass(9_000)
        #expect(!early.effects.contains(.ping), "not before ready")
        var over = try TurnDesk.speechSent()
        try over.hear("result")
        over.pass(60_000)
        #expect(!over.effects.contains(.ping))
    }

    // MARK: Waiting

    @Test func everyWaitHasAnEnd() throws {
        var open = try TurnDesk.text()
        open.pass(7_999)
        #expect(open.problem == nil)
        open.pass(1)
        #expect(open.problem == VoiceProblem(.offline))
        #expect(open.effects.contains(.closeSocket))

        var ready = try TurnDesk.text()
        ready.on(.socketOpen)
        ready.pass(9_999)
        #expect(ready.problem == nil)
        ready.pass(1)
        #expect(ready.problem == VoiceProblem(.timeout, mayHaveBeenCarriedOut: true), "the text left with start")
        #expect(ready.said == ["start", "cancel"])

        var spoken = TurnDesk.tapped()
        spoken.on(.socketOpen)
        spoken.on(.press)
        spoken.pass(200)
        spoken.on(.microphoneEnded(nil))
        spoken.pass(10_000)
        #expect(spoken.problem == VoiceProblem(.offline), "no sound was sent")

        var typed = try TurnDesk.text()
        typed.on(.socketOpen)
        try typed.hear("ready-processing")
        #expect(typed.state.phase == .processing)
        typed.pass(204_999)
        #expect(typed.problem == nil)
        typed.pass(1)
        #expect(typed.problem == VoiceProblem(.timeout, mayHaveBeenCarriedOut: true))

        var speech = try TurnDesk.speechSent()
        speech.pass(205_000)
        #expect(speech.problem == VoiceProblem(.timeout, mayHaveBeenCarriedOut: true))
        #expect(speech.said == ["start", "audio_end", "cancel"])
    }

    // MARK: The recorder

    @Test func theMicrophoneEndsByItself() throws {
        for (error, code) in [
            (MicrophoneError.interrupted, VoiceProblem.Code.microphoneInterrupted),
            (.notAuthorized, .microphoneNotPermitted), (nil, .microphoneInterrupted),
        ] {
            var desk = try TurnDesk.tapListening()
            desk.speak(100)
            desk.on(.microphoneEnded(error))
            #expect(desk.problem == VoiceProblem(code))
            #expect(desk.said == ["start", "cancel"], "half a sentence is not carried out")
        }
    }

    @Test func aRecorderThatGivesNothingIsBroken() throws {
        var desk = try TurnDesk.tapListening()
        desk.speak(100)
        desk.pass(1999)
        #expect(desk.problem == nil)
        desk.pass(1)
        #expect(desk.problem == VoiceProblem(.microphoneUnavailable))
    }

    @Test func theLevelIsTheSpeechAndGoesAwayWithIt() throws {
        var desk = try TurnDesk.tapListening()
        let loud = Data((0..<320).flatMap { _ in [0x00, 0x40] as [UInt8] })
        desk.on(.sound(loud))
        #expect(desk.state.level > 0.9)
        let shown = desk.states.count
        desk.pass(20)
        desk.on(.sound(Data(repeating: 0, count: 640)))
        #expect(desk.states.count == shown, "ten times a second is enough")
        desk.pass(80)
        desk.on(.sound(loud))
        desk.on(.cancel)
        #expect(desk.state.level == 0)
    }

    // MARK: The report

    @Test func oneLineSaysHowItWentAndNeverWhatWasSaid() throws {
        var desk = try TurnDesk.tapListening()
        desk.speak(100)
        desk.on(.press)
        desk.pass(200)
        desk.on(.microphoneEnded(nil))
        desk.pass(300)
        try desk.hear("transcript-final")
        try desk.hear("response")
        try desk.hear("result")
        let report = desk.report
        #expect(report.outcome == "answered")
        #expect(report.marks[.speechEnd] == .milliseconds(400))
        #expect(
            report.description
                == "tap to tv: answered, recording 0 ms, firstSound 120 ms, socketOpen 100 ms, ready 100 ms, "
                + "firstSoundSent 120 ms, speechEnd 400 ms, transcript 700 ms, response 700 ms, over 700 ms, "
                + "recorded 3200, sent 3200, at most 640 bytes waiting")

        var typed = try TurnDesk.text("secret")
        typed.on(.cancel)
        #expect(
            typed.report.description
                == "text to silent: cancelled, over 0 ms, recorded 0, sent 0, at most 0 bytes waiting")
        var press = TurnDesk()
        press.on(.press)
        press.on(.microphoneEnded(MicrophoneError.noInput))
        #expect(press.report.description.hasPrefix("press to tv: microphoneUnavailable, over 0 ms"))
    }
}
