import CouchloomCore
import CouchloomTestSupport
import Foundation
import Testing

import CouchloomVoice

/// `VoiceTurn` between a microphone, a socket and a clock that do what the test says.
struct VoiceTurnTests {
    private let clock = ManualClock()
    private let tv = FakeTV()
    private let ready = #"{"type":"ready","state":"listening","limits":{"listen_seconds":15,"hold_seconds":30}}"#
    private let result = #"{"type":"result","transcript":"lights off","response":"Done","action":true}"#

    private func turn(_ microphone: FakeMicrophone, optIn: Bool = true, after last: VoiceTurn? = nil) -> VoiceTurn {
        VoiceTurn(
            transport: tv, microphone: microphone, options: .init(microphoneOptIn: optIn), after: last, clock: clock)
    }

    /// Pressed, released at once and accepted by the TV.
    private func listening(_ microphone: FakeMicrophone, after last: VoiceTurn? = nil) async throws -> VoiceTurn {
        let sockets = tv.sockets.count
        let turn = turn(microphone, after: last)
        turn.press()
        turn.release()
        try await until("start") { tv.sockets.count > sockets && tv.sockets[sockets].said == ["start"] }
        tv.sockets[sockets].say(.text(ready))
        try await until("listening") { turn.state.phase == .listening && microphone.isOn }
        return turn
    }

    private func sound(_ frames: Int) -> Data { Data((0..<(frames * 640)).map { UInt8($0 % 249) }) }

