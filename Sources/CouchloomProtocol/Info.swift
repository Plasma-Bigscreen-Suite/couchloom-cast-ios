import CouchloomCore
import Foundation

/// `GET /api/v1/info`: who this TV is. Needs no credential.
public struct ReceiverInfo: Codable, Sendable, Equatable {
    public var protocolVersion: Int
    public var tvID: String
    public var name: String
    public var version: String
    /// `available` while the TV shows a pairing code.
    public var pairing: String
    public var browserOrigin: String?
    public var pin: TVPin
    public var airplay: AirPlayState?
    public var capabilities: Capabilities?

    public var pairingOpen: Bool { pairing == "available" }

    /// The TV has the assistant's routes in the version this app speaks. It says nothing about the
    /// assistant itself or who may use it: `AssistStatus`.
    public var offersAssist: Bool { capabilities?.assist?.protocolVersion == Wire.assistProtocolVersion }

    enum CodingKeys: String, CodingKey {
        case protocolVersion = "protocol"
        case tvID = "tv_id"
        case name, version, pairing
        case browserOrigin = "browser_origin"
        case pin, airplay, capabilities
    }

    /// What this receiver can do; an absent key means an older receiver.
    public struct Capabilities: Codable, Sendable, Equatable {
        public var mirror: Mirror?
        public var commandProgress: Bool?
        public var playerAvailability: Bool?
        public var assist: Assist?

        enum CodingKeys: String, CodingKey {
            case mirror
            case commandProgress = "command_progress"
            case playerAvailability = "player_availability"
            case assist
        }
    }

    public struct Mirror: Codable, Sendable, Equatable {
        public var audio: Bool
        public var videoCodecs: [String]
        public var stats: Bool
        public var soundAhead: Bool?

        enum CodingKeys: String, CodingKey {
            case audio
            case videoCodecs = "video_codecs"
            case stats
            case soundAhead = "sound_ahead"
        }
    }

    public struct Assist: Codable, Sendable, Equatable {
        public var protocolVersion: Int

        enum CodingKeys: String, CodingKey {
            case protocolVersion = "protocol"
        }
    }
}

/// The TV's AirPlay: `info.airplay` and `receiver.airplay` (contract section 14).
public struct AirPlayState: Codable, Sendable, Equatable {
    public var enabled: Bool
    /// Phones can find it.
    public var reachable: Bool
    public var name: String?
    /// The AirPlay program is on this TV.
    public var available: Bool?
    public var running: Bool?
    /// Why it is on and not reachable.
    public var reason: AirPlayReason?
    public var access: AirPlayAccess?
    /// A phone is connected. Never in `info`.
    public var active: Bool?
    public var health: AirPlayHealth?
}

/// How the TV's AirPlay program has been doing since the receiver started.
public struct AirPlayHealth: Codable, Sendable, Equatable {
    public var version: String?
    public var runningSince: Date?
    public var checkedAt: Date?
    public var restarts: Int
    public var lastExit: Exit?

    enum CodingKeys: String, CodingKey {
        case version
        case runningSince = "running_since"
        case checkedAt = "checked_at"
        case restarts
        case lastExit = "last_exit"
    }

    public struct Exit: Codable, Sendable, Equatable {
        public var at: Date
        public var reason: AirPlayReason
        public var status: Int?
    }
}
