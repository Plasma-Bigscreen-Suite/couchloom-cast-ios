import CouchloomCore
import CouchloomTestSupport
import CouchloomTransport
import Foundation
import Testing

/// The TV's side of a socket in the tests: `close` and the task that reads may run at the same time, as when
/// `FakeReceiver` revokes a phone.
@Suite struct ServerSocketTests {
    @Test func closingWhileAnotherTaskReads() async throws {
        let server = try LoopbackServer(identity: .tvA) { _ in
            .webSocket { socket in
                let (heard, listener) = AsyncStream.makeStream(of: Void.self)
                let reader = Task {
                    while let frame = await socket.receive() {
                        listener.yield()
                        if case .close = frame { return }
                    }
                }
                // In the middle of what the phone sends.
                for await _ in heard { break }
                await socket.close(code: 4401)
                await reader.value
            }
        }
        let port = try await server.start()
        defer { server.stop() }
        let message = String(repeating: "x", count: 300)
        try await withThrowingTaskGroup(of: Int?.self) { group in
            for _ in 0..<8 {
                group.addTask {
                    let transport = URLSessionReceiverTransport(
                        address: "127.0.0.1", port: port, trust: .pinned(TestIdentity.tvA.pin, bearerToken: nil))
                    defer { transport.invalidate() }
                    var last: Int?
                    for _ in 0..<25 {
                        let connection = try await transport.connect(path: "/events")
                        // Something to read for both, until the TV's close frame arrives.
                        let talking = Task {
                            while !Task.isCancelled { try await connection.send(.text(message)) }
                        }
                        do { while true { _ = try await connection.receive() } } catch {
                            last = (error as? WebSocketClose)?.code
                        }
                        talking.cancel()
                        #expect(last == 4401)
                    }
                    return last
                }
            }
            try await group.waitForAll()
        }
    }

    @Test func everyFrameIsReadWholeByOneOfTheReaders() async throws {
        let (texts, writer) = AsyncStream.makeStream(of: String.self)
        let server = try LoopbackServer(identity: .tvA) { _ in
            .webSocket { socket in
                await withTaskGroup(of: Void.self) { group in
                    for _ in 0..<4 {
                        group.addTask {
                            while case .text(let text)? = await socket.receive() { writer.yield(text) }
                        }
                    }
                }
                writer.finish()
            }
        }
        let port = try await server.start()
        defer { server.stop() }
        let transport = URLSessionReceiverTransport(
            address: "127.0.0.1", port: port, trust: .pinned(TestIdentity.tvA.pin, bearerToken: nil))
        defer { transport.invalidate() }
        let connection = try await transport.connect(path: "/events")
        let sent = (0..<500).map { "\($0) " + String(repeating: "y", count: $0) }
        for text in sent { try await connection.send(.text(text)) }
        await connection.close(code: 1000, reason: nil)
        var got: Set<String> = []
        for await text in texts { got.insert(text) }
        #expect(got == Set(sent))
    }
}
