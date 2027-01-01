import CouchloomCore
import Foundation

/// One turn with a TV's assistant: from the press, or the typed text, to the answer, on one socket
/// of its own (contract 17). A second request, also the answer to a question the assistant asked
/// back, is a new `VoiceTurn`. Nothing here ever begins or repeats a turn by itself.
///
/// The inputs may be called from any thread. They take effect in the order they are called and
/// return at once, so a button calls them directly.
///
///     let turn = VoiceTurn(transport: transport, microphone: microphone, options: options, after: last)
///     turn.press()                             // button down; release() when it goes up
///     for await state in turn.states { … }     // ends with the state whose phase is `.ended`
///     let report = await turn.finished()       // the TV takes the next turn; may be logged
///
/// It works on a transport that trusts one paired TV and is never invalidated here.
public final class VoiceTurn: @unchecked Sendable {
    public static let path = "/api/v1/assist/session"

    public struct Options: Sendable, Equatable {
        public var destination: VoiceDestination
        /// Forget what was said before. Set it when the person asks for a new conversation, and
        /// clear it once a turn with it became `listening` or `processing`.
        public var newConversation: Bool
        /// The person's own switch for the microphone. Without it a press ends the turn and records
        /// nothing. Typed requests do not need it.
        public var microphoneOptIn: Bool

        public init(destination: VoiceDestination = .tv, newConversation: Bool = false, microphoneOptIn: Bool = false) {
            self.destination = destination
            self.newConversation = newConversation
            self.microphoneOptIn = microphoneOptIn
        }
    }

    /// Every change of the turn, for one reader. It ends after the outcome.
    public let states: AsyncStream<VoiceTurnState>

    private let transport: any WebSocketTransport
    private let microphone: any MicrophoneCapture
    private let now: @Sendable () -> Duration
    private let sleep: @Sendable (Duration) async throws -> Void
    private let shown: AsyncStream<VoiceTurnState>.Continuation
    private let outbox: AsyncStream<WebSocketMessage>
    private let outgoing: AsyncStream<WebSocketMessage>.Continuation
    /// Opens when nothing of this turn uses the microphone any more.
    private let microphoneFree = Latch<Void>()
    private let end = Latch<VoiceTurnReport>()

    private enum Recorder {
        case off, starting, running, stopped
    }

    private let lock = NSLock()
    // Guarded by `lock`.
    private var machine: VoiceTurnMachine
    /// This device's last turn: the TV must have let go of its socket, and it of the microphone.
    private var previous: VoiceTurn?
    private var recorder = Recorder.off
    private var connection: (any WebSocketConnection)?
    private var opening: Task<Void, Never>?
    private var alarm: (at: Duration, task: Task<Void, Never>)?

