import Foundation

/// What the receiver takes in a request body (`couchloom_protocol/schemas.py`): it refuses a key it does
/// not know, so a client that sends one is found out here and not on a TV.
struct RequestRules: Sendable {
    typealias Check = @Sendable (JSON) -> Bool

    var required: [String: Check] = [:]
    var optional: [String: Check] = [:]

    /// What is wrong with `body`, or nil.
    func problem(with body: JSON) -> String? {
        guard case .object(let values) = body else { return "$: must be an object" }
        for (key, check) in required.sorted(by: { $0.key < $1.key }) {
            guard let value = values[key] else { return "$.\(key): is required" }
            guard check(value) else { return "$.\(key): is not valid" }
        }
        for (key, check) in optional.sorted(by: { $0.key < $1.key }) {
            if let value = values[key], !check(value) { return "$.\(key): is not valid" }
        }
        let unknown = values.keys.filter { required[$0] == nil && optional[$0] == nil }.sorted()
        return unknown.isEmpty ? nil : "$: unknown keys: \(unknown.joined(separator: ", "))"
    }

    // MARK: Checks

    static func text(_ length: ClosedRange<Int>, _ pattern: String? = nil) -> Check {
        { value in
            guard let text = value.string, length.contains(text.unicodeScalars.count),
                !text.unicodeScalars.contains(where: { $0.properties.generalCategory == .control })
            else { return false }
            return pattern.map { text.range(of: "^\($0)$", options: .regularExpression) != nil } ?? true
        }
    }

    static func one(of names: String...) -> Check { { names.contains($0.string ?? "") } }
    static func integer(_ range: ClosedRange<Int>) -> Check { { $0.int.map(range.contains) ?? false } }
    static func number(_ range: ClosedRange<Double>) -> Check { { $0.number.map(range.contains) ?? false } }
    static let flag: Check = { $0.bool != nil }
    static func maybe(_ check: @escaping Check) -> Check { { $0 == .null || check($0) } }
    static func object(_ rules: RequestRules) -> Check { { rules.problem(with: $0) == nil } }

    static let id = text(1...128, "[A-Za-z0-9_.:-]+")
    static let commandID = text(8...64, "[A-Za-z0-9_-]+")
    static let mediaType = one(
        of: "youtube_video", "youtube_playlist", "youtube_live", "movie", "series", "episode", "music_track",
        "music_album", "music_playlist", "music_search", "immich_assets", "immich_album", "file", "stream",
        "webpage", "mirror")

    // MARK: Bodies

    static let nothing = RequestRules()

    static let pairStart = RequestRules(
        required: [
            "device_name": text(1...64), "platform": one(of: "android", "ios", "web"),
            "client_nonce": text(16...64, "[A-Za-z0-9_-]+"),
        ],
        optional: ["code": text(1...32), "offer": text(16...128, "[A-Za-z0-9_-]+")])

    static let resolve = RequestRules(required: [
        "input": { input in
            let rules: RequestRules? =
                switch input["kind"].string {
                case "url": RequestRules(required: ["kind": flagless, "url": text(1...2048)])
                case "transfer": RequestRules(required: ["kind": flagless, "transfer_id": id])
                case "history": RequestRules(required: ["kind": flagless, "history_id": id])
                case "immich":
                    RequestRules(
                        required: [
                            "kind": flagless, "asset_ids": { $0.array.count <= 500 && $0.array.allSatisfy(id) },
                        ],
                        optional: [
                            "album_id": maybe(id), "start_index": maybe(integer(0...100_000)), "live": flag,
                        ])
                default: nil
                }
            return rules.map { $0.problem(with: input) == nil } ?? false
        }
    ])
    private static let flagless: Check = { $0.string != nil }

    static let command = RequestRules(
        required: [
            "command_id": commandID, "tv_id": id, "preview_id": id, "action": one(of: "play_now", "ask", "queue"),
        ],
        optional: [
            "candidate": maybe(integer(0...50)), "player": maybe(id), "start_time": maybe(number(0...1e7)),
            "remember_player": flag, "private": flag,
        ])

    static let queueMove = RequestRules(
        required: ["item_id": id, "base_revision": integer(0...Int.max), "before": maybe(id)])

    static let control = RequestRules(
        required: [
            "command_id": commandID, "item_id": id,
            "action": one(
                of: "play", "pause", "stop", "seek", "seek_by", "next", "previous", "volume_set", "volume_up",
                "volume_down", "mute", "unmute", "captions", "shuffle", "repeat"),
        ],
        optional: ["value": maybe(number(-1e7...1e7))])

    static let remote = RequestRules(
        required: ["key": one(of: "up", "down", "left", "right", "ok", "back", "home")])
    static let remoteText = RequestRules(required: ["text": text(0...256)])
    static let remotePower = RequestRules(required: ["on": flag])
    static let privateSession = RequestRules(required: ["private": flag])

    static let photosControl = RequestRules(
        required: ["action": one(of: "next", "previous", "goto", "play", "pause", "options")],
        optional: [
            "index": integer(0...100_000),
            "options": object(
                RequestRules(optional: [
                    "duration": integer(2...600), "transition": one(of: "crossfade", "slide", "none"), "loop": flag,
                    "fit": one(of: "fit", "fill"), "live": flag,
                ])),
        ])

    static let transferCreate = RequestRules(
        required: ["name": text(1...255), "size": integer(1...(1 << 42))],
        optional: ["mime": maybe(text(1...128, #"[\w.+-]+/[\w.+-]+"#))])

    static let mirrorStart = RequestRules(
        required: ["command_id": commandID],
        optional: ["audio": flag, "profile": text(0...32), "sound_ahead": number(-0.5...0.5)])
}
