import CouchloomCore
import CouchloomTestSupport
import CouchloomTransport
import CouchloomVoice
import Foundation
import Testing

/// `VoiceTurn` on the app's own transport against a TV on loopback that plays its side of the
/// contract's flows.
@Suite(.serialized)
struct VoiceSocketTests {
    /// What the TV got, a list for each socket: a message, or bytes of sound in a row.
    private final class Heard: @unchecked Sendable {
        private let lock = NSLock()
        private var sockets: [[ServerSocket.Frame]] = []

        var all: [[ServerSocket.Frame]] { lock.withLock { sockets } }
        func open() { lock.withLock { sockets.append([]) } }
        func add(_ frame: ServerSocket.Frame) { lock.withLock { sockets[sockets.count - 1].append(frame) } }

        func types(_ socket: Int) -> [String] {
            all[socket].compactMap {
                if case .text(let text) = $0 { try? object(text)["type"] as? String } else { nil }
            }
        }
        func sound(_ socket: Int) -> [Data] {
            all[socket].compactMap { if case .binary(let data) = $0 { data } else { nil } }
        }
    }

    private struct Step: Sendable {
        var isPhone: Bool
        var message: String?
        var bytes: Int?
        var close: Int?
    }

    private struct TV {
        let server: LoopbackServer
        let heard: Heard
        let transport: URLSessionReceiverTransport

        func close() {
            transport.invalidate()
            server.stop()
        }
    }

