import CouchloomCore
import CouchloomProtocol
import Foundation

/// `ReceiverClient` over a `ReceiverTransport`.
public final class HTTPReceiverClient: ReceiverClient {
    private let transport: any ReceiverTransport
    private let timing: ClientTiming

    /// A client for a paired TV. Nothing is connected until the first request.
    public convenience init(
        tv: PairedTV, token: String, factory: any ReceiverTransportFactory, resolver: any HostResolver,
        timing: ClientTiming = .system
    ) {
        self.init(
            transport: EndpointTransport(
                endpoint: tv.endpoint, trust: .pinned(tv.pin, bearerToken: token), factory: factory,
                resolver: resolver),
            timing: timing)
    }

    /// A client over a transport that exists. `invalidate()` ends it.
    public init(transport: any ReceiverTransport, timing: ClientTiming = .system) {
        self.transport = transport
        self.timing = timing
    }

    public var webSockets: any WebSocketTransport { transport }
    public func invalidate() { transport.invalidate() }

    // MARK: Routes

    public func info() async throws(ReceiverError) -> ReceiverInfo { try await contact().info }

    /// `GET /info`, with the key that answered.
    func contact() async throws(ReceiverError) -> (info: ReceiverInfo, presented: TVPin?) {
        let response = try await perform("GET", "/info")
        return (try decode(response), response.peerPin)
    }

    public func startPairing(_ request: PairStart) async throws(ReceiverError) -> PairStarted {
        try await fetch("POST", "/pair/start", request)
    }

    public func pairing(id: String) async throws(ReceiverError) -> PairState {
        // `PairingSession` repeats it by itself.
        try await fetch("GET", "/pair/\(segment(id))", again: false)
    }

    public func cancelPairing(id: String) async throws(ReceiverError) {
        try await perform("POST", "/pair/\(segment(id))/cancel", Empty())
    }

    public func setPrivateSession(_ on: Bool) async throws(ReceiverError) {
        try await perform("PUT", "/session/private", RequestBody.privateSession(on))
    }

    public func signOut() async throws(ReceiverError) { try await perform("DELETE", "/session") }

    public func snapshot() async throws(ReceiverError) -> Snapshot { try await fetch("GET", "/state") }

    public func openEvents() async throws(ReceiverError) -> any WebSocketConnection {
        do { return try await transport.connect(path: Wire.api + "/events") } catch { throw ReceiverError(error) }
    }

    public func resolve(_ input: ResolveInput) async throws(ReceiverError) -> Resolved {
        try await fetch("POST", "/resolve", input, again: true)
    }

    public func send(_ command: CastCommand) async throws(ReceiverError) -> CommandResult {
        try await fetch("POST", "/commands", command, again: true)
    }

    public func command(id: String) async throws(ReceiverError) -> CommandResult {
        try await fetch("GET", "/commands/\(segment(id))")
    }

    public func cancelCommand(id: String) async throws(ReceiverError) -> CommandResult {
        try await fetch("POST", "/commands/\(segment(id))/cancel", Empty())
    }

    public func moveCommandToQueue(id: String) async throws(ReceiverError) -> CommandResult {
        try await fetch("POST", "/commands/\(segment(id))/queue", Empty())
    }

    public func showCommand(id: String) async throws(ReceiverError) -> CommandResult {
        try await fetch("POST", "/commands/\(segment(id))/show", Empty())
    }

    public func moveQueueItem(
        id: String, before: String?, baseRevision: Int
    ) async throws(ReceiverError) -> PlayQueue {
        try await fetch(
            "POST", "/queue/move", RequestBody.move(itemID: id, before: before, baseRevision: baseRevision))
    }

    public func removeQueueItem(id: String) async throws(ReceiverError) -> PlayQueue {
        try await fetch("DELETE", "/queue/\(segment(id))")
    }

    public func retryQueueItem(id: String) async throws(ReceiverError) -> PlayQueue {
        try await fetch("POST", "/queue/\(segment(id))/retry", Empty())
    }

    public func skipQueue() async throws(ReceiverError) -> PlayQueue {
        try await fetch("POST", "/queue/skip", Empty())
    }

    public func clearQueue() async throws(ReceiverError) -> PlayQueue {
        try await fetch("POST", "/queue/clear", Empty())
    }

    public func control(_ control: PlaybackControl, itemID: String) async throws(ReceiverError) {
        let body = RequestBody.control(control, itemID: itemID, commandID: CastCommand.newID())
        try await perform("POST", "/control", body)
    }

    public func press(_ key: RemoteKey) async throws(ReceiverError) {
        try await perform("POST", "/remote", RequestBody.key(key))
    }

    public func type(_ text: String) async throws(ReceiverError) {
        try await perform("POST", "/remote/text", RequestBody.text(text))
    }

    public func setPower(on: Bool) async throws(ReceiverError) {
        try await perform("POST", "/remote/power", RequestBody.power(on: on))
    }

    public func controlPhotos(_ control: PhotosControl) async throws(ReceiverError) -> PhotosPosition {
        try await fetch("POST", "/photos/control", control)
    }

    public func immichAlbums() async throws(ReceiverError) -> [Album] {
        let answer: ImmichAlbums = try await fetch("GET", "/immich/albums")
        return answer.albums
    }

    public func immichAlbum(id: String) async throws(ReceiverError) -> ImmichAlbum {
        try await fetch("GET", "/immich/albums/\(segment(id))")
    }

