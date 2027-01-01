import CouchloomCore
import Foundation

/// The rules of one turn (contract 17.3 to 17.6) without a clock, a socket or a microphone: events
/// go in with their time, effects come out in the order to perform them. Time counts from the
/// beginning of the turn. `VoiceTurn` is what connects it to the world.
struct VoiceTurnMachine: Sendable {
    enum Event: Sendable {
        case press, release
        /// The button went up, and the finger was on it for less than `Limit.tap`. On a busy device this is
        /// told late, when the press already passed for a hold.
        case tapped
        case text(VoiceRequestText)
        case cancel
        /// The app is no longer in front, or the device is locked.
        case leftForeground
        /// The person's own switch, or the system's permission, was taken back.
        case microphoneWithdrawn(VoiceProblem.Code)

        case microphoneStarted
        case sound(Data)
        /// The recorder's stream is over, with its error when it ended by itself.
        case microphoneEnded((any Error)?)

        case socketOpen
        case socketFailed(any Error)
        case socketClosed(Int?)
        case received(String)
        /// Bytes of speech the network took.
        case sent(Int)
        /// The TV answered a `ping`.
        case pong

        /// Nothing happened but time.
        case tick
    }

    enum Effect: Sendable, Equatable {
        case startMicrophone, stopMicrophone
        case openSocket
        case send(WebSocketMessage)
        case ping
        /// Close now, or give up opening.
        case closeSocket
        case show(VoiceTurnState)
        /// The outcome was shown; no state follows.
        case over
        /// The TV can take this device's next turn.
        case finished(VoiceTurnReport)
    }

    enum Limit {
        /// A press shorter than this is a tap.
        static let tap = Duration.milliseconds(400)
        /// Speech kept until the TV is ready: 2 s, what the TV takes in one go.
        static let startBufferBytes = 2 * VoiceAudioFormat.bytesPerSecond
        /// Recorded after the person ended the speech: people let go on their last syllable.
        static let tail = Duration.milliseconds(200)
        /// For the recorder to hand over what it still has after it was stopped.
        static let drain = Duration.milliseconds(500)
        /// A recorder that gives nothing for this long is broken. The TV ends the turn after 3 s.
        static let silence = Duration.seconds(2)
        /// Speech that may wait for the network: 3 s. Later than that it is of no use to anyone.
        static let waitingBytes = 3 * VoiceAudioFormat.bytesPerSecond
        static let open = Duration.seconds(8)
        static let ready = Duration.seconds(10)
        /// A little longer than the TV gives a whole session, so that its own reason wins.
        static let answer = Duration.seconds(205)
        /// From `ready` on the TV is asked for a sign of life this long after its last one, and has
        /// `pong` to answer, so a dead link is noticed within 10 s. A TV on the same network answers
        /// within milliseconds; five seconds let a phone change its access point or a radio wake up.
        /// The Android app uses the same times.
        static let ping = Duration.seconds(5)
        static let pong = Duration.seconds(5)
        /// An alarm later than this means that the app itself was not running.
        static let lateness = Duration.seconds(1)
        /// For the TV to close the socket after the turn.
        static let close = Duration.seconds(2)
        /// With a tap the TV takes this much more than it listens for, and it never takes 90 s.
        static let tapExtraSeconds = 58.0
        static let mostSeconds = 88.0
        static let levelInterval = Duration.milliseconds(100)
    }

    private enum Timer: Int, CaseIterable {
        case tap, tail, drain, silence
        /// The TV's next step: open, `ready`, the answer. Each replaces the one before.
        case tv
        /// The next question for a sign of life, and the wait for its answer.
        case ping, pong
        case close
    }

    private enum Socket {
        case none, opening, open, gone
    }

    private enum Recorder {
        case off, on
        /// Stopped, and what it still has belongs to the speech.
        case draining
    }

    private(set) var state = VoiceTurnState()
    private(set) var report: VoiceTurnReport
    /// False once the TV has stopped listening. What still waits for the network then stays here: the TV may
    /// close at any moment, and a send that fails on that makes the system drop the TV's last messages.
    private(set) var takesSound = true