    private static func object(_ text: String) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] ?? [:]
    }

    private func tv(pinnedTo pin: TestIdentity = .tvA, _ handler: @escaping LoopbackServer.Handler) async throws -> TV {
        let server = try LoopbackServer(identity: .tvA, handler: handler)
        let port = try await server.start()
        let transport = URLSessionReceiverTransport(
            address: "127.0.0.1", port: port, trust: .pinned(pin.pin, bearerToken: "device-token"))
        return TV(server: server, heard: Heard(), transport: transport)
    }

    /// A TV that plays these steps, one socket after the other.
    private func tv(playing steps: [Step]) async throws -> TV {
        let heard = Heard()
        let sockets = Sockets(steps)
        let server = try LoopbackServer(identity: .tvA) { _ in
            .webSocket { socket in
                heard.open()
                for step in sockets.next() {
                    if let message = step.message, !step.isPhone {
                        await socket.send(text: message)
                    } else if let code = step.close {
                        await socket.close(code: code)
                    } else {
                        var missing = step.bytes ?? 1
                        while missing > 0 {
                            guard let frame = await socket.receive() else { return }
                            heard.add(frame)
                            if case .binary(let data) = frame { missing -= data.count } else { missing = 0 }
                        }
                    }
                }
            }
        }
        let port = try await server.start()
        let transport = URLSessionReceiverTransport(
            address: "127.0.0.1", port: port, trust: .pinned(TestIdentity.tvA.pin, bearerToken: "device-token"))
        return TV(server: server, heard: heard, transport: transport)
    }

    /// Splits a flow at each `start`.
    private final class Sockets: @unchecked Sendable {
        private let lock = NSLock()
        private var turns: [[Step]] = []

        init(_ steps: [Step]) {
            for step in steps {
                if step.isPhone, step.message?.contains(#""type":"start""#) == true { turns.append([]) }
                turns[turns.count - 1].append(step)
            }
        }

        func next() -> [Step] { lock.withLock { turns.isEmpty ? [] : turns.removeFirst() } }
    }

    private func flow(_ name: String) throws -> [Step] {
        let value = try JSONSerialization.jsonObject(with: ContractFixtures.value("voice/flows/\(name).json"))
        return try (value as? [[String: Any]] ?? []).map { step in
            Step(
                isPhone: step["from"] as? String == "phone",
                message: try step["message"].map {
                    String(
                        decoding: try JSONSerialization.data(withJSONObject: $0, options: .sortedKeys), as: UTF8.self)
                },
                bytes: step["binary_bytes"] as? Int, close: step["close"] as? Int)
        }
    }

    /// Compares what the TV heard with the phone's side of the flow; ids are the app's own.
    private func check(_ tv: TV, _ steps: [Step]) throws {
        var expected: [String] = []
        for step in steps where step.isPhone {
            expected.append(try step.message.map(comparable) ?? "sound \(step.bytes ?? 0)")
        }
        let heard = try tv.heard.all.joined().map { frame in
            switch frame {
            case .text(let text): try comparable(text)
            case .binary(let data): "sound \(data.count)"
            case .close: "close"
            }
        }
        #expect(merged(heard) == merged(expected))
        #expect(tv.server.requests.allSatisfy { $0.path == "/api/v1/assist/session" })
        #expect(tv.server.requests.allSatisfy { $0.headers["authorization"] == "Bearer device-token" })
    }

    private func comparable(_ text: String) throws -> String {
        var object = try Self.object(text)
        if object["command_id"] != nil { object["command_id"] = "" }
        return String(decoding: try JSONSerialization.data(withJSONObject: object, options: .sortedKeys), as: UTF8.self)
    }

    /// How sound is cut is an example; its amount and its place are not.
    private func merged(_ lines: [String]) -> [String] {
        lines.reduce(into: []) { merged, line in
            if line.hasPrefix("sound "), let last = merged.last, last.hasPrefix("sound ") {
                merged[merged.count - 1] = "sound \(Int(last.dropFirst(6))! + Int(line.dropFirst(6))!)"
            } else {
                merged.append(line)
            }
        }
    }

    private func press(_ tv: TV, _ sound: Data, hold: Bool = false, after last: VoiceTurn? = nil) -> (
        turn: VoiceTurn, microphone: FakeMicrophone
    ) {
        let microphone = FakeMicrophone()
        microphone.hear(sound)
        let turn = VoiceTurn(
            transport: tv.transport, microphone: microphone, options: .init(microphoneOptIn: true), after: last)
        turn.press()
        if !hold { turn.release() }
        return (turn, microphone)
    }

    // MARK: Flows

    @Test func tap() async throws {
        let steps = try flow("tap")
        let tv = try await tv(playing: steps)
        defer { tv.close() }
        let (turn, microphone) = press(tv, Data(repeating: 1, count: 7680))
        #expect(await turn.finished().outcome == "answered")
        try check(tv, steps)
        try await until("stop") { microphone.log == ["start", "stop"] }
        #expect(turn.state.transcript == "turn off the hallway light")
    }

    @Test func hold() async throws {
        let steps = try flow("hold")
        let tv = try await tv(playing: steps)
        defer { tv.close() }
        let (turn, _) = press(tv, Data(repeating: 1, count: 4480), hold: true)
        try await until("listening") { turn.state.phase == .listening && turn.state.isHeld }
        turn.release()
        let report = await turn.finished()
        #expect(report.mode == .hold)
        #expect(report.outcome == "answered")
        try check(tv, steps)
    }

    @Test func text() async throws {
        let steps = try flow("text")
        let tv = try await tv(playing: steps)
        defer { tv.close() }
        let microphone = FakeMicrophone()
        let turn = VoiceTurn(transport: tv.transport, microphone: microphone, options: .init(destination: .silent))
        turn.send(try VoiceRequestText("turn off the hallway light"))
        var responses: [String] = []
        for await state in turn.states {
            if let response = state.response, response != responses.last { responses.append(response) }
        }
        #expect(responses == ["Turned off", "Turned off the light"])
        #expect(await turn.finished().outcome == "answered")
        try check(tv, steps)
        #expect(microphone.log.isEmpty)
    }

    @Test func followUp() async throws {
        let steps = try flow("follow-up")
        let tv = try await tv(playing: steps)
        defer { tv.close() }
        let (first, microphone) = press(tv, Data(repeating: 1, count: 1280))
        _ = await first.finished()
        guard case .answered(let answer) = first.state.outcome else {
            Issue.record("no answer")
            return
        }
        #expect(answer.tapToAnswer == .seconds(30))
        try await until("stop") { microphone.log == ["start", "stop"] }
        #expect(tv.heard.all.count == 1, "nothing goes on without a tap")
        let (second, _) = press(tv, Data(repeating: 2, count: 1280), after: first)
        #expect(await second.finished().outcome == "answered")
        #expect(second.state.response == "Timer set for ten minutes")
        try check(tv, steps)
        let ids = try tv.heard.all.compactMap { socket -> String? in
            guard case .text(let start)? = socket.first else { return nil }
            return try Self.object(start)["command_id"] as? String
        }
        #expect(Set(ids).count == 2)
    }

    @Test func cancel() async throws {
        let steps = try flow("cancel")
        let tv = try await tv(playing: steps)
        defer { tv.close() }
        let (turn, _) = press(tv, Data(repeating: 1, count: 1280))
        try await until("sound") { tv.heard.all.first.map { $0.count == 3 } ?? false }
        turn.cancel()
        #expect(turn.state.outcome == .cancelled(mayHaveBeenCarriedOut: false))
        _ = await turn.finished()
        try check(tv, steps)
    }

    @Test func busy() async throws {
        let steps = try flow("busy")
        let tv = try await tv(playing: steps)
        defer { tv.close() }
        let (turn, microphone) = press(tv, Data(repeating: 1, count: 1280))
        _ = await turn.finished()
        #expect(turn.state.outcome == .failed(VoiceProblem(.busy, message: "The assistant is in use")))
        try await until("stop") { microphone.log == ["start", "stop"] }
        try check(tv, steps)
    }

    @Test func revoke() async throws {
        let steps = try flow("revoke")
        let tv = try await tv(playing: steps)
        defer { tv.close() }
        let (turn, _) = press(tv, Data(repeating: 1, count: 1280), hold: true)
        _ = await turn.finished()
        #expect(turn.state.outcome == .failed(VoiceProblem(.revoked)))
        try check(tv, steps)
    }

    // MARK: Sound

    @Test func aSecondOfToneArrivesAsFiftyFrames() async throws {
        let tone = try ContractFixtures.data("voice/tone-1s.pcm")
        let ready = String(decoding: try ContractFixtures.value("voice/ready-listening.json"), as: UTF8.self)
        let result = String(decoding: try ContractFixtures.value("voice/result.json"), as: UTF8.self)
        let start = Step(isPhone: true, message: #"{"type":"start"}"#)
        let tv = try await tv(playing: [
            start, Step(isPhone: false, message: ready), Step(isPhone: true, bytes: tone.count),
            Step(isPhone: false, message: result), Step(isPhone: false, close: 1000),
        ])
        defer { tv.close() }
        let (turn, _) = press(tv, tone)
        #expect(await turn.finished().sentBytes == 32_000)
        #expect(tv.heard.sound(0).map(\.count) == Array(repeating: 640, count: 50))
        #expect(tv.heard.sound(0).reduce(Data(), +) == tone)
    }

    // MARK: Refusals and endings

    @Test(arguments: [
        (401, VoiceProblem(.revoked)), (403, VoiceProblem(.notAllowed)),
        (429, VoiceProblem(.rateLimited, retryAfter: 21)),
    ])
    func aRefusedUpgradeSaysWhy(_ status: Int, _ expected: VoiceProblem) async throws {
        let tv = try await tv { _ in
            .http(status: status, headers: status == 429 ? ["Retry-After": "21"] : [:])
        }
        defer { tv.close() }
        let (turn, _) = press(tv, Data(repeating: 1, count: 640))
        _ = await turn.finished()
        #expect(turn.state.outcome == .failed(expected))
        #expect(tv.server.requests.count == 1, "not tried again")
    }

    @Test(arguments: [
        (4401, VoiceProblem.Code.revoked), (4403, .notAllowed), (4408, .internalError), (4409, .stalled),
        (1001, .tvShutDown), (1008, .internalError), (1009, .internalError), (1000, .connectionLost),
    ])
    func theCloseCodeDecidesWhenNoMessageCame(_ code: Int, _ expected: VoiceProblem.Code) async throws {
        let ready = String(decoding: try ContractFixtures.value("voice/ready-listening.json"), as: UTF8.self)
        let tv = try await tv(playing: [
            Step(isPhone: true, message: #"{"type":"start"}"#), Step(isPhone: false, message: ready),
            Step(isPhone: false, close: code),
        ])
        defer { tv.close() }
        let (turn, _) = press(tv, Data())
        _ = await turn.finished()
        #expect(turn.state.outcome == .failed(VoiceProblem(expected)))
    }

    /// The steps end without a close frame, so the server drops the connection.
    @Test(arguments: [false, true])
    func aDroppedConnectionIsNotTriedAgain(_ afterTheSpeech: Bool) async throws {
        let ready = String(decoding: try ContractFixtures.value("voice/ready-listening.json"), as: UTF8.self)
        var steps = [Step(isPhone: true, message: #"{"type":"start"}"#), Step(isPhone: false, message: ready)]
        if afterTheSpeech { steps.append(Step(isPhone: true, message: #"{"type":"audio_end"}"#)) }
        let tv = try await tv(playing: steps)
        defer { tv.close() }
        let (turn, _) = press(tv, Data())
        if afterTheSpeech { turn.press() }
        _ = await turn.finished()
        #expect(
            turn.state.outcome
                == .failed(VoiceProblem(.connectionLost, mayHaveBeenCarriedOut: afterTheSpeech)))
        #expect(tv.server.requests.count == 1)
        #expect(tv.heard.types(0) == (afterTheSpeech ? ["start", "audio_end"] : ["start"]))
    }

    @Test func aTurnGivenUpWhileItConnectsLetsGoAtOnce() async throws {
        let held = Gate()
        held.shut()
        let tv = try await tv { _ in
            await held.pass()
            return .webSocket { socket in _ = await socket.receive() }
        }
        defer { tv.close() }
        let (turn, _) = press(tv, Data())
        try await until("the upgrade") { tv.server.requests.count == 1 }
        turn.cancel()
        let begun = ContinuousClock.now
        #expect(await turn.finished().outcome == "cancelled")
        #expect(ContinuousClock.now - begun < .milliseconds(1500), "not the two seconds of a silent TV")
        held.open()
        #expect(tv.server.requests.count == 1)
    }

    @Test func anotherKeyGetsNothing() async throws {
        let tv = try await tv(pinnedTo: .tvB) { _ in .http(status: 500) }
        defer { tv.close() }
        let (turn, _) = press(tv, Data(repeating: 1, count: 640))
        _ = await turn.finished()
        #expect(turn.state.outcome == .failed(VoiceProblem(.identityChanged)))
        #expect(tv.server.requests.isEmpty)
    }
}