    /// `after`: this device's last turn, if there was one. The TV takes one socket from a device at
    /// a time, so this turn's opens when that one is gone; the recorder does not wait for it.
    public init<C: Clock>(
        transport: any WebSocketTransport, microphone: any MicrophoneCapture, options: Options = Options(),
        after previous: VoiceTurn? = nil, clock: C = ContinuousClock()
    ) where C.Duration == Duration {
        self.transport = transport
        self.microphone = microphone
        self.previous = previous
        let origin = clock.now
        now = { origin.duration(to: clock.now) }
        sleep = { try await clock.sleep(until: origin.advanced(by: $0), tolerance: nil) }
        machine = VoiceTurnMachine(
            destination: options.destination, newConversation: options.newConversation,
            microphoneOptIn: options.microphoneOptIn)
        // Every state is whole, so a reader that falls far behind may miss the oldest ones.
        (states, shown) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(64))
        // Bounded by the machine: it ends a turn with more than 3 s of speech in here.
        (outbox, outgoing) = AsyncStream.makeStream()
    }

    // MARK: Inputs

    /// The button went down: record, and open the socket. Pressed again after a tap: that was all.
    public func press() { feed(.press) }

    /// The button went up: a tap when that was within 400 ms, else the end of the speech.
    /// VoiceOver's activation is `press()` and `release()` at once.
    public func release() { feed(.release) }

    /// The same when it is known how long the finger was on the button. That counts, not when it is told: a
    /// busy device may tell of a quick tap so late that it passed for a hold, which would cut the speech off.
    public func release(after held: Duration) {
        feed(Self.isTap(held) ? .tapped : .release)
    }

    /// Whether a press of this length is a tap.
    public static func isTap(_ held: Duration) -> Bool { held < VoiceTurnMachine.Limit.tap }

    /// Sends a typed request instead of speech. Only the first input of a turn begins it.
    public func send(_ text: VoiceRequestText) { feed(.text(text)) }

    /// Stops at once, whatever the state. It cannot undo what was already done: the outcome says
    /// whether that is possible. A turn is not cancelled by letting go of it.
    public func cancel() { feed(.cancel) }

    /// The app left the foreground or the device was locked: ends the recording and everything that
    /// has not left the device. A request that is already out runs on.
    public func leftForeground() { feed(.leftForeground) }

    public enum MicrophoneConsent: Sendable {
        /// The app's own switch.
        case optIn
        /// The system's permission.
        case permission
    }

    /// The person took a consent back: ends a turn that is still speech.
    public func microphoneWithdrawn(_ consent: MicrophoneConsent) {
        feed(.microphoneWithdrawn(consent == .optIn ? .microphoneNotOptedIn : .microphoneNotPermitted))
    }

    // MARK: Outputs

    /// The state now.
    public var state: VoiceTurnState { lock.withLock { machine.state } }

    /// Returns when the turn is over and its socket is gone: within two seconds of the outcome, in
    /// which a `cancel` still gets out. A turn that was never begun is over once it is cancelled.
    public func finished() async -> VoiceTurnReport { await end.value() }

    // MARK: Events and effects

    /// Events are handled one at a time, in order. Nothing in here waits: effects that take time
    /// run in tasks and come back as events.
    private func feed(_ event: VoiceTurnMachine.Event) {
        lock.withLock {
            for effect in machine.handle(event, at: now()) { perform(effect) }
            setAlarm()
        }
    }

    private func perform(_ effect: VoiceTurnMachine.Effect) {
        switch effect {
        case .startMicrophone:
            recorder = .starting
            let previous = self.previous
            Task { await record(after: previous) }
        case .stopMicrophone:
            let wasRunning = recorder == .running
            recorder = .stopped
            if wasRunning { Task { await stopMicrophone() } }
        case .openSocket:
            let previous = self.previous
            self.previous = nil
            opening = Task { await converse(after: previous) }
        case .send(let message):
            outgoing.yield(message)
        case .ping:
            // One that fails is followed by the end of `receive`.
            if let connection { Task { if (try? await connection.ping()) != nil { feed(.pong) } } }
        case .closeSocket:
            if let connection {
                Task { await connection.close(code: 1000, reason: nil) }
            } else {
                opening?.cancel()
            }
        case .show(let state):
            shown.yield(state)
        case .over:
            shown.finish()
            if recorder == .off { microphoneFree.open(()) }
        case .finished(let report):
            outgoing.finish()
            end.open(report)
        }
    }

    /// One task sleeps until the machine's next deadline. A deadline that moved back is found when
    /// it fires, so a frame of sound every few milliseconds does not start a task each.
    private func setAlarm() {
        guard let due = machine.deadline else {
            alarm?.task.cancel()
            alarm = nil
            return
        }
        if let alarm, alarm.at <= due { return }
        alarm?.task.cancel()
        let task = Task { [sleep] in
            guard (try? await sleep(due)) != nil else { return }
            lock.withLock { if alarm?.at == due { alarm = nil } }
            feed(.tick)
        }
        alarm = (due, task)
    }

    // MARK: The microphone

    private func record(after previous: VoiceTurn?) async {
        // Its late stop must not end this recording.
        await previous?.microphoneFree.value()
        var ran = false
        do {
            guard await microphone.authorization() == .granted else { throw MicrophoneError.notAuthorized }
            guard isWanted() else { return microphoneFree.open(()) }
            let sound = try await microphone.start()
            ran = lock.withLock {
                if recorder == .starting { recorder = .running }
                return recorder == .running
            }
            guard ran else { return await stopMicrophone() }
            feed(.microphoneStarted)
            for try await piece in sound { feed(.sound(piece)) }
            feed(.microphoneEnded(nil))
        } catch {
            feed(.microphoneEnded(error))
            // One that ran is stopped by the machine; one that did not is not in use.
            if !ran { microphoneFree.open(()) }
        }
    }

    private func isWanted() -> Bool { lock.withLock { recorder == .starting } }

    private func stopMicrophone() async {
        await microphone.stop()
        microphoneFree.open(())
    }

    // MARK: The socket

    private func converse(after previous: VoiceTurn?) async {
        _ = await previous?.finished()
        let connection: any WebSocketConnection
        do {
            // Given up while it waited: the TV need not hear of it.
            try Task.checkCancellation()
            connection = try await transport.connect(path: Self.path)
        } catch {
            return feed(.socketFailed(error))
        }
        lock.withLock { self.connection = connection }
        let sender = Task { await transmit(on: connection) }
        feed(.socketOpen)
        do {
            while true {
                if case .text(let message) = try await connection.receive() { feed(.received(message)) }
            }
        } catch {
            sender.cancel()
            feed(.socketClosed((error as? WebSocketClose)?.code))
        }
    }

    /// Sends in order, one message at a time, so what waits is known.
    private func transmit(on connection: any WebSocketConnection) async {
        for await message in outbox {
            if case .binary = message, !lock.withLock({ machine.takesSound }) { continue }
            // A send that fails is followed by the end of `receive`, which says why.
            guard (try? await connection.send(message)) != nil else { return }
            if case .binary(let sound) = message { feed(.sent(sound.count)) }
        }
    }
}

/// A value that comes once and can be waited for by any number of tasks. The first one counts.
final class Latch<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var opened: Value?
    private var waiters: [CheckedContinuation<Value, Never>] = []

    func open(_ value: Value) {
        let resumed = lock.withLock {
            guard opened == nil else { return [CheckedContinuation<Value, Never>]() }
            opened = value
            defer { waiters = [] }
            return waiters
        }
        for waiter in resumed { waiter.resume(returning: value) }
    }

    func value() async -> Value {
        await withCheckedContinuation { continuation in
            let opened = lock.withLock {
                if self.opened == nil { waiters.append(continuation) }
                return self.opened
            }
            if let opened { continuation.resume(returning: opened) }
        }
    }
}