    private let destination: VoiceDestination
    private let newConversation: Bool
    private let optedIn: Bool
    private let commandID: String

    private var timers: [Timer: Duration] = [:]
    private var socket = Socket.none
    private var recorder = Recorder.off
    private var text: VoiceRequestText?
    private var mode: VoiceMode?
    private var limits = VoiceIncoming.Limits()

    private var started = false
    private var ready = false
    /// The person ended the speech, or the TV takes no more of it.
    private var ending = false
    /// `audio_end` was sent, or the TV left `listening` by itself.
    private var speechIsOut = false
    private var isFinished = false
    private var reported = false

    private var startBuffer = Data()
    private var framer = VoiceFramer()
    private var waiting = 0
    private var lastLevel: Duration?

    private var effects: [Effect] = []

    init(
        destination: VoiceDestination, newConversation: Bool, microphoneOptIn: Bool,
        commandID: String = VoiceOutgoing.newCommandID()
    ) {
        self.destination = destination
        self.newConversation = newConversation
        optedIn = microphoneOptIn
        self.commandID = commandID
        report = VoiceTurnReport(destination: destination)
    }

    /// When `tick` is due next; nil when nothing waits for time.
    var deadline: Duration? { timers.values.min() }

    mutating func handle(_ event: Event, at now: Duration) -> [Effect] {
        let before = state
        let wasOver = isOver
        effects = []
        if case .tapped = event, timers[.tap] != nil { decide(.tap, now) }
        expire(now)
        apply(event, now)
        // Once, however much changed.
        if state != before { effects.append(.show(state)) }
        if !wasOver, isOver { effects.append(.over) }
        if isFinished, !reported {
            reported = true
            effects.append(.finished(report))
        }
        return effects
    }

    private var isOver: Bool { state.outcome != nil }
    /// The TV would carry on with what it has, whatever happens here.
    private var mayBeCarriedOut: Bool { text != nil ? started : speechIsOut }
    private var isSpeaking: Bool { state.phase != .idle && text == nil && !speechIsOut }

    // MARK: Events

    private mutating func apply(_ event: Event, _ now: Duration) {
        switch event {
        case .socketOpen: opened(now)
        case .socketFailed(let error): socketEnded(VoiceProblem(connecting: error), now)
        case .socketClosed(let code): socketEnded(VoiceProblem(.init(closeCode: code)), now)
        case .tick: break
        case _ where isOver: break

        case .press: press(now)
        case .release: release(now)
        case .tapped: tapped()
        case .text(let text): begin(text, now)
        case .cancel: cancel(now)
        case .leftForeground:
            // A request that is out runs on; one that is not may not go out later, unseen.
            if state.phase != .idle, !mayBeCarriedOut { cancel(now) }
        case .microphoneWithdrawn(let code):
            if isSpeaking { fail(VoiceProblem(code), now) }

        case .microphoneStarted: report.mark(.recording, at: now)
        case .sound(let piece): take(piece, now)
        case .microphoneEnded(let error): microphoneEnded(error, now)
        case .pong: heardFromTV(now)
        case .received(let message):
            heardFromTV(now)
            if let message = VoiceIncoming(message) { received(message, now) }
        case .sent(let bytes): waiting -= bytes
        }
    }

    private mutating func expire(_ now: Duration) {
        while let (timer, due) = timers.min(by: { ($0.value, $0.key.rawValue) < ($1.value, $1.key.rawValue) }),
            due <= now
        {
            timers[timer] = nil
            switch timer {
            case .tap: decide(.hold, now)
            case .tail: stopRecorder(now)
            case .drain: speechComplete(now)
            case .silence: fail(VoiceProblem(.microphoneUnavailable), now)
            case .tv: tvIsLate(now)
            case .ping: ping(now)
            // The answer may have come while the app was not running: ask again.
            case .pong where now - due > Limit.lateness: ping(now)
            case .pong: linkIsDead(now)
            case .close:
                effects.append(.closeSocket)
                socket = .gone
                isFinished = true
            }
        }
    }

