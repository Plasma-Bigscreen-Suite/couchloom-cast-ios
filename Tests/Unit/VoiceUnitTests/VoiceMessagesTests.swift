import CouchloomCore
import CouchloomTestSupport
import Foundation
import Testing

@testable import CouchloomVoice

struct VoiceMessagesTests {
    private let id = "fixture-voice-command-0001"

    @Test func whatTheAppSaysIsWhatTheContractSays() throws {
        let tap = VoiceOutgoing.startAudio(
            commandID: "fixture-voice-command-0001", mode: .tap, destination: .tv, newConversation: false)
        let hold = VoiceOutgoing.startAudio(
            commandID: "fixture-voice-command-0002", mode: .hold, destination: .tv, newConversation: false)
        let text = VoiceOutgoing.startText(
            commandID: "fixture-voice-command-0003", text: try VoiceRequestText("turn off the hallway light"),
            destination: .silent, newConversation: false)
        for (message, fixture) in [
            (tap, "start-tap"), (hold, "start-hold"), (text, "start-text"), (.audioEnd, "audio-end"),
            (.cancel, "cancel"),
        ] {
            #expect(try canonical(message.json) == canonical(voiceMessage(fixture)), "\(fixture)")
        }
    }

    @Test func aNewConversationIsAskedFor() throws {
        let start = VoiceOutgoing.startAudio(commandID: id, mode: .tap, destination: .silent, newConversation: true)
        let object = try jsonObject(start.json)
        #expect(object["new_conversation"] as? Bool == true)
        #expect(object["destination"] as? String == "silent")
    }

    @Test func everyCommandIDIsNewAndWellFormed() {
        let ids = (0..<200).map { _ in VoiceOutgoing.newCommandID() }
        #expect(Set(ids).count == 200)
        #expect(ids.allSatisfy { $0.wholeMatch(of: /[A-Za-z0-9_-]{16,64}/) != nil })
    }

    /// The texts of `voice/invalid` cannot be made into a request; its other messages differ from
    /// what the app says in a key or a value the app has no way to set.
    @Test func neverSaysWhatTheTVRefuses() throws {
        func typed(_ name: String) throws -> String {
            try #require(try jsonObject(voiceMessage("invalid/\(name)"))["text"] as? String)
        }
        #expect(throws: VoiceRequestText.Refusal.empty) { try VoiceRequestText(typed("empty-text")) }
        #expect(throws: VoiceRequestText.Refusal.tooLong(length: 501, limit: 500)) {
            try VoiceRequestText(typed("text-too-long"))
        }
        #expect(try VoiceRequestText(typed("control-character")).value == "turn off the light")

