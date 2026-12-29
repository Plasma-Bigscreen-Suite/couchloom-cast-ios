import CouchloomCore
import Foundation

/// A microphone the test speaks into. Like the real one it hands over what it still has when it is
/// stopped, and then ends its stream.
final class FakeMicrophone: MicrophoneCapture, @unchecked Sendable {
    private let lock = NSLock()
    private var stream: AsyncThrowingStream<Data, any Error>.Continuation?
    private var early: [Data] = []
    private var calls: [String] = []

    private let answer: MicrophoneAuthorization
    private let startError: MicrophoneError?
    /// Still in the recorder when it is stopped.
    private let last: Data?
    let authorizing = Gate()
    let starting = Gate()
    let stopping = Gate()

    init(_ answer: MicrophoneAuthorization = .granted, startError: MicrophoneError? = nil, last: Data? = nil) {
        self.answer = answer
        self.startError = startError
        self.last = last
    }

    /// `start` and `stop`, in the order they came.
    var log: [String] { lock.withLock { calls } }
    var isOn: Bool { lock.withLock { stream != nil } }

    /// Sound, now or as soon as the recorder runs.
    func hear(_ sound: Data) {
        lock.withLock { if let stream { stream.yield(sound) } else { early.append(sound) } }
    }

    func end(_ error: MicrophoneError?) {
        lock.withLock { stream }?.finish(throwing: error)
    }

    func authorization() async -> MicrophoneAuthorization {
        await authorizing.pass()
        return answer
    }

    func requestAuthorization() async -> Bool {
        lock.withLock { calls.append("request") }
        return answer == .granted
    }

    func start() async throws -> AsyncThrowingStream<Data, any Error> {
        lock.withLock { calls.append("start") }
        await starting.pass()
        if let startError { throw startError }
        let (sound, continuation) = AsyncThrowingStream<Data, any Error>.makeStream()
        lock.withLock {
            stream = continuation
            for piece in early { continuation.yield(piece) }
            early = []
        }
        return sound
    }

    func stop() async {
        let stream = lock.withLock {
            calls.append("stop")
            defer { self.stream = nil }
            return self.stream
        }
        await stopping.pass()
        if let last { stream?.yield(last) }
        stream?.finish()
    }
}

/// Lets everything pass until it is shut.
final class Gate: @unchecked Sendable {
    private let lock = NSLock()
    private var isShut = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    /// How many wait in front of it.
    var queue: Int { lock.withLock { waiting.count } }

    func shut() { lock.withLock { isShut = true } }

    func open() {
        let resumed = lock.withLock {
            isShut = false
            defer { waiting = [] }
            return waiting
        }
        for waiter in resumed { waiter.resume() }
    }

    func pass() async {
        await withCheckedContinuation { continuation in
            let passes = lock.withLock {
                if isShut { waiting.append(continuation) }
                return !isShut
            }
            if passes { continuation.resume() }
        }
    }
}

/// A TV without a network: hands out sockets the test answers on.
final class FakeTV: WebSocketTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var opened: [FakeSocket] = []
    private var paths: [String] = []
    let connecting = Gate()

    var sockets: [FakeSocket] { lock.withLock { opened } }
    var asked: [String] { lock.withLock { paths } }

    func connect(path: String) async throws -> any WebSocketConnection {
        lock.withLock { paths.append(path) }
        await connecting.pass()
        let socket = FakeSocket()
        lock.withLock { opened.append(socket) }
        return socket
    }
}

final class FakeSocket: WebSocketConnection, @unchecked Sendable {
    private let lock = NSLock()
    private var messages: [WebSocketMessage] = []
    private var closedWith: [Int] = []
    private let incoming: AsyncThrowingStream<WebSocketMessage, any Error>
    private let tv: AsyncThrowingStream<WebSocketMessage, any Error>.Continuation
    /// The network, as far as it takes what is sent.
    let network = Gate()

    init() { (incoming, tv) = AsyncThrowingStream.makeStream() }

    var sent: [WebSocketMessage] { lock.withLock { messages } }
    var closes: [Int] { lock.withLock { closedWith } }
    var sound: Data {
        sent.reduce(into: Data()) { if case .binary(let data) = $1 { $0.append(data) } }
    }
    /// `type` of every text message.
    var said: [String] {
        sent.compactMap {
            guard case .text(let text) = $0 else { return nil }
            let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
            return object?["type"] as? String
        }
    }

    func say(_ message: WebSocketMessage) { tv.yield(message) }
    func hangUp(_ code: Int?) { tv.finish(throwing: WebSocketClose(code: code)) }

    func send(_ message: WebSocketMessage) async throws {
        await network.pass()
        try lock.withLock {
            guard closedWith.isEmpty else { throw WebSocketClose(code: nil) }
            messages.append(message)
        }
    }

    func receive() async throws -> WebSocketMessage {
        for try await message in incoming { return message }
        throw WebSocketClose(code: nil)
    }

    func close(code: Int, reason: String?) async {
        lock.withLock { closedWith.append(code) }
        hangUp(nil)
    }
}

/// A clock that moves only when the test says so.
final class ManualClock: Clock, @unchecked Sendable {
    struct Instant: InstantProtocol {
        var offset: Duration
        func advanced(by duration: Duration) -> Instant { Instant(offset: offset + duration) }
        func duration(to other: Instant) -> Duration { other.offset - offset }
        static func < (left: Instant, right: Instant) -> Bool { left.offset < right.offset }
    }

    private struct Sleeper {
        var id: UUID
        var deadline: Instant
        var continuation: CheckedContinuation<Void, any Error>
    }

    private let lock = NSLock()
    private var time = Instant(offset: .zero)
    private var sleepers: [Sleeper] = []

    var now: Instant { lock.withLock { time } }
    var minimumResolution: Duration { .zero }

    func pass(_ milliseconds: Int) {
        let due = lock.withLock {
            time = time.advanced(by: .milliseconds(milliseconds))
            let due = sleepers.filter { $0.deadline <= time }
            sleepers.removeAll { $0.deadline <= time }
            return due
        }
        for sleeper in due { sleeper.continuation.resume() }
    }

    func sleep(until deadline: Instant, tolerance: Duration?) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let isDue = lock.withLock {
                    if deadline > time, !Task.isCancelled {
                        sleepers.append(Sleeper(id: id, deadline: deadline, continuation: continuation))
                        return false
                    }
                    return true
                }
                if isDue { continuation.resume() }
            }
        } onCancel: {
            let cancelled = lock.withLock {
                let cancelled = sleepers.filter { $0.id == id }
                sleepers.removeAll { $0.id == id }
                return cancelled
            }
            for sleeper in cancelled { sleeper.continuation.resume(throwing: CancellationError()) }
        }
        try Task.checkCancellation()
    }
}

struct NeverHappened: Error, CustomStringConvertible {
    var description: String
}

/// Waits until this is so; what the tests wait for happens in other tasks.
func until(_ what: String, _ condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(20)
    while !condition() {
        guard ContinuousClock.now < deadline else { throw NeverHappened(description: what) }
        try await Task.sleep(for: .milliseconds(1))
    }
}
