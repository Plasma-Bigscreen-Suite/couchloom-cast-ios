import CryptoKit
import Foundation
import Network

/// A small HTTPS and WebSocket server for tests, on every interface of the machine the tests run
/// on, with one of the test identities. It speaks HTTP/1.1 only, as the receiver does.
public final class LoopbackServer: @unchecked Sendable {
    public struct Request: Sendable, Equatable {
        public var method: String
        public var path: String
        /// Header names in lower case.
        public var headers: [String: String]
        public var body: Data
    }

    public enum Reply: Sendable {
        case http(status: Int, headers: [String: String] = [:], body: Data = Data())
        /// Accept the upgrade and run this on the socket. The connection ends when it returns.
        case webSocket(@Sendable (ServerSocket) async -> Void)
    }

    public typealias Handler = @Sendable (Request) async -> Reply

    private let listener: NWListener
    private let handler: Handler
    private let queue = DispatchQueue(label: "couchloom.test.server")
    private let lock = NSLock()
    private var seen: [Request] = []

    public init(identity: TestIdentity, handler: @escaping Handler) throws {
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(
            tls.securityProtocolOptions, sec_identity_create(identity.identity)!)
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        let parameters = NWParameters(tls: tls)
        parameters.allowLocalEndpointReuse = true
        listener = try NWListener(using: parameters, on: .any)
        self.handler = handler
    }

    /// Every request that arrived, upgrades included, in order.
    public var requests: [Request] {
        lock.withLock { seen }
    }

    /// Starts listening and returns the port.
    public func start() async throws -> Int {
        listener.newConnectionHandler = { [self] connection in
            connection.start(queue: queue)
            Task { await serve(connection) }
        }
        let ready = Ready()
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready: ready.finish(nil)
            case .failed(let error): ready.finish(error)
            default: break
            }
        }
        listener.start(queue: queue)
        if let error = await ready.wait() { throw error }
        return Int(listener.port!.rawValue)
    }

    public func stop() {
        listener.cancel()
    }

    private func serve(_ connection: NWConnection) async {
        let reader = ConnectionReader(connection)
        defer { connection.cancel() }
        while let request = await reader.request() {
            lock.withLock { seen.append(request) }
            switch await handler(request) {
            case .http(let status, let headers, let body):
                var head = "HTTP/1.1 \(status) \(status == 200 ? "OK" : "Status")\r\n"
                for (name, value) in headers { head += "\(name): \(value)\r\n" }
                head += "Content-Length: \(body.count)\r\n\r\n"
                guard await reader.write(Data(head.utf8) + body) else { return }
            case .webSocket(let run):
                guard let key = request.headers["sec-websocket-key"] else { return }
                let accept = Data(Insecure.SHA1.hash(data: Data((key + ServerSocket.guid).utf8)))
                let head =
                    "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                    + "Sec-WebSocket-Accept: \(accept.base64EncodedString())\r\n\r\n"
                guard await reader.write(Data(head.utf8)) else { return }
                await run(ServerSocket(reader))
                return
            }
        }
    }
}

/// The server's side of an accepted WebSocket. Several tasks may read from it, as `close` and the task that
/// waits for the client's messages do: each message goes whole to one of them.
public final class ServerSocket: Sendable {
    public enum Frame: Sendable, Equatable {
        case text(String)
        case binary(Data)
        /// The client's close frame, with its code when it sent one.
        case close(Int?)
    }

    static let guid = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
    private let reader: ConnectionReader
    private let turns = Turns()

    init(_ reader: ConnectionReader) {
        self.reader = reader
    }

    public func send(text: String) async {
        _ = await reader.write(Self.frame(opcode: 0x1, payload: Data(text.utf8)))
    }

    public func send(binary: Data) async {
        _ = await reader.write(Self.frame(opcode: 0x2, payload: binary))
    }

    /// Sends a close frame with this code and waits a moment for the client's own.
    public func close(code: Int, reason: String = "") async {
        let payload = Data([UInt8(code >> 8), UInt8(code & 0xFF)]) + Data(reason.utf8)
        _ = await reader.write(Self.frame(opcode: 0x8, payload: payload))
        let reader = self.reader
        await withTaskGroup(of: Void.self) { group in
            group.addTask { while let frame = await self.receive() { if case .close = frame { return } } }
            group.addTask {
                try? await Task.sleep(for: .seconds(1))
                reader.cancel()
            }
            await group.next()
            group.cancelAll()
        }
    }

    /// The next message of the client; nil when the connection ended without a close frame.
    public func receive() async -> Frame? {
        guard await turns.take() else { return nil }
        let frame = await next()
        // After the client's close frame there is nothing more to read, for the others neither.
        if case .text? = frame { turns.pass() } else if case .binary? = frame { turns.pass() } else { turns.end() }
        return frame
    }

    /// Only for the task that has the turn: it alone uses the reader's buffer.
    private func next() async -> Frame? {
        var message = Data()
        var kind: UInt8 = 0
        while true {
            guard let head = await reader.read(2) else { return nil }
            let opcode = head[0] & 0x0F
            var length = Int(head[1] & 0x7F)
            if length == 126 {
                guard let more = await reader.read(2) else { return nil }
                length = more.reduce(0) { $0 << 8 | Int($1) }
            } else if length == 127 {
                guard let more = await reader.read(8) else { return nil }
                length = more.reduce(0) { $0 << 8 | Int($1) }
            }
            // A client always masks what it sends.
            guard head[1] & 0x80 != 0, let mask = await reader.read(4), let masked = await reader.read(length)
            else { return nil }
            let payload = Data(masked.enumerated().map { $1 ^ mask[$0 % 4] })
            switch opcode {
            case 0x8:
                return .close(payload.count >= 2 ? Int(payload[0]) << 8 | Int(payload[1]) : nil)
            case 0x9:
                _ = await reader.write(Self.frame(opcode: 0xA, payload: payload))
            case 0xA:
                break
            default:
                if opcode != 0 { kind = opcode }
                message += payload
                if head[0] & 0x80 != 0 {
                    return kind == 0x1 ? .text(String(decoding: message, as: UTF8.self)) : .binary(message)
                }
            }
        }
    }

