import Foundation

/// What is to be shown (contract section 5).
public struct Media: Codable, Sendable, Hashable {
    public var type: MediaType
    /// Typed per `type`, safe to keep.
    public var ref: [String: JSONValue]
    public var title: String?
    public var subtitle: String?
    public var source: String?
    /// A path on the TV (`ReceiverClient.artwork`), never an address elsewhere.
    public var artwork: String?
    /// Seconds.
    public var duration: Double?
    public var live: Bool

    public init(
        type: MediaType, ref: [String: JSONValue] = [:], title: String? = nil, subtitle: String? = nil,
        source: String? = nil, artwork: String? = nil, duration: Double? = nil, live: Bool = false
    ) {
        self.type = type
        self.ref = ref
        self.title = title
        self.subtitle = subtitle
        self.source = source
        self.artwork = artwork
        self.duration = duration
        self.live = live
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        type = try values.decode(MediaType.self, forKey: .type)
        ref = try values.value(.ref, or: [:])
        title = try values.decodeIfPresent(String.self, forKey: .title)
        subtitle = try values.decodeIfPresent(String.self, forKey: .subtitle)
        source = try values.decodeIfPresent(String.self, forKey: .source)
        artwork = try values.decodeIfPresent(String.self, forKey: .artwork)
        duration = try values.decodeIfPresent(Double.self, forKey: .duration)
        live = try values.value(.live, or: false)
    }

    /// A search the TV opens in an app: nothing plays until a person picks a result there.
    public var isSearch: Bool { type == .musicSearch }

    /// The words a search looks for, or the title.
    public var label: String? {
        if isSearch, let query = ref["query"]?.string, !query.isEmpty { return query }
        return title
    }
}

public struct PlayerRef: Codable, Sendable, Hashable {
    public var id: String
    public var name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

/// Who sent something. The TV hides the id of other people's devices.
public struct Sender: Codable, Sendable, Hashable {
    public var id: String?
    public var name: String?
    public var device: String?
    public var role: Role

    public init(id: String? = nil, name: String?, device: String? = nil, role: Role = .device) {
        self.id = id
        self.name = name
        self.device = device
        self.role = role
    }
}

/// What a status has to add.
public struct CastDetail: Codable, Sendable, Hashable {
    /// `opening_app`, `shown`, `uncertain`, `choose_match`, `not_saved`, a problem's code …
    public var code: String
    public var message: String
    public var player: String?
    public var playerName: String?
    public var phase: CastPhase?
    public var shown: ShownThing?
    public var partial: Partial?

    public init(
        code: String, message: String, player: String? = nil, playerName: String? = nil, phase: CastPhase? = nil,
        shown: ShownThing? = nil, partial: Partial? = nil
    ) {
        self.code = code
        self.message = message
        self.player = player
        self.playerName = playerName
        self.phase = phase
        self.shown = shown
        self.partial = partial
    }

    enum CodingKeys: String, CodingKey {
        case code, message, player
        case playerName = "player_name"
        case phase, shown, partial
    }

    /// It plays, and something else did not work. `retry` `"show"`: the app's screen can be opened again.
    public struct Partial: Codable, Sendable, Hashable {
        public var code: String
        public var message: String
        public var retry: String?

        public init(code: String, message: String, retry: String? = nil) {
            self.code = code
            self.message = message
            self.retry = retry
        }

        public var canShow: Bool { retry == "show" }
    }
}

public struct Problem: Codable, Sendable, Hashable {
    public var code: ProblemCode
    public var message: String
    public var alternatives: [Alternative]?
    public var detail: String?
}

/// Something another person's private session hides from this device: it is there, and nothing else is
/// said about it.
public enum Redactable<Value: Codable & Sendable & Hashable>: Codable, Sendable, Hashable {
    case hidden
    case visible(Value)

    public var value: Value? {
        if case .visible(let value) = self { value } else { nil }
    }

    private enum Key: String, CodingKey {
        case `private`
    }

    public init(from decoder: any Decoder) throws {
        if try decoder.container(keyedBy: Key.self).value(.private, or: false) {
            self = .hidden
        } else {
            self = .visible(try Value(from: decoder))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        switch self {
        case .hidden:
            var container = encoder.container(keyedBy: Key.self)
            try container.encode(true, forKey: .private)
        case .visible(let value):
            try value.encode(to: encoder)
        }
    }
}
