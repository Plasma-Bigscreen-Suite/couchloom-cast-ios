import CryptoKit
import Foundation

/// The TV's answers. `handle` runs with the lock held; only waiting happens outside it.
extension FakeReceiver {
    static let api = "/api/v1"

    struct Refused: Error {
        var reply: LoopbackServer.Reply

        init(_ code: String, _ message: String, extra: JSON = [:]) {
            reply = FakeReceiver.refusal(code, message, retryAfter: nil, extra: extra)
        }
    }

    static let statuses = [
        "invalid_request": 400, "unauthorized": 401, "forbidden": 403, "not_found": 404, "conflict": 409,
        "stale_revision": 409, "rate_limited": 429, "expired": 410, "unavailable": 503, "unsupported": 422,
        "too_large": 413, "internal": 500,
    ]

    static func refusal(_ code: String, _ message: String, retryAfter: Int?, extra: JSON) -> LoopbackServer.Reply {
        let body: JSON = ["ok": false, "error": ["code": .string(code), "message": .string(message)]]
        var headers = ["Content-Type": "application/json"]
        if let retryAfter { headers["Retry-After"] = "\(retryAfter)" }
        return .http(status: statuses[code] ?? 500, headers: headers, body: extra.merging(body).data)
    }

    /// Ends the connection without an answer.
    private static let hangUp = LoopbackServer.Reply.webSocket { _ in }

    func reply(to request: LoopbackServer.Request) async -> LoopbackServer.Reply {
        let parts = request.path.split(separator: "?", maxSplits: 1).map(String.init)
        let path = parts[0].hasPrefix(Self.api) ? String(parts[0].dropFirst(Self.api.count)) : parts[0]
        let route = "\(request.method) \(path)"
        let query = parts.count > 1 ? parts[1] : ""
        let body = request.body.isEmpty ? JSON.null : (try? JSON(parsing: request.body)) ?? .null
        lock.withLock { seen.append((route, query, body)) }

        if let wait = fault(for: route, { if case .delay(let wait) = $0 { wait } else { nil } }) {
            try? await Task.sleep(for: wait)
        }
        if fault(for: route, { if case .cut = $0 { true } else { nil } }) != nil { return Self.hangUp }
        if let given = fault(for: route, { if case .answer(let reply) = $0 { reply } else { nil } }) { return given }
        let answer = await answer(request, path, query, body)
        if fault(for: route, { if case .loseAnswer = $0 { true } else { nil } }) != nil { return Self.hangUp }
        return answer
    }

    private func answer(
        _ request: LoopbackServer.Request, _ path: String, _ query: String, _ body: JSON
    ) async -> LoopbackServer.Reply {
        let parts = path.split(separator: "/").map { $0.removingPercentEncoding ?? String($0) }
        do {
            // The long poll waits until something happened, or 25 seconds.
            if request.method == "GET", parts.count == 2, parts[0] == "pair" { return try await poll(parts[1]) }
            return try lock.withLock { try handle(request, parts, query, body) }
        } catch let refused as Refused {
            return refused.reply
        } catch {
            return Self.refusal("internal", "\(error)", retryAfter: nil, extra: [:])
        }
    }

    private func ok(_ body: JSON = [:]) -> LoopbackServer.Reply {
        .http(status: 200, headers: ["Content-Type": "application/json"], body: body.merging(["ok": true]).data)
    }

    private func check(_ body: JSON, _ rules: RequestRules) throws {
        if let problem = rules.problem(with: body == .null ? [:] : body) { throw Refused("invalid_request", problem) }
    }

    private func may(_ permission: String, _ message: String) throws {
        guard snapshotNow["you"]["permissions"][permission].bool == true else { throw Refused("forbidden", message) }
    }

