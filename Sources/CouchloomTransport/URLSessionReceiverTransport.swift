import CouchloomCore
import Foundation

/// `ReceiverTransport` on `URLSession`: HTTPS and WebSockets to one TV, by IP address, where the
/// only thing that makes the TV's self-signed certificate acceptable is its pin.
///
/// What this relies on is proven by Tests/Component/TransportComponentTests, which CI runs inside
/// the app on the iOS simulator (docs/TRANSPORT.md).
public final class URLSessionReceiverTransport: NSObject, ReceiverTransport, @unchecked Sendable {
    /// Seconds a request, or a WebSocket upgrade, may take by default.
    public static let defaultTimeout: TimeInterval = 35
    /// The largest WebSocket message taken from the TV. A snapshot is the largest there is.
    public static let maximumMessageSize = 4 * 1024 * 1024

    private let base: String
    private let trust: ReceiverTrust
    private let lock = NSLock()
    private var session: URLSession?
    private var presented: TVPin?
    private var mismatched = false
    private var sockets: [Int: SocketState] = [:]

    public init(address: String, port: Int, trust: ReceiverTrust) {
        base = "https://\(ReceiverEndpoint(host: address, port: port).authority)"
        self.trust = trust
        super.init()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.tlsMinimumSupportedProtocolVersion = .TLSv12
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = Self.defaultTimeout
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }

    public func invalidate() {
        let old = lock.withLock {
            let old = session
            session = nil
            return old
        }
        old?.invalidateAndCancel()
    }

    // MARK: HTTP

    public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        let (session, urlRequest) = try prepare(
            path: request.path, method: request.method, headers: request.headers, body: request.body,
            timeout: request.timeout)
        let body: Data
        let response: URLResponse
        do {
            (body, response) = try await session.data(for: urlRequest)
        } catch {
            throw failure(error)
        }
        // The answer to an https request is always an HTTPURLResponse.
        let http = response as! HTTPURLResponse
        return HTTPResponse(
            status: http.statusCode, headers: Self.headers(of: http), body: body, peerPin: state().presented)
    }

    // MARK: WebSocket

    public func connect(path: String) async throws -> any WebSocketConnection {
        let (session, request) = try prepare(path: path, method: "GET", headers: [:], body: nil, timeout: nil)
        let task = session.webSocketTask(with: request)
        task.maximumMessageSize = Self.maximumMessageSize
        let socket = SocketState()
        lock.withLock { sockets[task.taskIdentifier] = socket }
        let error = await withTaskCancellationHandler {
            // Cancelled already: the task was cancelled too, and resuming it sends nothing.
            task.resume()
            return await socket.opened.get()
        } onCancel: {
            // `cancel()` at the moment the upgrade completes leaves the connection open for good, and
            // so does invalidating the session. So once the upgrade may be on its way the task goes on
            // by itself, and is closed if it opens (`didOpenWithProtocol`).
            let mayBeUpgrading = lock.withLock { socket.mayBeUpgrading }
            socket.opened.fulfill(.cancelled)
            if !mayBeUpgrading { task.cancel() }
        }
        if let error { throw error }
        return URLSessionWebSocketConnection(task: task, state: socket)
    }

    // MARK: Internals

    private func prepare(
        path: String, method: String, headers: [String: String], body: Data?, timeout: TimeInterval?
    ) throws -> (URLSession, URLRequest) {
        guard let session = lock.withLock({ self.session }) else { throw TransportError.cancelled }
        guard path.hasPrefix("/"), let url = URL(string: base + path) else {
            throw TransportError.unreachable("not a path: \(path)")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.timeoutInterval = timeout ?? Self.defaultTimeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        if case .pinned(_, let token?) = trust {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return (session, request)
    }

    private func state() -> (presented: TVPin?, mismatched: Bool) {
        lock.withLock { (presented, mismatched) }
    }

    private func socket(for task: URLSessionTask, remove: Bool) -> SocketState? {
        lock.withLock {
            remove ? sockets.removeValue(forKey: task.taskIdentifier) : sockets[task.taskIdentifier]
        }
    }

    /// What a failed `URLSession` task means to the caller.
    private func failure(_ error: any Error) -> TransportError {
        let current = state()
        if current.mismatched { return .identityMismatch(presented: current.presented) }
        switch (error as? URLError)?.code {
        case .timedOut: return .timedOut
        case .cancelled: return .cancelled
        default: return .unreachable(error.localizedDescription)
        }
    }

    private static func headers(of response: HTTPURLResponse) -> [String: String] {
        var headers: [String: String] = [:]
        for (name, value) in response.allHeaderFields {
            headers["\(name)".lowercased()] = "\(value)"
        }
        return headers
    }

    /// Whether the key the TV presents is the one to talk to; records what it presented.
    private func accepts(_ serverTrust: SecTrust) -> Bool {
        let chain = SecTrustCopyCertificateChain(serverTrust) as? [SecCertificate]
        let pin = chain?.first.flatMap { try? TVPin(certificateDER: SecCertificateCopyData($0) as Data) }
        return lock.withLock {
            presented = pin
            switch trust {
            case .firstContact: mismatched = pin == nil
            case .pinned(let expected, _): mismatched = pin != expected
            }
            // The key belongs to the session and not to a task, so this is any of them.
            if !mismatched { for socket in sockets.values { socket.mayBeUpgrading = true } }
            return !mismatched
        }
    }
}

extension URLSessionReceiverTransport: URLSessionTaskDelegate, URLSessionWebSocketDelegate {
    public func urlSession(
        _ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        // The system's own evaluation is not run: a self-signed certificate for another name fails
        // it, and the pin is the identity. Every other kind of challenge is refused.
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
            let serverTrust = challenge.protectionSpace.serverTrust, accepts(serverTrust)
        else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: serverTrust))
    }

    public func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }

    public func urlSession(
        _ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?
    ) {
        guard let opened = socket(for: webSocketTask, remove: false)?.opened else { return }
        opened.fulfill(nil)
        // Nobody waits for it any more.
        if opened.current != .some(nil) { webSocketTask.cancel(with: .goingAway, reason: nil) }
    }

    public func urlSession(
        _ session: URLSession, webSocketTask: URLSessionWebSocketTask,
        didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?
    ) {
        let text = reason.flatMap { String(data: $0, encoding: .utf8) }
        socket(for: webSocketTask, remove: false)?.closed.fulfill(
            WebSocketClose(code: closeCode.rawValue, reason: text))
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard let socket = socket(for: task, remove: true) else { return }
        if socket.opened.current == nil {
            if let http = task.response as? HTTPURLResponse, http.statusCode != 101 {
                let retryAfter = http.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init)
                socket.opened.fulfill(.upgradeRefused(status: http.statusCode, retryAfter: retryAfter))
            } else {
                socket.opened.fulfill(failure(error ?? URLError(.unknown)))
            }
        }
        // No close frame was seen by the delegate: take what the task itself says, if anything.
        let code = (task as? URLSessionWebSocketTask)?.closeCode.rawValue ?? 0
        socket.closed.fulfill(WebSocketClose(code: code == 0 ? nil : code))
    }
}

