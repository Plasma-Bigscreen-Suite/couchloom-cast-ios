import CouchloomClient
import CouchloomProtocol
import Foundation
import Observation

/// A place in the queue. What another person keeps private has a place and nothing else.
public struct QueueRow: Sendable, Equatable, Identifiable {
    public let id: String
    public let item: QueueItem?

    static func rows(of queue: PlayQueue) -> [QueueRow] {
        queue.items.enumerated().map { index, item in
            QueueRow(id: item.value?.itemID ?? "private-\(index)", item: item.value)
        }
    }
}

/// The shared queue: the TV's order, with at most one move on top that the TV has not confirmed.
/// When the queue changed meanwhile the TV's order wins, and the person is told.
@MainActor @Observable public final class QueueModel {
    /// A move on its way.
    private struct Move {
        var id: String
        var before: String?
        /// The revision of the queue the person saw.
        var base: Int
    }

    /// Why the queue is not as the person left it.
    public private(set) var notice: String?
    private var move: Move?
    /// The queue of the last answer, which can come before the event that says the same.
    private var answer: (session: String, queue: PlayQueue)?
    @ObservationIgnored private let context: FeatureContext

    public init(_ context: FeatureContext) { self.context = context }

    private var queue: PlayQueue? {
        guard let snapshot = context.tv.snapshot else { return nil }
        if let answer, answer.session == snapshot.sessionID,
            answer.queue.revision ?? 0 > snapshot.queue.revision ?? 0
        {
            return answer.queue
        }
        return snapshot.queue
    }

    public var rows: [QueueRow] {
        guard let queue else { return [] }
        let rows = QueueRow.rows(of: queue)
        guard let move, queue.revision ?? 0 <= move.base else { return rows }
        return Self.moved(rows, move.id, before: move.before)
    }

    /// The item whose move the TV has not confirmed yet.
    public var movingID: String? { move?.id }
    public var contributors: Int { queue?.contributors ?? 0 }

    /// Who added what is in the queue, each once.
    public var people: [String] {
        rows.compactMap { $0.item?.sender.name }.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    public func sayWhoAdded() {
        context.navigator.say(people.isEmpty ? "No one yet" : "Added by \(people.joined(separator: ", "))")
    }

    // MARK: Moving

    public func canMove(_ row: QueueRow) -> Bool { move == nil && row.item?.may(.move) == true }
    public func canMoveUp(_ row: QueueRow) -> Bool { canMove(row) && slotUp(row.id) != nil }
    public func canMoveDown(_ row: QueueRow) -> Bool { canMove(row) && row.id != rows.last?.id }

    public func moveUp(_ id: String) { if let slot = slotUp(id) { move(id, to: slot) } }
    public func moveDown(_ id: String) { if let index = index(of: id) { move(id, to: index + 2) } }
    /// As a list tells it after a row was dragged.
    public func move(_ from: IndexSet, _ to: Int) { if let index = from.first { move(rows[index].id, to: to) } }

    private func index(of id: String) -> Int? { rows.firstIndex { $0.id == id } }
    /// The nearest place above that can be named: a private item has no name.
    private func slotUp(_ id: String) -> Int? { index(of: id).flatMap { rows[..<$0].lastIndex { $0.item != nil } } }

    /// Moves an item in front of the row that is at `slot` now. What stands there may be private; then it
    /// goes in front of the next one that is not.
    private func move(_ id: String, to slot: Int) {
        let rows = rows
        guard let row = rows.first(where: { $0.id == id }), canMove(row), let queue else { return }
        let before = rows.dropFirst(slot).first { $0.item != nil && $0.id != id }?.id
        guard Self.moved(rows, id, before: before) != rows else { return }
        let base = queue.revision ?? 0
        move = Move(id: id, before: before, base: base)
        notice = nil
        Task {
            do throws(ReceiverError) {
                adopt(try await context.client.moveQueueItem(id: id, before: before, baseRevision: base))
            } catch {
                failed(error)
            }
            move = nil
        }
    }

    private static func moved(_ rows: [QueueRow], _ id: String, before: String?) -> [QueueRow] {
        guard let item = rows.first(where: { $0.id == id }) else { return rows }
        var rest = rows.filter { $0.id != id }
        rest.insert(item, at: before.flatMap { name in rest.firstIndex { $0.id == name } } ?? rest.endIndex)
        return rest
    }

    private func failed(_ error: ReceiverError) {
        if let latest = error.latestQueue {
            adopt(latest)
            notice = "The queue changed on the TV. Showing the latest order."
        } else if error.code == .notFound {
            notice = "That item left the queue on the TV."
        } else {
            context.say(error)
        }
    }

    private func adopt(_ queue: PlayQueue) {
        if let session = context.tv.snapshot?.sessionID { answer = (session, queue) }
    }

    // MARK: The rest

    public func remove(_ id: String) {
        change { client throws(ReceiverError) in try await client.removeQueueItem(id: id) }
    }

    public func retry(_ id: String) {
        change { client throws(ReceiverError) in try await client.retryQueueItem(id: id) }
    }

    private func change(_ request: @escaping @MainActor (any ReceiverClient) async throws(ReceiverError) -> PlayQueue) {
        notice = nil
        Task { await context.request { client throws(ReceiverError) in self.adopt(try await request(client)) } }
    }
}
