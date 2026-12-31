import CouchloomProtocol
import Foundation

/// What another app shared, as far as it is known without reading the files.
public struct SharedContent: Sendable {
    /// The words of the share: captions, titles, text.
    public var texts: [String]
    /// The web addresses that were shared as addresses, not only mentioned in a text.
    public var addresses: [String]
    /// It repeats the text with more links around it, so it counts only when nothing else has one.
    public var html: String?
    public var files: [SharedFile]

    public init(texts: [String] = [], addresses: [String] = [], html: String? = nil, files: [SharedFile] = []) {
        self.texts = texts
        self.addresses = addresses
        self.html = html
        self.files = files
    }
}

/// One shared file. Its bytes stay where they are until `copy` is called.
public struct SharedFile: Sendable {
    public enum Kind: Sendable, Hashable {
        case photo, video, audio
        /// Nothing a TV plays: a document, a folder, a contact.
        case other
    }

    /// As the sharing app calls it; may lack its ending, or be missing.
    public var name: String?
    /// Such as "image/jpeg"; nil when the system knows none for the type.
    public var mime: String?
    public var kind: Kind
    /// In bytes, when it is known.
    public var size: Int64?
    /// Puts a copy into a folder and returns where it is. The copy belongs to the caller.
    public var copy: @Sendable (_ folder: URL) async throws -> URL

    public init(
        name: String?, mime: String?, kind: Kind, size: Int64? = nil,
        copy: @escaping @Sendable (_ folder: URL) async throws -> URL
    ) {
        self.name = name
        self.mime = mime
        self.kind = kind
        self.size = size
        self.copy = copy
    }
}

/// What to do with a share.
public enum ShareOutcome: Sendable {
    /// At least one link.
    case links([SharedLink])
    case files([SharedFile])
    /// It may mean its link or its files, and only the person knows which.
    case choose([SharedLink], [SharedFile])
    case refused(ShareRefusal)
}

public enum ShareRefusal: Sendable, Hashable, CaseIterable {
    case empty, noLink, unsupported, tooMany, tooLarge
    /// The sharing app did not hand a file over.
    case unreadable

    /// What the person reads.
    public var sentence: String {
        switch self {
        case .empty: "Nothing was shared."
        case .noLink: "There’s no web link in what you shared."
        case .unsupported: "Couchloom Cast can send photos, videos, music and links."
        case .tooMany: "That’s too many items at once. Share up to \(ShareIntake.mostFiles)."
        case .tooLarge: "That file is too large to send."
        case .unreadable: "That app shared a file Couchloom Cast isn’t allowed to read."
        }
    }
}
