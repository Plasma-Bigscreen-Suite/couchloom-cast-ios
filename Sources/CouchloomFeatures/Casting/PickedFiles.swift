import Foundation

/// The files a person picked, as copies of the app's own: what a picker gives is gone after a moment.
///
/// The copy takes no space where the system can share it, and is on this device only until it is sent.
public enum PickedFiles {
    static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("picked")

    /// Copies a file. `mime` is what the system says it is.
    public static func keep(_ url: URL, mime: String?) throws -> PickedFile {
        let isGuarded = url.startAccessingSecurityScopedResource()
        defer { if isGuarded { url.stopAccessingSecurityScopedResource() } }
        // Two files may have the same name.
        let place = folder.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        let copy = place.appendingPathComponent(url.lastPathComponent)
        try FileManager.default.copyItem(at: url, to: copy)
        return PickedFile(url: copy, name: url.lastPathComponent, mime: mime ?? "application/octet-stream")
    }

    /// Removes copies that were made a day ago or earlier: nothing is sent that long.
    public static func removeOld(now: Date = Date()) {
        let all = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.creationDateKey])
        for place in all ?? [] {
            let made = try? place.resourceValues(forKeys: [.creationDateKey]).creationDate
            if now.timeIntervalSince(made ?? .distantPast) > 86_400 { try? FileManager.default.removeItem(at: place) }
        }
    }
}
