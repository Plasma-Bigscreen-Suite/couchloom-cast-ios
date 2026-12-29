import Foundation

/// The TV's whole state as this device may see it (contract section 6).
public struct Snapshot: Codable, Sendable, Equatable {
    public var protocolVersion: Int
    public var sessionID: String
    public var revision: Int
    public var tv: TV
    public var receiver: ReceiverState
    public var nowPlaying: Redactable<NowPlaying>?
    public var queue: PlayQueue
    public var requests: [CastRequest]
    public var photos: Redactable<Photos>?
    public var mirror: Mirror?
    public var transfers: [Transfer]
    public var you: You
    /// Not from a receiver that is too old to say.
    public var textInput: TextInput?
    /// Only for a device that may use the assistant.
    public var assist: AssistAvailability?

    enum CodingKeys: String, CodingKey {
        case protocolVersion = "protocol"
        case sessionID = "session_id"
        case revision, tv, receiver
        case nowPlaying = "now_playing"
        case queue, requests, photos, mirror, transfers, you
        case textInput = "text_input"
        case assist
    }

    public struct TV: Codable, Sendable, Equatable {
        public var id: String
        public var name: String
        public var version: String
    }
}

public struct ReceiverState: Codable, Sendable, Equatable {
    /// `ready`, `starting` or `degraded`.
    public var state: String
    public var browserOrigin: String?
    public var airplay: AirPlayState
    public var cec: CEC

    enum CodingKeys: String, CodingKey {
        case state
        case browserOrigin = "browser_origin"
        case airplay, cec
    }

    /// The television behind the TV's computer.
    public struct CEC: Codable, Sendable, Equatable {
        public var connected: Bool
        /// `on`, `standby` or `unknown`.
        public var tvPower: String
        public var activeSource: Bool

        enum CodingKeys: String, CodingKey {
            case connected
            case tvPower = "tv_power"
            case activeSource = "active_source"
        }
    }
}

public struct Volume: Codable, Sendable, Hashable {
    public var mode: VolumeMode
    /// 0 to 1.
    public var level: Double?
    public var muted: Bool?
    public var target: String?
}

public struct NowPlaying: Codable, Sendable, Hashable {
    public var itemID: String
    /// Null for somebody else's.
    public var commandID: String?
    public var status: CastStatus
    public var media: Media
    public var player: PlayerRef
    public var sender: Sender
    /// Seconds at `positionAt`. It is not streamed: `position(at:)`.
    public var position: Double?
    public var positionAt: Date?
    public var duration: Double?
    public var rate: Double?
    public var capabilities: [PlayerCapability]?
    public var volume: Volume?
    public var detail: CastDetail?

    enum CodingKeys: String, CodingKey {
        case itemID = "item_id"
        case commandID = "command_id"
        case status, media, player, sender, position
        case positionAt = "position_at"
        case duration, rate, capabilities, volume, detail
    }

    public func can(_ capability: PlayerCapability) -> Bool { capabilities?.contains(capability) == true }

    /// The position at `date`, counted on from the last one the TV gave.
    public func position(at date: Date) -> Double? {
        guard let position else { return nil }
        guard let positionAt else { return position }
        let moved = position + max(0, date.timeIntervalSince(positionAt)) * (rate ?? 1)
        return min(moved, duration ?? moved)
    }
}

public struct QueueItem: Codable, Sendable, Hashable {
    public var itemID: String
    /// Null for somebody else's.
    public var commandID: String?
    public var status: CastStatus
    public var media: Media
    public var player: PlayerRef
    public var sender: Sender
    public var addedAt: Date?
    public var can: [QueueAbility]?
    public var detail: CastDetail?

    enum CodingKeys: String, CodingKey {
        case itemID = "item_id"
        case commandID = "command_id"
        case status, media, player, sender
        case addedAt = "added_at"
        case can, detail
    }

    public func may(_ ability: QueueAbility) -> Bool { can?.contains(ability) == true }
}

public struct PlayQueue: Codable, Sendable, Equatable {
    public var items: [Redactable<QueueItem>]
    public var contributors: Int
    public var pausedReason: QueuePause?
    /// The `base_revision` of the next move.
    public var revision: Int?

    enum CodingKeys: String, CodingKey {
        case items, contributors
        case pausedReason = "paused_reason"
        case revision
    }
}

