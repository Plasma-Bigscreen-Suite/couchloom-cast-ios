import CouchloomFeatures
import CouchloomVoice
import Testing

@testable import CouchloomFeatures
@testable import CouchloomUI

/// Every sentence about the assistant that depends on what happened.
@MainActor @Suite struct VoiceWordsTests {
    private func panel(_ change: (AssistantModel) -> Void) async throws -> VoiceWords.Message {
        let model = AssistantModel(try await offlineContext())
        model.facts = .ready
        change(model)
        return VoiceWords.panel(model, device: "iPhone")
    }

    @Test func whyItCannotBeUsed() {
        let words: [(AssistantBlock, String, String)] = [
            (.offline, "Not connected to Den TV", "Check that the TV is on"),
            (.notAllowed, "Not allowed for this phone", "choose Phones, then this phone"),
            (.nothingOffered, "Not offered by this TV", "neither speech nor typed requests"),
            (.unavailable(.notInstalled), "No assistant on this TV", "isn’t installed on Den TV"),
            (.unavailable(.outdated), "Update the assistant on the TV", "can’t take requests from a phone yet"),
            (.unavailable(.notConfigured), "The assistant isn’t set up", "connected to Home Assistant first"),
            (.unavailable(.disconnected), "Home Assistant isn’t connected", "can’t reach Home Assistant"),
            (.unavailable(.locked), "The TV is locked", "Unlock Den TV"),
            (.unavailable(.other), "The assistant isn’t available", "Den TV can’t take requests right now."),
        ]
        for (block, heading, note) in words {
            let message = VoiceWords.block(block, tv: "Den TV")
            #expect(message.heading == heading)
            #expect(message.note?.contains(note) == true)
        }
    }

    @Test func whatWentWrong() {
        let words: [VoiceProblem.Code: String] = [
            .notAllowed: "Not allowed for this phone", .revoked: "This phone is no longer paired",
            .identityChanged: "TV identity changed", .busy: "The assistant is in use",
            .rateLimited: "Too many requests", .notInstalled: "No assistant on this TV",
            .outdated: "Update the assistant on the TV", .notConfigured: "The assistant isn’t set up",
            .disconnected: "Home Assistant isn’t connected", .locked: "The TV is locked",
            .assistantGone: "The assistant stopped", .stalled: "That took too long to get through",
            .unsupported: "Not offered by this TV", .tooLong: "That was too long", .noSpeech: "Nothing was heard",
            .timeout: "No answer in time", .speechFailed: "That wasn’t understood", .agentFailed: "No answer",
            .internalError: "Something went wrong on the TV", .offline: "Den TV didn’t answer",
            .connectionLost: "The connection was lost", .stoppedOnTV: "Stopped at the TV",
            .tvShutDown: "Couchloom Cast is restarting", .microphoneNotOptedIn: "The microphone is off",
            .microphoneNotPermitted: "Microphone not allowed", .microphoneUnavailable: "The microphone didn’t start",
            .microphoneInterrupted: "The microphone was interrupted",
        ]
        for code in VoiceProblem.Code.allCases {
            let message = VoiceWords.problem(VoiceProblem(code), tv: "Den TV", device: "iPad")
            #expect(message.heading == words[code])
            #expect(message.note?.contains("carried out") == false)
        }
    }

    @Test func aProblemThatMayHaveHadAnEffectSaysSo() {
        let lost = VoiceProblem(.connectionLost, mayHaveBeenCarriedOut: true)
        #expect(
            VoiceWords.problem(lost, tv: "Den TV", device: "iPhone").note
                == "Den TV stopped answering before the request was finished. The request may already have been carried out. Check before you ask again."
        )
        let slow = VoiceProblem(.stalled, message: "Home Assistant was too slow.")
        #expect(VoiceWords.problem(slow, tv: "Den TV", device: "iPhone").note == "Home Assistant was too slow.")
    }

    @Test func theMicrophoneIsNamedAfterTheDevice() {
        #expect(
            VoiceWords.optIn(tv: "Den TV", device: "iPad").heading == "Use this iPad’s microphone for the assistant?")
        #expect(
            VoiceWords.problem(VoiceProblem(.microphoneNotOptedIn), tv: "Den TV", device: "iPad").note
                == "Turn on Use this iPad’s microphone in More to speak.")
        #expect(VoiceWords.permission(isDenied: false).heading == "Allow the microphone")
        #expect(VoiceWords.permission(isDenied: true).note?.contains("In Settings, turn on Microphone") == true)
        #expect(ThisDevice.name.hasPrefix("iP"))
    }

    @Test func whatGoesOn() async throws {
        #expect(try await panel { _ in }.heading == "Not connected to Den TV")
        func turn(_ state: VoiceTurnState, typed: String? = nil) async throws -> VoiceWords.Message {
            try await panel {
                $0.state = state
                $0.typed = typed
            }
        }
        #expect(try await turn(.init(.connecting)) == .init("Connecting…", "Keep talking. The microphone is on."))
        #expect(try await turn(.init(.connecting), typed: "hello") == .init("Sending…"))
        #expect(try await turn(.init(.listening)) == .init("Listening…", "Tap the button to send now."))
        #expect(try await turn(.init(.listening) { $0.isHeld = true }) == .init("Listening…", "Let go to send."))
        #expect(try await turn(.init(.processing)) == .init("Thinking…"))
        #expect(try await turn(.init(.executing)) == .init("Thinking…"))
        #expect(try await turn(.init(.responding)) == .init("Answering on Den TV…"))
        #expect(try await turn(.answered("yes")) == .init("Answer"))
        #expect(try await turn(.init(.ended(.failed(VoiceProblem(.busy))))).heading == "The assistant is in use")
        let silent = try await panel {
            $0.state = .init(.responding)
            $0.preferred = .silent
        }
        #expect(silent == .init("Answering…"))
        let asked = try await panel {
            $0.state = .answered("which room?")
            $0.canAnswer = true
        }
        #expect(asked == .init("Your answer?", "The assistant asked you something."))
    }

    @Test func whereTheAnswerGoes() {
        #expect(VoiceWords.destination(.tv, tv: "Den TV") == "Den TV shows it, and speaks it if that’s on there")
        #expect(VoiceWords.destination(.silent, tv: "Den TV") == "Only as text on this phone")
        #expect(VoiceWords.whereAnswersGo.contains("a film on the TV keeps playing, turned down"))
    }

    @Test func aTapWithoutATouch() {
        var told: [String] = []
        PressToTalk(
            label: "Speak", down: { told.append("down") }, up: { told.append("up \($0 == .zero)") }, lost: { _ in }
        ).tap()
        #expect(told == ["down", "up true"])
    }
}
