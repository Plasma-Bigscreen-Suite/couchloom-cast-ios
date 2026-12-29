import CouchloomCore
import Foundation

/// A microphone the test speaks into, for every test of voice. Like the real one it hands over what
/// it still has when it is stopped, and then ends its stream.
public final class FakeMicrophone: MicrophoneCapture, @unchecked Sendable {
    private let lock = NSLock()
    private var stream: AsyncThrowingStream<Data, any Error>.Continuation?
    private var early: [Data] = []
    private var calls: [String] = []

    private let answer: MicrophoneAuthorization
    private let startError: MicrophoneError?
    /// Still in the recorder when it is stopped.
    private let last: Data?
    /// Shut one to hold the call of that name.
    public let authorizing = Gate()
    public let starting = Gate()
    public let stopping = Gate()

    public init(_ answer: MicrophoneAuthorization = .granted, startError: MicrophoneError? = nil, last: Data? = nil) {
        self.answer = answer
        self.startError = startError
        self.last = last
    }

    /// `start` and `stop`, in the order they came.
    public var log: [String] { lock.withLock { calls } }
    public var isOn: Bool { lock.withLock { stream != nil } }

    /// Sound, now or as soon as the recorder runs.
    public func hear(_ sound: Data) {
        lock.withLock { if let stream { stream.yield(sound) } else { early.append(sound) } }
    }

    public func end(_ error: MicrophoneError?) {
        lock.withLock { stream }?.finish(throwing: error)
    }

    public func authorization() async -> MicrophoneAuthorization {
        await authorizing.pass()
        return answer
    }

    public func requestAuthorization() async -> Bool {
        lock.withLock { calls.append("request") }
        return answer == .granted
    }

    public func start() async throws -> AsyncThrowingStream<Data, any Error> {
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

    public func stop() async {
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
public final class Gate: @unchecked Sendable {
    private let lock = NSLock()
    private var isShut = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    public init() {}

    /// How many wait in front of it.
    public var queue: Int { lock.withLock { waiting.count } }

    public func shut() { lock.withLock { isShut = true } }

    public func open() {
        let resumed = lock.withLock {
            isShut = false
            defer { waiting = [] }
            return waiting
        }
        for waiter in resumed { waiter.resume() }
    }

    public func pass() async {
        await withCheckedContinuation { continuation in
            let passes = lock.withLock {
                if isShut { waiting.append(continuation) }
                return !isShut
            }
            if passes { continuation.resume() }
        }
    }
}