/// What the delegate learns about one WebSocket task.
final class SocketState: @unchecked Sendable {
    /// The TV proved its key, so the request may be out. Guarded by the transport's lock.
    var mayBeUpgrading = false
    /// nil: the upgrade succeeded.
    let opened = OneShot<TransportError?>()
    let closed = OneShot<WebSocketClose>()
}

final class URLSessionWebSocketConnection: WebSocketConnection, @unchecked Sendable {
    private let task: URLSessionWebSocketTask
    private let state: SocketState

    init(task: URLSessionWebSocketTask, state: SocketState) {
        self.task = task
        self.state = state
    }

    func send(_ message: WebSocketMessage) async throws {
        do {
            switch message {
            case .text(let text): try await task.send(.string(text))
            case .binary(let data): try await task.send(.data(data))
            }
        } catch {
            throw await state.closed.get()
        }
    }

    func receive() async throws -> WebSocketMessage {
        do {
            switch try await task.receive() {
            case .string(let text): return .text(text)
            case .data(let data): return .binary(data)
            @unknown default: return .binary(Data())
            }
        } catch {
            throw await state.closed.get()
        }
    }

    func ping() async throws {
        let answered = OneShot<Bool>()
        task.sendPing { error in answered.fulfill(error == nil) }
        guard await answered.get() else { throw await state.closed.get() }
    }

    func close(code: Int, reason: String?) async {
        let closeCode = URLSessionWebSocketTask.CloseCode(rawValue: code) ?? .normalClosure
        task.cancel(with: closeCode, reason: reason?.data(using: .utf8))
        state.closed.fulfill(WebSocketClose(code: nil))
    }
}

public struct URLSessionTransportFactory: ReceiverTransportFactory {
    public init() {}

    public func transport(address: String, port: Int, trust: ReceiverTrust) -> any ReceiverTransport {
        URLSessionReceiverTransport(address: address, port: port, trust: trust)
    }
}
