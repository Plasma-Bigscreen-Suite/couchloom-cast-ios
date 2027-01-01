import CouchloomCore
import CouchloomTestSupport
import CouchloomTransport
import Foundation
import Testing

/// The proofs the app's connection to a TV rests on (docs/TRANSPORT.md). The server is the
/// loopback server of the test support, with a certificate shaped like a receiver's; the client is
/// the app's own transport. CI runs these inside the app on the iOS simulator, where the app's
/// Info.plist and App Transport Security apply, inside a second app with no ATS keys at all, and
/// as package tests on macOS and on the simulator.
@Suite(.serialized) struct TransportProofTests {
    static let token = "test-device-token-0123456789"
    static let lanAddress = localInterfaceAddresses().first

    /// Starts a server and gives the test a transport to it.
    private func withServer<Result: Sendable>(
        identity: TestIdentity = .tvA, address: String = "127.0.0.1",
        trust: ReceiverTrust = .pinned(TestIdentity.tvA.pin, bearerToken: TransportProofTests.token),
        handler: @escaping LoopbackServer.Handler,
        _ body: (URLSessionReceiverTransport, LoopbackServer) async throws -> Result
    ) async throws -> Result {
        let server = try LoopbackServer(identity: identity, handler: handler)
        let port = try await server.start()
        let transport = URLSessionReceiverTransport(address: address, port: port, trust: trust)
        defer {
            transport.invalidate()
            server.stop()
        }
        return try await body(transport, server)
    }

    private static let info: LoopbackServer.Handler = { _ in
        .http(
            status: 200, headers: ["Content-Type": "application/json"],
            body: (try? ContractFixtures.value("responses/info.json")) ?? Data())
    }

    // MARK: (a) a self-signed certificate, by IP address, accepted only by its pin

    @Test func environment() {
        let ats = Bundle.main.object(forInfoDictionaryKey: "NSAppTransportSecurity")
        let system = ProcessInfo.processInfo.operatingSystemVersionString
        print("PROOF environment: host \(Bundle.main.bundleIdentifier ?? "none (not hosted in an app)"),")
        print("PROOF environment: NSAppTransportSecurity \(ats.map { "\($0)" } ?? "absent"), \(system)")
        print("PROOF environment: non-loopback IPv4 \(Self.lanAddress == nil ? "none" : "present")")
    }

    @Test func pinnedHTTPSByLoopbackAddress() async throws {
        let response = try await withServer(handler: Self.info) { transport, _ in
            try await transport.send(HTTPRequest(path: "/api/v1/info"))
        }
        #expect(response.status == 200)
        #expect(response.headers["content-type"] == "application/json")
        #expect(response.body == (try ContractFixtures.value("responses/info.json")))
        #expect(response.peerPin == TestIdentity.tvA.pin)
        print("PROOF a1: HTTPS to 127.0.0.1 with a pinned self-signed certificate: connected")
    }

    @Test(.enabled(if: TransportProofTests.lanAddress != nil, "this machine has no non-loopback IPv4 address"))
    func pinnedHTTPSByNetworkAddress() async throws {
        let address = try #require(Self.lanAddress)
        let response = try await withServer(address: address, handler: Self.info) { transport, _ in
            try await transport.send(HTTPRequest(path: "/api/v1/info"))
        }
        #expect(response.status == 200)
        #expect(response.peerPin == TestIdentity.tvA.pin)
        print("PROOF a2: HTTPS to this machine's network address (private IPv4, not loopback): connected")
    }

