import Foundation

// What the app sends. The TV refuses a key it does not know, so nothing is here that the contract
// does not name, and an optional value that is nil is left out.

/// `POST /pair/start`.
public struct PairStart: Encodable, Sendable, Equatable {
    /// How the person proves to stand in front of the TV.
    public enum Proof: Sendable, Equatable {
        /// Typed from the TV's screen.
        case code(PairingCode)
        /// From the QR code.
        case offer(String)
    }

    public var deviceName: String
    public var proof: Proof
    /// 16 to 64 characters of `[A-Za-z0-9_-]`, new for each try.
    public var clientNonce: String

    public init(deviceName: String, proof: Proof, clientNonce: String) {
        self.deviceName = deviceName
        self.proof = proof
        self.clientNonce = clientNonce
    }

    enum CodingKeys: String, CodingKey {
        case deviceName = "device_name"
        case platform, code, offer
        case clientNonce = "client_nonce"
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(deviceName, forKey: .deviceName)
        try values.encode("ios", forKey: .platform)
        switch proof {
        case .code(let code): try values.encode(code.formatted, forKey: .code)
        case .offer(let offer): try values.encode(offer, forKey: .offer)
        }
        try values.encode(clientNonce, forKey: .clientNonce)
    }
}

/// `POST /resolve`: what to look at.
public enum ResolveInput: Encodable, Sendable, Equatable {
    case url(String)
    /// Pictures of an album on the TV's Immich. `live` only for a whole album.
    case immich(albumID: String?, assetIDs: [String], startIndex: Int? = nil, live: Bool = false)
    /// A file this device has sent.
    case transfer(id: String)
    /// A row of this device's history, to play again.
    case history(id: String)

    private enum Outer: String, CodingKey {
        case input
    }

    enum CodingKeys: String, CodingKey {
        case kind, url
        case albumID = "album_id"
        case assetIDs = "asset_ids"
        case startIndex = "start_index"
        case live
        case transferID = "transfer_id"
        case historyID = "history_id"
    }

    public func encode(to encoder: any Encoder) throws {
        var outer = encoder.container(keyedBy: Outer.self)
        var values = outer.nestedContainer(keyedBy: CodingKeys.self, forKey: .input)
        switch self {
        case .url(let url):
            try values.encode("url", forKey: .kind)
            try values.encode(url, forKey: .url)
        case .immich(let albumID, let assetIDs, let startIndex, let live):
            try values.encode("immich", forKey: .kind)
            try values.encodeIfPresent(albumID, forKey: .albumID)
            try values.encode(assetIDs, forKey: .assetIDs)
            try values.encodeIfPresent(startIndex, forKey: .startIndex)
            try values.encode(live, forKey: .live)
        case .transfer(let id):
            try values.encode("transfer", forKey: .kind)
            try values.encode(id, forKey: .transferID)
        case .history(let id):
            try values.encode("history", forKey: .kind)
            try values.encode(id, forKey: .historyID)
        }
    }
}

/// `POST /commands`. The id is made once, when the person confirms, and stays the same for every
/// repetition of that intent: the TV answers the same id with the first outcome.
public struct CastCommand: Codable, Sendable, Equatable {
    public var commandID: String
    public var tvID: String
    public var previewID: String
    /// Which of `Resolved.candidates`. Nil with an `ambiguous` one: somebody chooses at the TV.
    public var candidate: Int?
    public var action: CastAction
    /// Nil: the TV decides.
    public var player: String?
    /// Seconds. Always sent: without the key the TV takes the time of the link.
    public var startTime: Double?
    public var rememberPlayer: Bool
    public var isPrivate: Bool

    public init(
        commandID: String = CastCommand.newID(), tvID: String, previewID: String, candidate: Int? = 0,
        action: CastAction, player: String? = nil, startTime: Double? = nil, rememberPlayer: Bool = false,
        isPrivate: Bool = false
    ) {
        self.commandID = commandID
        self.tvID = tvID
        self.previewID = previewID
        self.candidate = candidate
        self.action = action
        self.player = player
        self.startTime = startTime
        self.rememberPlayer = rememberPlayer
        self.isPrivate = isPrivate
    }

    /// A new id for a command.
    public static func newID() -> String { UUID().uuidString.lowercased() }

    enum CodingKeys: String, CodingKey {
        case commandID = "command_id"
        case tvID = "tv_id"
        case previewID = "preview_id"
        case candidate, action, player
        case startTime = "start_time"
        case rememberPlayer = "remember_player"
        case isPrivate = "private"
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(commandID, forKey: .commandID)
        try values.encode(tvID, forKey: .tvID)
        try values.encode(previewID, forKey: .previewID)
        try values.encodeIfPresent(candidate, forKey: .candidate)
        try values.encode(action, forKey: .action)
        try values.encodeIfPresent(player, forKey: .player)
        try values.encode(startTime, forKey: .startTime)
        try values.encode(rememberPlayer, forKey: .rememberPlayer)
        try values.encode(isPrivate, forKey: .isPrivate)
    }
}

/// `POST /queue/move`.
struct QueueMove: Encodable {
    var itemID: String
    /// Nil: to the end. The key is always sent.
    var before: String?
    var baseRevision: Int