    private func handle(
        _ request: LoopbackServer.Request, _ path: [String], _ query: String, _ body: JSON
    ) throws -> LoopbackServer.Reply {
        switch (request.method, path.first ?? "", path.count) {
        case ("GET", "info", 1): return ok(infoNow)
        case ("POST", "pair", 2) where path[1] == "start": return ok(try startPairing(body))
        case ("POST", "pair", 3) where path[2] == "cancel":
            guard let pairing = pairings[path[1]] else { throw Refused("not_found", "Unknown pairing") }
            if pairing.state == "pending" { pairings[path[1]]?.state = "canceled" }
            return ok(["state": .string(pairings[path[1]]?.state ?? "")])
        default: break
        }
        let credential = request.headers["authorization"]?.replacingOccurrences(of: "Bearer ", with: "")
        guard let credential, tokens.contains(credential) else {
            throw Refused("unauthorized", "Pair this phone or join as a guest first")
        }
        switch (request.method, path.first ?? "") {
        case ("GET", "events") where path.count == 1: return events()
        case ("GET", "state") where path.count == 1: return ok(snapshotNow)
        case (_, "session"): return try session(request.method, path, body)
        case ("POST", "resolve"):
            try check(body, .resolve)
            if let id = resolved["preview_id"].string { previews.insert(id) }
            return ok(resolved)
        case (_, "commands"): return ok(try casts(request.method, path, body))
        case (_, "queue"): return ok(try queue(request.method, path, body))
        case ("POST", "control"): return ok(try control(body))
        case ("POST", "remote"): return ok(try remote(path, body))
        case ("POST", "photos"): return ok(try photos(body))
        case ("GET", "immich"): return ok(try immich(path))
        case ("GET", "art") where path.count == 2:
            return .http(status: 200, headers: ["Content-Type": "image/png"], body: Data("picture \(path[1])".utf8))
        case (_, "transfers"): return ok(try transfers(request, path, query, body))
        case (_, "mirror"): return ok(try mirror(request.method, path, body))
        case (_, "history"): return ok(try history(request.method, path))
        case ("GET", "players"): return ok(players(query))
        case ("GET", "assist"): return try assist(path)
        default: throw Refused("not_found", "No such route")
        }
    }

    // MARK: Pairing

    /// The confirm code of contract section 4, written once more so that the app's own is really checked.
    static func confirmCode(_ code: String, pin: String, nonce: String) -> String {
        let alphabet = Array("23456789ABCDEFGHJKMNPQRSTVWXYZ")
        let mac = HMAC<SHA256>.authenticationCode(
            for: Data("couchloom-pair-v1|\(pin)|\(nonce)".utf8), using: SymmetricKey(data: Data(code.utf8)))
        let letters = Array(mac).prefix(8).map { String(alphabet[Int($0) % 30]) }
        return letters[..<4].joined() + "-" + letters[4...].joined()
    }

    private func startPairing(_ body: JSON) throws -> JSON {
        try check(body, .pairStart)
        guard (body["code"] == .null) != (body["offer"] == .null) else {
            throw Refused("invalid_request", "$: exactly one of code and offer is required")
        }
        guard codeOpen else { throw Refused("expired", "The TV shows no pairing code") }
        var confirm = "\(code.prefix(4))-\(code.suffix(4))"
        if let typed = body["code"].string {
            let clean = typed.uppercased().filter { $0 != "-" && $0 != " " }
            guard clean == code else {
                wrongCodes += 1
                if wrongCodes < 5 { throw Refused("forbidden", "That code is not right") }
                showPairing(false, code: "")
                throw Refused("expired", "Too many wrong codes; make a new one on the TV")
            }
            confirm = Self.confirmCode(clean, pin: pin.value, nonce: body["client_nonce"].string ?? "")
        } else if body["offer"].string != offer {
            throw Refused("expired", "The code has expired; make a new one on the TV")
        }
        // One use: the TV makes another for the next phone.
        codeOpen = false
        let id = "p-\(pairings.count + 1)"
        pairings[id] = Pairing(state: approvesByItself ? "approved" : "pending")
        return [
            "pairing_id": .string(id), "confirm_code": .string(toldConfirmCode ?? confirm),
            "expires_at": "2099-01-01T00:00:00Z",
        ]
    }