    /// Nobody is kept waiting any longer, but the TV is told in case it is still at it.
    private mutating func tvIsLate(_ now: Duration) {
        fail(VoiceProblem(mayBeCarriedOut ? .timeout : .offline), now)
    }

    private mutating func ping(_ now: Duration) {
        timers[.pong] = now + Limit.pong
        effects.append(.ping)
    }

    private mutating func heardFromTV(_ now: Duration) {
        guard ready else { return }
        timers[.pong] = nil
        timers[.ping] = now + Limit.ping
    }

    /// Like a broken socket, which is what the TV sees too: speech it was still hearing is dropped, and
    /// a request that is out runs on. No `cancel`, because that request may well be carried out.
    private mutating func linkIsDead(_ now: Duration) {
        end(.failed(VoiceProblem(.connectionLost, mayHaveBeenCarriedOut: mayBeCarriedOut)), tellTV: false, now)
        effects.append(.closeSocket)
    }

    // MARK: The person

    private mutating func press(_ now: Duration) {
        guard state.phase == .idle else {
            // The second tap: that was all.
            if mode == .tap { endSpeech(after: Limit.tail, now) }
            return
        }
        guard optedIn else { return fail(VoiceProblem(.microphoneNotOptedIn), now) }
        recorder = .on
        state.isRecording = true
        timers[.tap] = now + Limit.tap
        timers[.silence] = now + Limit.silence
        effects.append(.startMicrophone)
        open(now)
    }

    private mutating func release(_ now: Duration) {
        guard state.phase != .idle, text == nil else { return }
        switch mode {
        case nil: decide(.tap, now)
        case .hold: endSpeech(after: Limit.tail, now)
        case .tap: break
        }
    }

    /// It was no hold after all: the person speaks on, and a second tap ends it. The TV may have been told of
    /// a hold; then it waits for `audio_end`, which this device sends in either case.
    private mutating func tapped() {
        guard mode == .hold, !ending else { return }
        mode = .tap
        report.mode = .tap
        state.isHeld = false
    }

    private mutating func decide(_ mode: VoiceMode, _ now: Duration) {
        timers[.tap] = nil
        self.mode = mode
        report.mode = mode
        state.isHeld = mode == .hold
        start(now)
    }

    private mutating func begin(_ text: VoiceRequestText, _ now: Duration) {
        guard state.phase == .idle else { return }
        self.text = text
        report.isText = true
        open(now)
    }

    private mutating func cancel(_ now: Duration) {
        end(.cancelled(mayHaveBeenCarriedOut: mayBeCarriedOut), tellTV: true, now)
    }

    private mutating func open(_ now: Duration) {
        state.phase = .connecting
        socket = .opening
        timers[.tv] = now + Limit.open
        effects.append(.openSocket)
    }

    // MARK: Sound

    private mutating func take(_ piece: Data, _ now: Duration) {
        guard recorder != .off else { return }
        report.mark(.firstSound, at: now)
        report.recordedBytes += piece.count
        if recorder == .on {
            if timers[.silence] != nil { timers[.silence] = now + Limit.silence }
            if lastLevel.map({ now - $0 >= Limit.levelInterval }) ?? true {
                lastLevel = now
                state.level = VoiceLevel.of(piece)
            }
        }
        guard ready else {
            // Going on would mean dropping what was said first (contract 17.6).
            guard startBuffer.count + piece.count <= Limit.startBufferBytes else {
                return fail(VoiceProblem(.offline), now)
            }
            startBuffer.append(piece)
            return
        }
        transmit(framer.add(piece), now)
        endAtLimit(now)
    }