    public func artwork(path: String) async throws(ReceiverError) -> Data {
        let prefix = Wire.api + "/art/"
        let name = path.dropFirst(prefix.count)
        guard path.hasPrefix(prefix), !name.isEmpty, name == segment(String(name)) else {
            throw .refused(Refusal(code: .notFound, status: 404))
        }
        return try await perform("GET", "/art/\(name)").body
    }

    public func createTransfer(_ request: TransferCreate) async throws(ReceiverError) -> TransferCreated {
        try await fetch("POST", "/transfers", request)
    }

    public func sendChunk(
        _ data: Data, transferID: String, offset: Int64
    ) async throws(ReceiverError) -> Transfer {
        let request = HTTPRequest(
            method: "PUT", path: "\(Wire.api)/transfers/\(segment(transferID))?offset=\(offset)",
            headers: ["Content-Type": "application/octet-stream"], body: data)
        return try decode(try await perform(request, again: false))
    }

    public func deleteTransfer(id: String) async throws(ReceiverError) {
        try await perform("DELETE", "/transfers/\(segment(id))")
    }

    public func startMirror(_ request: MirrorStart) async throws(ReceiverError) -> MirrorStarted {
        try await fetch("POST", "/mirror", request, again: true)
    }

    public func stopMirror(id: String) async throws(ReceiverError) {
        try await perform("DELETE", "/mirror/\(segment(id))")
    }

    public func mirrorStats(id: String) async throws(ReceiverError) -> MirrorStats {
        try await fetch("GET", "/mirror/\(segment(id))/stats")
    }

    public func history() async throws(ReceiverError) -> History { try await fetch("GET", "/history") }

    public func deleteHistoryRow(id: String) async throws(ReceiverError) {
        try await perform("DELETE", "/history/\(segment(id))")
    }

    public func clearHistory() async throws(ReceiverError) { try await perform("DELETE", "/history") }

    public func players(for type: MediaType?) async throws(ReceiverError) -> Players {
        try await fetch("GET", "/players" + (type.map { "?type=\(segment($0.rawValue))" } ?? ""))
    }

    public func assistStatus() async throws(ReceiverError) -> AssistStatus { try await fetch("GET", "/assist") }

    // MARK: Requests

    private struct Empty: Encodable, Sendable {}

    private func fetch<Answer: Decodable>(
        _ method: String, _ path: String, _ body: (any Encodable & Sendable)? = nil, again: Bool? = nil
    ) async throws(ReceiverError) -> Answer {
        try decode(try await perform(method, path, body, again: again))
    }

    /// A read may be repeated unless `again` says otherwise; everything else only when it says so.
    @discardableResult
    private func perform(
        _ method: String, _ path: String, _ body: (any Encodable & Sendable)? = nil, again: Bool? = nil
    ) async throws(ReceiverError) -> HTTPResponse {
        var request = HTTPRequest(method: method, path: Wire.api + path)
        if let body {
            // No body of this module can fail to encode: a number that is not finite is the only way.
            do { request.body = try WireJSON.encode(body) } catch {
                throw .refused(Refusal(code: .invalidRequest, status: 400))
            }
            request.headers["Content-Type"] = "application/json"
        }
        return try await perform(request, again: again ?? (method == "GET"))
    }

    private func perform(_ request: HTTPRequest, again: Bool) async throws(ReceiverError) -> HTTPResponse {
        let response: HTTPResponse
        do throws(ReceiverError) {
            response = try await exchange(request)
        } catch .unreachable where again {
            do { try await timing.sleep(ClientTiming.repeatDelay) } catch { throw .cancelled }
            response = try await exchange(request)
        }
        guard (200..<300).contains(response.status) else { throw .refused(Refusal(response)) }
        return response
    }

    private func exchange(_ request: HTTPRequest) async throws(ReceiverError) -> HTTPResponse {
        do { return try await transport.send(request) } catch { throw ReceiverError(error) }
    }

    private func decode<Answer: Decodable>(_ response: HTTPResponse) throws(ReceiverError) -> Answer {
        do { return try WireJSON.decode(Answer.self, from: response.body) } catch { throw .unreadable }
    }

    /// An id in a path. The TV's ids need no escaping; anything else must not change the path.
    private func segment(_ id: String) -> String {
        id.addingPercentEncoding(withAllowedCharacters: Self.plain) ?? ""
    }

    private static let plain = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.:")
}

extension ReceiverError {
    /// What a transport's error means to the caller of a request.
    init(_ error: any Error) {
        switch error {
        case let error as ReceiverError: self = error
        case TransportError.identityMismatch(let presented): self = .identityChanged(presented: presented)
        case TransportError.timedOut: self = .timedOut
        case TransportError.cancelled, is CancellationError: self = .cancelled
        case TransportError.upgradeRefused(let status, let retryAfter):
            self = .refused(Refusal(code: ErrorCode(status: status), status: status, retryAfter: retryAfter))
        default: self = .unreachable
        }
    }
}

extension Refusal {
    init(_ response: HTTPResponse) {
        let body = try? WireJSON.decode(ErrorBody.self, from: response.body)
        self.init(
            code: body?.error.code ?? ErrorCode(status: response.status), message: body?.error.message ?? "",
            status: response.status, retryAfter: response.headers["retry-after"].flatMap(TimeInterval.init),
            problem: body?.problem, command: body?.command, queue: body?.queue)
    }
}
