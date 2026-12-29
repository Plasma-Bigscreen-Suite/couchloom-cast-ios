import Foundation

/// A name from one of the contract's lists. A newer TV may send a name this app does not know: it is
/// kept as it is and equals none of the known ones, so decoding never fails on it.
public protocol WireName: RawRepresentable, Hashable, Codable, Sendable where RawValue == String {
    init(rawValue: String)
}

public struct ErrorCode: WireName {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let invalidRequest = ErrorCode(rawValue: "invalid_request")
    public static let unauthorized = ErrorCode(rawValue: "unauthorized")
    public static let forbidden = ErrorCode(rawValue: "forbidden")
    public static let notFound = ErrorCode(rawValue: "not_found")
    public static let conflict = ErrorCode(rawValue: "conflict")
    public static let staleRevision = ErrorCode(rawValue: "stale_revision")
    public static let rateLimited = ErrorCode(rawValue: "rate_limited")
    public static let expired = ErrorCode(rawValue: "expired")
    public static let unavailable = ErrorCode(rawValue: "unavailable")
    public static let unsupported = ErrorCode(rawValue: "unsupported")
    public static let tooLarge = ErrorCode(rawValue: "too_large")
    /// `internal` in the contract.
    public static let internalError = ErrorCode(rawValue: "internal")

    /// The code a status stands for when an answer has no readable error body.
    public init(status: Int) {
        self =
            switch status {
            case 400: .invalidRequest
            case 401: .unauthorized
            case 403: .forbidden
            case 404: .notFound
            case 409: .conflict
            case 410: .expired
            case 413: .tooLarge
            case 422: .unsupported
            case 429: .rateLimited
            case 503: .unavailable
            default: .internalError
            }
    }
}

public struct MediaType: WireName {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let youtubeVideo = MediaType(rawValue: "youtube_video")
    public static let youtubePlaylist = MediaType(rawValue: "youtube_playlist")
    public static let youtubeLive = MediaType(rawValue: "youtube_live")
    public static let movie = MediaType(rawValue: "movie")
    public static let series = MediaType(rawValue: "series")
    public static let episode = MediaType(rawValue: "episode")
    public static let musicTrack = MediaType(rawValue: "music_track")
    public static let musicAlbum = MediaType(rawValue: "music_album")
    public static let musicPlaylist = MediaType(rawValue: "music_playlist")
    public static let musicSearch = MediaType(rawValue: "music_search")
    public static let immichAssets = MediaType(rawValue: "immich_assets")
    public static let immichAlbum = MediaType(rawValue: "immich_album")
    public static let file = MediaType(rawValue: "file")
    public static let stream = MediaType(rawValue: "stream")
    public static let webpage = MediaType(rawValue: "webpage")
    public static let mirror = MediaType(rawValue: "mirror")
}

/// How far a cast has come. The statuses are distinct results and are never merged (contract section 5).
public struct CastStatus: WireName {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let queued = CastStatus(rawValue: "queued")
    public static let awaitingApproval = CastStatus(rawValue: "awaiting_approval")
    public static let opening = CastStatus(rawValue: "opening")
    public static let ready = CastStatus(rawValue: "ready")
    public static let playing = CastStatus(rawValue: "playing")
    public static let paused = CastStatus(rawValue: "paused")
    public static let ended = CastStatus(rawValue: "ended")
    public static let declined = CastStatus(rawValue: "declined")
    public static let expired = CastStatus(rawValue: "expired")
    public static let canceled = CastStatus(rawValue: "canceled")
    public static let failed = CastStatus(rawValue: "failed")

    /// Nothing follows any more.
    public var isTerminal: Bool { Self.terminal.contains(self) }
    private static let terminal: Set<CastStatus> = [.ended, .declined, .expired, .canceled, .failed]
}

/// The way a command has gone: `detail.phase`.
public struct CastPhase: WireName {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let resolving = CastPhase(rawValue: "resolving")
    public static let openingApp = CastPhase(rawValue: "opening_app")
    public static let searching = CastPhase(rawValue: "searching")
    public static let shown = CastPhase(rawValue: "shown")
    public static let playing = CastPhase(rawValue: "playing")
}

