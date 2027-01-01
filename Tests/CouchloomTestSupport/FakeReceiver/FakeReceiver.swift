import CouchloomCore
import CryptoKit
import Foundation

/// A receiver for tests: a real TLS server on this machine that speaks the contract as a TV does.
///
/// It starts from the contract's snapshot of a paired phone (`responses/snapshot-device.json`) and keeps
/// one revision counter, so every change is an ordered event. Requests are checked as strictly as the
/// receiver checks them. A test plays the TV's part with the methods below, and breaks things with
/// `cut`, `loseAnswer`, `refuse`, `delay`, `answer` and `dropSockets`.
///
///     let tv = try await FakeReceiver.paired()
///     defer { tv.stop() }
///     let client = HTTPReceiverClient(tv: tv.pairedTV, token: FakeReceiver.token, …)
///
/// Routes are written `"POST /commands"`: without `/api/v1` and without the query. A `*` stands for one
/// part of the path, as in `"GET /commands/*"`. It is reached at `127.0.0.1` only by its own `port`.
public final class FakeReceiver: @unchecked Sendable {
    /// The credential of the phone that `trust()` pairs and that an approved pairing gets.
    public static let token = "fake-device-token-0123456789"
    /// The id of that phone, as in the fixtures.
    public static let deviceID = "e3fb061d-7e91-4c58-b16d-a6de6c5a8ec4"

    enum SocketItem: Sendable {
        case text(String)
        case close(Int)
        case drop
    }

    struct Fault {
        enum Kind {
            case cut
            case loseAnswer
            case delay(Duration)
            case answer(LoopbackServer.Reply)
        }
        var route: String
        var kind: Kind
        var times: Int
    }

    struct Pairing {
        var state = "pending"
        var tokenGiven = false
    }

    let identity: TestIdentity
    let lock = NSRecursiveLock()
    private var server: LoopbackServer?
    private var listening = 0

    // Everything below is guarded by the lock.
    var snapshotNow = JSON.fixture("responses/snapshot-device.json")
    var infoNow = JSON.fixture("responses/info.json")
    var tokens: Set<String> = []
    var faults: [Fault] = []
    var sockets: [Int: AsyncStream<SocketItem>.Continuation] = [:]
    var nextSocket = 0
    var seen: [(route: String, query: String, body: JSON)] = []
    var pairings: [String: Pairing] = [:]
    var code = "7KQ4MXD2"
    var offer = "fake-offer-token-0123456789"
    var codeOpen = true
    var wrongCodes = 0
    var toldConfirmCode: String?
    var approvesByItself = false
    var commands: [String: JSON] = [:]
    var commandBodies: [String: JSON] = [:]
    var castItems: [String: JSON] = [:]
    var commandOrder: [String] = []
    var previews: Set<String> = []
    var resolved = JSON.fixture("responses/resolve.json")
    var started = "playing"
    var quiet = false
    var pollTime = Duration.seconds(25)
    var files: [String: Data] = [:]
    var chunk = 65536
    var transferEnd = "ready"
    var mirrors: [String: String] = [:]
    var historyNow = JSON.fixture("responses/history.json")
    var assistNow: JSON?
    var flows: [String] = []
    var voiceHandler: (@Sendable (ServerSocket) async -> Void)?
    var turns: [VoiceTurnRecord] = []

    public init(identity: TestIdentity = .tvA) {
        self.identity = identity
        infoNow["tv_id"] = snapshotNow["tv"]["id"]
        infoNow["pin"] = .string(identity.pin.value)
        infoNow["pairing"] = "available"
    }

    /// One that is started and has already paired this phone (`token`).
    public static func paired(identity: TestIdentity = .tvA) async throws -> FakeReceiver {
        let tv = FakeReceiver(identity: identity)
        tv.trust()
        try await tv.start()
        return tv
    }

    /// How long the long poll for a pairing waits for an answer: 25 seconds, as the contract says. The phone
    /// gives up after 35.
    public var pairingPoll: Duration {
        get { lock.withLock { pollTime } }
        set { lock.withLock { pollTime = newValue } }
    }

