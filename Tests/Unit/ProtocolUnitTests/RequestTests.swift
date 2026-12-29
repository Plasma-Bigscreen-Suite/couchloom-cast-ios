import CouchloomCore
import CouchloomTestSupport
import Foundation
import Testing

@testable import CouchloomProtocol

/// What is written, key by key: the TV refuses any other.
@Suite struct RequestTests {
    private func json(_ body: some Encodable) throws -> JSON { try JSON(parsing: WireJSON.encode(body)) }

    @Test func pairing() throws {
        let code = try #require(PairingCode("7kq4 mxd2"))
        #expect(
            try json(PairStart(deviceName: "Ada’s iPhone", proof: .code(code), clientNonce: "0123456789abcdef"))
                == [
                    "device_name": "Ada’s iPhone", "platform": "ios", "code": "7KQ4-MXD2",
                    "client_nonce": "0123456789abcdef",
                ])
        #expect(
            try json(PairStart(deviceName: "A", proof: .offer("offer-token"), clientNonce: "0123456789abcdef"))["offer"]
                == "offer-token")
    }

    @Test func resolving() throws {
        #expect(
            try json(ResolveInput.url("https://a.example")) == ["input": ["kind": "url", "url": "https://a.example"]])
        #expect(try json(ResolveInput.transfer(id: "t")) == ["input": ["kind": "transfer", "transfer_id": "t"]])
        #expect(try json(ResolveInput.history(id: "h")) == ["input": ["kind": "history", "history_id": "h"]])
        #expect(
            try json(ResolveInput.immich(albumID: "al", assetIDs: ["a"], startIndex: 2, live: true)) == [
                "input": ["kind": "immich", "album_id": "al", "asset_ids": ["a"], "start_index": 2, "live": true]
            ])
        #expect(
            try json(ResolveInput.immich(albumID: nil, assetIDs: ["a"]))
                == ["input": ["kind": "immich", "asset_ids": ["a"], "live": false]])
    }

    @Test func casting() throws {
        let plain = CastCommand(tvID: "tv", previewID: "pv", action: .playNow)
        #expect(plain.commandID.count == 36 && plain.commandID != CastCommand.newID())
        #expect(
            try json(plain) == [
                "command_id": .string(plain.commandID), "tv_id": "tv", "preview_id": "pv", "candidate": 0,
                "action": "play_now", "start_time": nil, "remember_player": false, "private": false,
            ], "a start time that was taken away is said, or the TV takes the link's")
        let full = CastCommand(
            commandID: "command-1", tvID: "tv", previewID: "pv", candidate: nil, action: .queue, player: "stremio",
            startTime: 7, rememberPlayer: true, isPrivate: true)
        let body = try json(full)
        #expect(body["player"] == "stremio" && body["start_time"] == 7 && body["private"] == true)
        #expect(!body.keys.contains("candidate"))
        #expect(try WireJSON.decode(CastCommand.self, from: WireJSON.encode(full)) == full)
    }

    @Test func theQueue() throws {
        #expect(
            try json(RequestBody.move(itemID: "a", before: "b", baseRevision: 3))
                == ["item_id": "a", "before": "b", "base_revision": 3])
        #expect(
            try json(RequestBody.move(itemID: "a", before: nil, baseRevision: 3))
                == ["item_id": "a", "before": nil, "base_revision": 3])
    }

    @Test(arguments: [
        (PlaybackControl.play, "play", JSON.null), (.pause, "pause", nil), (.stop, "stop", nil),
        (.next, "next", nil), (.previous, "previous", nil), (.seek(12.5), "seek", 12.5), (.seek(-1), "seek", 0),
        (.seekBy(-10), "seek_by", -10), (.setVolume(0.4), "volume_set", 0.4), (.setVolume(3), "volume_set", 1),
        (.volumeUp, "volume_up", nil), (.volumeDown, "volume_down", nil), (.mute, "mute", nil),
        (.unmute, "unmute", nil), (.captions, "captions", nil), (.shuffle, "shuffle", nil), (.repeat, "repeat", nil),
    ])
    func control(_ control: PlaybackControl, _ action: String, _ value: JSON) throws {
        let body = try json(RequestBody.control(control, itemID: "i", commandID: "command-1"))
        #expect(body["action"] == .string(action) && body["value"] == value)
        #expect(body.keys == Set(["command_id", "action", "item_id"] + (value == .null ? [] : ["value"])))
    }

    @Test func theRemote() throws {
        #expect(try RemoteKey.allCases.map { try json(RequestBody.key($0))["key"] }.count == 7)
        #expect(try json(RequestBody.key(.ok)) == ["key": "ok"])
        #expect(try json(RequestBody.text("Ünï")) == ["text": "Ünï"])
        #expect(try json(RequestBody.power(on: false)) == ["on": false])
        #expect(try json(RequestBody.privateSession(true)) == ["private": true])
    }

    @Test func photos() throws {
        #expect(try json(PhotosControl.next) == ["action": "next"])
        #expect(try json(PhotosControl.previous) == ["action": "previous"])
        #expect(try json(PhotosControl.play) == ["action": "play"])
        #expect(try json(PhotosControl.pause) == ["action": "pause"])
        #expect(try json(PhotosControl.go(to: 3)) == ["action": "goto", "index": 3])
        #expect(
            try json(PhotosControl.options(PhotoOptionsChange(duration: 12, loop: false)))
                == ["action": "options", "options": ["duration": 12, "loop": false]])
    }

    @Test func filesAndMirrors() throws {
        #expect(try json(TransferCreate(name: "a.mp4", size: 5, mime: nil)) == ["name": "a.mp4", "size": 5])
        #expect(try json(MirrorStart(commandID: "command-1")) == ["command_id": "command-1"])
        let known = JSON.fixture("requests/mirror-start-sound-ahead.json")
        let full = try json(
            MirrorStart(commandID: "0123456789abcdef", audio: true, profile: "balanced", soundAhead: 0.054))
        #expect(full.without("sound_ahead") == known.without("sound_ahead"))
        let difference = try #require(full["sound_ahead"].number) - #require(known["sound_ahead"].number)
        #expect(abs(difference) < 1e-9)
    }
}