    @Test func oneTurnFromThePressToTheAnswer() async throws {
        let microphone = FakeMicrophone(last: Data([5, 6]))
        let turn = turn(microphone)
        #expect(turn.state.phase == .idle)
        microphone.hear(sound(3))
        turn.press()
        #expect(turn.state.phase == .connecting, "a button shows it at once")
        #expect(turn.state.isRecording)
        clock.pass(400)
        try await until("a hold") { turn.state.isHeld }
        try await until("start") { tv.sockets.first?.said == ["start"] }
        #expect(tv.asked == ["/api/v1/assist/session"])
        let socket = tv.sockets[0]
        socket.say(.binary(Data([1])))
        socket.say(.text(ready))
        try await until("the start buffer") { socket.sound == sound(3) }

        turn.release()
        clock.pass(200)
        try await until("the end") { socket.said == ["start", "audio_end"] }
        #expect(socket.sound == sound(3) + [5, 6] + Data(repeating: 0, count: 318), "what it had left counts")
        #expect(turn.state.mayBeCarriedOut)
        socket.say(.text(result))
        var states: [VoiceTurnState] = []
        for await state in turn.states { states.append(state) }
        #expect(
            states.last?.outcome == .answered(VoiceAnswer(transcript: "lights off", response: "Done", action: true)))
        #expect(states.first?.phase == .connecting)
        socket.hangUp(1000)
        let report = await turn.finished()
        #expect(report.mode == .hold)
        #expect(report.outcome == "answered")
        #expect(report.sentBytes == 3 * 640 + 320)
        #expect(await turn.finished() == report)
        #expect(microphone.log == ["start", "stop"])
    }

    @Test func aTypedRequestNeedsNoMicrophone() async throws {
        let microphone = FakeMicrophone(.denied)
        let turn = turn(microphone, optIn: false)
        turn.send(try VoiceRequestText("lights off"))
        try await until("start") { tv.sockets.first?.said == ["start"] }
        tv.sockets[0].say(.text(result))
        tv.sockets[0].hangUp(1000)
        #expect(await turn.finished().isText)
        #expect(microphone.log.isEmpty)
    }

    // MARK: The microphone

    @Test func withoutTheSystemsPermissionNothingIsRecorded() async throws {
        for answer in [MicrophoneAuthorization.denied, .undetermined] {
            let microphone = FakeMicrophone(answer)
            let turn = turn(microphone)
            turn.press()
            try await until("the end") { turn.state.outcome != nil }
            #expect(turn.state.outcome == .failed(VoiceProblem(.microphoneNotPermitted)))
            #expect(microphone.log.isEmpty, "neither started nor asked for")
        }
    }

    @Test func aRecorderThatDoesNotStartEndsTheTurn() async throws {
        let microphone = FakeMicrophone(startError: .noInput)
        let turn = turn(microphone)
        turn.press()
        try await until("the end") { turn.state.outcome != nil }
        #expect(turn.state.outcome == .failed(VoiceProblem(.microphoneUnavailable)))
        #expect(microphone.log == ["start"])
        let next = FakeMicrophone()
        self.turn(next, after: turn).press()
        try await until("the next") { next.isOn }
    }

    @Test func aRecorderThatStopsByItselfIsLetGoOf() async throws {
        let microphone = FakeMicrophone()
        let turn = try await listening(microphone)
        microphone.end(.interrupted)
        try await until("the end") { turn.state.outcome != nil }
        #expect(turn.state.outcome == .failed(VoiceProblem(.microphoneInterrupted)))
        try await until("cancel") { tv.sockets[0].said == ["start", "cancel"] }
        try await until("stop") { microphone.log == ["start", "stop"] }
    }

    @Test func cancelledBeforeItRecordsItNeverDoes() async throws {
        let microphone = FakeMicrophone()
        microphone.authorizing.shut()
        let turn = turn(microphone)
        turn.press()
        try await until("asked") { microphone.authorizing.queue == 1 }
        turn.cancel()
        microphone.authorizing.open()
        // The next turn records only after this one is done with the microphone.
        let next = FakeMicrophone()
        self.turn(next, after: turn).press()
        try await until("the next") { next.isOn }
        #expect(microphone.log.isEmpty)
    }

    @Test func cancelledWhileItStartsItStopsAtOnce() async throws {
        let microphone = FakeMicrophone()
        microphone.starting.shut()
        let turn = turn(microphone)
        turn.press()
        try await until("starting") { microphone.starting.queue == 1 }
        turn.cancel()
        #expect(!turn.state.isRecording)
        microphone.starting.open()
        try await until("stop") { microphone.log == ["start", "stop"] }
    }

    @Test(arguments: [
        (VoiceTurn.MicrophoneConsent.optIn, VoiceProblem.Code.microphoneNotOptedIn),
        (.permission, .microphoneNotPermitted),
    ])
    func aConsentTakenBackStopsTheRecorder(_ consent: VoiceTurn.MicrophoneConsent, _ code: VoiceProblem.Code)
        async throws
    {
        let microphone = FakeMicrophone()
        let turn = try await listening(microphone)
        turn.microphoneWithdrawn(consent)
        #expect(turn.state.outcome == .failed(VoiceProblem(code)))
        try await until("stop") { microphone.log == ["start", "stop"] }
    }

    @Test func leavingTheAppStopsTheRecorderAndTellsTheTV() async throws {
        let microphone = FakeMicrophone()
        let turn = try await listening(microphone)
        turn.leftForeground()
        #expect(turn.state.outcome == .cancelled(mayHaveBeenCarriedOut: false))
        try await until("cancel") { tv.sockets[0].said == ["start", "cancel"] }
        try await until("stop") { microphone.log == ["start", "stop"] }
    }

    // MARK: The socket

    @Test func theTVIsGivenTwoSecondsToClose() async throws {
        let turn = try await listening(FakeMicrophone())
        turn.cancel()
        try await until("cancel") { tv.sockets[0].said == ["start", "cancel"] }
        #expect(tv.sockets[0].closes.isEmpty)
        clock.pass(2000)
        #expect(await turn.finished().outcome == "cancelled")
        try await until("closed") { tv.sockets[0].closes == [1000] }
    }

    @Test func aSocketThatOpensTooLateIsClosedUnused() async throws {
        tv.connecting.shut()
        let turn = turn(FakeMicrophone())
        turn.press()
        try await until("connecting") { tv.connecting.queue == 1 }
        turn.cancel()
        tv.connecting.open()
        #expect(await turn.finished().outcome == "cancelled")
        #expect(tv.sockets[0].closes == [1000])
        #expect(tv.sockets[0].sent.isEmpty)
    }

    /// One socket for each device: the next one opens when the last is gone. The recorder does not
    /// wait for that, only for the last recording to stop.
    @Test func theNextTurnWaitsUntilTheTVLetGoOfThisOne() async throws {
        let microphone = FakeMicrophone()
        let first = try await listening(microphone)
        microphone.stopping.shut()
        first.cancel()
        let second = turn(microphone, after: first)
        second.press()
        second.release()
        try await until("stopping") { microphone.stopping.queue == 1 }
        try await Task.sleep(for: .milliseconds(50))
        #expect(microphone.log == ["start", "stop"], "a late stop would end the new recording")
        microphone.stopping.open()
        try await until("recording again") { microphone.log == ["start", "stop", "start"] && microphone.isOn }
        #expect(tv.asked.count == 1)
        tv.sockets[0].hangUp(1000)
        try await until("the second socket") { tv.sockets.count == 2 && tv.sockets[1].said == ["start"] }
        #expect(tv.sockets[0].sent.first != tv.sockets[1].sent.first, "a command id of its own")
        #expect(microphone.isOn)
        second.cancel()
    }

    @Test func aTurnGivenUpWhileItWaitsIsNeverHeardOf() async throws {
        let first = try await listening(FakeMicrophone())
        first.cancel()
        let second = turn(FakeMicrophone(), after: first)
        second.press()
        second.cancel()
        tv.sockets[0].hangUp(1000)
        #expect(await second.finished().outcome == "cancelled")
        #expect(tv.asked.count == 1)
    }

    @Test func speechThatDoesNotGetOutEndsTheTurn() async throws {
        let microphone = FakeMicrophone()
        let turn = try await listening(microphone)
        tv.sockets[0].network.shut()
        microphone.hear(sound(150))
        microphone.hear(sound(1))
        try await until("the end") { turn.state.outcome != nil }
        #expect(turn.state.outcome == .failed(VoiceProblem(.stalled)))
        try await until("closed") { tv.sockets[0].closes == [1000] }
        tv.sockets[0].network.open()
        #expect(await turn.finished().mostWaitingBytes == 151 * 640)
    }

    // MARK: Time

    /// A send that fails while the TV closes makes the system drop what the TV said last.
    @Test func speechTheTVNoLongerWantsStaysHere() async throws {
        let microphone = FakeMicrophone()
        let turn = try await listening(microphone)
        let socket = tv.sockets[0]
        socket.network.shut()
        microphone.hear(sound(20))
        try await until("one on its way") { socket.network.queue == 1 }
        socket.say(.text(#"{"type":"state","state":"processing"}"#))
        try await until("processing") { turn.state.phase == .processing }
        socket.network.open()
        socket.say(.text(result))
        try await until("the answer") { turn.state.outcome != nil }
        socket.hangUp(1000)
        _ = await turn.finished()
        #expect(socket.sound.count == 640)
        #expect(socket.said == ["start"])
    }

    @Test func theClockEndsWhatNobodyElseDoes() async throws {
        let microphone = FakeMicrophone()
        let turn = try await listening(microphone)
        clock.pass(1000)
        microphone.hear(sound(1))
        try await until("sound") { !tv.sockets[0].sound.isEmpty }
        clock.pass(1000)
        #expect(turn.state.phase == .listening, "it gave something a second ago")
        clock.pass(1000)
        try await until("the end") { turn.state.outcome != nil }
        #expect(turn.state.outcome == .failed(VoiceProblem(.microphoneUnavailable)))
    }

    /// Nothing says that the link is gone: no close, no error.
    @Test func aSilentlyDeadLinkIsNoticedWithinTenSeconds() async throws {
        let turn = turn(FakeMicrophone())
        turn.send(try VoiceRequestText("lights off"))
        try await until("start") { tv.sockets.first?.said == ["start"] }
        let socket = tv.sockets[0]
        socket.say(.text(#"{"type":"ready","state":"processing"}"#))
        try await until("processing") { turn.state.phase == .processing }
        for ping in 1...3 {
            clock.pass(5000)
            try await until("ping \(ping)") { socket.pings == ping }
            // Its answer is taken once the turn waits to ask again and not for the answer.
            try await Task.sleep(for: .milliseconds(50))
        }
        socket.pongs.shut()
        clock.pass(5000)
        try await until("the last ping") { socket.pings == 4 }
        #expect(turn.state.phase == .processing)
        clock.pass(5000)
        try await until("the end") { turn.state.outcome != nil }
        #expect(turn.state.outcome == .failed(VoiceProblem(.connectionLost, mayHaveBeenCarriedOut: true)))
        #expect(await turn.finished().outcome == "connectionLost")
        #expect(socket.closes == [1000])
        #expect(socket.said == ["start"], "neither sent again nor cancelled")
        #expect(tv.asked.count == 1)
        socket.pongs.open()
    }

    @Test func aTurnThatWasNeverBegunCanBeCancelled() async {
        let turn = turn(FakeMicrophone())
        async let report = turn.finished()
        turn.cancel()
        #expect(await report.outcome == "cancelled")
        #expect(tv.asked.isEmpty)
    }
}