    // MARK: The server

    /// Starts to listen and returns the port.
    @discardableResult public func start() async throws -> Int {
        let server = try LoopbackServer(identity: identity) { [weak self] request in
            await self?.reply(to: request) ?? .webSocket { _ in }
        }
        let port = try await server.start()
        lock.withLock {
            self.server = server
            listening = port
        }
        return port
    }

    /// Stops listening and drops every WebSocket. Connections that are open for requests stay open and
    /// go on being answered; `cut` those.
    public func stop() {
        dropSockets()
        lock.withLock { server }?.stop()
    }

    public var port: Int { lock.withLock { listening } }
    public var endpoint: ReceiverEndpoint { ReceiverEndpoint(host: "127.0.0.1", port: port) }
    public var pin: TVPin { identity.pin }
    public var tvID: String { lock.withLock { infoNow["tv_id"].string ?? "" } }
    public var name: String { lock.withLock { infoNow["name"].string ?? "" } }

    /// This TV as a phone that is paired with it stores it.
    public var pairedTV: PairedTV {
        PairedTV(id: tvID, name: name, endpoint: endpoint, pin: pin, deviceID: Self.deviceID, preferred: true)
    }

    /// This TV as discovery finds it.
    public var discovered: DiscoveredTV {
        DiscoveredTV(id: tvID, name: name, endpoint: endpoint, pinPrefix: pin.prefix, protocolVersion: 1)
    }

    // MARK: What arrived

    /// Every request, as `"POST /commands"`, in order.
    public var requests: [String] { lock.withLock { seen.map(\.route) } }

    public func count(of route: String) -> Int { requests.filter { Self.matches(route, $0) }.count }

    /// The bodies of the requests to a route. `null` for one without JSON.
    public func bodies(of route: String) -> [JSON] {
        lock.withLock { seen.filter { Self.matches(route, $0.route) }.map(\.body) }
    }

    /// The query strings of the requests to a route.
    public func queries(of route: String) -> [String] {
        lock.withLock { seen.filter { Self.matches(route, $0.route) }.map(\.query) }
    }

    /// How many events sockets are open.
    public var openSockets: Int { lock.withLock { sockets.count } }

    /// The bytes of a file that was sent, as far as they came.
    public func file(_ transferID: String) -> Data? { lock.withLock { files[transferID] } }

    /// The ids of the casts it took, in order.
    public var commandIDs: [String] { lock.withLock { commandOrder } }

    // MARK: Faults

    /// The connection breaks before the TV has the request. Of an events or voice socket: right after the
    /// upgrade. The system repeats a `GET` by itself when that happens, so one cut of a `GET` may go
    /// unnoticed: cut it `.max` times and `clearFaults()`.
    public func cut(_ route: String, times: Int = 1) { add(.cut, route, times) }

    /// The TV does what was asked, and the connection breaks before the answer.
    public func loseAnswer(_ route: String, times: Int = 1) { add(.loseAnswer, route, times) }

    /// The TV answers late.
    public func delay(_ route: String, by duration: Duration, times: Int = .max) { add(.delay(duration), route, times) }

    /// The TV refuses with a code of the contract. `extra` are more keys of the answer.
    public func refuse(
        _ route: String, _ code: String, message: String = "Refused by the test", retryAfter: Int? = nil,
        extra: JSON = [:], times: Int = .max
    ) {
        add(.answer(Self.refusal(code, message, retryAfter: retryAfter, extra: extra)), route, times)
    }

    /// The TV answers with this, whatever it is.
    public func answer(_ route: String, status: Int = 200, body: Data, times: Int = .max) {
        add(.answer(.http(status: status, body: body)), route, times)
    }

    public func answer(_ route: String, status: Int = 200, with body: JSON, times: Int = .max) {
        answer(route, status: status, body: body.data, times: times)
    }

    /// Every fault ends, sockets that were dropped stay so.
    public func clearFaults() { lock.withLock { faults = [] } }