    enum CodingKeys: String, CodingKey {
        case itemID = "item_id"
        case before
        case baseRevision = "base_revision"
    }

    func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(itemID, forKey: .itemID)
        try values.encode(before, forKey: .before)
        try values.encode(baseRevision, forKey: .baseRevision)
    }
}

/// What to do with the item that plays: `POST /control`.
public enum PlaybackControl: Sendable, Equatable {
    case play, pause, stop, next, previous
    /// To a position, in seconds.
    case seek(Double)
    /// Forward or, below zero, back, in seconds.
    case seekBy(Double)
    /// 0 to 1.
    case setVolume(Double)
    case volumeUp, volumeDown, mute, unmute
    case captions, shuffle, `repeat`

    var wire: (action: String, value: Double?) {
        switch self {
        case .play: ("play", nil)
        case .pause: ("pause", nil)
        case .stop: ("stop", nil)
        case .next: ("next", nil)
        case .previous: ("previous", nil)
        case .seek(let seconds): ("seek", max(0, seconds))
        case .seekBy(let seconds): ("seek_by", seconds)
        case .setVolume(let level): ("volume_set", min(1, max(0, level)))
        case .volumeUp: ("volume_up", nil)
        case .volumeDown: ("volume_down", nil)
        case .mute: ("mute", nil)
        case .unmute: ("unmute", nil)
        case .captions: ("captions", nil)
        case .shuffle: ("shuffle", nil)
        case .repeat: ("repeat", nil)
        }
    }
}

/// The keys of the TV's remote: a closed list.
public enum RemoteKey: String, Codable, Sendable, CaseIterable {
    case up, down, left, right, ok, back, home
}

/// `POST /photos/control`.
public enum PhotosControl: Encodable, Sendable, Equatable {
    case next, previous, play, pause
    case go(to: Int)
    case options(PhotoOptionsChange)

    enum CodingKeys: String, CodingKey {
        case action, index, options
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .next: try values.encode("next", forKey: .action)
        case .previous: try values.encode("previous", forKey: .action)
        case .play: try values.encode("play", forKey: .action)
        case .pause: try values.encode("pause", forKey: .action)
        case .go(let index):
            try values.encode("goto", forKey: .action)
            try values.encode(index, forKey: .index)
        case .options(let change):
            try values.encode("options", forKey: .action)
            try values.encode(change, forKey: .options)
        }
    }
}

/// The options to change; nil leaves one as it is.
public struct PhotoOptionsChange: Codable, Sendable, Equatable {
    /// Whole seconds, 2 to 600.
    public var duration: Int?
    /// `crossfade`, `slide` or `none`.
    public var transition: String?
    public var loop: Bool?
    /// `fit` or `fill`.
    public var fit: String?
    public var live: Bool?

    public init(
        duration: Int? = nil, transition: String? = nil, loop: Bool? = nil, fit: String? = nil, live: Bool? = nil
    ) {
        self.duration = duration
        self.transition = transition
        self.loop = loop
        self.fit = fit
        self.live = live
    }
}

/// `POST /transfers`.
public struct TransferCreate: Codable, Sendable, Equatable {
    /// 1 to 255 characters, no control characters.
    public var name: String
    public var size: Int64
    public var mime: String?

    public init(name: String, size: Int64, mime: String?) {
        self.name = name
        self.size = size
        self.mime = mime
    }
}

/// `POST /mirror`. Everything but the id only for a TV whose `capabilities.mirror` takes it.
public struct MirrorStart: Codable, Sendable, Equatable {
    public var commandID: String
    public var audio: Bool?
    public var profile: String?
    public var soundAhead: Double?

    public init(commandID: String, audio: Bool? = nil, profile: String? = nil, soundAhead: Double? = nil) {
        self.commandID = commandID
        self.audio = audio
        self.profile = profile
        self.soundAhead = soundAhead
    }

    enum CodingKeys: String, CodingKey {
        case commandID = "command_id"
        case audio, profile
        case soundAhead = "sound_ahead"
    }
}

/// The bodies that are only a few keys, so that no other module writes a key of its own.
public enum RequestBody {
    public static func move(itemID: String, before: String?, baseRevision: Int) -> some Encodable & Sendable {
        QueueMove(itemID: itemID, before: before, baseRevision: baseRevision)
    }

    public static func control(_ control: PlaybackControl, itemID: String, commandID: String) -> some Encodable
        & Sendable
    {
        let (action, value) = control.wire
        return Control(commandID: commandID, action: action, itemID: itemID, value: value)
    }

    public static func key(_ key: RemoteKey) -> some Encodable & Sendable { ["key": key] }
    public static func text(_ text: String) -> some Encodable & Sendable { ["text": text] }
    public static func power(on: Bool) -> some Encodable & Sendable { ["on": on] }
    public static func privateSession(_ on: Bool) -> some Encodable & Sendable { ["private": on] }

    private struct Control: Encodable, Sendable {
        var commandID: String
        var action: String
        var itemID: String
        var value: Double?

        enum CodingKeys: String, CodingKey {
            case commandID = "command_id"
            case action
            case itemID = "item_id"
            case value
        }
    }
}