    private func poll(_ id: String) async throws -> LoopbackServer.Reply {
        // By the clock: on a busy machine each sleep takes far longer than it says.
        let end = ContinuousClock.now + pairingPoll
        while true {
            let answer = try lock.withLock { () throws -> LoopbackServer.Reply? in
                guard let pairing = pairings[id] else { throw Refused("not_found", "Unknown pairing") }
                if pairing.state == "pending" { return nil }
                guard pairing.state == "approved", !pairing.tokenGiven else {
                    return ok(["state": .string(pairing.state)])
                }
                pairings[id]?.tokenGiven = true
                trust()
                return ok(["state": "approved", "device_id": .string(Self.deviceID), "token": .string(Self.token)])
            }
            if let answer { return answer }
            if ContinuousClock.now >= end { return ok(["state": "pending"]) }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    // MARK: The session and the state

    private func session(_ method: String, _ path: [String], _ body: JSON) throws -> LoopbackServer.Reply {
        switch (method, path.count) {
        case ("DELETE", 1):
            revoke(reason: "signed_out")
            return ok(["signed_out": true])
        case ("PUT", 2) where path[1] == "private":
            try check(body, .privateSession)
            snapshotNow["you"]["private_session"] = body["private"]
            return ok(["private": body["private"]])
        default: throw Refused("not_found", "No such route")
        }
    }

    private func events() -> LoopbackServer.Reply {
        .webSocket { [weak self] socket in
            guard let self else { return }
            let (items, writer) = AsyncStream.makeStream(of: SocketItem.self)
            let id = lock.withLock {
                nextSocket += 1
                sockets[nextSocket] = writer
                writer.yield(.text(snapshotNow.text))
                return nextSocket
            }
            // The phone says nothing here; when it goes, the socket is over.
            let reader = Task {
                while let frame = await socket.receive() {
                    if case .close = frame { break }
                }
                writer.yield(.drop)
                self.lock.withLock { self.sockets[id] = nil }
            }
            for await item in items {
                switch item {
                case .text(let text): await socket.send(text: text)
                case .close(let code): return await socket.close(code: code)
                case .drop: return reader.cancel()
                }
            }
        }
    }

    // MARK: Casts

    private func casts(_ method: String, _ path: [String], _ body: JSON) throws -> JSON {
        if method == "POST", path.count == 1 { return try cast(body) }
        guard path.count > 1, let command = commands[path[1]] else { throw Refused("not_found", "Unknown command") }
        let id = path[1]
        let status = command["status"].string ?? ""
        let late = Refused("conflict", "The command is already \(status)", extra: ["command": command])
        switch (method, path.count > 2 ? path[2] : "") {
        case ("GET", ""): return command
        case ("POST", "cancel"):
            if status == "canceled" { return command }
            guard ["awaiting_approval", "queued"].contains(status) else { throw late }
            if status == "queued" {
                setQueue(snapshotNow["queue"]["items"].array.filter { $0["command_id"].string != id })
            } else {
                answerRequest(command["request_id"].string ?? "", "canceled")
            }
            report(id, "canceled")
        case ("POST", "queue"):
            if status == "queued" { return command }
            guard status == "awaiting_approval" else { throw late }
            decide(id, "queue")
        case ("POST", "show"):
            guard ["playing", "paused", "ready"].contains(status) else { throw late }
            report(id, status, detail: command["detail"].without("partial"))
        default: throw Refused("not_found", "No such route")
        }
        return commands[id] ?? .null
    }

    private func cast(_ body: JSON) throws -> JSON {
        try check(body, .command)
        let id = body["command_id"].string ?? ""
        if let known = commands[id] {
            guard commandBodies[id] == body else {
                throw Refused("conflict", "This command id was already used for a different request")
            }
            return known
        }
        guard body["tv_id"] == infoNow["tv_id"] else { throw Refused("conflict", "This command is for another TV") }
        guard previews.contains(body["preview_id"].string ?? "") else {
            throw Refused("expired", "The preview has expired; resolve the link again")
        }
        let action = try allowed(body["action"].string ?? "")
        let candidate = resolved["candidates"][body["candidate"].int ?? 0]
        guard candidate != .null else { throw Refused("invalid_request", "No such candidate") }
        let player = candidate["players"].array.first {
            body["player"] == .null ? $0["default"] == true : $0["id"] == body["player"]
        }
        guard let player else {
            if body["player"] == .null, resolved["problem"] != .null {
                let problem = resolved["problem"]
                throw Refused("unavailable", problem["message"].string ?? "", extra: ["problem": problem])
            }
            throw Refused("invalid_request", "That player cannot open this on this TV")
        }
        commandBodies[id] = body
        commandOrder.append(id)
        commands[id] = [
            "command_id": .string(id), "status": "queued", "item_id": .string("i-\(id)"), "request_id": nil,
            "revision": .init(revision), "detail": nil,
        ]
        castItems[id] = ["media": candidate["media"], "player": ["id": player["id"], "name": player["name"]]]
        switch action {
        case "queue":
            enqueue(id)
            report(id, "queued")
        case "ask":
            commands[id]?["request_id"] = .string("r-\(id)")
            ask([
                "request_id": .string("r-\(id)"), "command_id": .string(id), "sender": me,
                "media": candidate["media"], "player": castItems[id]?["player"] ?? .null, "will_pause": "VacuumTube",
                "created_at": "2026-12-21T20:41:00Z", "expires_at": "2099-01-01T00:00:00Z", "default_action": "queue",
            ])
            report(id, "awaiting_approval")
        default:
            var item = item(id)
            item["status"] = .string(started)
            for (key, value) in [
                "position": JSON.number(0), "rate": 1, "duration": candidate["media"]["duration"],
                "capabilities": ["play", "pause", "seek", "stop"], "volume": snapshotNow["now_playing"]["volume"],
            ] { item[key] = value }
            set("now_playing", to: item.without("can").without("added_at"))
            report(id, started)
        }
        return commands[id] ?? .null
    }

    /// What the phone's permission makes of an action.
    private func allowed(_ action: String) throws -> String {
        let rule = snapshotNow["you"]["permissions"]["interrupt"].string ?? "block"
        guard rule != "block" else { throw Refused("forbidden", "This TV does not accept casts from you") }
        if action == "queue" { return action }
        guard rule != "queue_only" else { throw Refused("forbidden", "You may only add to the queue on this TV") }
        return action == "play_now" && rule == "play_now" ? "play_now" : "ask"
    }

    private var me: JSON {
        let name = snapshotNow["you"]["name"]
        return ["id": snapshotNow["you"]["id"], "name": name, "role": "device", "device": name]
    }

    private func item(_ id: String) -> JSON {
        [
            "item_id": .string("i-\(id)"), "command_id": .string(id), "status": "queued",
            "media": castItems[id]?["media"] ?? .null, "player": castItems[id]?["player"] ?? .null, "sender": me,
            "detail": nil, "added_at": "2026-12-21T19:47:43Z", "can": ["move", "remove"],
        ]
    }

    func enqueue(_ id: String) { setQueue(snapshotNow["queue"]["items"].array + [item(id)]) }

    // MARK: The queue

    private func queue(_ method: String, _ path: [String], _ body: JSON) throws -> JSON {
        var items = snapshotNow["queue"]["items"].array
        func find(_ id: String) throws -> Int {
            guard let index = items.firstIndex(where: { $0["item_id"].string == id }) else {
                throw Refused("not_found", "That item is no longer in the queue")
            }
            return index
        }
        switch (method, path.count) {
        case ("POST", 2) where path[1] == "move":
            try check(body, .queueMove)
            if (body["base_revision"].int ?? 0) < (snapshotNow["queue"]["revision"].int ?? 0) {
                throw Refused(
                    "stale_revision", "The queue changed; here is the latest",
                    extra: ["queue": snapshotNow["queue"], "revision": JSON(revision)])
            }
            guard body["before"] != body["item_id"] else {
                throw Refused("invalid_request", "An item cannot move before itself")
            }
            let moving = items.remove(at: try find(body["item_id"].string ?? ""))
            items.insert(moving, at: try body["before"].string.map(find) ?? items.count)
            setQueue(items)
        case ("POST", 2) where path[1] == "skip":
            let next = items.isEmpty ? JSON.null : items.removeFirst()
            setQueue(items)
            set("now_playing", to: next == .null ? next : next.merging(["status": "playing"]))
        case ("POST", 2) where path[1] == "clear": setQueue([])
        case ("DELETE", 2):
            let gone = items.remove(at: try find(path[1]))
            setQueue(items)
            report(gone["command_id"].string ?? "", "canceled")
        case ("POST", 3) where path[2] == "retry":
            let index = try find(path[1])
            items[index] = items[index].merging(["status": "queued", "detail": nil])
            setQueue(items)
        default: throw Refused("not_found", "No such route")
        }
        return snapshotNow["queue"]
    }

    // MARK: Control

    private func control(_ body: JSON) throws -> JSON {
        try check(body, .control)
        let playing = snapshotNow["now_playing"]
        guard playing["item_id"] != .null, playing["item_id"] == body["item_id"] else {
            throw Refused("conflict", "Something else is on the TV now")
        }
        let action = body["action"].string ?? ""
        let sound = ["volume_set", "volume_up", "volume_down", "mute", "unmute"].contains(action)
        let needed = action == "seek_by" ? "seek" : action
        guard sound || playing["capabilities"].array.contains(.string(needed)) else {
            throw Refused("unsupported", "\(playing["player"]["name"].string ?? "") cannot do that")
        }
        var changed = playing
        let value = body["value"]
        switch action {
        case "play": changed["status"] = "playing"
        case "pause": changed["status"] = "paused"
        case "stop": changed = nil
        case "seek": changed["position"] = value
        case "seek_by": changed["position"] = .number((playing["position"].number ?? 0) + (value.number ?? 0))
        case "volume_set": changed["volume"]["level"] = value
        case "mute", "unmute": changed["volume"]["muted"] = .bool(action == "mute")
        default: break
        }
        set("now_playing", to: changed)
        return ["command_id": body["command_id"], "revision": JSON(revision)]
    }

    private func remote(_ path: [String], _ body: JSON) throws -> JSON {
        switch path.dropFirst().first {
        case nil:
            try check(body, .remote)
            try may("remote", "This phone may not use the remote")
        case "text":
            try check(body, .remoteText)
            try may("remote", "This phone may not use the remote")
            guard snapshotNow["text_input"]["focused"] == true else {
                throw Refused("conflict", "No text field is selected on the TV")
            }
        case "power":
            try check(body, .remotePower)
            try may(
                body["on"] == true ? "wake" : "remote",
                body["on"] == true ? "This phone may not turn the TV on" : "This phone may not use the remote")
        default: throw Refused("not_found", "No such route")
        }
        return [:]
    }

    private func photos(_ body: JSON) throws -> JSON {
        try check(body, .photosControl)
        var photos = snapshotNow["photos"]
        guard photos["items"] != .null else { throw Refused("conflict", "No photos are on the TV") }
        let last = photos["items"].array.count - 1
        let index = photos["index"].int ?? 0
        switch body["action"].string {
        case "next": photos["index"] = JSON(index == last ? 0 : index + 1)
        case "previous": photos["index"] = JSON(index == 0 ? last : index - 1)
        case "goto":
            guard let to = body["index"].int, to <= last else { throw Refused("invalid_request", "No such photo") }
            photos["index"] = JSON(to)
        case "play": photos["playing"] = true
        case "pause": photos["playing"] = false
        default: photos["options"] = photos["options"].merging(body["options"])
        }
        set("photos", to: photos)
        return ["index": photos["index"], "playing": photos["playing"], "options": photos["options"]]
    }

    // MARK: Photos, files, mirroring

    private func immich(_ path: [String]) throws -> JSON {
        try may("private_albums", "This phone may not see the albums")
        if path.count == 2 { return .fixture("responses/immich-albums.json") }
        let album = JSON.fixture("responses/immich-album.json")
        guard path.count == 3, album["album"]["id"].string == path[2] else {
            throw Refused("not_found", "No such album")
        }
        return album
    }

    private func transfers(
        _ request: LoopbackServer.Request, _ path: [String], _ query: String, _ body: JSON
    ) throws -> JSON {
        if request.method == "POST", path.count == 1 {
            try check(body, .transferCreate)
            let id = "t-\(files.count + 1)"
            files[id] = Data()
            snapshotNow["transfers"] = .array(
                snapshotNow["transfers"].array + [
                    [
                        "transfer_id": .string(id), "name": body["name"], "size": body["size"], "received": 0,
                        "state": "receiving",
                    ]
                ])
            return ["transfer_id": .string(id), "chunk": JSON(chunk)]
        }
        var all = snapshotNow["transfers"].array
        guard path.count == 2, let index = all.firstIndex(where: { $0["transfer_id"].string == path[1] }) else {
            throw Refused("not_found", "No such transfer")
        }
        let size = all[index]["size"].int ?? 0
        switch request.method {
        case "PUT":
            let received = files[path[1]]?.count ?? 0
            guard query == "offset=\(received)" else {
                throw Refused("conflict", "Offset \(received) expected", extra: ["received": JSON(received)])
            }
            guard request.body.count <= max(chunk, 65536), received + request.body.count <= size else {
                throw Refused("too_large", "The request is too large")
            }
            files[path[1]]?.append(request.body)
            all[index]["received"] = JSON(received + request.body.count)
            if received + request.body.count == size { all[index]["state"] = .string(transferEnd) }
        case "DELETE":
            all[index]["state"] = "canceled"
            files[path[1]] = nil
        default: throw Refused("not_found", "No such route")
        }
        snapshotNow["transfers"] = .array(request.method == "PUT" ? all : all.filter { $0["state"] != "canceled" })
        emit("transfer", all[index])
        return all[index]
    }

    private func mirror(_ method: String, _ path: [String], _ body: JSON) throws -> JSON {
        switch (method, path.count) {
        case ("POST", 1):
            try check(body, .mirrorStart)
            let command = body["command_id"].string ?? ""
            let id = mirrors[command] ?? "m-\(mirrors.count + 1)"
            mirrors[command] = id
            set(
                "mirror",
                to: [
                    "mirror_id": .string(id), "sender": me, "kind": "webrtc", "state": "connecting", "width": nil,
                    "height": nil,
                ])
            return .fixture("responses/mirror-started.json").merging(["mirror_id": .string(id)])
        case ("GET", 3) where path[2] == "stats" && snapshotNow["mirror"]["mirror_id"].string == path[1]:
            return .fixture("responses/mirror-stats.json")
        case ("DELETE", 2) where snapshotNow["mirror"]["mirror_id"].string == path[1]:
            set("mirror", to: nil)
            return [:]
        default: throw Refused("not_found", "No such mirror")
        }
    }

    // MARK: History, players, the assistant

    private func history(_ method: String, _ path: [String]) throws -> JSON {
        let rows = historyNow["items"].array
        switch (method, path.count) {
        case ("GET", 1): return historyNow
        case ("DELETE", 1): historyNow["items"] = []
        case ("DELETE", 2) where rows.contains { $0["history_id"].string == path[1] }:
            historyNow["items"] = .array(rows.filter { $0["history_id"].string != path[1] })
        default: throw Refused("not_found", "No such row")
        }
        return ["deleted": JSON(rows.count - historyNow["items"].array.count)]
    }

    private func players(_ query: String) -> JSON {
        var answer = JSON.fixture("responses/players.json")
        if query.hasPrefix("type=") {
            let type = JSON.string(String(query.dropFirst(5)))
            answer["players"] = .array(answer["players"].array.filter { $0["media_types"].array.contains(type) })
        }
        return answer
    }

    private func assist(_ path: [String]) throws -> LoopbackServer.Reply {
        // A receiver from before the assistant has no such route.
        guard var status = assistNow else { throw Refused("not_found", "No such route") }
        let permissions = snapshotNow["you"]["permissions"]
        if path.count == 1 {
            for (key, name) in [("use", "assist_use"), ("audio", "assist_remote_audio"), ("text", "assist_text")] {
                status["allowed"][key] = .bool(permissions[name].bool == true)
            }
            return ok(status)
        }
        guard path == ["assist", "session"] else { throw Refused("not_found", "No such route") }
        try may("assist_use", "This phone may not use the assistant")
        return voiceReply()
    }
}