    /// Ends every events socket: with a close code, or without a word when it is nil.
    public func dropSockets(code: Int? = nil) {
        lock.withLock {
            for socket in sockets.values {
                socket.yield(code.map(SocketItem.close) ?? .drop)
                socket.finish()
            }
            sockets = [:]
        }
    }

    private func add(_ kind: Fault.Kind, _ route: String, _ times: Int) {
        lock.withLock { faults.append(Fault(route: route, kind: kind, times: times)) }
    }

    /// The first fault of the asked kind for a route, counted down.
    func fault<Value>(for route: String, _ pick: (Fault.Kind) -> Value?) -> Value? {
        lock.withLock {
            for index in faults.indices where faults[index].times > 0 && Self.matches(faults[index].route, route) {
                guard let value = pick(faults[index].kind) else { continue }
                if faults[index].times != .max { faults[index].times -= 1 }
                return value
            }
            return nil
        }
    }

    static func matches(_ pattern: String, _ route: String) -> Bool {
        let (pattern, route) = (pattern.split(separator: "/"), route.split(separator: "/"))
        return pattern.count == route.count && zip(pattern, route).allSatisfy { $0 == "*" || $0 == $1 }
    }

    // MARK: Pairing, as the person at the TV does it

    /// A phone that was paired before.
    public func trust(_ token: String = FakeReceiver.token) { lock.withLock { _ = tokens.insert(token) } }

    /// The code on the TV's screen, `7KQ4-MXD2`.
    public var pairingCode: String { lock.withLock { "\(code.prefix(4))-\(code.suffix(4))" } }

    /// What the QR code on the TV's screen says.
    public var pairingQR: String {
        lock.withLock { "https://couchloom-cast.local:\(listening)/pair#v=1&tv=\(tvID)&pin=\(pin.value)&o=\(offer)" }
    }

    /// The person closes the pairing screen, or opens it with a new code.
    public func showPairing(_ open: Bool, code: String = "9WXY-3478") {
        lock.withLock {
            codeOpen = open
            infoNow["pairing"] = open ? "available" : "closed"
            self.code = code.replacingOccurrences(of: "-", with: "")
            wrongCodes = 0
        }
    }

    public func approve() { decide("approved") }
    public func decline() { decide("declined") }
    /// Nobody answers in time.
    public func expirePairing() { decide("expired") }
    /// Every pairing is approved at once.
    public func approveByItself() { lock.withLock { approvesByItself = true } }
    /// The TV has forgotten every pairing, as after a restart.
    public func forgetPairings() { lock.withLock { pairings = [:] } }

    /// The TV tells this confirm code instead of the right one, as when somebody sits in between.
    public func tellConfirmCode(_ code: String?) { lock.withLock { toldConfirmCode = code } }

    /// The states of the pairings that were started.
    public var pairingStates: [String] { lock.withLock { pairings.values.map(\.state) } }

    private func decide(_ state: String) {
        lock.withLock {
            for (id, pairing) in pairings where pairing.state == "pending" { pairings[id]?.state = state }
        }
    }

    /// The owner removes this phone: its token is worth nothing and its sockets end with 4401.
    public func revoke(reason: String = "revoked") {
        lock.withLock {
            tokens = []
            // With the revision there is: it is no change of the state.
            send([
                "type": "event", "revision": .init(revision), "event": "revoked", "data": ["reason": .string(reason)],
            ])
            dropSockets(code: 4401)
        }
    }

    // MARK: The TV's state

    public var snapshot: JSON { lock.withLock { snapshotNow } }
    public var revision: Int { lock.withLock { snapshotNow["revision"].int ?? 0 } }

    /// Changes a block of the snapshot and tells the phones: `now_playing`, `queue`, `photos`, `mirror`,
    /// `receiver`, `text_input` or `assist`.
    public func set(_ block: String, to value: JSON) {
        lock.withLock {
            snapshotNow[block] = value
            emit(block, value)
        }
    }

