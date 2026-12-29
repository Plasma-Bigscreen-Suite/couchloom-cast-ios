import CouchloomCore
import CouchloomProtocol
import CouchloomTestSupport
import Foundation
import Testing

@testable import CouchloomClient

@Suite struct TransferUploadTests {
    private struct Source: UploadSource {
        var length: Int64 = 10
        var given = 10
        func size() async throws -> Int64 { length }
        func read(offset: Int64, count: Int) async throws -> Data {
            if given < 0 { throw CocoaError(.fileReadNoPermission) }
            return Data(count: min(count, given))
        }
    }

    private static func transfer(_ state: String) -> JSON {
        ["transfer_id": "t", "name": "n", "size": 10, "received": 10, "state": .string(state)]
    }

    /// A TV that is still checking the file after its last byte; `state` answers each look at it.
    private func run(
        _ source: Source = Source(), chunk: Int = 65536, _ state: @escaping StubTransport.Answer
    ) async -> (error: UploadError?, transport: StubTransport) {
        let transport = StubTransport { request in
            switch request.method {
            case "POST": return (["transfer_id": "t", "chunk": JSON(chunk)] as JSON).response
            case "PUT": return Self.transfer("validating").response
            case "DELETE": return JSON.object([:]).response
            default: return try await state(request)
            }
        }
        let upload = TransferUpload(
            client: HTTPReceiverClient(transport: transport, timing: atOnce), source: source, name: "n", timing: atOnce)
        do throws(UploadError) {
            try await upload.run()
            return (nil, transport)
        } catch {
            return (error, transport)
        }
    }

    private static func snapshot(_ state: String) -> HTTPResponse {
        var json = JSON.fixture("responses/snapshot-device.json")
        json["transfers"] = [transfer(state)]
        return json.response
    }

    @Test func itAsksUntilTheTVIsDone() async {
        let looks = Box(0)
        let result = await run { _ in
            let count = looks.change { count -> Int in
                count += 1
                return count
            }
            if count == 1 { throw TransportError.timedOut }
            return Self.snapshot(count < 4 ? "validating" : "ready")
        }
        #expect(result.error == nil && looks.value == 4)
    }

    @Test func itDoesNotAskForEver() async {
        let result = await run { _ in Self.snapshot("validating") }
        #expect(result.error == .receiver(.timedOut))
        #expect(result.transport.requests.last?.method == "DELETE")
    }

    @Test func aRefusalWhileItIsChecked() async {
        let result = await run { _ in HTTPResponse(status: 401) }
        #expect(result.error == .receiver(.refused(Refusal(code: .unauthorized, status: 401))))
    }

    @Test func aFileThatChanges() async {
        #expect(await run(Source(given: 3)) { _ in Self.snapshot("ready") }.error == .sourceUnavailable)
        #expect(await run(Source(given: -1)) { _ in Self.snapshot("ready") }.error == .sourceUnavailable)
    }

    @Test(arguments: [(1, 65536), (1 << 20, 1 << 20), (1 << 30, 8 << 20)])
    func piecesHaveASensibleSize(_ said: Int, _ used: Int) async {
        let source = Source(length: 9 << 20, given: .max)
        let result = await run(source, chunk: said) { _ in Self.snapshot("ready") }
        #expect(result.transport.requests.first { $0.method == "PUT" }?.body?.count == used)
    }

    @Test(arguments: [
        ("a.mp4", "a.mp4"), ("../a\\b\n.mp4", ".._a_b_.mp4"), ("", "Shared file"),
        (String(repeating: "x", count: 200) + ".mp4", String(repeating: "x", count: 116) + ".mp4"),
        (String(repeating: "x", count: 200), String(repeating: "x", count: 120)),
        ("a." + String(repeating: "x", count: 200), "a." + String(repeating: "x", count: 118)),
    ])
    func names(_ name: String, _ clean: String) { #expect(TransferUpload.cleaned(name) == clean) }

    @Test func mediaTypes() {
        #expect(TransferUpload.mediaType("image/svg+xml") == "image/svg+xml")
        for text in ["", "video", "a b/c", "video/" + String(repeating: "x", count: 130)] {
            #expect(TransferUpload.mediaType(text) == nil)
        }
    }
}
