import Foundation

/// What a phone sent on one voice socket.
public struct VoiceTurnRecord: Sendable, Equatable {
    public var messages: [JSON] = []
    /// The sound, joined.
    public var audio = Data()
    /// The size of each binary message.
    public var frames: [Int] = []
    /// The close code the phone sent, when it was the phone that ended it.
    public var closeCode: Int?
}

extension FakeReceiver {
    func voiceReply() -> LoopbackServer.Reply {
        lock.withLock {
            if let voiceHandler { return .webSocket(voiceHandler) }
            let flow = flows.isEmpty ? nil : flows.removeFirst()
            turns.append(VoiceTurnRecord())
            let index = turns.count - 1
            return .webSocket { [weak self] in await self?.play(flow, turn: index, on: $0) }
        }
    }

    private func record(_ turn: Int, _ change: (inout VoiceTurnRecord) -> Void) {
        lock.withLock { change(&turns[turn]) }
    }

    /// The phone's next message that is not sound, or null once `bytes` of sound came; nil when the socket
    /// ended.
    private func hear(_ socket: ServerSocket, _ turn: Int, bytes: Int = .max) async -> JSON? {
        var left = bytes
        while left > 0, let frame = await socket.receive() {
            switch frame {
            case .binary(let sound):
                left -= sound.count
                record(turn) {
                    $0.audio += sound
                    $0.frames.append(sound.count)
                }
            case .text(let text):
                let message = (try? JSON(parsing: Data(text.utf8))) ?? .string(text)
                record(turn) { $0.messages.append(message) }
                return message
            case .close(let code):
                record(turn) { $0.closeCode = code }
                return nil
            }
        }
        return left > 0 ? nil : .null
    }

    /// The TV's side of a flow. The phone may send its sound in other pieces than the fixture's: the TV
    /// goes on once it has as many bytes as the fixture has (a quarter of a second), or when the phone
    /// says something else.
    private func play(_ name: String?, turn: Int, on socket: ServerSocket) async {
        guard let start = await hear(socket, turn) else { return }
        guard start["type"] == "start" else {
            await socket.send(text: JSON.fixture("voice/error-permission.json").text)
            return await socket.close(code: 1000)
        }
        let flow = name ?? (start["source"] == "text" ? "text" : start["mode"].string ?? "tap")
        var steps = JSON.fixture("voice/flows/\(flow.replacingOccurrences(of: ".2", with: "")).json").array
        // Two sockets in one fixture: each begins with the phone's `start`.
        let starts = steps.indices.filter { steps[$0]["message"]["type"] == "start" }
        steps = Array(flow.hasSuffix(".2") ? steps[starts[1]...] : steps[..<(starts.dropFirst().first ?? steps.count)])

        var index = 1
        var sound = 0
        while index < steps.count {
            let step = steps[index]
            index += 1
            if step["from"] == "tv" {
                if let code = step["close"].int { return await socket.close(code: code) }
                await socket.send(text: step["message"].text)
                continue
            }
            if let bytes = step["binary_bytes"].int {
                sound += bytes
                // The next pieces of the sound are the same step: the phone may cut it as it likes.
                if steps[index]["binary_bytes"] != .null { continue }
            }
            let awaited = sound
            sound = 0
            guard let message = await hear(socket, turn, bytes: awaited > 0 ? awaited : .max) else { return }
            if message["type"] == "cancel" {
                await socket.send(text: JSON.fixture("voice/cancelled-client.json").text)
                return await socket.close(code: 1000)
            }
            // Let go before that much sound came: what is waited for next is here already.
            if awaited > 0, message["type"] == "audio_end", steps[index]["message"]["type"] == "audio_end" {
                index += 1
            }
        }
    }
}
