import CouchloomContract
import CouchloomTestSupport
import Foundation
import Testing

@testable import CouchloomProtocol

/// Every fixture of the contract against the model that reads it.
@Suite struct FixtureTests {
    /// Fixtures of what this app never reads: the TV app's own socket and the routes for setting the TV up.
    static let notForThisApp: Set<String> = [
        "responses/airplay-log.json", "responses/browser-check.json", "responses/browser-config.json",
        "responses/browser.json", "responses/connection-import-failed.json", "responses/connection-imported.json",
        "responses/device-settings.json", "responses/update-state.json", "responses/update-status.json",
    ]

    static let all: [String] = {
        let root = ContractFiles.url("fixtures")
        let files = FileManager.default.enumerator(atPath: root.path)?.compactMap { $0 as? String } ?? []
        // The voice messages belong to CouchloomVoice, the shared links to LinkTests.
        return files.filter { $0.hasSuffix(".json") && !$0.hasPrefix("voice/") && !$0.hasPrefix("share/") }.sorted()
    }()

    private static func check<Value: Codable & Equatable>(_ type: Value.Type, _ json: JSON) throws {
        let value = try WireJSON.decode(type, from: json.data)
        #expect(try WireJSON.decode(type, from: extended(json).data) == value, "a key from a newer TV changes nothing")
        #expect(try WireJSON.decode(type, from: WireJSON.encode(value)) == value, "it survives being written")
    }

    private static func checkEvent(_ json: JSON) throws {
        let value = try WireJSON.decode(EventMessage.self, from: json.data)
        #expect(try WireJSON.decode(EventMessage.self, from: extended(json).data) == value)
        if case .other = value { Issue.record("a known message is not recognised") }
    }

    /// An unknown key in every object, except where any key is data.
    private static func extended(_ json: JSON) -> JSON {
        switch json {
        case .array(let items): .array(items.map(extended))
        case .object(let values):
            .object(
                Dictionary(
                    uniqueKeysWithValues: values.map { key, value in
                        (key, ["ref", "defaults", "sdp"].contains(key) ? value : extended(value))
                    }
                ).merging(["added_later": ["a": [1, nil]]]) { $1 })
        default: json
        }
    }

    @Test(arguments: all) func decodes(_ path: String) throws {
        let whole = try JSON(parsing: ContractFixtures.data(path))
        guard let schema = whole["_schema"].string else {
            // The snapshots of the TV itself and of a guest.
            #expect(whole["type"] == "snapshot")
            return try Self.check(Snapshot.self, whole)
        }
        let value = whole["value"]
        switch schema {
        case "info": try Self.check(ReceiverInfo.self, value)
        case "snapshot":
            try Self.check(Snapshot.self, value)
            try Self.checkEvent(value)
        case "event", "mirror_signal_out": try Self.checkEvent(value)
        case "command_result": try Self.check(CommandResult.self, value)
        case "resolved": try Self.check(Resolved.self, value)
        case "history": try Self.check(History.self, value)
        case "immich_album": try Self.check(ImmichAlbum.self, value)
        case "immich_albums": try Self.check(ImmichAlbums.self, value)
        case "players": try Self.check(Players.self, value)
        case "mirror_started": try Self.check(MirrorStarted.self, value)
        case "mirror_start": try Self.check(MirrorStart.self, value)
        case "mirror_stats": try Self.check(MirrorStats.self, value)
        case "assist_status": try Self.check(AssistStatus.self, value)
        case "airplay_health": try Self.check(AirPlayHealth.self, value)
        case "stale_revision": try Self.check(ErrorBody.self, value)
        default: #expect(Self.notForThisApp.contains(path), "\(path) (\(schema)) is read by nothing")
        }
    }

    @Test func everyExceptionExists() {
        #expect(Self.all.count > 50)
        #expect(Self.notForThisApp.isSubset(of: Self.all))
    }

    private func value<Value: Decodable>(_ type: Value.Type, _ path: String) throws -> Value {
        try WireJSON.decode(type, from: ContractFixtures.value(path))
    }

    // MARK: What the values say

    @Test func info() throws {
        let info = try value(ReceiverInfo.self, "responses/info.json")
        #expect(info.protocolVersion == 1 && info.name == "Living Room TV" && !info.pairingOpen)
        #expect(info.tvID == "5a1e7c1e-0000-4000-8000-00000000c457")
        #expect(info.pin.prefix == "q3Vt8bW1fixtureZ")
        #expect(info.capabilities?.mirror?.videoCodecs == ["VP8", "H264"])
        #expect(!info.offersAssist)
        #expect(try value(ReceiverInfo.self, "responses/info-assist.json").offersAssist)
    }

