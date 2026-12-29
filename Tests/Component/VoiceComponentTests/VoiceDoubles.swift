import CouchloomCore
import CouchloomTestSupport
import Foundation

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
    /// The TV's answers to pings.
    let pongs = Gate()
    var pings: Int { lock.withLock { asked } }
    private var asked = 0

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

    func ping() async throws {
        lock.withLock { asked += 1 }
        await pongs.pass()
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
