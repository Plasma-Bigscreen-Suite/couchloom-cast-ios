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
    /// The TV proved its key, so requests may be out: also those of tasks made later, because a new
    /// connection of the session does not have to ask again.
    private var keyAccepted = false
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
        let (old, mayBeUpgrading) = lock.withLock {
            let old = session
            session = nil
            return (old, keyAccepted ? sockets : [:])
        }
        guard let old else { return }
        // One that opens just now is ended below like any other: `didOpenWithProtocol` left it alone.
        let upgrading = mayBeUpgrading.filter { $0.value.giveUp() }
        guard !upgrading.isEmpty else { return old.invalidateAndCancel() }
        // Cancelling these could leave their connections open (`connect`). They go on by themselves and
        // are closed if they open; everything else ends now, and the session after the last of them.
        old.getAllTasks { tasks in
            for task in tasks where upgrading[task.taskIdentifier] == nil { task.cancel() }
            old.finishTasksAndInvalidate()
        }
    }

    // MARK: HTTP

    public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        let urlRequest = try prepare(
            path: request.path, method: request.method, headers: request.headers, body: request.body,
            timeout: request.timeout)
        let answer = OneShot<(body: Data?, response: URLResponse?, error: (any Error)?)>()
        let task = try create { session in
            session.dataTask(with: urlRequest) { answer.fulfill(($0, $1, $2)) }
        }
        let (body, response, error) = await withTaskCancellationHandler {
            task.resume()
            return await answer.get()
        } onCancel: {
            task.cancel()
        }
        // The answer to an https request is always an HTTPURLResponse.
        guard error == nil, let http = response as? HTTPURLResponse else {
            throw failure(error ?? URLError(.badServerResponse))
        }
        return HTTPResponse(
            status: http.statusCode, headers: Self.headers(of: http), body: body ?? Data(), peerPin: state().presented)
    }

    // MARK: WebSocket

    public func connect(path: String) async throws -> any WebSocketConnection {
        // The caller gave up before there was anything to give up.
        if Task.isCancelled { throw TransportError.cancelled }
        let request = try prepare(path: path, method: "GET", headers: [:], body: nil, timeout: nil)
        let socket = SocketState()
        let task = try create { session in
            let task = session.webSocketTask(with: request)
            sockets[task.taskIdentifier] = socket
            return task
        }
        task.maximumMessageSize = Self.maximumMessageSize
        let error = await withTaskCancellationHandler {
            task.resume()
            return await socket.opened.get()
        } onCancel: {
            // `cancel()` at the moment the upgrade completes leaves the connection open for good, and
            // so does invalidating the session. So once the upgrade may be on its way the task goes on
            // by itself, and is closed if it opens (`didOpenWithProtocol`).
            let mayBeUpgrading = lock.withLock { keyAccepted }
            _ = socket.giveUp()
            if !mayBeUpgrading { task.cancel() }
        }
        if let error { throw error }
        return URLSessionWebSocketConnection(task: task, state: socket)
    }

    // MARK: Internals

    private func prepare(
        path: String, method: String, headers: [String: String], body: Data?, timeout: TimeInterval?
    ) throws -> URLRequest {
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
        return request
    }

    /// Makes a task under the lock `invalidate()` takes: a session that was invalidated in between
    /// raises an exception, which ends the app.
    private func create<Task>(_ make: (URLSession) -> Task) throws -> Task {
        try lock.withLock {
            guard let session else { throw TransportError.cancelled }
            return make(session)
        }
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
            // Nothing new is sent after `invalidate()`.
            guard session != nil else { return false }
            presented = pin
            switch trust {
            case .firstContact: mismatched = pin == nil
            case .pinned(let expected, _): mismatched = pin != expected
            }
            if !mismatched { keyAccepted = true }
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
        guard let socket = socket(for: webSocketTask, remove: false) else { return }
        // Nobody waits for it any more.
        if !socket.open() { webSocketTask.cancel(with: .goingAway, reason: nil) }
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
final class SocketState: Sendable {
    /// nil: the upgrade succeeded.
    let opened = OneShot<TransportError?>()
    let closed = OneShot<WebSocketClose>()

    /// It opened, and somebody was still waiting for it.
    var isOpen: Bool { opened.current == .some(nil) }

    /// The upgrade succeeded. False: it was given up before, and whoever calls this closes it.
    func open() -> Bool {
        opened.fulfill(nil)
        return isOpen
    }

    /// Nobody waits for it any more. False: it had opened, so `open()` does not close it. Asking `isOpen`
    /// first and giving up after leaves a gap in which it opens and nobody closes it.
    func giveUp() -> Bool {
        opened.fulfill(.cancelled)
        return !isOpen
    }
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
