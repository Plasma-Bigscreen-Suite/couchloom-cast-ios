import CouchloomCore
import Foundation

extension SettingKey {
    /// What was shared while no TV could take it: `ShareInbox`.
    static let waitingShare = "waiting_share"
}

/// Keeps one share for the app, which is where a TV is paired. The share extension puts it in, the app takes
/// it out once. A new share replaces one that was not taken, and none waits longer than a day.
public struct ShareInbox: Sendable {
    /// What waits. The files are in the inbox's folder.
    public enum Share: Codable, Sendable, Equatable {
        case link(String)
        case files([File])
    }

    public struct File: Codable, Sendable, Equatable {
        var url: URL
        var name: String
        var mime: String
    }

    private struct Entry: Codable, Sendable {
        var share: Share
        var date: Date
        var folder: URL
        /// The files stay after that until they are too old: the app may still be sending them.
        var isTaken = false
    }

    static let longest: TimeInterval = 24 * 60 * 60

    private let settings: any SettingsStore

    public init(settings: any SettingsStore) { self.settings = settings }

    /// Keeps a share. Its files are in `folder`, which the inbox removes with them.
    func put(_ share: Share, in folder: URL, now: Date) async {
        if let old = await entry(), old.folder != folder { remove(old) }
        await settings.set(value: Entry(share: share, date: now, folder: folder), forKey: SettingKey.waitingShare)
    }

    /// The share that waits, once.
    func take(now: Date) async -> Share? {
        guard var entry = await entry() else { return nil }
        guard (0..<Self.longest).contains(now.timeIntervalSince(entry.date)) else {
            remove(entry)
            await settings.set(nil, forKey: SettingKey.waitingShare)
            return nil
        }
        guard !entry.isTaken else { return nil }
        entry.isTaken = true
        await settings.set(value: entry, forKey: SettingKey.waitingShare)
        return entry.share
    }

    private func entry() async -> Entry? { await settings.value(forKey: SettingKey.waitingShare) }
    private func remove(_ entry: Entry) { try? FileManager.default.removeItem(at: entry.folder) }
}

extension AppModel {
    /// Opens what was shared while no TV could take it; without a TV, when one is paired. For when the app
    /// comes to the front.
    public func takeWaitingShare() async {
        guard phase != .loading else { return }
        switch await ShareInbox(settings: services.settings).take(now: services.timing.now()) {
        case .link(let url)?: receive(.preview(PreviewRequest(.url(url))))
        case .files(let files)?:
            receive(.sendFiles(files.map { PickedFile(url: $0.url, name: $0.name, mime: $0.mime) }))
        case nil: break
        }
    }
}