/// A cast that waits for somebody at the TV.
public struct CastRequest: Codable, Sendable, Hashable {
    public var requestID: String
    public var commandID: String?
    public var sender: Sender
    public var media: Media
    public var player: PlayerRef?
    /// What would pause.
    public var willPause: String?
    public var createdAt: Date?
    public var expiresAt: Date
    /// `queue`, or `decline` for what cannot wait in the queue.
    public var defaultAction: String
    public var note: String?

    enum CodingKeys: String, CodingKey {
        case requestID = "request_id"
        case commandID = "command_id"
        case sender, media, player
        case willPause = "will_pause"
        case createdAt = "created_at"
        case expiresAt = "expires_at"
        case defaultAction = "default_action"
        case note
    }
}

public struct Album: Codable, Sendable, Hashable {
    /// Null for pictures chosen one by one.
    public var id: String?
    public var title: String?
    public var count: Int
}

public struct PhotoItem: Codable, Sendable, Hashable {
    public var assetID: String
    /// `photo` or `video`.
    public var kind: String
    public var duration: Double?
    /// A path on the TV: `ReceiverClient.artwork`.
    public var thumb: String?
    public var location: String?

    enum CodingKeys: String, CodingKey {
        case assetID = "asset_id"
        case kind, duration, thumb, location
    }

    public var isVideo: Bool { kind == "video" }
}

public struct PhotoOptions: Codable, Sendable, Hashable {
    /// Seconds for each picture.
    public var duration: Double
    /// `crossfade`, `slide` or `none`.
    public var transition: String
    public var loop: Bool
    /// `fit` or `fill`.
    public var fit: String
    /// New pictures of the album join.
    public var live: Bool
}

public struct Photos: Codable, Sendable, Hashable {
    public var album: Album?
    public var items: [PhotoItem]
    public var index: Int
    public var playing: Bool
    public var options: PhotoOptions
}

public struct Mirror: Codable, Sendable, Equatable {
    public var mirrorID: String
    public var sender: Sender
    public var kind: MirrorKind
    /// `connecting` or `live`.
    public var state: String
    public var width: Int?
    public var height: Int?
    public var startedAt: Date?
    public var audio: MirrorAudio?
    public var stalled: Bool?
    /// `screen` or `video`; AirPlay only.
    public var content: String?
    public var window: Int?

    enum CodingKeys: String, CodingKey {
        case mirrorID = "mirror_id"
        case sender, kind, state, width, height
        case startedAt = "started_at"
        case audio, stalled, content, window
    }
}

/// A file on its way to the TV.
public struct Transfer: Codable, Sendable, Equatable {
    public var transferID: String
    public var name: String
    public var size: Int64
    public var received: Int64
    public var state: TransferPhase

    enum CodingKeys: String, CodingKey {
        case transferID = "transfer_id"
        case name, size, received, state
    }
}

/// What the owner lets this device do. The owner's own snapshot and a guest's have none.
public struct Permissions: Codable, Sendable, Equatable {
    public var interrupt: InterruptRule
    public var wake: Bool
    public var remote: Bool
    public var privateAlbums: Bool
    public var history: Bool
    public var configure: Bool
    public var assistUse: Bool
    public var assistRemoteAudio: Bool
    public var assistText: Bool

    enum CodingKeys: String, CodingKey {
        case interrupt, wake, remote
        case privateAlbums = "private_albums"
        case history, configure
        case assistUse = "assist_use"
        case assistRemoteAudio = "assist_remote_audio"
        case assistText = "assist_text"
    }

    /// A key the TV does not send means no.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        interrupt = try values.value(.interrupt, or: .block)
        wake = try values.value(.wake, or: false)
        remote = try values.value(.remote, or: false)
        privateAlbums = try values.value(.privateAlbums, or: false)
        history = try values.value(.history, or: false)
        configure = try values.value(.configure, or: false)
        assistUse = try values.value(.assistUse, or: false)
        assistRemoteAudio = try values.value(.assistRemoteAudio, or: false)
        assistText = try values.value(.assistText, or: false)
    }
}

/// This device as the TV knows it.
public struct You: Codable, Sendable, Equatable {
    public var role: Role
    public var id: String?
    public var name: String?
    public var permissions: Permissions
    public var privateSession: Bool

    enum CodingKeys: String, CodingKey {
        case role, id, name, permissions
        case privateSession = "private_session"
    }
}

/// Whether a text field has focus on the TV and this device may type into it.
public struct TextInput: Codable, Sendable, Equatable {
    public var focused: Bool
    public var authorized: Bool
    public var label: String?
}