/// What the TV's app was observed to show: `detail.shown`.
public struct ShownThing: WireName {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let item = ShownThing(rawValue: "item")
    public static let search = ShownThing(rawValue: "search")
    public static let nowPlaying = ShownThing(rawValue: "now_playing")
    public static let app = ShownThing(rawValue: "app")
}

/// How usable a player is now.
public struct Availability: WireName {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let ready = Availability(rawValue: "ready")
    public static let launchable = Availability(rawValue: "launchable")
    public static let unreachable = Availability(rawValue: "unreachable")
    public static let uncontrollable = Availability(rawValue: "uncontrollable")
    public static let missing = Availability(rawValue: "missing")
}

/// Why a link or a file cannot be shown: `problem.code`.
public struct ProblemCode: WireName {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let signInRequired = ProblemCode(rawValue: "sign_in_required")
    public static let drm = ProblemCode(rawValue: "drm")
    public static let unsupportedMedia = ProblemCode(rawValue: "unsupported_media")
    public static let expired = ProblemCode(rawValue: "expired")
    public static let invalidURL = ProblemCode(rawValue: "invalid_url")
    public static let blockedAddress = ProblemCode(rawValue: "blocked_address")
    public static let noMatch = ProblemCode(rawValue: "no_match")
    public static let providerUnavailable = ProblemCode(rawValue: "provider_unavailable")
    public static let playerMissing = ProblemCode(rawValue: "player_missing")
    public static let playerUnreachable = ProblemCode(rawValue: "player_unreachable")
    public static let notReady = ProblemCode(rawValue: "not_ready")
    public static let timeout = ProblemCode(rawValue: "timeout")
    public static let wrongItem = ProblemCode(rawValue: "wrong_item")
    public static let unsupported = ProblemCode(rawValue: "unsupported")
    public static let noSpace = ProblemCode(rawValue: "no_space")
    public static let tooLarge = ProblemCode(rawValue: "too_large")
    public static let canceled = ProblemCode(rawValue: "canceled")
    public static let internalError = ProblemCode(rawValue: "internal")
}

/// What a person can do about a problem: `problem.alternatives`.
public struct Alternative: WireName {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let findInStremio = Alternative(rawValue: "find_in_stremio")
    public static let mirror = Alternative(rawValue: "mirror")
    public static let choosePlayer = Alternative(rawValue: "choose_player")
    public static let retry = Alternative(rawValue: "retry")
    public static let close = Alternative(rawValue: "close")
}

/// What to do with a previewed item.
public struct CastAction: WireName {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let playNow = CastAction(rawValue: "play_now")
    public static let ask = CastAction(rawValue: "ask")
    public static let queue = CastAction(rawValue: "queue")
}

/// This device's permission to interrupt what is on the TV.
public struct InterruptRule: WireName {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let playNow = InterruptRule(rawValue: "play_now")
    public static let ask = InterruptRule(rawValue: "ask")
    public static let queueOnly = InterruptRule(rawValue: "queue_only")
    public static let block = InterruptRule(rawValue: "block")
}

public struct Role: WireName {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let owner = Role(rawValue: "owner")
    public static let device = Role(rawValue: "device")
    public static let guest = Role(rawValue: "guest")
    public static let integration = Role(rawValue: "integration")
}

/// What the player of the current item can do.
public struct PlayerCapability: WireName {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let play = PlayerCapability(rawValue: "play")
    public static let pause = PlayerCapability(rawValue: "pause")
    public static let seek = PlayerCapability(rawValue: "seek")
    public static let stop = PlayerCapability(rawValue: "stop")
    public static let next = PlayerCapability(rawValue: "next")
    public static let previous = PlayerCapability(rawValue: "previous")
    public static let captions = PlayerCapability(rawValue: "captions")
    public static let shuffle = PlayerCapability(rawValue: "shuffle")
    public static let `repeat` = PlayerCapability(rawValue: "repeat")
}

public struct VolumeMode: WireName {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    /// The level is known and can be set.
    public static let absolute = VolumeMode(rawValue: "absolute")
    /// Only up, down and mute.
    public static let step = VolumeMode(rawValue: "step")
    public static let none = VolumeMode(rawValue: "none")
}