    /// Changes the snapshot without a word, as while the phone was away. The revision moves on.
    public func changeQuietly(_ body: (inout JSON) -> Void) {
        lock.withLock {
            snapshotNow["revision"] = JSON(revision + 1)
            body(&snapshotNow)
        }
    }

    /// Something happens that this phone may not see: only the revision goes to it.
    public func hiddenChange() { lock.withLock { emit("revision", [:]) } }

    /// An event is lost on the way: the next one leaves a gap.
    public func skipRevision() { changeQuietly { _ in } }

    /// The receiver restarted: another session, the revisions begin again.
    public func restartSession() {
        lock.withLock {
            snapshotNow["session_id"] = .string("s-\(UUID().uuidString)")
            snapshotNow["revision"] = 1
            dropSockets(code: 1001)
        }
    }

    /// Sends any event with the next revision.
    public func emit(_ event: String, _ data: JSON) {
        lock.withLock {
            snapshotNow["revision"] = JSON(revision + 1)
            send(["type": "event", "revision": JSON(revision), "event": .string(event), "data": data])
        }
    }

    /// Sends a message as it is to every events socket.
    public func send(_ message: JSON) { sendText(message.text) }

    public func sendText(_ text: String) {
        lock.withLock { for socket in sockets.values { socket.yield(.text(text)) } }
    }

    /// The owner changes what this phone may do, such as `["interrupt": "play_now"]`.
    public func permit(_ permissions: JSON) {
        lock.withLock {
            let all = snapshotNow["you"]["permissions"].merging(permissions)
            snapshotNow["you"]["permissions"] = all
            emit("permissions", ["permissions": all])
            let usable = all["assist_use"].bool == true && assistNow != nil
            snapshotNow["assist"] = usable ? ["available": true, "reason": nil] : nil
            if usable { emit("assist", snapshotNow["assist"]) } else { snapshotNow = snapshotNow.without("assist") }
        }
    }

    /// What `/info` says from now on, such as `["protocol": 2]`.
    public func changeInfo(_ values: JSON) { lock.withLock { infoNow = infoNow.merging(values) } }

    /// The queue as it is given; its revision becomes that of the event.
    public func setQueue(_ items: [JSON], pausedReason: String? = nil, quietly: Bool = false) {
        lock.withLock {
            var queue = snapshotNow["queue"].merging(["items": .array(items), "paused_reason": JSON(pausedReason)])
            queue["revision"] = JSON(revision + 1)
            if quietly { changeQuietly { $0["queue"] = queue } } else { set("queue", to: queue) }
        }
    }

    /// Another person plays and queues in a private session.
    public func hideFromPhone() {
        lock.withLock {
            set("now_playing", to: ["private": true])
            setQueue(snapshotNow["queue"]["items"].array.map { _ in ["private": true, "item_id": nil] })
        }
    }

    /// Somebody asks to cast, and the question waits at the TV. Take it away with `answerRequest`.
    public func ask(_ request: JSON = JSON.fixture("responses/event-request-allow.json")["data"]["request"]) {
        lock.withLock {
            snapshotNow["requests"] = .array(snapshotNow["requests"].array + [request])
            emit("request", ["request_id": request["request_id"], "state": "pending", "request": request])
        }
    }

    /// `state` is what became of it: `declined`, `expired`, `queued` …
    public func answerRequest(_ id: String, _ state: String) {
        lock.withLock {
            snapshotNow["requests"] = .array(
                snapshotNow["requests"].array.filter { $0["request_id"].string != id })
            emit("request", ["request_id": .string(id), "state": .string(state), "request": nil])
        }
    }

    /// Shows pictures: those of the album in the fixtures.
    public func showPhotos() {
        let album = JSON.fixture("responses/immich-album.json")
        set(
            "photos",
            to: [
                "album": album["album"], "items": album["items"], "index": 0, "playing": true,
                "options": ["duration": 8, "transition": "crossfade", "loop": true, "fit": "fit", "live": false],
            ])
    }

    // MARK: Casts

