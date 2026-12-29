import CouchloomClient
import CouchloomCore
import CouchloomProtocol
import CouchloomTestSupport
import Foundation
import Testing

@Suite struct TransferTests {
    private final class Progress: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [Int64] = []
        var sent: [Int64] { lock.withLock { all } }
        func add(_ sent: Int64) { lock.withLock { all.append(sent) } }
    }

    private static let bytes = Data((0..<150_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })

    private func with(_ bytes: Data = bytes, _ body: (Pair, URL) async throws -> Void) async throws {
        let pair = try await Pair()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mov")
        try bytes.write(to: file)
        defer {
            pair.stop()
            try? FileManager.default.removeItem(at: file)
        }
        try await body(pair, file)
    }

    private func upload(_ pair: Pair, _ file: URL) -> TransferUpload {
        TransferUpload(
            client: pair.client, source: FileUploadSource(url: file), name: "a/b.mov", mime: "video/quicktime",
            timing: pair.waits.timing)
    }

    @Test func aFileInPieces() async throws {
        try await with { pair, file in
            let progress = Progress()
            let transfer = try await upload(pair, file).run { sent, size in
                #expect(size == 150_000)
                progress.add(sent)
            }
            #expect(transfer.state == .ready && transfer.received == 150_000)
            #expect(progress.sent == [65536, 131072, 150_000])
            #expect(pair.tv.file(transfer.transferID) == Self.bytes)
            #expect(pair.tv.queries(of: "PUT /transfers/*") == ["offset=0", "offset=65536", "offset=131072"])
            let created: JSON = ["name": "a_b.mov", "size": 150_000, "mime": "video/quicktime"]
            #expect(pair.tv.bodies(of: "POST /transfers") == [created])
            #expect(pair.tv.count(of: "DELETE /transfers/*") == 0)
        }
    }

    @Test func theTVChecksItFirst() async throws {
        try await with { pair, file in
            pair.tv.takeFiles(chunk: 1 << 20, end: "validating")
            let run = Task { try await upload(pair, file).run() }
            try await eventually { pair.waits.recorded.count > 2 }
            pair.tv.finishTransfer("t-1", "ready")
            #expect(try await run.value.state == .ready)
            #expect(pair.tv.count(of: "PUT /transfers/*") == 1)
        }
    }

    @Test func aFileTheTVCannotUse() async throws {
        try await with { pair, file in
            pair.tv.takeFiles(end: "failed")
            await #expect(throws: UploadError.rejected) { try await upload(pair, file).run() }
            #expect(pair.tv.count(of: "DELETE /transfers/*") == 1)
        }
    }

    @Test func noRoom() async throws {
        try await with { pair, file in
            pair.tv.refuse("POST /transfers", "too_large")
            await #expect(throws: UploadError.self) { try await upload(pair, file).run() }
            #expect(pair.tv.requests == ["POST /transfers"])
        }
    }

    @Test func aBrokenLinkLeavesNothingBehind() async throws {
        try await with { pair, file in
            pair.tv.cut("PUT /transfers/*")
            await #expect(throws: UploadError.receiver(.unreachable)) { try await upload(pair, file).run() }
            #expect(pair.tv.file("t-1") == nil && pair.tv.count(of: "DELETE /transfers/*") == 1)
        }
    }

    @Test func givingUpLeavesNothingBehind() async throws {
        try await with { pair, file in
            pair.tv.delay("PUT /transfers/*", by: .seconds(1))
            let run = Task { try await upload(pair, file).run() }
            try await eventually { pair.tv.count(of: "PUT /transfers/*") == 1 }
            run.cancel()
            await #expect(throws: UploadError.receiver(.cancelled)) { try await run.value }
            #expect(pair.tv.count(of: "DELETE /transfers/*") == 1)
        }
    }

    @Test func filesThatCannotBeSent() async throws {
        try await with(Data()) { pair, file in
            await #expect(throws: UploadError.empty) { try await upload(pair, file).run() }
            try FileManager.default.removeItem(at: file)
            await #expect(throws: UploadError.sourceUnavailable) { try await upload(pair, file).run() }
            #expect(pair.tv.requests.isEmpty)
        }
    }
}
