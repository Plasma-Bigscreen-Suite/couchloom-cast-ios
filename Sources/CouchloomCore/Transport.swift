import Foundation

// The seam between everything that talks to a TV and the code that opens connections.
// CouchloomTransport implements it with URLSession; tests use the same implementation against
// the loopback server of CouchloomTestSupport. Paths are whole, such as `/api/v1/info`.

/// How the TV has to prove who it is before anything is sent to it.
public enum ReceiverTrust: Sendable, Equatable {
    /// The TV must present the key with this pin. `bearerToken` is this device's credential from
    /// pairing; it is sent as `Authorization: Bearer …` on every request and WebSocket upgrade,
    /// and only after the key matched.
    case pinned(TVPin, bearerToken: String?)
    /// First contact, before pairing: any key is accepted and reported as `HTTPResponse.peerPin`
    /// for the caller to check against `info.pin`, the QR code or discovery. No credential can be
    /// sent in this mode.
    case firstContact
}

public struct HTTPRequest: Sendable, Equatable {
    public var method: String
    public var path: String
    public var headers: [String: String]
    public var body: Data?
    /// Seconds; nil means the transport's default.
    public var timeout: TimeInterval?

    public init(
        method: String = "GET", path: String, headers: [String: String] = [:], body: Data? = nil,
        timeout: TimeInterval? = nil
    ) {
        self.method = method
        self.path = path
        self.headers = headers
        self.body = body
        self.timeout = timeout
    }
}

public struct HTTPResponse: Sendable, Equatable {
    public var status: Int
    /// Header names in lower case.
    public var headers: [String: String]
    public var body: Data
    /// The pin of the key the TV presented on this transport.
    public var peerPin: TVPin?

    public init(status: Int, headers: [String: String] = [:], body: Data = Data(), peerPin: TVPin? = nil) {
        self.status = status
        self.headers = headers
        self.body = body
        self.peerPin = peerPin
    }
}

public enum TransportError: Error, Sendable, Equatable {
    /// The TV presented another key than the pinned one. Nothing was sent, not even the request.
    case identityMismatch(presented: TVPin?)
    /// No connection: refused, no route, TLS failed for another reason, or the link broke.
    case unreachable(String)
    case timedOut
    case cancelled
    /// The TV answered a WebSocket upgrade with an ordinary HTTP status (401, 403, 429 …). The
    /// error body is not available; `retryAfter` is the `Retry-After` header in seconds.
    case upgradeRefused(status: Int, retryAfter: TimeInterval?)
}

public protocol HTTPTransport: Sendable {
    /// Sends one request and returns the answer whatever its status. Redirects are never followed.
    func send(_ request: HTTPRequest) async throws -> HTTPResponse
}

public enum WebSocketMessage: Sendable, Equatable {
    case text(String)
    case binary(Data)
}

/// How a WebSocket ended. `code` is the close code of the peer's close frame, nil when the
/// connection ended without one.
public struct WebSocketClose: Error, Sendable, Equatable {
    public var code: Int?
    public var reason: String?

    public init(code: Int?, reason: String? = nil) {
        self.code = code
        self.reason = reason
    }
}

public protocol WebSocketConnection: Sendable {
    func send(_ message: WebSocketMessage) async throws
    /// The next message. Throws `WebSocketClose` once the connection has ended.
    func receive() async throws -> WebSocketMessage
    /// Sends a close frame and ends the connection.
    func close(code: Int, reason: String?) async
    /// Asks the peer for a sign of life and returns when it answered. Throws `WebSocketClose` when
    /// the connection ends first. It has no timeout of its own and does not end by cancelling: a
    /// caller that stops waiting closes the connection.
    func ping() async throws
}

extension WebSocketConnection {
    /// For a connection that cannot ask: it is taken to be alive until `receive` says otherwise.
    public func ping() async throws {}
}

public protocol WebSocketTransport: Sendable {
    /// Opens a WebSocket. Throws `TransportError.upgradeRefused` when the TV answers with a status.
    /// Cancelling the task throws `TransportError.cancelled` at once and leaves no socket open. One
    /// that had opened by then is returned, and is the caller's to close.
    func connect(path: String) async throws -> any WebSocketConnection
}

/// One TV, one trust decision. Call `invalidate()` when done: it ends every connection.
public protocol ReceiverTransport: HTTPTransport, WebSocketTransport {
    func invalidate()
}

public protocol ReceiverTransportFactory: Sendable {
    /// `address` is an IP literal (`HostResolver`).
    func transport(address: String, port: Int, trust: ReceiverTrust) -> any ReceiverTransport
}
