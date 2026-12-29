import CouchloomClient
import CouchloomCore
import CouchloomProtocol
import CouchloomTestSupport
import CouchloomTransport
import Foundation
import Testing

/// Waiting that is written down and takes no time, except for the durations a test holds.
final class Waits: @unchecked Sendable {
    private let lock = NSLock()
    private var all: [Duration] = []
    private var held: Set<Duration> = []

    init(holding held: Duration...) { self.held = Set(held) }

    var recorded: [Duration] { lock.withLock { all } }
    func finish(_ duration: Duration) { lock.withLock { _ = held.remove(duration) } }

    var timing: ClientTiming {
        ClientTiming(sleep: { [self] duration in
            lock.withLock { all.append(duration) }
            repeat { try await Task.sleep(for: .milliseconds(2)) } while lock.withLock { held.contains(duration) }
        })
    }
}

struct Addresses: HostResolver {
    var found = ["127.0.0.1"]
    func addresses(for host: String) async throws -> [String] { found }
}

struct TimedOut: Error {}

/// `body`, but not longer than half a minute.
func soon<Value: Sendable>(_ body: @escaping @Sendable () async throws -> Value) async throws -> Value {
    try await withThrowingTaskGroup(of: Value.self) { group in
        group.addTask(operation: body)
        group.addTask {
            try await Task.sleep(for: .seconds(30))
            throw TimedOut()
        }
        defer { group.cancelAll() }
        return try await #require(group.next())
    }
}

/// Waits until something holds.
func eventually(_ holds: @escaping @Sendable () async -> Bool) async throws {
    try await soon { while await !holds() { try await Task.sleep(for: .milliseconds(5)) } }
}

extension AsyncStream where Element: Sendable {
    /// The first element that fits, among those that come.
    func reach(_ fits: @escaping @Sendable (Element) -> Bool) async throws -> Element {
        try await #require(try await soon { await self.first(where: fits) })
    }
}

/// A paired phone and its TV.
struct Pair {
    let tv: FakeReceiver
    let client: HTTPReceiverClient
    let waits: Waits
    private let streams = Streams()

    /// The streams a test made: they end before the client does.
    private final class Streams: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [EventStream] = []
        func add(_ stream: EventStream) { lock.withLock { all.append(stream) } }
        func suspend() { for stream in lock.withLock({ all }) { stream.suspend() } }
    }

    init(_ waits: Waits = Waits(), identity: TestIdentity = .tvA, token: String = FakeReceiver.token) async throws {
        tv = try await FakeReceiver.paired(identity: identity)
        self.waits = waits
        client = HTTPReceiverClient(
            tv: tv.pairedTV, token: token, factory: URLSessionTransportFactory(), resolver: Addresses(),
            timing: waits.timing)
    }

    func stop() {
        streams.suspend()
        client.invalidate()
        tv.stop()
    }

    func events(of tvID: String? = nil) -> EventStream {
        let stream = EventStream(client: client, tvID: tvID ?? tv.tvID, timing: waits.timing)
        streams.add(stream)
        return stream
    }

    /// A cast of what the fixture's link is.
    func cast(_ action: CastAction = .playNow) async throws -> CastCommand {
        let preview = try await client.resolve(.url("https://youtu.be/ALPINELIGHT?t=734"))
        return CastCommand(tvID: tv.tvID, previewID: try #require(preview.previewID), action: action)
    }
}

extension ReceiverError {
    var refusal: Refusal? { if case .refused(let refusal) = self { refusal } else { nil } }
}

/// The error of a request.
func failure<Value>(_ body: () async throws(ReceiverError) -> Value) async -> ReceiverError? {
    do throws(ReceiverError) {
        _ = try await body()
        return nil
    } catch {
        return error
    }
}
