import CouchloomCore

/// Whether this device can use the assistant of a TV, and if not, why. Computed from plain values,
/// so it does not care who asked the TV.
public struct VoiceAvailability: Sendable, Equatable {
    /// What is known. Everything starts as "not known" or "not allowed".
    public struct Facts: Sendable, Equatable {
        /// `GET /api/v1/info` was read.
        public var infoIsKnown = false
        /// `capabilities.assist.protocol` of it; nil when the TV has none.
        public var assistProtocol: Int?
        /// `you.permissions.assist_use` of the snapshot; nil when not known.
        public var mayUse: Bool?
        /// `GET /api/v1/assist`; nil while it was not read.
        public var status: Status?
        /// The person's own switch, "Use this iPhone's microphone for the assistant".
        public var microphoneOptIn = false
        public var microphoneAuthorization = MicrophoneAuthorization.undetermined

        public init() {}
    }

    /// The parts of `GET /api/v1/assist` that decide anything, as the TV wrote them.
    public struct Status: Sendable, Equatable {
        public var available: Bool
        public var reason: String?
        public var isBusy = false
        public var allowsUse: Bool
        public var allowsAudio: Bool
        public var allowsText: Bool
        public var sources: [String]
        public var destinations: [String]
        public var encoding: String
        public var sampleRate: Int
        public var channels: Int
        public var textLimit = VoiceRequestText.maximumLength

        public init(
            available: Bool, reason: String?, allowsUse: Bool, allowsAudio: Bool, allowsText: Bool,
            sources: [String], destinations: [String], encoding: String, sampleRate: Int, channels: Int
        ) {
            self.available = available
            self.reason = reason
            self.allowsUse = allowsUse
            self.allowsAudio = allowsAudio
            self.allowsText = allowsText
            self.sources = sources
            self.destinations = destinations
            self.encoding = encoding
            self.sampleRate = sampleRate
            self.channels = channels
        }
    }

    public enum Access: Sendable, Equatable {
        /// Not asked yet: show nothing.
        case unknown
        /// This TV does not speak the assistant's protocol: show no voice control, and send it no
        /// voice route or key.
        case notOffered
        /// The owner has not allowed this device. They do that on the TV.
        case notAllowed
        case unavailable(Reason)
        case ready
    }

    public enum Reason: Sendable, Equatable {
        case notInstalled, outdated, notConfigured, disconnected, locked
        /// A reason this app does not know.
        case other
    }

    /// What stands between a press and a recording, in the order to resolve it.
    public enum Speech: Sendable, Equatable {
        /// The assistant cannot be used at all, or the TV takes no speech this app can send.
        case notOffered
        /// The owner has not allowed this device's microphone. They do that on the TV.
        case notAllowed
        /// The person's own switch is off. The system is asked only after it is on.
        case needsOptIn
        /// iOS has not asked yet.
        case needsPermission
        /// iOS said no: only the Settings app can change it.
        case permissionDenied
        case ready
    }

    public let access: Access
    public let speech: Speech
    /// Typed requests need neither the switch nor the microphone.
    public let canType: Bool
    /// The offered destinations this app knows, `tv` first.
    public let destinations: [VoiceDestination]
    /// A turn was running on the TV when the status was read. It is not announced when that changes.
    public let isBusy: Bool
    /// Code points a typed request may have on this TV.
    public let textLimit: Int

    public init(_ facts: Facts) {
        access = Self.access(facts)
        let status = access == .ready ? facts.status : nil
        speech = Self.speech(facts, status)
        canType = status.map { $0.allowsText && $0.sources.contains("text") } ?? false
        destinations = VoiceDestination.allCases.filter { status?.destinations.contains($0.rawValue) ?? false }
        isBusy = status?.isBusy ?? false
        textLimit = min(status?.textLimit ?? VoiceRequestText.maximumLength, VoiceRequestText.maximumLength)
    }

    /// The person's choice when the TV offers it, else the first there is.
    public func destination(preferred: VoiceDestination) -> VoiceDestination {
        destinations.contains(preferred) ? preferred : destinations.first ?? preferred
    }

    private static func access(_ facts: Facts) -> Access {
        guard facts.infoIsKnown else { return .unknown }
        guard facts.assistProtocol == 1 else { return .notOffered }
        if facts.mayUse == false { return .notAllowed }
        guard let status = facts.status else { return .unknown }
        guard status.allowsUse, status.allowsAudio || status.allowsText else { return .notAllowed }
        guard !status.available else { return .ready }
        switch status.reason {
        case "not_installed": return .unavailable(.notInstalled)
        case "outdated": return .unavailable(.outdated)
        case "not_configured": return .unavailable(.notConfigured)
        case "disconnected": return .unavailable(.disconnected)
        case "locked": return .unavailable(.locked)
        default: return .unavailable(.other)
        }
    }

    private static func speech(_ facts: Facts, _ status: Status?) -> Speech {
        guard let status, status.sources.contains("phone_microphone"), status.encoding == "pcm_s16le",
            status.sampleRate == VoiceAudioFormat.sampleRate, status.channels == VoiceAudioFormat.channels
        else { return .notOffered }
        guard status.allowsAudio else { return .notAllowed }
        guard facts.microphoneOptIn else { return .needsOptIn }
        switch facts.microphoneAuthorization {
        case .undetermined: return .needsPermission
        case .denied: return .permissionDenied
        case .granted: return .ready
        }
    }
}