    private mutating func endAtLimit(_ now: Duration) {
        let seconds = mode == .hold ? limits.holdSeconds : limits.listenSeconds + Limit.tapExtraSeconds
        let most = min(seconds, Limit.mostSeconds) * Double(VoiceAudioFormat.bytesPerSecond)
        if Double(report.recordedBytes) >= most { endSpeech(after: nil, now) }
    }

    private mutating func transmit(_ frames: [Data], _ now: Duration) {
        for frame in frames {
            report.mark(.firstSoundSent, at: now)
            waiting += frame.count
            report.sentBytes += frame.count
            effects.append(.send(.binary(frame)))
        }
        report.mostWaitingBytes = max(report.mostWaitingBytes, waiting)
        if waiting > Limit.waitingBytes { fail(VoiceProblem(.stalled), now) }
    }

    /// The person is done speaking. The recorder runs on for `tail`; nil stops it at once.
    private mutating func endSpeech(after tail: Duration?, _ now: Duration) {
        if let tail {
            guard !ending else { return }
            timers[.tail] = now + tail
        }
        ending = true
        timers[.silence] = nil
        state.isHeld = false
        if tail == nil { stopRecorder(now) }
    }

    private mutating func stopRecorder(_ now: Duration) {
        guard recorder == .on else { return }
        recorder = .draining
        timers[.drain] = now + Limit.drain
        showRecorderOff()
        effects.append(.stopMicrophone)
    }

    private mutating func showRecorderOff() {
        state.isRecording = false
        state.isHeld = false
        state.level = 0
    }

    private mutating func microphoneEnded(_ error: (any Error)?, _ now: Duration) {
        switch recorder {
        case .off: break
        case .draining: speechComplete(now)
        // It stopped by itself: half a sentence is never carried out.
        case .on: fail(VoiceProblem(microphone: error ?? MicrophoneError.interrupted), now)
        }
    }

    /// The last sound was handed over.
    private mutating func speechComplete(_ now: Duration) {
        timers[.drain] = nil
        recorder = .off
        sendEnd(now)
    }

    private mutating func sendEnd(_ now: Duration) {
        guard ready, ending, recorder == .off, !speechIsOut else { return }
        if let last = framer.finish() { transmit([last], now) }
        guard !isOver else { return }
        effects.append(.send(.text(VoiceOutgoing.audioEnd.json)))
        speechLeft(now)
        state.phase = .processing
    }

    private mutating func speechLeft(_ now: Duration) {
        speechIsOut = true
        state.mayBeCarriedOut = true
        report.mark(.speechEnd, at: now)
        timers[.tv] = now + Limit.answer
    }

    /// Nothing more is recorded, and what was not sent yet is of no use.
    private mutating func dropRecorder() {
        for timer in [Timer.tap, .tail, .drain, .silence] { timers[timer] = nil }
        if recorder == .on { effects.append(.stopMicrophone) }
        recorder = .off
        showRecorderOff()
        startBuffer = Data()
        framer = VoiceFramer()
    }

    // MARK: The TV

    private mutating func opened(_ now: Duration) {
        guard !isOver else {
            effects.append(.closeSocket)
            return
        }
        socket = .open
        report.mark(.socketOpen, at: now)
        start(now)
    }

    /// `start` goes out once, when the socket is open and the press is known to be a tap or a hold.
    private mutating func start(_ now: Duration) {
        guard socket == .open, !started else { return }
        let message: VoiceOutgoing
        if let text {
            message = .startText(
                commandID: commandID, text: text, destination: destination, newConversation: newConversation)
        } else if let mode {
            message = .startAudio(
                commandID: commandID, mode: mode, destination: destination, newConversation: newConversation)
        } else {
            return
        }
        started = true
        state.mayBeCarriedOut = text != nil
        effects.append(.send(.text(message.json)))
        timers[.tv] = now + Limit.ready
    }

