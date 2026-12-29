import Foundation

/// The body of a refusal: `{"ok": false, "error": {"code", "message"}, …}` with what some codes add.
public struct ErrorBody: Codable, Sendable, Equatable {
    public var error: Reason
    /// `stale_revision`: the latest queue as this device may see it, and the snapshot revision of it.
    public var queue: PlayQueue?
    public var revision: Int?
    /// `unavailable` for a cast no player can open.
    public var problem: Problem?
    /// `conflict` about a command: how it stands.
    public var command: CommandResult?

    public struct Reason: Codable, Sendable, Equatable {
        public var code: ErrorCode
        public var message: String
    }

    /// What cannot be read of the rest is left out: the code counts.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        error = try values.decode(Reason.self, forKey: .error)
        queue = try? values.decode(PlayQueue.self, forKey: .queue)
        revision = try? values.decode(Int.self, forKey: .revision)
        problem = try? values.decode(Problem.self, forKey: .problem)
        command = try? values.decode(CommandResult.self, forKey: .command)
    }
}

/// `POST /pair/start`.
public struct PairStarted: Codable, Sendable, Equatable {
    public var pairingID: String
    public var confirmCode: String
    public var expiresAt: Date

    enum CodingKeys: String, CodingKey {
        case pairingID = "pairing_id"
        case confirmCode = "confirm_code"
        case expiresAt = "expires_at"
    }
}

/// `GET /pair/{id}`. The token comes once.
public struct PairState: Codable, Sendable, Equatable {
    public var state: PairingPhase
    public var deviceID: String?
    public var token: String?

    enum CodingKeys: String, CodingKey {
        case state
        case deviceID = "device_id"
        case token
    }
}

/// A player offered for a candidate.
public struct PlayerChoice: Codable, Sendable, Hashable {
    public var id: String
    public var name: String
    /// Playback can be confirmed.
    public var verified: Bool
    public var isDefault: Bool
    public var note: String?
    /// Null from an older receiver.
    public var availability: Availability?

    enum CodingKeys: String, CodingKey {
        case id, name, verified
        case isDefault = "default"
        case note, availability
    }

    /// It can open something now, as far as the TV says.
    public var isUsable: Bool {
        switch availability {
        case .unreachable?, .uncontrollable?, .missing?: false
        default: true
        }
    }
}

public struct Candidate: Codable, Sendable, Hashable {
    public var media: Media
    /// Seconds.
    public var startTime: Double?
    /// `link` or `saved`.
    public var startTimeSource: String?
    public var players: [PlayerChoice]
    public var actions: [CastAction]
    public var notes: [String]

    enum CodingKeys: String, CodingKey {
        case media
        case startTime = "start_time"
        case startTimeSource = "start_time_source"
        case players, actions, notes
    }
}

/// `POST /resolve`: what a link, a file or an album is on this TV. Nothing has been shown yet.
public struct Resolved: Codable, Sendable, Equatable {
    /// Null when there is nothing to send; `problem` says why.
    public var previewID: String?
    public var candidates: [Candidate]
    /// A person has to choose, even with one candidate.
    public var ambiguous: Bool
    /// May come with candidates: they are the choices left.
    public var problem: Problem?

    enum CodingKeys: String, CodingKey {
        case previewID = "preview_id"
        case candidates, ambiguous, problem
    }
}

public struct CommandResult: Codable, Sendable, Equatable {
    public var commandID: String
    public var status: CastStatus
    public var itemID: String?
    public var requestID: String?
    public var revision: Int
    public var detail: CastDetail?

    public init(
        commandID: String, status: CastStatus, itemID: String? = nil, requestID: String? = nil, revision: Int,
        detail: CastDetail? = nil
    ) {
        self.commandID = commandID
        self.status = status
        self.itemID = itemID
        self.requestID = requestID
        self.revision = revision
        self.detail = detail
    }

    enum CodingKeys: String, CodingKey {
        case commandID = "command_id"
        case status
        case itemID = "item_id"
        case requestID = "request_id"
        case revision, detail
    }
}

/// `POST /photos/control`: the slideshow afterwards.
public struct PhotosPosition: Codable, Sendable, Equatable {
    public var index: Int
    public var playing: Bool
    public var options: PhotoOptions
}

public struct ImmichAlbums: Codable, Sendable, Equatable {
    public var albums: [Album]
}

public struct ImmichAlbum: Codable, Sendable, Equatable {
    public var album: Album
    public var items: [PhotoItem]
}

public struct TransferCreated: Codable, Sendable, Equatable {
    public var transferID: String
    /// The most bytes the TV takes at once.
    public var chunk: Int