    @Test func anotherCertificateIsRefusedAndNothingIsSent() async throws {
        try await withServer(identity: .tvB, handler: Self.info) { transport, server in
            await #expect(throws: TransportError.identityMismatch(presented: TestIdentity.tvB.pin)) {
                try await transport.send(HTTPRequest(method: "POST", path: "/api/v1/commands", body: Data("{}".utf8)))
            }
            await #expect(throws: TransportError.identityMismatch(presented: TestIdentity.tvB.pin)) {
                _ = try await transport.connect(path: "/api/v1/events")
            }
            #expect(server.requests.isEmpty)
        }
        print("PROOF a3: a server with another key is refused before any request or token is sent")
    }

    @Test func withoutThePinTheSystemRefusesTheCertificate() async throws {
        let server = try LoopbackServer(identity: .tvA, handler: Self.info)
        let port = try await server.start()
        defer { server.stop() }
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let url = try #require(URL(string: "https://127.0.0.1:\(port)/api/v1/info"))
        do {
            _ = try await session.data(from: url)
            Issue.record("a session without the pinning delegate accepted the self-signed certificate")
        } catch {
            let code = (error as? URLError)?.code
            print("PROOF a4: without the pinning delegate URLSession refuses the certificate (\(code?.rawValue ?? 0))")
            #expect(
                code == .serverCertificateUntrusted || code == .secureConnectionFailed
                    || code == .appTransportSecurityRequiresSecureConnection)
        }
        #expect(server.requests.isEmpty)
    }

    @Test func firstContactReportsTheKeyAndSendsNoCredential() async throws {
        let response = try await withServer(identity: .tvB, trust: .firstContact, handler: Self.info) {
            transport, server in
            let response = try await transport.send(HTTPRequest(path: "/api/v1/info"))
            #expect(server.requests.first?.headers["authorization"] == nil)
            return response
        }
        #expect(response.peerPin == TestIdentity.tvB.pin)
    }

    @Test func aRedirectIsNotFollowed() async throws {
        try await withServer(handler: { request in
            request.path == "/api/v1/state"
                ? .http(status: 302, headers: ["Location": "/api/v1/info"]) : .http(status: 200)
        }) { transport, server in
            let response = try await transport.send(HTTPRequest(path: "/api/v1/state"))
            #expect(response.status == 302)
            #expect(response.headers["location"] == "/api/v1/info")
            #expect(server.requests.map(\.path) == ["/api/v1/state"])
        }
    }

    @Test func aRequestCarriesItsMethodHeadersAndBody() async throws {
        try await withServer(handler: { request in
            .http(status: 409, body: request.body)
        }) { transport, server in
            let body = Data(#"{"key":"ok"}"#.utf8)
            let response = try await transport.send(
                HTTPRequest(
                    method: "POST", path: "/api/v1/remote", headers: ["Content-Type": "application/json"], body: body,
                    timeout: 5))
            #expect(response.status == 409)
            #expect(response.body == body)
            let seen = try #require(server.requests.first)
            #expect(seen.method == "POST" && seen.path == "/api/v1/remote" && seen.body == body)
            #expect(seen.headers["content-type"] == "application/json")
            #expect(seen.headers["accept"] == "application/json")
            #expect(seen.headers["authorization"] == "Bearer \(Self.token)")
        }
    }

    @Test func aTVThatIsNotThereIsUnreachable() async throws {
        let server = try LoopbackServer(identity: .tvA, handler: Self.info)
        let port = try await server.start()
        server.stop()
        try await Task.sleep(for: .milliseconds(200))
        let transport = URLSessionReceiverTransport(address: "127.0.0.1", port: port, trust: .firstContact)
        defer { transport.invalidate() }
        do {
            _ = try await transport.send(HTTPRequest(path: "/api/v1/info"))
            Issue.record("a closed port answered")
        } catch let error as TransportError {
            guard case .unreachable = error else {
                Issue.record("expected unreachable, got \(error)")
                return
            }
        }
        do {
            _ = try await transport.connect(path: "/api/v1/events")
            Issue.record("a closed port took a WebSocket")
        } catch let error as TransportError {
            guard case .unreachable = error else {
                Issue.record("expected unreachable, got \(error)")
                return
            }
        }
    }

    @Test func aSlowTVTimesOut() async throws {
        try await withServer(handler: { _ in
            try? await Task.sleep(for: .seconds(3))
            return .http(status: 200)
        }) { transport, _ in
            await #expect(throws: TransportError.timedOut) {
                try await transport.send(HTTPRequest(path: "/api/v1/info", timeout: 0.5))
            }
        }
    }

    @Test func anInvalidatedTransportSendsNothing() async throws {
        try await withServer(handler: Self.info) { transport, server in
            transport.invalidate()
            await #expect(throws: TransportError.cancelled) {
                try await transport.send(HTTPRequest(path: "/api/v1/info"))
            }
            await #expect(throws: TransportError.cancelled) { _ = try await transport.connect(path: "/api/v1/events") }
            #expect(server.requests.isEmpty)
        }
    }

    @Test func aPathMustBeAPath() async throws {
        try await withServer(handler: Self.info) { transport, server in
            await #expect(throws: TransportError.self) { try await transport.send(HTTPRequest(path: "api/v1/info")) }
            #expect(server.requests.isEmpty)
        }
    }

    @Test func theFactoryMakesThisTransport() {
        let transport = URLSessionTransportFactory().transport(address: "127.0.0.1", port: 8771, trust: .firstContact)
        defer { transport.invalidate() }
        #expect(transport is URLSessionReceiverTransport)
    }

    // MARK: (b) the Authorization header on a WebSocket upgrade

    @Test func theBearerTokenArrivesOnAWebSocketUpgrade() async throws {
        try await withServer(handler: { _ in
            .webSocket { socket in
                await socket.send(text: #"{"type":"snapshot"}"#)
                await socket.send(binary: Data([1, 2, 3]))
                if case .text(let text) = await socket.receive() { await socket.send(text: "echo \(text)") }
                if case .binary(let data) = await socket.receive() { await socket.send(binary: data + data) }
                await socket.close(code: 1000)
            }
        }) { transport, server in
            let socket = try await transport.connect(path: "/api/v1/assist/session")
            let upgrade = try #require(server.requests.first)
            #expect(upgrade.path == "/api/v1/assist/session")
            #expect(upgrade.headers["upgrade"]?.lowercased() == "websocket")
            #expect(upgrade.headers["authorization"] == "Bearer \(Self.token)")
            #expect(try await socket.receive() == .text(#"{"type":"snapshot"}"#))
            #expect(try await socket.receive() == .binary(Data([1, 2, 3])))
            try await socket.send(.text("start"))
            #expect(try await socket.receive() == .text("echo start"))
            let audio = Data(repeating: 7, count: VoiceAudioFormat.frameBytes)
            try await socket.send(.binary(audio))
            #expect(try await socket.receive() == .binary(audio + audio))
            await #expect(throws: WebSocketClose(code: 1000, reason: "")) { _ = try await socket.receive() }
        }
        print("PROOF b: the Authorization bearer header is delivered on the WebSocket upgrade")
    }

    @Test(.enabled(if: TransportProofTests.lanAddress != nil, "this machine has no non-loopback IPv4 address"))
    func aWebSocketConnectsByNetworkAddress() async throws {
        let address = try #require(Self.lanAddress)
        try await withServer(
            address: address,
            handler: { _ in
                .webSocket { socket in
                    await socket.send(text: "hello")
                    await socket.close(code: 1000)
                }
            }
        ) { transport, server in
            let socket = try await transport.connect(path: "/api/v1/events")
            #expect(try await socket.receive() == .text("hello"))
            #expect(server.requests.first?.headers["authorization"] == "Bearer \(Self.token)")
        }
        print("PROOF a5: a WebSocket to this machine's network address with the pinned certificate: connected")
    }

    // MARK: (c) close codes and refused upgrades

    @Test(arguments: [1000, 1001, 1008, 1009, 4401, 4403, 4408, 4409])
    func theCloseCodeOfTheTVCanBeRead(code: Int) async throws {
        let message = try String(decoding: ContractFixtures.value("voice/cancelled-revoked.json"), as: UTF8.self)
        try await withServer(handler: { _ in
            .webSocket { socket in
                await socket.send(text: message)
                await socket.close(code: code, reason: "bye")
            }
        }) { transport, _ in
            let socket = try await transport.connect(path: "/api/v1/assist/session")
            #expect(try await socket.receive() == .text(message))
            do {
                _ = try await socket.receive()
                Issue.record("a message after the close frame")
            } catch let close as WebSocketClose {
                print(
                    "PROOF c: the TV closed with \(code); the client read \(close.code.map(String.init) ?? "no code")")
                #expect(close == WebSocketClose(code: code, reason: "bye"))
            }
        }
    }

    @Test func aConnectionThatBreaksOffHasNoCloseCode() async throws {
        try await withServer(handler: { _ in
            .webSocket { socket in await socket.send(text: "one") }
        }) { transport, _ in
            let socket = try await transport.connect(path: "/api/v1/events")
            #expect(try await socket.receive() == .text("one"))
            await #expect(throws: WebSocketClose(code: nil)) { _ = try await socket.receive() }
            await #expect(throws: WebSocketClose(code: nil)) { try await socket.send(.text("late")) }
        }
    }

    @Test(arguments: [401, 403, 429])
    func aRefusedUpgradeShowsItsStatus(status: Int) async throws {
        try await withServer(handler: { _ in
            .http(
                status: status, headers: status == 429 ? ["Retry-After": "7"] : [:],
                body: Data(#"{"ok":false,"error":{"code":"unauthorized","message":"no"}}"#.utf8))
        }) { transport, _ in
            await #expect(throws: TransportError.upgradeRefused(status: status, retryAfter: status == 429 ? 7 : nil)) {
                _ = try await transport.connect(path: "/api/v1/assist/session")
            }
        }
        print("PROOF c: an upgrade refused with \(status) is seen as that status")
    }

    // MARK: Giving up and asking for a sign of life

    @Test func aConnectionGivenUpBeforehandIsNeverMade() async throws {
        try await withServer(handler: { _ in .webSocket { socket in _ = await socket.receive() } }) {
            transport, server in
            let connecting = Task {
                while !Task.isCancelled { await Task.yield() }
                _ = try await transport.connect(path: "/api/v1/assist/session")
            }
            connecting.cancel()
            await #expect(throws: TransportError.cancelled) { try await connecting.value }
            try await Task.sleep(for: .milliseconds(300))
            #expect(server.requests.isEmpty)
        }
    }

    /// The server saw the upgrade and has not answered yet: the caller is free at once, and what
    /// opens afterwards is closed unused. The system leaves the close frame out now and then (3 of 900
    /// times) and only ends the connection, which is the same to the receiver.
    @Test func aConnectionGivenUpDuringTheUpgradeIsClosedUnused() async throws {
        let held = Gate()
        held.shut()
        let seen = Seen()
        let ended = Count()
        try await withServer(handler: { _ in
            await held.pass()
            return .webSocket { socket in
                await seen.set(await socket.receive())
                await ended.add(1)
            }
        }) { transport, server in
            let connecting = Task { _ = try await transport.connect(path: "/api/v1/assist/session") }
            for _ in 0..<500 where server.requests.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
            connecting.cancel()
            await #expect(throws: TransportError.cancelled) { try await connecting.value }
            #expect(await ended.value == 0, "the caller did not wait for the TV")
            held.open()
            for _ in 0..<500 where await ended.value == 0 { try await Task.sleep(for: .milliseconds(10)) }
            #expect(await ended.value == 1)
            let frame = await seen.frame
            #expect(frame == nil || frame == .close(1001), "nothing was said on it")
            #expect(server.requests.count == 1)
        }
    }

    /// Given up at any moment, also the one at which it opens: every socket the server opened ends.
    /// `URLSessionWebSocketTask.cancel()` alone leaves some of them open here.
    @Test func noMomentOfGivingUpLeavesASocketOpen() async throws {
        let sockets = Count()
        try await withServer(handler: { _ in
            .webSocket { socket in
                await sockets.add(1)
                // A close frame, or the end of the connection: the receiver hangs up at either.
                _ = await socket.receive()
                await sockets.add(-1)
            }
        }) { transport, server in
            func open() async throws -> Duration {
                let begun = ContinuousClock.now
                let socket = try await transport.connect(path: "/api/v1/assist/session")
                defer { Task { await socket.close(code: 1000, reason: nil) } }
                return ContinuousClock.now - begun
            }
            _ = try await open()
            let usual = try await open()
            let attempts = 150
            for attempt in 0..<attempts {
                let connecting = Task { try await transport.connect(path: "/api/v1/assist/session") }
                try await Task.sleep(for: usual * 1.5 * (Double(attempt) / Double(attempts)))
                connecting.cancel()
                if let socket = try? await connecting.value { await socket.close(code: 1000, reason: nil) }
            }
            #expect(server.requests.count <= attempts + 2)
            for _ in 0..<500 where await sockets.value != 0 { try await Task.sleep(for: .milliseconds(10)) }
            #expect(await sockets.value == 0)
        }
    }

    /// A session invalidated between looking at it and making a task on it ends the app.
    @Test func invalidatingMeetsRequestsAndSocketsAtAnyMoment() async throws {
        let server = try LoopbackServer(identity: .tvA) { request in
            request.path == "/api/v1/info"
                ? .http(status: 200) : .webSocket { socket in _ = await socket.receive() }
        }
        let port = try await server.start()
        defer { server.stop() }
        for attempt in 0..<300 {
            let transport = URLSessionReceiverTransport(
                address: "127.0.0.1", port: port, trust: .pinned(TestIdentity.tvA.pin, bearerToken: Self.token))
            await withTaskGroup(of: TransportError?.self) { group in
                for _ in 0..<4 {
                    group.addTask {
                        do {
                            let answer = try await transport.send(HTTPRequest(path: "/api/v1/info"))
                            return answer.status == 200 ? nil : .unreachable("status \(answer.status)")
                        } catch { return error as? TransportError ?? .unreachable("\(error)") }
                    }
                    group.addTask {
                        do {
                            _ = try await transport.connect(path: "/api/v1/events")
                            return nil
                        } catch { return error as? TransportError ?? .unreachable("\(error)") }
                    }
                }
                group.addTask {
                    for _ in 0..<(attempt % 30) { await Task.yield() }
                    transport.invalidate()
                    transport.invalidate()
                    return nil
                }
                for await error in group { #expect(error == nil || error == .cancelled) }
            }
        }
    }

    /// The other half of `noMomentOfGivingUpLeavesASocketOpen`.
    @Test func noMomentOfInvalidatingLeavesASocketOpen() async throws {
        let sockets = Count()
        let server = try LoopbackServer(identity: .tvA) { _ in
            .webSocket { socket in
                await sockets.add(1)
                _ = await socket.receive()
                await sockets.add(-1)
            }
        }
        let port = try await server.start()
        defer { server.stop() }
        func transport() -> URLSessionReceiverTransport {
            URLSessionReceiverTransport(
                address: "127.0.0.1", port: port, trust: .pinned(TestIdentity.tvA.pin, bearerToken: Self.token))
        }
        var usual = Duration.zero
        for _ in 0..<2 {
            let transport = transport()
            let begun = ContinuousClock.now
            _ = try await transport.connect(path: "/api/v1/events")
            usual = ContinuousClock.now - begun
            transport.invalidate()
        }
        let attempts = 150
        for attempt in 0..<attempts {
            let transport = transport()
            let connecting = Task { try await transport.connect(path: "/api/v1/events") }
            try await Task.sleep(for: usual * 1.5 * (Double(attempt) / Double(attempts)))
            transport.invalidate()
            _ = try? await connecting.value
        }
        for _ in 0..<500 where await sockets.value != 0 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(await sockets.value == 0)
    }

    /// One socket waits for the TV's answer to its upgrade, one is open, and a request is under way.
    @Test func invalidatingDuringAnUpgradeEndsEverythingElseAtOnce() async throws {
        let held = Gate()
        held.shut()
        let late = Seen()
        let ended = Count()
        try await withServer(handler: { request in
            switch request.path {
            case "/api/v1/events": return .webSocket { socket in _ = await socket.receive() }
            case "/api/v1/info":
                await held.pass()
                return .http(status: 200)
            default:
                await held.pass()
                return .webSocket { socket in
                    let frame = await socket.receive()
                    await late.set(frame)
                    await ended.add(1)
                }
            }
        }) { transport, server in
            let open = try await transport.connect(path: "/api/v1/events")
            let asking = Task { try await transport.send(HTTPRequest(path: "/api/v1/info")) }
            let connecting = Task { _ = try await transport.connect(path: "/api/v1/assist/session") }
            for _ in 0..<500 where server.requests.count < 3 { try await Task.sleep(for: .milliseconds(10)) }
            transport.invalidate()
            await #expect(throws: TransportError.cancelled) { try await connecting.value }
            await #expect(throws: TransportError.cancelled) { _ = try await asking.value }
            await #expect(throws: WebSocketClose.self) { _ = try await open.receive() }
            #expect(await late.frame == nil)
            held.open()
            for _ in 0..<500 where await ended.value == 0 { try await Task.sleep(for: .milliseconds(10)) }
            #expect(await ended.value == 1)
            // The session ends with its last task, sometimes before that socket's close frame is out.
            let frame = await late.frame
            #expect(frame == nil || frame == .close(1001), "nothing was said on it")
        }
    }

    /// The same on a session that has already talked to the TV, whose connections it may use again.
    @Test func aTransportInUseGivesUpAnUpgradeTheSameWay() async throws {
        let held = Gate()
        let late = Seen()
        let ended = Count()
        try await withServer(handler: { request in
            if request.path == "/api/v1/info" { return .http(status: 200) }
            await held.pass()
            return .webSocket { socket in
                await late.set(await socket.receive())
                await ended.add(1)
            }
        }) { transport, server in
            for _ in 0..<3 { _ = try await transport.send(HTTPRequest(path: "/api/v1/info")) }
            held.shut()
            let connecting = Task { _ = try await transport.connect(path: "/api/v1/assist/session") }
            for _ in 0..<500 where server.requests.count < 4 { try await Task.sleep(for: .milliseconds(10)) }
            connecting.cancel()
            await #expect(throws: TransportError.cancelled) { try await connecting.value }
            held.open()
            for _ in 0..<500 where await ended.value == 0 { try await Task.sleep(for: .milliseconds(10)) }
            #expect(await ended.value == 1)
            let frame = await late.frame
            #expect(frame == nil || frame == .close(1001), "nothing was said on it")
        }
    }

    @Test func aRequestCanBeCancelled() async throws {
        let held = Gate()
        held.shut()
        try await withServer(handler: { _ in
            await held.pass()
            return .http(status: 200)
        }) { transport, server in
            let asking = Task { try await transport.send(HTTPRequest(path: "/api/v1/info")) }
            for _ in 0..<500 where server.requests.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
            asking.cancel()
            await #expect(throws: TransportError.cancelled) { _ = try await asking.value }
            held.open()
        }
    }

    /// The server closes while the client still sends: it reads on until the client's close frame.
    @Test func theServerOfTheTestsTakesWhatWasOnItsWayWhenItCloses() async throws {
        let closing = Gate()
        closing.shut()
        let left = Count()
        try await withServer(handler: { _ in
            .webSocket { socket in
                await closing.pass()
                await socket.send(text: "enough")
                await socket.close(code: 4409)
                // Not one of the frames before the client's own close is left to read.
                await left.add(await socket.receive() == nil ? 1 : -1)
            }
        }) { transport, _ in
            let socket = try await transport.connect(path: "/api/v1/assist/session")
            for _ in 0..<200 { try await socket.send(.binary(Data(count: VoiceAudioFormat.frameBytes))) }
            closing.open()
            #expect(try await socket.receive() == .text("enough"))
            await #expect(throws: WebSocketClose(code: 4409, reason: "")) { _ = try await socket.receive() }
            for _ in 0..<500 where await left.value == 0 { try await Task.sleep(for: .milliseconds(10)) }
            #expect(await left.value == 1)
        }
    }

    @Test func aPingReturnsWhenTheTVAnswers() async throws {
        try await withServer(handler: { _ in
            .webSocket { socket in while await socket.receive() != nil {} }
        }) { transport, _ in
            let socket = try await transport.connect(path: "/api/v1/events")
            // The answer is read whether or not a message is waited for.
            try await socket.ping()
            let receiving = Task { try await socket.receive() }
            try await socket.ping()
            await socket.close(code: 1000, reason: nil)
            await #expect(throws: WebSocketClose.self) { _ = try await receiving.value }
            await #expect(throws: WebSocketClose.self) { try await socket.ping() }
        }
    }

    /// The server reads nothing, so it answers no ping, as when the link is dead.
    @Test func aPingWithoutAnAnswerEndsWithTheConnection() async throws {
        let held = Gate()
        held.shut()
        try await withServer(handler: { _ in .webSocket { _ in await held.pass() } }) { transport, _ in
            let socket = try await transport.connect(path: "/api/v1/events")
            let answered = Count()
            let asking = Task {
                try await socket.ping()
                await answered.add(1)
            }
            try await Task.sleep(for: .milliseconds(300))
            #expect(await answered.value == 0)
            await socket.close(code: 1000, reason: nil)
            await #expect(throws: WebSocketClose.self) { try await asking.value }
            held.open()
        }
    }

    /// Fakes and other connections need not know of pings.
    @Test func aConnectionThatCannotAskIsTakenToBeAlive() async throws {
        struct Plain: WebSocketConnection {
            func send(_ message: WebSocketMessage) async throws {}
            func receive() async throws -> WebSocketMessage { .text("") }
            func close(code: Int, reason: String?) async {}
        }
        let connection: any WebSocketConnection = Plain()
        try await connection.ping()
    }

    @Test func theClientCanCloseWithACode() async throws {
        let seen = Seen()
        try await withServer(handler: { _ in
            .webSocket { socket in
                await socket.send(text: "ready")
                await seen.set(await socket.receive())
            }
        }) { transport, _ in
            let socket = try await transport.connect(path: "/api/v1/events")
            #expect(try await socket.receive() == .text("ready"))
            await socket.close(code: 1000, reason: "done")
            await #expect(throws: WebSocketClose.self) { _ = try await socket.receive() }
            for _ in 0..<50 where await seen.frame == nil { try await Task.sleep(for: .milliseconds(20)) }
            #expect(await seen.frame == .close(1000))
        }
    }
}

private actor Count {
    var value = 0
    func add(_ change: Int) { value += change }
}

private actor Seen {
    var frame: ServerSocket.Frame?
    func set(_ frame: ServerSocket.Frame?) { self.frame = frame }
}
