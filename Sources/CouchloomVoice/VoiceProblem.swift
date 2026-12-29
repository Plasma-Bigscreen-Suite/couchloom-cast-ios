import CouchloomCore
import Foundation

/// Why a turn failed. The screens own the words.
public struct VoiceProblem: Error, Sendable, Equatable {
    public enum Code: String, Sendable, CaseIterable {
        /// The owner has not allowed this device, or this way of asking, or took that back during the
        /// turn. The pairing stays; read the status again.
        case notAllowed
        /// The TV removed this device, or its credential is no longer good. Treat it as unpaired.
        case revoked
        /// Another key answered at the TV's address. Nothing was sent.
        case identityChanged
        /// Another turn is running on the TV, or it still speaks the last answer.
        case busy
        /// Too many requests in a minute: `VoiceProblem.retryAfter`.
        case rateLimited
        case notInstalled, outdated, notConfigured, disconnected, locked
        /// The assistant on the TV stopped during the turn.
        case assistantGone
        /// The speech did not get through quickly enough: to the TV, or from there to Home Assistant.
        /// Not the person's doing.
        case stalled
        /// The TV does not offer this way of asking or answering.
        case unsupported
        /// More was said than one request may hold.
        case tooLong
        case noSpeech
        /// No answer in time.
        case timeout
        case speechFailed
        case agentFailed
        case internalError = "internal"
        /// The TV could not be reached or did not answer in time. Nothing that was said was sent.
        case offline
        /// The connection broke during the turn.
        case connectionLost
        /// Someone at the TV cancelled the turn or took over.
        case stoppedOnTV
        /// Couchloom Cast on the TV is stopping or restarting.
        case tvShutDown
        /// The app's own switch for the microphone is off.
        case microphoneNotOptedIn
        /// iOS does not let the app use the microphone.
        case microphoneNotPermitted
        /// There is no usable microphone, or it could not be started.
        case microphoneUnavailable
        /// A call, Siri, another app or a changed audio route took the microphone.
        case microphoneInterrupted
    }

    public var code: Code
    /// The request had left this device whole, so what it asked for may have happened. Say so.
    public var mayHaveBeenCarriedOut: Bool
    /// The TV's own sentence for a person, when it sent one. It never holds what was said. For
    /// `stalled` it tells whether the network or Home Assistant was too slow.
    public var message: String?
    /// Seconds until the TV takes another request, for `rateLimited`.
    public var retryAfter: TimeInterval?

    public init(
        _ code: Code, mayHaveBeenCarriedOut: Bool = false, message: String? = nil, retryAfter: TimeInterval? = nil
    ) {
        self.code = code
        self.mayHaveBeenCarriedOut = mayHaveBeenCarriedOut
        self.message = message
        self.retryAfter = retryAfter
    }
}

extension VoiceProblem.Code {
    /// An `error` message of the TV. An unknown pair is a plain failure.
    init(errorCode code: String, reason: String) {
        switch reason {
        case "permission": self = .notAllowed
        case "busy": self = .busy
        case "not_installed": self = .notInstalled
        case "outdated": self = .outdated
        case "not_configured": self = .notConfigured
        case "disconnected": self = .disconnected
        case "locked": self = .locked
        case "assist_gone": self = .assistantGone
        case "stalled", "overflow": self = .stalled
        case "source", "destination", "encoding": self = .unsupported
        case "too_long": self = .tooLong
        case "no_speech": self = .noSpeech
        case "timeout": self = .timeout
        case "speech": self = .speechFailed
        case "intent": self = .agentFailed
        default:
            switch code {
            case "forbidden": self = .notAllowed
            case "unsupported": self = .unsupported
            default: self = .internalError
            }
        }
    }

    /// A `cancelled` message; nil when this device asked for it.
    init?(cancelReason reason: String) {
        switch reason {
        case "client": return nil
        case "locked": self = .locked
        case "revoked": self = .revoked
        case "permission": self = .notAllowed
        case "shutdown": self = .tvShutDown
        default: self = .stoppedOnTV
        }
    }

    /// The socket closed before the TV said how the turn ended.
    init(closeCode: Int?) {
        switch closeCode {
        case 1001: self = .tvShutDown
        case 1008, 1009, 4408: self = .internalError
        case 4401: self = .revoked
        case 4403: self = .notAllowed
        case 4409: self = .stalled
        default: self = .connectionLost
        }
    }
}

extension VoiceProblem {
    /// The socket did not open.
    init(connecting error: any Error) {
        switch error as? TransportError {
        case .identityMismatch: self.init(.identityChanged)
        case .upgradeRefused(401, _): self.init(.revoked)
        case .upgradeRefused(403, _): self.init(.notAllowed)
        case .upgradeRefused(404, _): self.init(.unsupported)
        case .upgradeRefused(429, let retryAfter): self.init(.rateLimited, retryAfter: retryAfter)
        case .upgradeRefused: self.init(.internalError)
        default: self.init(.offline)
        }
    }

    /// The recorder ended by itself.
    init(microphone error: any Error) {
        switch error as? MicrophoneError {
        case .notAuthorized: self.init(.microphoneNotPermitted)
        case .interrupted: self.init(.microphoneInterrupted)
        default: self.init(.microphoneUnavailable)
        }
    }
}