    static func frame(opcode: UInt8, payload: Data) -> Data {
        var frame = Data([0x80 | opcode])
        switch payload.count {
        case ..<126: frame.append(UInt8(payload.count))
        case ..<65536: frame.append(contentsOf: [126, UInt8(payload.count >> 8), UInt8(payload.count & 0xFF)])
        default:
            frame.append(127)
            frame.append(contentsOf: (0..<8).reversed().map { UInt8(truncatingIfNeeded: payload.count >> ($0 * 8)) })
        }
        return frame + payload
    }
}

/// Lets one task at a time do something, in the order they came, until it is over for all.
private final class Turns: @unchecked Sendable {
    private let lock = NSLock()
    private var isTaken = false
    private var isOver = false
    private var waiting: [CheckedContinuation<Bool, Never>] = []

    /// Waits for the turn. False: it is over.
    func take() async -> Bool {
        await withCheckedContinuation { continuation in
            let now: Bool? = lock.withLock {
                if isOver { return false }
                if isTaken {
                    waiting.append(continuation)
                    return nil
                }
                isTaken = true
                return true
            }
            if let now { continuation.resume(returning: now) }
        }
    }

    func pass() {
        let next = lock.withLock { () -> CheckedContinuation<Bool, Never>? in
            if waiting.isEmpty {
                isTaken = false
                return nil
            }
            return waiting.removeFirst()
        }
        next?.resume(returning: true)
    }

    func end() {
        let rest = lock.withLock {
            isOver = true
            defer { waiting = [] }
            return waiting
        }
        for continuation in rest { continuation.resume(returning: false) }
    }
}

/// Reads whole pieces from a connection, keeping what arrived early. For one task at a time.
final class ConnectionReader: @unchecked Sendable {
    private let connection: NWConnection
    private var buffer: [UInt8] = []

    init(_ connection: NWConnection) {
        self.connection = connection
    }

    func cancel() {
        connection.cancel()
    }

    private func fill() async -> Bool {
        await withCheckedContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, error in
                if let data, !data.isEmpty {
                    self.buffer.append(contentsOf: data)
                    continuation.resume(returning: true)
                } else {
                    continuation.resume(returning: error == nil && data != nil)
                }
            }
        }
    }

    func read(_ count: Int) async -> [UInt8]? {
        while buffer.count < count {
            let before = buffer.count
            guard await fill(), buffer.count > before else { return nil }
        }
        let piece = Array(buffer.prefix(count))
        buffer.removeFirst(count)
        return piece
    }

    func write(_ data: Data) async -> Bool {
        await withCheckedContinuation { continuation in
            connection.send(content: data, completion: .contentProcessed { continuation.resume(returning: $0 == nil) })
        }
    }

    /// The next HTTP request; nil when the client closed the connection.
    func request() async -> LoopbackServer.Request? {
        let end: [UInt8] = [13, 10, 13, 10]
        var headLength: Int?
        while headLength == nil {
            if buffer.count >= 4 {
                headLength = (0...(buffer.count - 4)).first { Array(buffer[$0..<($0 + 4)]) == end }
            }
            if headLength == nil {
                let before = buffer.count
                guard await fill(), buffer.count > before else { return nil }
            }
        }
        guard let headLength, let head = await read(headLength + 4) else { return nil }
        let lines = String(decoding: head, as: UTF8.self).components(separatedBy: "\r\n")
        let start = lines[0].split(separator: " ")
        guard start.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(
                in: .whitespaces)
        }
        let length = headers["content-length"].flatMap { Int($0) } ?? 0
        guard let body = await read(length) else { return nil }
        return .init(method: String(start[0]), path: String(start[1]), headers: headers, body: Data(body))
    }
}

/// The listener's first `ready` or `failed`.
private final class Ready: @unchecked Sendable {
    private let lock = NSLock()
    private var result: NWError??
    private var waiter: CheckedContinuation<NWError?, Never>?

    func finish(_ error: NWError?) {
        lock.lock()
        guard result == nil else {
            lock.unlock()
            return
        }
        result = .some(error)
        let waiter = self.waiter
        lock.unlock()
        waiter?.resume(returning: error)
    }

    func wait() async -> NWError? {
        await withCheckedContinuation { continuation in
            lock.lock()
            if let result {
                lock.unlock()
                continuation.resume(returning: result)
            } else {
                waiter = continuation
                lock.unlock()
            }
        }
    }
}

/// The IPv4 addresses of this machine that are not loopback: what a phone on the network would use.
public func localInterfaceAddresses() -> [String] {
    var result: [String] = []
    var first: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&first) == 0 else { return [] }
    defer { freeifaddrs(first) }
    var next = first
    while let entry = next {
        next = entry.pointee.ifa_next
        let flags = Int32(entry.pointee.ifa_flags)
        guard let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
            flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0
        else { continue }
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        if getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
            == 0
        {
            result.append(String(decoding: host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self))
        }
    }
    return result
}
