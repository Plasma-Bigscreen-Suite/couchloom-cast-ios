import Foundation

/// A message of the events socket.
public enum EventMessage: Decodable, Sendable, Equatable {
    case snapshot(Snapshot)
    case event(Event)
    case mirrorSignal(MirrorSignal)
    /// A type this app does not know.
    case other(String)

    private enum Key: String, CodingKey {
        case type
    }

    public init(from decoder: any Decoder) throws {
        let type = try decoder.container(keyedBy: Key.self).decode(String.self, forKey: .type)
        self =
            switch type {
            case "snapshot": .snapshot(try Snapshot(from: decoder))
            case "event": .event(try Event(from: decoder))
            case "mirror_signal": .mirrorSignal(try MirrorSignal(from: decoder))
            default: .other(type)
            }
    }
}

/// One change of the TV's state. Revisions rise by one within a session.
public struct Event: Decodable, Sendable, Equatable {
    public var revision: Int
    public var sessionID: String?
    public var change: Change

    public enum Change: Sendable, Equatable {
        case nowPlaying(Redactable<NowPlaying>?)
        case queue(PlayQueue)
        case request(RequestChange)
        case command(CommandChange)
        case photos(Redactable<Photos>?)
        case mirror(Mirror?)
        case transfer(Transfer)
        case receiver(ReceiverState)
        case permissions(Permissions)
        case textInput(TextInput)
        case assist(AssistAvailability)
        /// The TV removed this device; `reason` says how.
        case revoked(reason: String?)
        /// Something this device may not see, or an event this app does not know: only the revision counts.
        case other(String)
    }

    enum CodingKeys: String, CodingKey {
        case revision
        case sessionID = "session_id"
        case event, data
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        revision = try values.decode(Int.self, forKey: .revision)
        sessionID = try values.decodeIfPresent(String.self, forKey: .sessionID)
        let name = try values.decode(String.self, forKey: .event)
        change =
            switch name {
            case "now_playing":
                .nowPlaying(try values.decodeIfPresent(Redactable<NowPlaying>.self, forKey: .data))
            case "queue": .queue(try values.decode(PlayQueue.self, forKey: .data))
            case "request": .request(try values.decode(RequestChange.self, forKey: .data))
            case "command": .command(try values.decode(CommandChange.self, forKey: .data))
            case "photos": .photos(try values.decodeIfPresent(Redactable<Photos>.self, forKey: .data))
            case "mirror": .mirror(try values.decodeIfPresent(Mirror.self, forKey: .data))
            case "transfer": .transfer(try values.decode(Transfer.self, forKey: .data))
            case "receiver": .receiver(try values.decode(ReceiverState.self, forKey: .data))
            case "permissions":
                .permissions(try values.decode(PermissionsChange.self, forKey: .data).permissions)
            case "text_input": .textInput(try values.decode(TextInput.self, forKey: .data))
            case "assist": .assist(try values.decode(AssistAvailability.self, forKey: .data))
            case "revoked":
                .revoked(reason: try values.decodeIfPresent(RevokedChange.self, forKey: .data)?.reason)
            default: .other(name)
            }
    }

    private struct PermissionsChange: Decodable {
        var permissions: Permissions
    }

    private struct RevokedChange: Decodable {
        var reason: String?
    }
}

/// `request`: a question at the TV was asked (`pending`, with the request) or answered (without it).
public struct RequestChange: Codable, Sendable, Equatable {
    public var requestID: String
    public var state: String
    public var request: CastRequest?

    enum CodingKeys: String, CodingKey {
        case requestID = "request_id"
        case state, request
    }
}

/// `command`: what became of one of this device's casts.
public struct CommandChange: Codable, Sendable, Equatable {
    public var commandID: String
    public var status: CastStatus
    public var itemID: String?
    public var detail: CastDetail?

    public init(commandID: String, status: CastStatus, itemID: String? = nil, detail: CastDetail? = nil) {
        self.commandID = commandID
        self.status = status
        self.itemID = itemID
        self.detail = detail
    }

    enum CodingKeys: String, CodingKey {
        case commandID = "command_id"
        case status
        case itemID = "item_id"
        case detail
    }
}

/// The TV's side of a mirror's signalling. Version 1 of this app mirrors nothing and ignores it.
public struct MirrorSignal: Codable, Sendable, Equatable {
    public var mirrorID: String
    public var sdp: [String: JSONValue]?
    public var candidate: [String: JSONValue]?
    public var problem: Problem?

    enum CodingKeys: String, CodingKey {
        case mirrorID = "mirror_id"
        case sdp, candidate, problem
    }
}
