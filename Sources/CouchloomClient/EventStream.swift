import CouchloomCore
import CouchloomProtocol
import Foundation

/// The state of one paired TV, live: the events socket, the snapshot with each event folded in, and the
/// connection around them.
///
/// It is connected while anybody holds it (`hold()`) and for 15 seconds after the last one let go, so
/// going from one screen to the next does not reconnect. A lost connection comes back by itself, after
/// 1 second and then twice as long each time, up to 30. `identityChanged` and `revoked` are final.
public final class EventStream: @unchecked Sendable {
    /// Keeps the stream connected until `release()`, or until it is gone.
    public final class Hold: Sendable {
        private let stream: EventStream
        private let released = Once()

        fileprivate init(_ stream: EventStream) { self.stream = stream }
        deinit { release() }

        /// Once is enough; more does nothing.
        public func release() {
            if released.first() { stream.letGo() }
        }
    }

    /// The `tv_id` this stream is for. A TV that says another one is not it.
    public let tvID: String

    private let client: any ReceiverClient
    private let timing: ClientTiming
    private let lock = NSLock()
    private var state = TVState(connection: .idle)
    private var holders = 0
    private var suspended = false
    /// Counts the runs: one that was replaced has nothing to say any more.
    private var run = 0
    private var running: Task<Void, Never>?
    private var lingering: Task<Void, Never>?
    private var pause: Task<Void, Never>?
    private var hurried = false
    private var stateReaders: [Int: AsyncStream<TVState>.Continuation] = [:]
    private var commandReaders: [Int: AsyncStream<CommandUpdate>.Continuation] = [:]
    private var nextReader = 0
    private var connections = 0

    public init(client: any ReceiverClient, tvID: String, timing: ClientTiming = .system) {
        self.client = client
        self.tvID = tvID
        self.timing = timing
    }

    deinit {
        for reader in stateReaders.values { reader.finish() }
        for reader in commandReaders.values { reader.finish() }
    }

    // MARK: For its users

    /// The state now.
    public var current: TVState { lock.withLock { state } }

    /// The state now and after each change. Any number may read it; one that is slow gets the latest.
    public func states() -> AsyncStream<TVState> {
        let (stream, reader) = AsyncStream.makeStream(of: TVState.self, bufferingPolicy: .bufferingNewest(1))
        let id = lock.withLock {
            nextReader += 1
            stateReaders[nextReader] = reader
            reader.yield(state)
            return nextReader
        }
        reader.onTermination = { [weak self] _ in Task { self?.forget(id) } }
        return stream
    }

    /// Everything the TV says about this device's casts from now on. When the connection was lost in
    /// between, something may be missing: ask for the command then (`CommandDelivery` does).
    public func commandChanges() -> AsyncStream<CommandUpdate> {
        let (stream, reader) = AsyncStream.makeStream(of: CommandUpdate.self)
        let id = lock.withLock {
            nextReader += 1
            commandReaders[nextReader] = reader
            return nextReader
        }
        reader.onTermination = { [weak self] _ in Task { self?.forget(id) } }
        return stream
    }

    /// Connects, and stays connected while the result is held.
    public func hold() -> Hold {
        lock.withLock {
            holders += 1
            lingering?.cancel()
            lingering = nil
            startIfNeeded()
        }
        return Hold(self)
    }

    /// Tries again now instead of when it is due.
    public func retryNow() {
        lock.withLock {
            hurried = pause != nil
            pause?.cancel()
        }
    }

    /// The app leaves the foreground: disconnect at once, whoever holds the stream.
    public func suspend() {
        lock.withLock {
            suspended = true
            stop()
        }
    }

    /// The app is back.
    public func resume() {
        lock.withLock {
            suspended = false
            startIfNeeded()
        }
    }

    /// How many connections there have been. Revisions only count within one.
    var connectionCount: Int { lock.withLock { connections } }

    // MARK: Starting and stopping. The lock is held by the caller of the first two.

    private func startIfNeeded() {
        guard holders > 0, !suspended, running == nil, !state.connection.isFinal else { return }
        run += 1
        let run = run
        running = Task { await self.keepConnected(run) }
    }

    private func stop() {
        lingering?.cancel()
        lingering = nil
        guard let task = running else { return }
        run += 1
        running = nil
        task.cancel()
        pause?.cancel()
        publish(TVState(connection: .idle, snapshot: state.snapshot))
    }

    private func letGo() {
        lock.withLock {
            holders -= 1
            guard holders == 0, running != nil else { return }
            let timing = timing
            lingering = Task { [weak self] in
                guard (try? await timing.sleep(ClientTiming.linger)) != nil else { return }
                self?.stopIfUnheld()
            }
        }
    }

    private func stopIfUnheld() {
        lock.withLock {
            if holders == 0 { stop() }
        }
    }

    /// Never straight from the end of a reader: that may come from the cancelling of a task, which the
    /// runtime holds meanwhile, and `publish` wakes that same task with the lock held.
    private func forget(_ reader: Int) {
        lock.withLock {
            stateReaders[reader] = nil
            commandReaders[reader] = nil
        }
    }

    private func publish(_ new: TVState) {
        guard new != state else { return }
        state = new
        for reader in stateReaders.values { reader.yield(new) }
    }

    // MARK: The connection

    /// Why one connection ended.
    private enum End {
        case lost(OfflineReason, retryAfter: TimeInterval? = nil)
        case final(ConnectionState)
    }

