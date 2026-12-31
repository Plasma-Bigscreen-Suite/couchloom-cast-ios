import CouchloomProtocol
import Foundation

/// The one classification of every share: does the person mean the link, the files, or is it unclear?
///
/// - A link that names something on a known service with one picture that can be its artwork is the link:
///   posters, logos and album art are how media apps decorate one.
/// - The same link with anything else (several pictures, a video, a photo from the camera) is unclear.
/// - Any other link next to files is a caption, and the files are what is shared; unless the app shared the
///   address by itself, or it is one of a media service that names nothing, which is unclear again.
/// - Files that cannot be sent never stand in the way of a link.
public enum ShareIntake {
    public static let mostFiles = 50
    /// The TV has its own, smaller limit.
    public static let largestFile: Int64 = 8 << 30
    /// Artwork is well below this; a photo from a camera is usually above.
    static let largestArtwork: Int64 = 3 << 20

    public static func evaluate(_ content: SharedContent) -> ShareOutcome {
        let words = (content.addresses + content.texts).filter { !$0.allSatisfy(\.isWhitespace) }
        var links = SharedLink.links(in: words.joined(separator: "\n"))
        if links.isEmpty, let html = content.html { links = SharedLink.links(inHTML: html) }
        if content.files.isEmpty {
            if !links.isEmpty { return .links(links) }
            return .refused(words.isEmpty && content.html == nil ? .empty : .noLink)
        }
        let refusal = refusal(of: content.files)
        if links.isEmpty { return refusal.map(ShareOutcome.refused) ?? .files(content.files) }
        let namesMedia = links.contains(where: MediaLinks.namesMedia)
        if refusal != nil || (namesMedia && isArtwork(content.files)) { return .links(links) }
        let ofAService = content.files.count == 1 && links.contains { MediaLinks.match($0) != nil }
        return namesMedia || ofAService || !content.addresses.isEmpty
            ? .choose(links, content.files) : .files(content.files)
    }

    /// Why the files cannot be sent; nil when they can.
    private static func refusal(of files: [SharedFile]) -> ShareRefusal? {
        if files.count > mostFiles { return .tooMany }
        if files.contains(where: { $0.kind == .other }) { return .unsupported }
        return files.contains { ($0.size ?? 0) > largestFile } ? .tooLarge : nil
    }

    /// One picture that an app may have added to a link: not as large or named like a photo.
    private static func isArtwork(_ files: [SharedFile]) -> Bool {
        guard files.count == 1, files[0].kind == .photo else { return false }
        let camera = #"^(IMG|PXL|DSC|DCIM|MVIMG|Screenshot)[-_ ]?\d"#
        let looksTaken = files[0].name?.range(of: camera, options: [.regularExpression, .caseInsensitive]) != nil
        return !looksTaken && (files[0].size ?? 0) <= largestArtwork
    }
}