    @Test func aNewerAssistantIsNotOffered() throws {
        var info = JSON.fixture("responses/info-assist.json")
        info["capabilities"]["assist"]["protocol"] = 2
        #expect(try !WireJSON.decode(ReceiverInfo.self, from: info.data).offersAssist)
    }

    @Test func snapshot() throws {
        let snapshot = try value(Snapshot.self, "responses/snapshot-device.json")
        let playing = try #require(snapshot.nowPlaying?.value)
        #expect(playing.status == .playing && playing.player.name == "VacuumTube")
        #expect(playing.media.type == .youtubeVideo && playing.media.ref["video_id"] == .string("ALPINELIGHT"))
        #expect(playing.can(.seek) && !playing.can(.next))
        #expect(playing.volume?.mode == .absolute && playing.volume?.level == 0.36)
        let item = try #require(snapshot.queue.items.first?.value)
        #expect(item.may(.move) && item.may(.remove) && !item.may(.retry))
        #expect(snapshot.queue.revision == 26)
        #expect(snapshot.you.permissions.interrupt == .ask && snapshot.you.permissions.remote)
        #expect(!snapshot.you.permissions.assistUse, "a permission that is not named is not given")
        #expect(snapshot.textInput == TextInput(focused: true, authorized: true, label: nil))
        #expect(snapshot.assist == nil)
        let assist = try value(Snapshot.self, "responses/snapshot-device-assist.json")
        #expect(assist.assist == AssistAvailability(available: true, reason: nil))
        #expect(assist.you.permissions.assistUse)
    }

    @Test func whatIsPrivateStaysHidden() throws {
        var json = JSON.fixture("responses/snapshot-device.json")
        json["now_playing"] = ["private": true]
        json["queue"]["items"] = [["private": true, "item_id": nil]]
        json["photos"] = ["private": true]
        let snapshot = try WireJSON.decode(Snapshot.self, from: json.data)
        #expect(snapshot.nowPlaying == .hidden && snapshot.photos == .hidden)
        #expect(snapshot.queue.items == [.hidden])
        #expect(snapshot.nowPlaying?.value == nil)
        #expect(try WireJSON.decode(Snapshot.self, from: WireJSON.encode(snapshot)) == snapshot)
    }

    @Test func casts() throws {
        let partial = try value(CommandResult.self, "responses/command-partial.json")
        #expect(partial.status == .playing && partial.detail?.partial?.canShow == true)
        let shown = try value(CommandResult.self, "responses/command-shown.json")
        #expect(shown.status == .ready && shown.detail?.shown == .search && shown.detail?.phase == .shown)
        #expect(!CastStatus.playing.isTerminal && CastStatus.expired.isTerminal)
    }

    @Test func previews() throws {
        let choices = try value(Resolved.self, "responses/resolve-choices.json")
        #expect(choices.candidates.count > 1 && choices.problem?.code == .noMatch)
        let search = try value(Resolved.self, "responses/resolve-music-search.json").candidates[0]
        #expect(search.media.isSearch && search.media.label == "June Vale Violet Hour")
        #expect(search.players[0].isUsable && search.players[0].isDefault)
        let blocked = try value(Resolved.self, "responses/resolve-uncontrollable.json")
        #expect(blocked.candidates[0].players[0].availability == .uncontrollable)
        #expect(!blocked.candidates[0].players[0].isUsable)
        #expect(blocked.problem?.alternatives == [.choosePlayer])
        let plain = try value(Resolved.self, "responses/resolve.json").candidates[0]
        #expect(plain.startTime == 734 && plain.actions == [.ask, .queue] && plain.media.label == "Alpine Light")
    }

    @Test func aStaleQueueComesWithTheLatest() throws {
        let body = try value(ErrorBody.self, "responses/stale-revision.json")
        #expect(body.error.code == .staleRevision && body.queue?.items.count == 1 && body.revision == 26)
    }

    @Test func assistant() throws {
        let status = try value(AssistStatus.self, "responses/assist-status-unavailable.json")
        #expect(!status.available && status.reason == .notInstalled && status.sources.isEmpty)
        #expect(status.limits.textCharacters == 500 && status.audio.sampleRate == 16000)
        #expect(try value(AssistStatus.self, "responses/assist-status-not-allowed.json").allowed.use == false)
    }
}