    /// Does nothing for a run that was stopped or replaced.
    private func update(_ run: Int, _ change: (inout TVState) -> Void) {
        lock.withLock {
            guard run == self.run else { return }
            var new = state
            change(&new)
            publish(new)
        }
    }

    private func keepConnected(_ run: Int) async {
        var wait = ClientTiming.firstReconnect
        while !Task.isCancelled {
            update(run) { $0.connection = .connecting }
            let (end, connected) = await connection(run)
            if connected { wait = ClientTiming.firstReconnect }
            switch end {
            case .final(let connection):
                update(run) { $0 = TVState(connection: connection) }
                lock.withLock { if run == self.run { running = nil } }
                return
            case .lost(let reason, let retryAfter):
                update(run) { $0.connection = .offline(reason) }
                if await pause(run, for: max(wait, .seconds(retryAfter ?? 0))) {
                    wait = ClientTiming.firstReconnect
                } else {
                    wait = min(wait * 2, ClientTiming.longestReconnect)
                }
            }
        }
    }

    /// Waits; true when somebody was in a hurry.
    private func pause(_ run: Int, for duration: Duration) async -> Bool {
        let timing = timing
        let task = lock.withLock { () -> Task<Void, Never>? in
            guard run == self.run else { return nil }
            hurried = false
            let task = Task { () -> Void in try? await timing.sleep(duration) }
            pause = task
            return task
        }
        await task?.value
        return lock.withLock {
            guard run == self.run else { return false }
            pause = nil
            return hurried
        }
    }

    /// One connection from the upgrade to its end, and whether it had got as far as a snapshot.
    private func connection(_ run: Int) async -> (End, connected: Bool) {
        let socket: any WebSocketConnection
        do throws(ReceiverError) { socket = try await client.openEvents() } catch { return (end(error), false) }
        return await withTaskCancellationHandler {
            var snapshot: Snapshot?
            let end = await read(socket, run, &snapshot)
            await socket.close(code: 1000, reason: nil)
            return (end, snapshot != nil)
        } onCancel: {
            Task { await socket.close(code: 1000, reason: nil) }
        }
    }

    private func read(_ socket: any WebSocketConnection, _ run: Int, _ snapshot: inout Snapshot?) async -> End {
        var end: End?
        while end == nil { end = await next(socket, run, &snapshot) }
        return end ?? .lost(.unreachable)
    }

    private func next(_ socket: any WebSocketConnection, _ run: Int, _ snapshot: inout Snapshot?) async -> End? {
        let message: WebSocketMessage
        do {
            message = try await socket.receive()
        } catch {
            let revoked = (error as? WebSocketClose)?.code == Wire.closedRevoked
            return revoked ? .final(.revoked) : .lost(.unreachable)
        }
        guard case .text(let text) = message else { return nil }
        do throws(ReceiverError) { return try await take(Data(text.utf8), run, &snapshot) } catch { return end(error) }
    }

    /// Takes one message; not nil when it ends the connection.
    private func take(_ text: Data, _ run: Int, _ snapshot: inout Snapshot?) async throws(ReceiverError) -> End? {
        // What cannot be read counts as something missed.
        let message = try? WireJSON.decode(EventMessage.self, from: text)
        switch (message, snapshot) {
        case (.snapshot(let new)?, _): return adopt(new, run, &snapshot)
        case (.event(let event)?, let known?):
            switch SnapshotReducer.reduce(known, event) {
            case .updated(let new): return adopt(new, run, &snapshot)
            case .command(let new, let update):
                let end = adopt(new, run, &snapshot)
                announce(run, update)
                return end
            case .ignored: return nil
            case .gap: return adopt(try await client.snapshot(), run, &snapshot)
            case .revoked: return .final(.revoked)
            }
        case (nil, _?): return adopt(try await client.snapshot(), run, &snapshot)
        case (nil, nil): return .lost(.unsupportedVersion)
        case (.event(let event)?, nil):
            if case .revoked = event.change { return .final(.revoked) }
            return nil
        case (.mirrorSignal?, _), (.other?, _): return nil
        }
    }

    private func adopt(_ new: Snapshot, _ run: Int, _ snapshot: inout Snapshot?) -> End? {
        guard new.protocolVersion == Wire.protocolVersion else { return .lost(.unsupportedVersion) }
        guard new.tv.id.lowercased() == tvID.lowercased() else { return .final(.identityChanged) }
        if snapshot == nil { lock.withLock { connections += 1 } }
        snapshot = new
        update(run) { $0 = TVState(connection: .connected, snapshot: new) }
        return nil
    }

    private func announce(_ run: Int, _ update: CommandUpdate) {
        lock.withLock {
            guard run == self.run else { return }
            for reader in commandReaders.values { reader.yield(update) }
        }
    }

    private func end(_ error: ReceiverError) -> End {
        switch error {
        case .refused(let refusal) where refusal.code == .unauthorized: .final(.revoked)
        case .refused(let refusal): .lost(.refused(status: refusal.status), retryAfter: refusal.retryAfter)
        case .identityChanged: .final(.identityChanged)
        case .unreadable: .lost(.unsupportedVersion)
        case .unreachable, .timedOut, .cancelled: .lost(.unreachable)
        }
    }
}

extension ConnectionState {
    /// It stays so until the TV is paired again.
    public var isFinal: Bool { self == .identityChanged || self == .revoked }
}

/// True for the first who asks.
final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var asked = false

    func first() -> Bool {
        lock.withLock {
            defer { asked = true }
            return !asked
        }
    }
}
