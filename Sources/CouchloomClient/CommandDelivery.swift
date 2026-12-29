import CouchloomCore
import CouchloomProtocol

/// Sends one cast and follows it to its end, through lost answers and lost connections.
///
/// When an answer is lost, the TV is asked whether it has the cast; it is never sent a second time by
/// itself. While something is still expected the TV is also asked after 5 seconds without news. After a
/// minute without any (or 5½ while somebody has to allow it at the TV) the cast is `unconfirmed`.
///
/// It holds the `EventStream` until the cast is over or `stop()` is called.
public actor CommandDelivery {
    public private(set) var outgoing: OutgoingCommand

    private let client: any ReceiverClient
    private let events: EventStream
    private let timing: ClientTiming
    private var hold: EventStream.Hold?
    private var tasks: [Task<Void, Never>] = []
    private var asking: Task<Void, Never>?
    private var readers: [Int: AsyncStream<OutgoingCommand>.Continuation] = [:]
    private var nextReader = 0
    private var started = false

    public init(
        command: CastCommand, client: any ReceiverClient, events: EventStream, timing: ClientTiming = .system
    ) {
        outgoing = OutgoingCommand(command: command)
        self.client = client
        self.events = events
        self.timing = timing
    }

    deinit {
        for task in tasks { task.cancel() }
        asking?.cancel()
        for reader in readers.values { reader.finish() }
    }

    /// The cast now and after each change. It ends with `stop()`.
    public func states() -> AsyncStream<OutgoingCommand> {
        let (stream, reader) = AsyncStream.makeStream(of: OutgoingCommand.self)
        nextReader += 1
        let id = nextReader
        readers[id] = reader
        reader.yield(outgoing)
        reader.onTermination = { [weak self] _ in Task { await self?.forget(id) } }
        return stream
    }

    /// Sends it. More than once does nothing.
    public func start() async {
        guard !started else { return }
        started = true
        // A cast is for the TV it was made for, whichever this stream is of.
        guard outgoing.command.tvID.lowercased() == events.tvID.lowercased() else {
            change { $0.failed(.refused(Refusal(code: .conflict, status: 409))) }
            return
        }
        hold = events.hold()
        // Listening first: news about the cast can be faster than the answer.
        let news = events.commandChanges()
        let connections = events.states()
        tasks.append(
            Task { [weak self] in
                for await update in news { await self?.heard(update) }
            })
        tasks.append(
            Task { [weak self, events] in
                var known = 0
                for await state in connections where state.connection == .connected {
                    // Counted, because a state in between can be skipped when much happens at once.
                    let count = events.connectionCount
                    if known > 0, count > known { await self?.reconnected() }
                    known = count
                }
            })
        await send()
    }

    /// The person wants it sent again. Only when the TV does not know it (`notReceived`).
    public func resend() async {
        var again = false
        change { again = $0.sendAgain() }
        if again { await send() }
    }

    /// Takes it back while it waits, at the TV or in the queue. `conflict`: it is too late.
    public func cancel() async throws(ReceiverError) {
        try await ask { client, id throws(ReceiverError) in try await client.cancelCommand(id: id) }
    }

    /// Does not wait for somebody at the TV: into the queue.
    public func moveToQueue() async throws(ReceiverError) {
        try await ask { client, id throws(ReceiverError) in try await client.moveCommandToQueue(id: id) }
    }

    /// Opens the app's screen again (`CastStage.partial`).
    public func show() async throws(ReceiverError) {
        try await ask { client, id throws(ReceiverError) in try await client.showCommand(id: id) }
    }

    /// Follows it no longer. What the TV does goes on.
    public func stop() {
        for task in tasks { task.cancel() }
        tasks = []
        asking?.cancel()
        asking = nil
        hold?.release()
        hold = nil
        for reader in readers.values { reader.finish() }
        readers = [:]
    }

    // MARK: Internals

    private func send() async {
        do throws(ReceiverError) {
            let result = try await client.send(outgoing.command)
            change { $0.answered(result) }
        } catch {
            change { $0.failed(error) }
        }
        followSilence()
    }

    private func ask(
        _ request: @Sendable (any ReceiverClient, String) async throws(ReceiverError) -> CommandResult
    ) async throws(ReceiverError) {
        do throws(ReceiverError) {
            let result = try await request(client, outgoing.command.commandID)
            change { $0.answered(result) }
        } catch {
            if case .refused(let refusal) = error, let known = refusal.command { change { $0.answered(known) } }
            throw error
        }
    }

    private func heard(_ update: CommandUpdate) { change { $0.heard(update) } }

    private func reconnected() async {
        change { $0.reconnected() }
        if outgoing.phase != .sending, outgoing.isPending || outgoing.unconfirmed { await lookUp() }
    }

    private func lookUp() async {
        do throws(ReceiverError) {
            let result = try await client.command(id: outgoing.command.commandID)
            change { $0.answered(result) }
        } catch {
            change { $0.lookupFailed(error) }
        }
    }

    /// Starts to count the silence of the TV, when something is expected from it.
    private func followSilence() {
        guard asking == nil, outgoing.isPending, outgoing.phase != .sending else { return }
        let timing = timing
        asking = Task { [weak self, outgoing] in
            var silence = Duration.zero
            var known = outgoing
            while (try? await timing.sleep(ClientTiming.commandPoll)) != nil {
                silence += ClientTiming.commandPoll
                guard let next = await self?.silent(for: &silence, since: known) else { return }
                known = next
            }
        }
    }

    /// One turn of the count: nil when it is over.
    private func silent(for silence: inout Duration, since known: OutgoingCommand) async -> OutgoingCommand? {
        if outgoing.isPending, outgoing.phase != .sending { await lookUp() }
        let said = known.result?.status != outgoing.result?.status || known.result?.detail != outgoing.result?.detail
        if said { silence = .zero }
        guard outgoing.isPending, !Task.isCancelled else {
            asking = nil
            return nil
        }
        let limit = outgoing.stage == .awaitingApproval ? ClientTiming.approvalLimit : ClientTiming.commandLimit
        if silence >= limit {
            asking = nil
            change { $0.givenUp() }
            return nil
        }
        return outgoing
    }

    private func change(_ body: (inout OutgoingCommand) -> Void) {
        var new = outgoing
        body(&new)
        guard new != outgoing else { return }
        outgoing = new
        for reader in readers.values { reader.yield(new) }
        if new.result?.status.isTerminal == true || new.phase == .rejected {
            hold?.release()
            hold = nil
        }
        followSilence()
    }

    private func forget(_ reader: Int) { readers[reader] = nil }
}
