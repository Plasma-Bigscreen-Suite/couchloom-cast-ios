import CouchloomCore
import Foundation

/// Where the TV gives the answer. The app shows it as text in both cases, and what was asked for
/// happens in both.
public enum VoiceDestination: String, Sendable, Codable, CaseIterable {
    /// The TV shows the answer and may speak it.
    case tv
    /// The TV shows and says nothing.
    case silent
}

/// How the person ends their speech.
public enum VoiceMode: String, Sendable, Codable {
    /// Pressed shortly: Home Assistant hears when the speech ends, or a second tap says so.
    case tap
    /// Pressed and held: letting go ends the speech.
    case hold
}

/// A typed request as the TV takes it: one trimmed line of 1 to 500 Unicode code points without
/// control characters. There is no other way to make a turn send text.
public struct VoiceRequestText: Sendable, Equatable {
    /// Code points the contract allows (17.3).
    public static let maximumLength = 500

    public enum Refusal: Error, Sendable, Equatable {
        case empty
        /// `length` and `limit` are Unicode code points.
        case tooLong(length: Int, limit: Int)
    }

    public let value: String

    /// Turns line breaks and control characters into spaces and trims the ends. `limit` is the TV's
    /// `limits.text_chars`; it can only lower the contract's own.
    public init(_ typed: String, limit: Int = maximumLength) throws(Refusal) {
        let cleaned = Self.clean(typed)
        let limit = min(limit, Self.maximumLength)
        let length = cleaned.unicodeScalars.count
        guard length > 0 else { throw .empty }
        guard length <= limit else { throw .tooLong(length: length, limit: limit) }
        value = cleaned
    }

    /// The length the TV would count for this text, for a counter next to the field.
    public static func length(of typed: String) -> Int {
        clean(typed).unicodeScalars.count
    }

    private static func clean(_ typed: String) -> String {
        var line = String.UnicodeScalarView()
        for scalar in typed.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator: line.append(" ")
            default: line.append(scalar)
            }
        }
        return String(line).trimmingCharacters(in: .whitespaces)
    }
}

/// What the app says on the session socket. The TV refuses a key it does not expect, so each
/// message has exactly the contract's keys.
enum VoiceOutgoing: Sendable, Equatable {
    case startAudio(commandID: String, mode: VoiceMode, destination: VoiceDestination, newConversation: Bool)
    case startText(commandID: String, text: VoiceRequestText, destination: VoiceDestination, newConversation: Bool)
    case audioEnd
    case cancel

    /// A new id for every press and every sent text: 32 of `[0-9a-f]`.
    static func newCommandID() -> String {
        UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    }

    var json: String {
        var object: [String: Any]
        switch self {
        case .startAudio(let commandID, let mode, let destination, let newConversation):
            object = Self.start(commandID, "phone_microphone", destination, newConversation)
            object["mode"] = mode.rawValue
            object["audio"] = [
                "encoding": "pcm_s16le", "sample_rate": VoiceAudioFormat.sampleRate,
                "channels": VoiceAudioFormat.channels,
            ]
        case .startText(let commandID, let text, let destination, let newConversation):
            object = Self.start(commandID, "text", destination, newConversation)
            object["text"] = text.value
        case .audioEnd: object = ["type": "audio_end"]
        case .cancel: object = ["type": "cancel"]
        }
        // Strings, whole numbers and booleans under string keys are always valid JSON.
        let data = try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }

    private static func start(
        _ commandID: String, _ source: String, _ destination: VoiceDestination, _ newConversation: Bool
    ) -> [String: Any] {
        [
            "type": "start", "command_id": commandID, "source": source, "destination": destination.rawValue,
            "new_conversation": newConversation,
        ]
    }
}

/// What the TV says on the session socket.
enum VoiceIncoming: Sendable, Equatable {
    struct Limits: Sendable, Equatable {
        /// Seconds. The contract's usual values until the TV says its own.
        var listenSeconds: Double = 15
        var holdSeconds: Double = 30
    }

    case ready(listening: Bool, limits: Limits)
    case state(String)
    case transcript(String, final: Bool)
    case response(String)
    case result(transcript: String?, response: String?, action: Bool, reply: Duration?, spokenOnTV: Bool)
    case cancelled(reason: String)
    case error(code: String, reason: String, message: String?, actionMayHaveRun: Bool)

    /// nil for a message this app does not know or cannot read: it is ignored (contract 17.3).
    init?(_ text: String) {
        guard let wire = try? JSONDecoder().decode(Wire.self, from: Data(text.utf8)) else { return nil }
        switch wire.type {
        case "ready":
            var limits = Limits()
            if let seconds = wire.limits?.listen_seconds, seconds > 0 { limits.listenSeconds = seconds }
            if let seconds = wire.limits?.hold_seconds, seconds > 0 { limits.holdSeconds = seconds }
            self = .ready(listening: wire.state == "listening", limits: limits)
        case "state":
            guard let state = wire.state else { return nil }
            self = .state(state)
        case "transcript":
            guard let text = wire.text else { return nil }
            self = .transcript(text, final: wire.final ?? true)
        case "response":
            guard let text = wire.text else { return nil }
            self = .response(text)
        case "result":
            var reply: Duration?
            if wire.follow_up == true, let seconds = wire.reply_seconds, seconds > 0 {
                reply = .seconds(min(seconds, 3600))
            }
            self = .result(
                transcript: wire.transcript, response: wire.response, action: wire.action ?? false, reply: reply,
                spokenOnTV: wire.spoken == "tv")
        case "cancelled":
            self = .cancelled(reason: wire.reason ?? "")
        case "error":
            self = .error(
                code: wire.code ?? "", reason: wire.reason ?? "", message: wire.message,
                actionMayHaveRun: wire.action_may_have_run ?? false)
        default:
            return nil
        }
    }

    /// Every key of every message; unknown ones are ignored.
    private struct Wire: Decodable {
        struct Limits: Decodable {
            var listen_seconds: Double?
            var hold_seconds: Double?
        }

        var type: String
        var state: String?
        var limits: Limits?
        var text: String?
        var final: Bool?
        var transcript: String?
        var response: String?
        var action: Bool?
        var follow_up: Bool?
        var reply_seconds: Double?
        var spoken: String?
        var code: String?
        var reason: String?
        var message: String?
        var action_may_have_run: Bool?
    }
}
