import CouchloomClient
import CouchloomCore
import CouchloomTestSupport
import Foundation
import Testing

/// The voice flows as the fake receiver plays them, over the client's own WebSockets.
@Suite struct VoiceSocketTests {
    private func heard(_ socket: any WebSocketConnection) async throws -> JSON {
        guard case .text(let text) = try await socket.receive() else { return .null }
        return try JSON(parsing: Data(text.utf8))
    }

    /// Plays the phone's side as the fixture has it and compares what the TV says.
    @Test(arguments: ["tap", "hold", "text", "busy", "cancel", "revoke", "follow-up"])
    func theFlowsOfTheContract(_ name: String) async throws {
        let pair = try await Pair()
        defer { pair.stop() }
        pair.tv.offerAssist()
        pair.tv.playVoice(name)
        var socket: (any WebSocketConnection)?
        for step in JSON.fixture("voice/flows/\(name).json").array {
            if step["message"]["type"] == "start" {
                socket = try await pair.client.webSockets.connect(path: "/api/v1/assist/session")
            }
            let open = try #require(socket)
            if let count = step["binary_bytes"].int {
                try await open.send(.binary(Data(count: count)))
            } else if step["from"] == "phone" {
                try await open.send(.text(step["message"].text))
            } else if let code = step["close"].int {
                let ended = await #expect(throws: WebSocketClose.self) { _ = try await open.receive() }
                #expect(ended?.code == code)
            } else {
                #expect(try await heard(open) == step["message"])
            }
        }
        #expect(pair.tv.voiceTurns.count == (name == "follow-up" ? 2 : 1))
        #expect(pair.tv.voiceTurns.first?.messages.first?["type"] == "start")
    }

    @Test func aFlowIsChosenByTheStart() async throws {
        let pair = try await Pair()
        defer { pair.stop() }
        pair.tv.offerAssist()
        let socket = try await pair.client.webSockets.connect(path: "/api/v1/assist/session")
        try await socket.send(.text(JSON.fixture("voice/start-hold.json").text))
        #expect(try await heard(socket)["state"] == "listening")
        try await socket.send(.binary(Data(repeating: 7, count: 640)))
        try await socket.send(.text(#"{"type":"cancel"}"#))
        #expect(try await heard(socket) == ["type": "cancelled", "reason": "client"])
        let turn = try #require(pair.tv.voiceTurns.first)
        #expect(turn.audio == Data(repeating: 7, count: 640) && turn.frames == [640])
        #expect(turn.messages.last == ["type": "cancel"])
    }

    @Test func aPhoneThatMayNotAsk() async throws {
        let pair = try await Pair()
        defer { pair.stop() }
        pair.tv.offerAssist(allowed: false)
        await #expect(throws: TransportError.upgradeRefused(status: 403, retryAfter: nil)) {
            _ = try await pair.client.webSockets.connect(path: "/api/v1/assist/session")
        }
    }

    @Test func aTestCanAnswerItself() async throws {
        let pair = try await Pair()
        defer { pair.stop() }
        pair.tv.offerAssist()
        pair.tv.answerVoice { await $0.send(text: #"{"type":"state","state":"executing"}"#) }
        let socket = try await pair.client.webSockets.connect(path: "/api/v1/assist/session")
        #expect(try await heard(socket)["state"] == "executing")
    }
}