    /// What `/resolve` answers: a fixture of `responses/`, such as `resolve-choices.json`.
    public func resolve(to fixture: String) { resolve(to: JSON.fixture("responses/\(fixture)")) }
    public func resolve(to answer: JSON) { lock.withLock { resolved = answer } }

    /// The status a cast has once it is started: `playing` (at first), `opening`, `ready` …
    public func startCasts(as status: String) { lock.withLock { started = status } }

    /// The TV keeps what becomes of casts to itself until it is asked.
    public func keepSilent(_ on: Bool = true) { lock.withLock { quiet = on } }

    /// How a cast stands, as `/commands/{id}` would say; `null` for one it does not know.
    public func command(_ id: String) -> JSON { lock.withLock { commands[id] ?? .null } }

    /// A cast goes on at the TV: its app opens, plays, fails …
    public func report(_ id: String, _ status: String, detail: JSON = nil) {
        lock.withLock {
            guard var command = commands[id] else { return }
            command["status"] = .string(status)
            command["detail"] = detail
            if !quiet {
                emit(
                    "command",
                    [
                        "command_id": .string(id), "status": .string(status), "detail": detail,
                        "item_id": command["item_id"],
                    ])
            }
            command["revision"] = JSON(revision)
            commands[id] = command
        }
    }

    /// The person at the TV answers a cast that waits: `play_now`, `queue` or `decline`.
    public func decide(_ id: String, _ decision: String) {
        lock.withLock {
            guard let command = commands[id], command["status"] == "awaiting_approval" else { return }
            let state = ["play_now": started, "queue": "queued"][decision] ?? "declined"
            answerRequest(command["request_id"].string ?? "", state)
            if decision == "queue" { enqueue(id) }
            report(id, state)
        }
    }

    /// The TV has forgotten its casts.
    public func forgetCommands() {
        lock.withLock {
            commands = [:]
            commandBodies = [:]
        }
    }

    // MARK: Files

    /// `size`: the most bytes it says it takes at once. `end`: the state after the last byte, `ready`,
    /// `validating` or `failed`.
    public func takeFiles(chunk size: Int = 65536, end: String = "ready") {
        lock.withLock {
            chunk = size
            transferEnd = end
        }
    }

    /// The TV has checked a file.
    public func finishTransfer(_ id: String, _ state: String) {
        lock.withLock {
            guard let index = snapshotNow["transfers"].array.firstIndex(where: { $0["transfer_id"].string == id })
            else { return }
            var all = snapshotNow["transfers"].array
            all[index]["state"] = .string(state)
            snapshotNow["transfers"] = .array(all)
            emit("transfer", all[index])
        }
    }

    // MARK: The assistant

    /// The TV has an assistant. `status` is a fixture of `responses/`; `allowed`: this phone may use it.
    public func offerAssist(status: String = "assist-status.json", allowed: Bool = true) {
        lock.withLock {
            infoNow["capabilities"] = infoNow["capabilities"].merging(["assist": ["protocol": 1]])
            assistNow = JSON.fixture("responses/\(status)")
            permit(["assist_use": .bool(allowed), "assist_remote_audio": .bool(allowed), "assist_text": .bool(allowed)])
        }
    }

    /// The flows of `voice/flows` that the next voice sockets play, one each: `tap`, `hold`, `text`,
    /// `busy`, `cancel`, `revoke`; `follow-up` is two sockets. Without one the flow is chosen by the
    /// phone's `start`.
    public func playVoice(_ flows: String...) {
        lock.withLock { self.flows += flows.flatMap { $0 == "follow-up" ? ["follow-up", "follow-up.2"] : [$0] } }
    }

    /// Voice sockets are answered by the test itself.
    public func answerVoice(_ handler: (@Sendable (ServerSocket) async -> Void)?) {
        lock.withLock { voiceHandler = handler }
    }

    /// What the phone sent on each voice socket that played a flow.
    public var voiceTurns: [VoiceTurnRecord] { lock.withLock { turns } }
}
