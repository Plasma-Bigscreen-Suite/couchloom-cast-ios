import CouchloomCore
import CouchloomTestSupport
import Foundation

@testable import CouchloomClient

/// A transport without a network: a test says what every request gets.
final class StubTransport: ReceiverTransport, @unchecked Sendable {
    typealias Answer = @Sendable (HTTPRequest) async throws -> HTTPResponse

    private let lock = NSLock()
    private var all: [HTTPRequest] = []
    private var isOver = false
    private var scripts: [[Script]]
    private let answer: Answer

    /// What a socket does, message by message.
    enum Script: Sendable {
        case message(WebSocketMessage)
        case json(JSON)
        case close(Int?)
        /// Nothing more until the client closes it.
        case wait
    }

    init(sockets: [[Script]] = [], _ answer: @escaping Answer = { _ in HTTPResponse(status: 200) }) {
        scripts = sockets
        self.answer = answer
    }

    var requests: [HTTPRequest] { lock.withLock { all } }
    var invalidated: Bool { lock.withLock { isOver } }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        lock.withLock { all.append(request) }
        return try await answer(request)
    }

    func connect(path: String) async throws -> any WebSocketConnection {
        lock.withLock { all.append(HTTPRequest(method: "UPGRADE", path: path)) }
        guard let script = lock.withLock({ scripts.isEmpty ? nil : scripts.removeFirst() }) else {
            throw TransportError.unreachable("no more sockets")
        }
        return StubSocket(script)
    }

    func invalidate() { lock.withLock { isOver = true } }
}

actor StubSocket: WebSocketConnection {
    private var script: [StubTransport.Script]
    private var closed = false

    init(_ script: [StubTransport.Script]) { self.script = script }

    func send(_ message: WebSocketMessage) async throws {}
    func close(code: Int, reason: String?) async { closed = true }

    func receive() async throws -> WebSocketMessage {
        while !closed, case .wait? = script.first { try await Task.sleep(for: .milliseconds(2)) }
        guard !closed, !script.isEmpty else { throw WebSocketClose(code: nil) }
        switch script.removeFirst() {
        case .message(let message): return message
        case .json(let json): return .text(json.text)
        case .close(let code): throw WebSocketClose(code: code)
        case .wait: throw WebSocketClose(code: nil)
        }
    }
}

/// Hands out a transport per address, and writes down which.
final class StubFactory: ReceiverTransportFactory, @unchecked Sendable {
    private let lock = NSLock()
    private var made: [(address: String, transport: StubTransport)] = []
    private let make: @Sendable (String) -> StubTransport

    init(_ make: @escaping @Sendable (String) -> StubTransport) { self.make = make }

    var addresses: [String] { lock.withLock { made.map(\.address) } }
    func transports(_ address: String) -> [StubTransport] {
        lock.withLock { made.filter { $0.address == address }.map(\.transport) }
    }

    func transport(address: String, port: Int, trust: ReceiverTrust) -> any ReceiverTransport {
        let transport = make(address)
        lock.withLock { made.append((address, transport)) }
        return transport
    }
}

/// Answers with one list after the other; the last one stays.
final class StubResolver: HostResolver, @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [[String]]
    private var asked = 0

    init(_ answers: [String]...) { self.answers = answers }

    var count: Int { lock.withLock { asked } }

    func addresses(for host: String) async throws -> [String] {
        lock.withLock {
            asked += 1
            return answers.count > 1 ? answers.removeFirst() : answers[0]
        }
    }
}

/// A value that several tasks change.
final class Box<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value { lock.withLock { stored } }
    func change<Result>(_ body: (inout Value) -> Result) -> Result { lock.withLock { body(&stored) } }
}

let atOnce = ClientTiming(sleep: { _ in try await Task.sleep(for: .milliseconds(1)) })

extension JSON {
    var response: HTTPResponse { HTTPResponse(status: 200, body: data) }
}

/// The error of a request.
func failure<Value>(_ body: () async throws(ReceiverError) -> Value) async -> ReceiverError? {
    do throws(ReceiverError) {
        _ = try await body()
        return nil
    } catch {
        return error
    }
}
