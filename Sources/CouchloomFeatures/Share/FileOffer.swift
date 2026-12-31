import CouchloomShare
import Foundation

/// A file that can be sent. It is not touched before `open`, so that of many shared files only the one that
/// is being sent takes room on this device.
public struct FileOffer: Sendable {
    public var name: String?
    public var mime: String?
    /// In bytes, when it is known.
    public var size: Int64?
    /// Where the file can be read.
    var open: @Sendable () async throws -> URL
    /// `open` made a copy, in a folder of its own: it goes when the TV has the file.
    var isCopy: Bool

    /// A file a person picked in the app.
    public init(_ file: PickedFile) {
        name = file.name
        mime = file.mime
        size = (try? file.url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map(Int64.init)
        open = { file.url }
        isCopy = false
    }

    /// A file another app shared. It is copied into `folder`.
    init(_ file: SharedFile, folder: URL) {
        name = file.name
        mime = file.mime
        size = file.size
        open = { try await file.copy(folder) }
        isCopy = true
    }

    /// The name to send: an app may leave the ending out.
    func fullName(at url: URL) -> String {
        guard let name else { return url.lastPathComponent }
        let ending = url.pathExtension
        return (name as NSString).pathExtension.isEmpty && !ending.isEmpty ? "\(name).\(ending)" : name
    }
}