/// What may be done with a queue item: `can`.
public struct QueueAbility: WireName {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let move = QueueAbility(rawValue: "move")
    public static let remove = QueueAbility(rawValue: "remove")
    public static let retry = QueueAbility(rawValue: "retry")
}

/// Why the queue does not go on by itself.
public struct QueuePause: WireName {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let awaitingPerson = QueuePause(rawValue: "awaiting_person")
    public static let playerUnavailable = QueuePause(rawValue: "player_unavailable")
    public static let stopped = QueuePause(rawValue: "stopped")
    public static let tvInUse = QueuePause(rawValue: "tv_in_use")
}

public struct TransferPhase: WireName {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let receiving = TransferPhase(rawValue: "receiving")
    public static let validating = TransferPhase(rawValue: "validating")
    public static let ready = TransferPhase(rawValue: "ready")
    public static let failed = TransferPhase(rawValue: "failed")
    public static let canceled = TransferPhase(rawValue: "canceled")
}

public struct PairingPhase: WireName {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let pending = PairingPhase(rawValue: "pending")
    public static let approved = PairingPhase(rawValue: "approved")
    public static let declined = PairingPhase(rawValue: "declined")
    public static let expired = PairingPhase(rawValue: "expired")
    public static let canceled = PairingPhase(rawValue: "canceled")
}

/// Why the TV's AirPlay is on and cannot be reached (contract section 14).
public struct AirPlayReason: WireName {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let notInstalled = AirPlayReason(rawValue: "not_installed")
    public static let codecs = AirPlayReason(rawValue: "codecs")
    public static let passwordMissing = AirPlayReason(rawValue: "password_missing")
    public static let accessUnsupported = AirPlayReason(rawValue: "access_unsupported")
    public static let portInUse = AirPlayReason(rawValue: "port_in_use")
    public static let noMDNS = AirPlayReason(rawValue: "no_mdns")
    public static let starting = AirPlayReason(rawValue: "starting")
    public static let stopped = AirPlayReason(rawValue: "stopped")
    public static let notVisible = AirPlayReason(rawValue: "not_visible")
    public static let notAnswering = AirPlayReason(rawValue: "not_answering")
    public static let failing = AirPlayReason(rawValue: "failing")
}

/// Who may use the TV's AirPlay.
public struct AirPlayAccess: WireName {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let anyone = AirPlayAccess(rawValue: "anyone")
    public static let pin = AirPlayAccess(rawValue: "pin")
    public static let password = AirPlayAccess(rawValue: "password")
}

/// Why the TV's assistant cannot be used (contract section 17.2).
public struct AssistReason: WireName {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let notInstalled = AssistReason(rawValue: "not_installed")
    public static let outdated = AssistReason(rawValue: "outdated")
    public static let notConfigured = AssistReason(rawValue: "not_configured")
    public static let disconnected = AssistReason(rawValue: "disconnected")
    public static let locked = AssistReason(rawValue: "locked")
}

/// `playing`, `off` or `unavailable`: the sound of a mirrored phone.
public struct MirrorAudio: WireName {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let off = MirrorAudio(rawValue: "off")
    public static let playing = MirrorAudio(rawValue: "playing")
    public static let unavailable = MirrorAudio(rawValue: "unavailable")
}

public struct MirrorKind: WireName {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let webrtc = MirrorKind(rawValue: "webrtc")
    public static let airplay = MirrorKind(rawValue: "airplay")
}

/// The numbers and paths of the contract that a client needs.
public enum Wire {
    /// The version this app speaks; `info.protocol` and `snapshot.protocol`.
    public static let protocolVersion = 1
    /// The assistant's version this app speaks; `info.capabilities.assist.protocol`.
    public static let assistProtocolVersion = 1
    public static let api = "/api/v1"
    /// The longest `device_name`, in characters.
    public static let deviceNameLength = 64
    /// The longest link the TV resolves.
    public static let linkLength = 2048
    /// The longest text of `POST /remote/text`.
    public static let remoteTextLength = 256
    /// The longest name of a file.
    public static let fileNameLength = 255
    /// The most pictures in one cast from Immich.
    public static let immichAssets = 500

    /// How the TV ends a WebSocket of this device: it was removed, signed out or got a new token.
    public static let closedRevoked = 4401
}
