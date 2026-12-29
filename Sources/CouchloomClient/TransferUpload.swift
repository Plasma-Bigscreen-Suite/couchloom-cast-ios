import CouchloomProtocol
import Foundation

/// Sends one file to the TV, a piece at a time, and waits until the TV has checked it. Afterwards it is
/// resolved like a link: `ResolveInput.transfer(id:)`.
///
/// When it fails or its task is cancelled, the TV's part of the file is deleted.
public struct TransferUpload: Sendable {
    /// What one request may carry, whatever the TV says.
    static let chunkSizes = 64 * 1024...8 * 1024 * 1024

    private let client: any ReceiverClient
    private let source: any UploadSource
    private let name: String
    private let mime: String?
    private let timing: ClientTiming

    /// `name` is made fit for the TV: no folders, no control characters, at most 120 characters. A `mime`
    /// that is not a media type is left out.
    public init(
        client: any ReceiverClient, source: any UploadSource, name: String, mime: String? = nil,
        timing: ClientTiming = .system
    ) {
        self.client = client
        self.source = source
        self.name = Self.cleaned(name)
        self.mime = mime.flatMap(Self.mediaType)
        self.timing = timing
    }

    /// Sends it. `progress` gets the bytes the TV has and the size of the file, after each piece.
    @discardableResult
    public func run(progress: @Sendable (_ sent: Int64, _ size: Int64) -> Void = { _, _ in }) async throws(UploadError)
        -> Transfer
    {
        let size: Int64
        do { size = try await source.size() } catch { throw .sourceUnavailable }
        guard size > 0 else { throw .empty }
        let created: TransferCreated
        do throws(ReceiverError) {
            created = try await client.createTransfer(TransferCreate(name: name, size: size, mime: mime))
        } catch {
            throw .receiver(error)
        }
        do throws(UploadError) {
            let last = try await send(size, to: created, progress)
            return try await checked(last)
        } catch {
            // In a task of its own, so that it is also done when this one is cancelled.
            await Task { [client] in try? await client.deleteTransfer(id: created.transferID) }.value
            throw error
        }
    }

    private func send(
        _ size: Int64, to created: TransferCreated, _ progress: @Sendable (Int64, Int64) -> Void
    ) async throws(UploadError) -> Transfer {
        let chunk = Int64(min(max(created.chunk, Self.chunkSizes.lowerBound), Self.chunkSizes.upperBound))
        var sent: Int64 = 0
        var last: Transfer?
        while sent < size {
            let count = Int(min(chunk, size - sent))
            let data: Data
            do { data = try await source.read(offset: sent, count: count) } catch { throw .sourceUnavailable }
            guard data.count == count else { throw .sourceUnavailable }
            do throws(ReceiverError) {
                last = try await client.sendChunk(data, transferID: created.transferID, offset: sent)
            } catch {
                throw .receiver(error)
            }
            sent += Int64(count)
            progress(sent, size)
        }
        guard let last else { throw .empty }
        return last
    }

    /// The TV checks the file after its last byte.
    private func checked(_ last: Transfer) async throws(UploadError) -> Transfer {
        var transfer = last
        for _ in 0..<ClientTiming.transferPolls {
            switch transfer.state {
            case .ready: return transfer
            case .failed, .canceled: throw .rejected
            default: break
            }
            do { try await timing.sleep(ClientTiming.transferPoll) } catch { throw .receiver(.cancelled) }
            do throws(ReceiverError) {
                let all = try await client.snapshot().transfers
                transfer = all.first { $0.transferID == last.transferID } ?? transfer
            } catch {
                guard error == .unreachable || error == .timedOut else { throw .receiver(error) }
            }
        }
        throw .receiver(.timedOut)
    }

    static func cleaned(_ name: String) -> String {
        let safe = String(
            String.UnicodeScalarView(
                name.unicodeScalars.map {
                    "/\\".unicodeScalars.contains($0) || $0.properties.generalCategory == .control ? "_" : $0
                }))
        guard !safe.isEmpty else { return "Shared file" }
        let ending =
            safe.lastIndex(of: ".").map { safe[$0...] }.flatMap { $0.unicodeScalars.count <= 16 ? $0 : nil } ?? ""
        let room = 120 - ending.unicodeScalars.count
        guard safe.unicodeScalars.count > 120 else { return safe }
        return String(String.UnicodeScalarView(safe.unicodeScalars.prefix(room))) + ending
    }

    static func mediaType(_ text: String) -> String? {
        text.range(of: #"^[A-Za-z0-9_.+-]+/[A-Za-z0-9_.+-]+$"#, options: .regularExpression) != nil && text.count <= 128
            ? text : nil
    }
}

/// A file on this device, read from disk a piece at a time.
public struct FileUploadSource: UploadSource {
    private let url: URL

    /// A file the person picked or shared may only be readable for a while; it is asked for access each time.
    public init(url: URL) { self.url = url }

    public func size() async throws -> Int64 {
        try open { Int64(try $0.seekToEnd()) }
    }

    public func read(offset: Int64, count: Int) async throws -> Data {
        try open {
            try $0.seek(toOffset: UInt64(offset))
            return try $0.read(upToCount: count) ?? Data()
        }
    }

    private func open<Value>(_ body: (FileHandle) throws -> Value) throws -> Value {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        return try body(file)
    }
}