    private mutating func received(_ message: VoiceIncoming, _ now: Duration) {
        switch message {
        case .ready(let listening, let limits):
            guard started, !ready else { return }
            becomeReady(listening: listening, limits, now)
        case .state(let name):
            guard ready, name != "listening" else { return }
            takesSound = false
            leaveListening(now)
            switch name {
            case "executing": state.phase = .executing
            case "responding": state.phase = .responding
            default: state.phase = .processing
            }
        case .transcript(let text, let final):
            state.transcript = text
            state.transcriptIsFinal = final
            if final { report.mark(.transcript, at: now) }
        case .response(let text):
            state.response = text
            report.mark(.response, at: now)
        case .result(let transcript, let response, let action, let reply, let spokenOnTV):
            if let transcript, !transcript.isEmpty { state.transcript = transcript }
            state.transcriptIsFinal = true
            state.response = response ?? state.response
            let answer = VoiceAnswer(
                transcript: state.transcript, response: state.response, action: action, tapToAnswer: reply,
                isSpokenOnTV: spokenOnTV)
            end(.answered(answer), tellTV: false, now)
        case .cancelled(let reason):
            if let code = VoiceProblem.Code(cancelReason: reason) {
                end(.failed(VoiceProblem(code, mayHaveBeenCarriedOut: mayBeCarriedOut)), tellTV: false, now)
            } else {
                end(.cancelled(mayHaveBeenCarriedOut: mayBeCarriedOut), tellTV: false, now)
            }
        case .error(let code, let reason, let message, let actionMayHaveRun):
            let problem = VoiceProblem(
                .init(errorCode: code, reason: reason), mayHaveBeenCarriedOut: actionMayHaveRun, message: message)
            end(.failed(problem), tellTV: false, now)
        }
    }

    private mutating func becomeReady(listening: Bool, _ limits: VoiceIncoming.Limits, _ now: Duration) {
        ready = true
        self.limits = limits
        report.mark(.ready, at: now)
        heardFromTV(now)
        guard text == nil else {
            timers[.tv] = now + Limit.answer
            state.phase = .processing
            return
        }
        guard listening else {
            leaveListening(now)
            state.phase = .processing
            return
        }
        timers[.tv] = nil
        state.phase = .listening
        let early = startBuffer
        startBuffer = Data()
        transmit(framer.add(early), now)
        endAtLimit(now)
        sendEnd(now)
    }

    /// The TV heard the end of the speech, or was told of it: the microphone has nothing more to do.
    private mutating func leaveListening(_ now: Duration) {
        guard text == nil, !speechIsOut else { return }
        ending = true
        dropRecorder()
        speechLeft(now)
    }

    private mutating func socketEnded(_ problem: VoiceProblem, _ now: Duration) {
        socket = .gone
        fail(problem, now)
        timers = [:]
        isFinished = true
    }

    // MARK: The end

    /// This device cannot go on.
    private mutating func fail(_ problem: VoiceProblem, _ now: Duration) {
        guard !isOver else { return }
        var problem = problem
        problem.mayHaveBeenCarriedOut = mayBeCarriedOut
        end(.failed(problem), tellTV: true, now)
    }

    private mutating func end(_ outcome: VoiceOutcome, tellTV: Bool, _ now: Duration) {
        // Speech that waits to go out would hold up the `cancel` behind it; the broken socket tells
        // the TV the same.
        let isStuck = !mayBeCarriedOut && waiting > Limit.waitingBytes
        conclude(outcome)
        report.marks[.over] = now
        switch socket {
        case .none, .gone:
            isFinished = true
        case .opening, .open:
            if tellTV, started, !isStuck { effects.append(.send(.text(VoiceOutgoing.cancel.json))) }
            if !started || (tellTV && isStuck) { effects.append(.closeSocket) }
            timers[.close] = now + Limit.close
        }
    }

    private mutating func conclude(_ outcome: VoiceOutcome) {
        dropRecorder()
        takesSound = false
        timers = [:]
        state.phase = .ended(outcome)
        state.mayBeCarriedOut = false
        switch outcome {
        case .answered: report.outcome = "answered"
        case .cancelled: report.outcome = "cancelled"
        case .failed(let problem): report.outcome = problem.code.rawValue
        }
    }
}