        let text = try VoiceRequestText("turn off the hallway light")
        var ours: Set<String> = []
        for destination in VoiceDestination.allCases {
            for new in [true, false] {
                for commandID in ["fixture-voice-command-0001", "fixture-voice-command-0003"] {
                    ours.insert(
                        VoiceOutgoing.startText(
                            commandID: commandID, text: text, destination: destination, newConversation: new
                        ).json)
                    for mode in [VoiceMode.tap, .hold] {
                        ours.insert(
                            VoiceOutgoing.startAudio(
                                commandID: commandID, mode: mode, destination: destination, newConversation: new
                            ).json)
                    }
                }
            }
        }
        for name in [
            "unknown-key", "text-and-audio", "text-with-mode", "text-too-long", "empty-text", "control-character",
            "short-command-id", "wrong-sample-rate",
        ] {
            #expect(try !ours.contains(canonical(voiceMessage("invalid/\(name)"))), "\(name)")
        }
        #expect(try ours.contains(canonical(voiceMessage("start-tap"))), "the comparison sees what is the same")
    }

    // MARK: Typed text

    @Test(arguments: [
        "lights\noff", "lights\u{2028}off", "lights\u{2029}off", "\tlights\u{7}off\u{0}", " lights\u{85}off ",
    ])
    func aRequestIsOneTrimmedLine(_ typed: String) throws {
        #expect(try VoiceRequestText(typed).value == "lights off")
    }

    @Test func theLengthIsCodePointsNotCharacters() throws {
        // One Character, seven code points.
        let family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}\u{200D}\u{1F466}"
        #expect(VoiceRequestText.length(of: " \(family) ") == 7)
        #expect(try VoiceRequestText(family).value == family)
        #expect(throws: VoiceRequestText.Refusal.tooLong(length: 504, limit: 500)) {
            try VoiceRequestText(String(repeating: family, count: 72))
        }
        #expect(try VoiceRequestText(String(repeating: "ä", count: 500)).value.count == 500)
    }

    @Test func aTVMayTakeLessButNeverMore() {
        #expect(throws: VoiceRequestText.Refusal.tooLong(length: 11, limit: 10)) {
            try VoiceRequestText("12345678901", limit: 10)
        }
        #expect(throws: VoiceRequestText.Refusal.tooLong(length: 501, limit: 500)) {
            try VoiceRequestText(String(repeating: "x", count: 501), limit: 9000)
        }
    }

    @Test func theLongestRequestFitsOneMessage() throws {
        let text = try VoiceRequestText(String(repeating: "\u{1F4A1}", count: 500))
        let message = VoiceOutgoing.startText(commandID: id, text: text, destination: .silent, newConversation: false)
        #expect(message.json.utf8.count <= 8192)
    }

    // MARK: What the TV says

    @Test(arguments: [
        ("ready-listening", VoiceIncoming.ready(listening: true, limits: .init(listenSeconds: 15, holdSeconds: 30))),
        ("ready-processing", .ready(listening: false, limits: .init(listenSeconds: 15, holdSeconds: 30))),
        ("state", .state("processing")),
        ("transcript-partial", .transcript("turn off the", final: false)),
        ("transcript-final", .transcript("turn off the hallway light", final: true)),
        ("response", .response("Turned off")),
        (
            "result",
            .result(
                transcript: "turn off the hallway light", response: "Turned off the light", action: true, reply: nil,
                spokenOnTV: true)
        ),
        (
            "result-follow-up",
            .result(
                transcript: "set a timer", response: "For how long?", action: false, reply: .seconds(30),
                spokenOnTV: true)
        ),
        (
            "result-silent",
            .result(
                transcript: "turn off the hallway light", response: "Turned off the light", action: true, reply: nil,
                spokenOnTV: false)
        ),
        ("cancelled-client", .cancelled(reason: "client")),
        ("cancelled-tv", .cancelled(reason: "tv")),
        ("cancelled-revoked", .cancelled(reason: "revoked")),
        ("cancelled-permission", .cancelled(reason: "permission")),
        (
            "error-busy",
            .error(code: "conflict", reason: "busy", message: "The assistant is in use", actionMayHaveRun: false)
        ),
        (
            "error-no-speech",
            .error(code: "expired", reason: "no_speech", message: "Nothing was heard", actionMayHaveRun: false)
        ),
        (
            "error-permission",
            .error(
                code: "forbidden", reason: "permission",
                message: "The TV’s owner has not allowed this phone to speak to the assistant", actionMayHaveRun: false)
        ),
        (
            "error-unavailable",
            .error(
                code: "unavailable", reason: "disconnected",
                message: "The assistant is not connected to Home Assistant", actionMayHaveRun: false)
        ),
        (
            "error-assist-gone",
            .error(
                code: "unavailable", reason: "assist_gone", message: "The assistant stopped", actionMayHaveRun: true)
        ),
        (
            "error-overflow",
            .error(code: "too_large", reason: "overflow", message: "Too much audio at once", actionMayHaveRun: false)
        ),
        (
            "error-duplicate",
            .error(
                code: "conflict", reason: "duplicate", message: "This request was already sent", actionMayHaveRun: false
            )
        ),
    ])
    func understandsTheContract(_ fixture: String, _ expected: VoiceIncoming) throws {
        #expect(VoiceIncoming(try voiceMessage(fixture)) == expected)
        #expect(VoiceIncoming(try voiceMessageWithUnknownKey(fixture)) == expected)
    }

    @Test(arguments: [
        "", "nonsense", "[]", #"{"state":"listening"}"#, #"{"type":"weather","text":"rain"}"#, #"{"type":"state"}"#,
        #"{"type":"transcript"}"#, #"{"type":"response"}"#, #"{"type":"response","text":7}"#,
    ])
    func ignoresWhatItDoesNotKnow(_ message: String) {
        #expect(VoiceIncoming(message) == nil)
    }

    @Test func takesNothingImpossibleFromTheTV() {
        #expect(
            VoiceIncoming(#"{"type":"ready","state":"listening","limits":{"listen_seconds":0,"hold_seconds":-1}}"#)
                == .ready(listening: true, limits: .init()))
        #expect(VoiceIncoming(#"{"type":"ready","state":"listening"}"#) == .ready(listening: true, limits: .init()))
        #expect(
            VoiceIncoming(#"{"type":"result","follow_up":true,"reply_seconds":1e300}"#)
                == .result(transcript: nil, response: nil, action: false, reply: .seconds(3600), spokenOnTV: false))
        #expect(
            VoiceIncoming(#"{"type":"result","follow_up":false,"reply_seconds":30}"#)
                == .result(transcript: nil, response: nil, action: false, reply: nil, spokenOnTV: false))
        #expect(VoiceIncoming(#"{"type":"transcript","text":"a"}"#) == .transcript("a", final: true))
        #expect(VoiceIncoming(#"{"type":"cancelled"}"#) == .cancelled(reason: ""))
        #expect(
            VoiceIncoming(#"{"type":"error"}"#) == .error(code: "", reason: "", message: nil, actionMayHaveRun: false))
    }
}
