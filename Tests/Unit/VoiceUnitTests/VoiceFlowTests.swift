import CouchloomContract
import CouchloomCore
import Foundation
import Testing

@testable import CouchloomVoice

/// Plays the phone's side of every `voice/flows/*.json` on a virtual clock and compares everything
/// that went out with the flow, in order.
struct VoiceFlowTests {
    /// Sound is compared by its amount: how many frames there are is an example.
    private enum Sent: Equatable {
        case message(String)
        case sound(Int)
    }

    /// Plays the flow and returns one turn for each of its sockets.
    private func play(_ name: String) throws -> [TurnDesk] {
        var turns: [TurnDesk] = []
        var expected: [[Sent]] = []
        var spokenEarly = false
        let steps = try FlowStep.flow(name)
        for (index, step) in steps.enumerated() {
            if step.isPhone, let bytes = step.bytes {
                if case .sound(let before) = expected[expected.count - 1].last {
                    expected[expected.count - 1].removeLast()
                    expected[expected.count - 1].append(.sound(before + bytes))
                } else {
                    expected[expected.count - 1].append(.sound(bytes))
                }
                if !spokenEarly { turns[turns.count - 1].on(.sound(Data(repeating: 1, count: bytes))) }
                spokenEarly = false
            } else if step.isPhone {
                let message = try #require(step.message)
                let object = try jsonObject(message)
                if object["type"] as? String == "start" {
                    turns.append(try begin(object))
                    expected.append([])
                } else {
                    try finish(&turns[turns.count - 1], object["type"] as? String)
                }
                expected[expected.count - 1].append(.message(message))
            } else if let message = step.message {
                // What was said before `ready` waits and goes first.
                if try jsonObject(message)["type"] as? String == "ready", steps[index + 1].isStartBuffer {
                    turns[turns.count - 1].on(.sound(Data(repeating: 1, count: steps[index + 1].bytes ?? 0)))
                    #expect(turns[turns.count - 1].frames.isEmpty, "nothing before ready")
                    spokenEarly = true
                }
                turns[turns.count - 1].on(.received(message))
            } else {
                #expect(turns[turns.count - 1].state.outcome != nil, "the message before the close decides")
                turns[turns.count - 1].on(.socketClosed(step.close))
            }
        }
        for (turn, expected) in zip(turns, expected) {
            #expect(try sent(turn) == expected)
            #expect(turn.isFinished)
            #expect(!turn.state.isRecording)
            #expect(turn.machine.deadline == nil, "nothing is left running")
        }
        return turns
    }

    private func begin(_ start: [String: Any]) throws -> TurnDesk {
        var turn = TurnDesk(
            destination: try #require(VoiceDestination(rawValue: start["destination"] as? String ?? "")),
            newConversation: try #require(start["new_conversation"] as? Bool),
            commandID: try #require(start["command_id"] as? String))
        if let text = start["text"] as? String {
            turn.on(.text(try VoiceRequestText(text)))
            turn.on(.socketOpen)
            return turn
        }
        turn.on(.press)
        turn.on(.socketOpen)
        #expect(turn.said.isEmpty, "a tap or a hold is not known yet")
        if start["mode"] as? String == "hold" {
            turn.pass(400)
        } else {
            turn.pass(100)
            turn.on(.release)
        }
        return turn
    }

    private func finish(_ turn: inout TurnDesk, _ type: String?) throws {
        switch type {
        case "audio_end":
            turn.on(.release)
            turn.pass(200)
            turn.on(.microphoneEnded(nil))
        case "cancel": turn.on(.cancel)
        default: Issue.record("a flow with \(type ?? "nothing") from the phone")
        }
    }

    private func sent(_ turn: TurnDesk) throws -> [Sent] {
        var sent: [Sent] = []
        for effect in turn.effects {
            switch effect {
            case .send(.text(let text)): sent.append(.message(try canonical(text)))
            case .send(.binary(let data)):
                if case .sound(let before) = sent.last {
                    sent[sent.count - 1] = .sound(before + data.count)
                } else {
                    sent.append(.sound(data.count))
                }
            default: break
            }
        }
        return sent
    }

    private let light = VoiceAnswer(
        transcript: "turn off the hallway light", response: "Turned off the light", action: true, isSpokenOnTV: true)

    @Test func tap() throws {
        let turn = try play("tap")[0]
        #expect(turn.state.outcome == .answered(light))
        #expect(turn.count { $0 == .stopMicrophone } == 1)
    }

    @Test func hold() throws {
        let turn = try play("hold")[0]
        #expect(turn.state.outcome == .answered(light))
        #expect(turn.states.contains { $0.phase == .executing && $0.transcript == "turn off the hallway light" })
    }

    @Test func text() throws {
        let turn = try play("text")[0]
        var quiet = light
        quiet.isSpokenOnTV = false
        #expect(turn.state.outcome == .answered(quiet))
        #expect(!turn.effects.contains(.startMicrophone))
        #expect(turn.states.allSatisfy { !$0.isRecording })
    }

    @Test func followUp() throws {
        let turns = try play("follow-up")
        #expect(turns.count == 2)
        #expect(
            turns[0].state.outcome
                == .answered(
                    VoiceAnswer(
                        transcript: "set a timer", response: "For how long?", action: false, tapToAnswer: .seconds(30),
                        isSpokenOnTV: true)))
        #expect(turns[0].count { $0 == .startMicrophone } == 1, "the question does not open the microphone")
        #expect(
            turns[1].state.outcome
                == .answered(
                    VoiceAnswer(
                        transcript: "ten minutes", response: "Timer set for ten minutes", action: true,
                        isSpokenOnTV: true)))
    }

    @Test func cancel() throws {
        #expect(try play("cancel")[0].state.outcome == .cancelled(mayHaveBeenCarriedOut: false))
    }

    @Test func busy() throws {
        let turn = try play("busy")[0]
        #expect(turn.problem == VoiceProblem(.busy, message: "The assistant is in use"))
        #expect(turn.count { $0 == .openSocket } == 1, "not tried again")
    }

    @Test func revoke() throws {
        #expect(try play("revoke")[0].problem == VoiceProblem(.revoked))
    }

    /// A flow or a refused message that a refreshed contract adds needs a test here.
    @Test func everyFixtureIsUsed() throws {
        func names(_ folder: String) throws -> Set<String> {
            let files = try FileManager.default.contentsOfDirectory(
                atPath: ContractFiles.url("fixtures/voice\(folder)").path)
            return Set(files.filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) })
        }
        #expect(try names("/flows") == ["busy", "cancel", "follow-up", "hold", "revoke", "tap", "text"])
        #expect(try names("/invalid").count == 8)
        #expect(try names("").count == 25)
    }
}
