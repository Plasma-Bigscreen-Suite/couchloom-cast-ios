import CouchloomClient
import CouchloomProtocol
import Foundation
import Observation

/// What this device has cast to the TV: for Home and for Cast history.
@MainActor @Observable public final class HistoryModel {
    public private(set) var rows: [HistoryRow] = []
    /// False when the TV keeps no history, or this device may not use it.
    public private(set) var isOn = true
    /// The rows are what the TV said.
    public private(set) var isLoaded = false
    /// Why they could not be read.
    public private(set) var problem: String?
    @ObservationIgnored private let context: FeatureContext

    public init(_ context: FeatureContext) { self.context = context }

    /// Changes when the rows have to be read again: after a new connection, and when something else plays.
    public var occasion: [String] {
        guard context.tv.status == .connected else { return [] }
        return ["connected", context.tv.snapshot?.nowPlaying?.value?.itemID ?? ""]
    }

    public func load() async {
        guard context.tv.status == .connected else { return }
        guard context.tv.snapshot?.you.permissions.history == true else { return adopt([], isOn: false) }
        do throws(ReceiverError) {
            let history = try await context.client.history()
            adopt(history.items, isOn: history.enabled)
        } catch  where error.code == .forbidden {
            adopt([], isOn: false)
        } catch  where error == .cancelled {
            // The screen is gone; another one asks again.
        } catch {
            problem = error.sentence
        }
    }

    private func adopt(_ rows: [HistoryRow], isOn: Bool) {
        self.rows = rows
        self.isOn = isOn
        isLoaded = true
        problem = nil
    }

    /// The latest casts, without the one that is on the TV now.
    public func recent(_ count: Int) -> [HistoryRow] {
        let title = context.tv.snapshot?.nowPlaying?.value?.media.title
        return Array(rows.filter { $0.title == nil || $0.title != title }.prefix(count))
    }

    /// Opens the preview for casting it again. Nothing is sent.
    public func replay(_ id: String) { context.navigator.open(.preview(PreviewRequest(.history(id: id)))) }

    public func remove(_ id: String) {
        change { client throws(ReceiverError) in try await client.deleteHistoryRow(id: id) }
    }

    public func clear() { change { client throws(ReceiverError) in try await client.clearHistory() } }

    /// Whether other people see what this device casts from now on.
    public var isPrivate: Bool { context.tv.isPrivate }

    public func setPrivate(_ on: Bool) {
        Task { [context] in
            do throws(ReceiverError) { try await context.tv.setPrivate(on) } catch { context.say(error) }
        }
    }

    private func change(_ request: @escaping FeatureContext.TVRequest) {
        Task { if await context.request(request) { await load() } }
    }
}

/// The rows of one day, the latest first.
public struct HistoryDay: Sendable, Equatable, Identifiable {
    public var id: Date { day }
    /// Its first moment.
    public let day: Date
    public let rows: [HistoryRow]

    public static func days(of rows: [HistoryRow], in calendar: Calendar = .current) -> [HistoryDay] {
        Dictionary(grouping: rows) { calendar.startOfDay(for: $0.at) }
            .map { HistoryDay(day: $0, rows: $1.sorted { $0.at > $1.at }) }
            .sorted { $0.day > $1.day }
    }
}
