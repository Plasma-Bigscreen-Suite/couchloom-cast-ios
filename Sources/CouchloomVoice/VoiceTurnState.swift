import Foundation

/// Everything a screen shows of one turn. Each value is the whole state, so a reader that misses
/// one loses nothing.
public struct VoiceTurnState: Sendable, Equatable {
    public enum Phase: Sendable, Equatable {
        /// Nothing pressed or sent yet.
        case idle
        /// The TV has not accepted the turn yet. For speech the recorder already runs.
        case connecting
        case listening
        case processing
        /// Home Assistant is doing what was asked.
        case executing
        case responding
        /// The last state there is.
        case ended(VoiceOutcome)
    }

    public var phase: Phase = .idle
    /// The microphone is on. Show it for exactly this long.
    public var isRecording = false
    /// The button is held: letting go ends the speech. False for a tap.
    public var isHeld = false
    /// How loud the speech is, 0 to 1, from this device's own recording.
    public var level = 0.0
    /// All that was heard so far; for a typed request the text, once the answer is there.
    public var transcript: String?
    public var transcriptIsFinal = false
    /// All of the answer so far.
    public var response: String?
    /// The request has left this device whole: from here on, cancelling or losing the connection
    /// cannot promise that nothing happens.
    public var mayBeCarriedOut = false

    public init() {}

    public var outcome: VoiceOutcome? {
        if case .ended(let outcome) = phase { outcome } else { nil }
    }
}

/// How a turn ended.
public enum VoiceOutcome: Sendable, Equatable {
    case answered(VoiceAnswer)
    /// Cancelled on this device. `mayHaveBeenCarriedOut`: the request had already left; say so.
    case cancelled(mayHaveBeenCarriedOut: Bool)
    case failed(VoiceProblem)
}

public struct VoiceAnswer: Sendable, Equatable {
    /// What was heard, or the text that was sent.
    public var transcript: String?
    public var response: String?
    /// Home Assistant did something, not only answered.
    public var action: Bool
    /// The assistant asked back: offer "Tap to answer" for this long. The answer is a new
    /// `VoiceTurn`, begun by the person's press; nothing opens the microphone by itself.
    public var tapToAnswer: Duration?
    /// The TV speaks the answer, perhaps still.
    public var isSpokenOnTV: Bool

    public init(
        transcript: String?, response: String?, action: Bool, tapToAnswer: Duration? = nil, isSpokenOnTV: Bool = false
    ) {
        self.transcript = transcript
        self.response = response
        self.action = action
        self.tapToAnswer = tapToAnswer
        self.isSpokenOnTV = isSpokenOnTV
    }
}

/// When what happened in one turn and how much went out. Times count from the press or the sent
/// text. It holds nothing of what was said, typed or answered, so it may be logged.
public struct VoiceTurnReport: Sendable, Equatable, CustomStringConvertible {
    public enum Mark: String, Sendable, CaseIterable {
        /// The recorder runs; its first sound arrived.
        case recording, firstSound
        case socketOpen, ready, firstSoundSent, speechEnd, transcript, response
        case over
    }

    /// nil for a typed request, and for a press that ended before it was a tap or a hold.
    public internal(set) var mode: VoiceMode?
    public internal(set) var isText = false
    public internal(set) var destination: VoiceDestination
    public internal(set) var marks: [Mark: Duration] = [:]
    /// Bytes of speech recorded and given out to be sent, and the most that waited for the network at any moment.
    public internal(set) var recordedBytes = 0
    public internal(set) var sentBytes = 0
    public internal(set) var mostWaitingBytes = 0
    /// `answered`, `cancelled` or a `VoiceProblem.Code`.
    public internal(set) var outcome = ""

    init(destination: VoiceDestination) {
        self.destination = destination
    }

    mutating func mark(_ mark: Mark, at time: Duration) {
        if marks[mark] == nil { marks[mark] = time }
    }

    public var description: String {
        let times = Mark.allCases.compactMap { mark in
            marks[mark].map { "\(mark.rawValue) \(Int(($0 / .milliseconds(1)).rounded())) ms" }
        }
        let head = "\(isText ? "text" : mode?.rawValue ?? "press") to \(destination.rawValue): \(outcome)"
        let sizes = "recorded \(recordedBytes), sent \(sentBytes), at most \(mostWaitingBytes) bytes waiting"
        return ([head] + times + [sizes]).joined(separator: ", ")
    }
}
