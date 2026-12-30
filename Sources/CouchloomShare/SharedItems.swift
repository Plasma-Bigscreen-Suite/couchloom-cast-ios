import Foundation
import UniformTypeIdentifiers

/// The sharing app did not give what it had announced.
public struct ShareUnreadable: Error, Sendable, Equatable {
    public init() {}
}

/// Reads what the share sheet hands over. Texts and addresses are read at once; of a file only its type and
/// name, because an extension has little memory: `SharedFile.copy` has the system write it to disk.
public struct SharedItems: @unchecked Sendable {
    // Not sendable by itself. It is only read, and an attachment may be asked from any thread.
    private let items: [NSExtensionItem]

    /// The most of one text that is read, in bytes.
    static let longestText = 64 * 1024

    public init(_ items: [NSExtensionItem]) { self.items = items }

    public func content() async -> SharedContent {
        var content = SharedContent()
        for item in items {
            content.texts += [item.attributedTitle?.string, item.attributedContentText?.string].compactMap { $0 }
            for attachment in (item.attachments ?? []).map(Attachment.init) { await attachment.read(into: &content) }
        }
        return content
    }
}

/// One thing that is shared.
private struct Attachment: @unchecked Sendable {
    let item: NSItemProvider
    let types: [UTType]

    init(_ item: NSItemProvider) {
        self.item = item
        types = item.registeredTypeIdentifiers.compactMap { UTType($0) }
    }

    func first(_ type: UTType) -> UTType? { types.first { $0.conforms(to: type) } }

    func read(into content: inout SharedContent) async {
        if let type = types.playable {
            var name = item.suggestedName
            if name == nil, first(.fileURL) != nil { name = await url()?.lastPathComponent }
            content.files.append(
                SharedFile(name: name, mime: type.preferredMIMEType, kind: type.sharedKind) {
                    try await copy(type, to: $0)
                })
        } else if first(.fileURL) != nil {
            await content.files.append(file(at: url()))
        } else if let words = await sentence() {
            content.texts.append(words)
        } else if first(.url) != nil {
            if let url = await url() { content.addresses.append(url.absoluteString) }
        } else if let type = first(.plainText) {
            if let text = await text(type) { content.texts.append(text) }
        } else if let type = first(.html) {
            content.html = await text(type) ?? content.html
        } else {
            content.files.append(file(at: nil))
        }
    }

    /// The text of something that also claims to be an address, when it is more than one: the system would
    /// make a single, wrong address of a sentence with links in it.
    private func sentence() async -> String? {
        guard first(.url) != nil, let type = first(.plainText), let text = await text(type) else { return nil }
        return text.contains(where: \.isWhitespace) ? text : nil
    }

    /// A file whose type only its name tells.
    private func file(at url: URL?) -> SharedFile {
        let type = url.flatMap { UTType(filenameExtension: $0.pathExtension) }
        return SharedFile(
            name: url?.lastPathComponent ?? item.suggestedName, mime: type?.preferredMIMEType,
            kind: type?.sharedKind ?? .other, size: url?.fileSize
        ) { try FileCopy.make(of: try given(url), in: $0) }
    }

    private func url() async -> URL? {
        try? await answer { done in
            item.loadObject(ofClass: NSURL.self) { url, _ in done(Result { try given(url as? NSURL) as URL }) }
        }
    }

    /// The beginning of a text. Apps hand one over as a string, as bytes or as a file.
    private func text(_ type: UTType) async -> String? {
        try? await answer { done in
            item.loadItem(forTypeIdentifier: type.identifier) { item, _ in done(Result { try words(given(item)) }) }
            return nil
        }
    }

    private func words(_ item: any NSSecureCoding) throws -> String {
        let bytes: Data
        switch item {
        case let text as String: bytes = Data(text.utf8.prefix(SharedItems.longestText))
        case let data as Data: bytes = data.prefix(SharedItems.longestText)
        case let file as URL: bytes = try beginning(of: file)
        default: throw ShareUnreadable()
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private func beginning(of file: URL) throws -> Data {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        return try handle.read(upToCount: SharedItems.longestText) ?? Data()
    }

    private func copy(_ type: UTType, to folder: URL) async throws -> URL {
        try await answer { done in
            // The system takes its file away when this returns.
            item.loadFileRepresentation(forTypeIdentifier: type.identifier) { file, _ in
                done(Result { try FileCopy.take(given(file), to: folder) })
            }
        }
    }

    private func given<Value>(_ value: Value?) throws -> Value {
        guard let value else { throw ShareUnreadable() }
        return value
    }

    /// Waits for the sharing app. It may never answer: cancelling the task ends the wait.
    private func answer<Value: Sendable>(
        _ ask: (@escaping @Sendable (Result<Value, any Error>) -> Void) -> Progress?
    ) async throws -> Value {
        let (answers, reader) = AsyncThrowingStream.makeStream(of: Value.self)
        let progress = ask { result in
            reader.yield(with: result)
            reader.finish()
        }
        for try await value in answers { return value }
        progress?.cancel()
        throw CancellationError()
    }
}

extension [UTType] {
    /// The one to send of the types an item has. A camera's raw picture often comes with an ordinary one,
    /// which is what a TV can show.
    fileprivate var playable: UTType? {
        let common: [UTType] = [.jpeg, .png, .gif, .webP, .heic, .heif]
        let media = filter { $0.sharedKind != .other }
        return media.first { $0.sharedKind != .photo || common.contains($0) } ?? media.first
    }
}

extension UTType {
    fileprivate var sharedKind: SharedFile.Kind {
        if conforms(to: .image) { return .photo }
        if conforms(to: .audio) { return .audio }
        return conforms(to: .audiovisualContent) ? .video : .other
    }
}

extension URL {
    fileprivate var fileSize: Int64? {
        (try? resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map(Int64.init)
    }
}