    enum CodingKeys: String, CodingKey {
        case transferID = "transfer_id"
        case chunk
    }
}

public struct Player: Codable, Sendable, Hashable {
    public var id: String
    public var name: String
    public var installed: Bool
    public var reachable: Bool
    public var mediaTypes: [MediaType]
    public var verified: Bool
    public var note: String?
    public var defaultFor: [MediaType]
    public var availability: Availability?

    enum CodingKeys: String, CodingKey {
        case id, name, installed, reachable
        case mediaTypes = "media_types"
        case verified, note
        case defaultFor = "default_for"
        case availability
    }
}

/// `GET /players`.
public struct Players: Codable, Sendable, Equatable {
    public var players: [Player]
    /// The chosen player per media type.
    public var defaults: [String: String?]
}

public struct HistoryRow: Codable, Sendable, Hashable {
    public var historyID: String
    public var at: Date
    public var title: String?
    public var player: String?
    public var artwork: String?
    public var detail: String?
    public var media: Media?
    public var sender: Sender?

    enum CodingKeys: String, CodingKey {
        case historyID = "history_id"
        case at, title, player, artwork, detail, media, sender
    }
}

/// `GET /history`: this device's own casts, when the owner turned history on.
public struct History: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var items: [HistoryRow]
}

public struct MirrorStarted: Codable, Sendable, Equatable {
    public var mirrorID: String
    /// The TV plays the sound of this session.
    public var audio: Bool?

    enum CodingKeys: String, CodingKey {
        case mirrorID = "mirror_id"
        case audio
    }
}

/// `GET /mirror/{id}/stats`. Null: not measured.
public struct MirrorStats: Codable, Sendable, Equatable {
    public var connection: String
    public var since: Double
    public var silent: Double?
    public var video: Video
    public var audio: Audio

    public struct Video: Codable, Sendable, Equatable {
        public var codec: String?
        public var width: Int?
        public var height: Int?
        public var presentedFPS: Double?
        public var bitrate: Double?
        public var packetsLost: Int?

        enum CodingKeys: String, CodingKey {
            case codec, width, height
            case presentedFPS = "presented_fps"
            case bitrate
            case packetsLost = "packets_lost"
        }
    }

    public struct Audio: Codable, Sendable, Equatable {
        public var state: MirrorAudio
        public var codec: String?
        public var drift: Double?
    }
}

/// Whether the TV's assistant can be used now: the snapshot's `assist` and the `assist` event.
public struct AssistAvailability: Codable, Sendable, Equatable {
    public var available: Bool
    public var reason: AssistReason?
}

/// `GET /assist` (contract section 17.2).
public struct AssistStatus: Codable, Sendable, Equatable {
    public var protocolVersion: Int
    public var available: Bool
    public var reason: AssistReason?
    /// Somebody's turn runs on this TV.
    public var busy: Bool
    public var allowed: Allowed
    /// `phone_microphone`, `text`; ignore others. Empty while unavailable.
    public var sources: [String]
    /// `tv`, `silent`; ignore others.
    public var destinations: [String]
    public var audio: Audio
    public var liveTranscription: Bool
    public var limits: Limits
    public var conversation: Conversation

    enum CodingKeys: String, CodingKey {
        case protocolVersion = "protocol"
        case available, reason, busy, allowed, sources, destinations, audio
        case liveTranscription = "live_transcription"
        case limits, conversation
    }

    /// What this device may do.
    public struct Allowed: Codable, Sendable, Equatable {
        public var use: Bool
        public var audio: Bool
        public var text: Bool
    }

    public struct Audio: Codable, Sendable, Equatable {
        public var encoding: String
        public var sampleRate: Int
        public var channels: Int
        public var frameMilliseconds: Int

        enum CodingKeys: String, CodingKey {
            case encoding
            case sampleRate = "sample_rate"
            case channels
            case frameMilliseconds = "frame_ms"
        }
    }

    public struct Limits: Codable, Sendable, Equatable {
        public var listenSeconds: Double
        public var holdSeconds: Double
        public var textCharacters: Int
        public var burstMilliseconds: Int
        public var startsPerMinute: Int

        enum CodingKeys: String, CodingKey {
            case listenSeconds = "listen_seconds"
            case holdSeconds = "hold_seconds"
            case textCharacters = "text_chars"
            case burstMilliseconds = "burst_ms"
            case startsPerMinute = "starts_per_minute"
        }
    }

    /// This device's own conversation.
    public struct Conversation: Codable, Sendable, Equatable {
        public var open: Bool
        /// Seconds.
        public var expiresIn: Double

        enum CodingKeys: String, CodingKey {
            case open
            case expiresIn = "expires_in"
        }
    }
}
