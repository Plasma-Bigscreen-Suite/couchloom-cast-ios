import CouchloomClient
import CouchloomCore
import CouchloomProtocol
import CouchloomTestSupport
import CouchloomTransport
import Foundation
import Testing

/// Every route against a TV that checks what it gets.
@Suite struct RouteTests {
    private func paired(_ body: (Pair, FakeReceiver, HTTPReceiverClient) async throws -> Void) async throws {
        let pair = try await Pair()
        defer { pair.stop() }
        try await body(pair, pair.tv, pair.client)
    }

    @Test func infoAndState() async throws {
        try await paired { _, tv, client in
            let info = try await client.info()
            #expect(info.tvID == tv.tvID && info.pin == tv.pin && info.pairingOpen)
            let snapshot = try await client.snapshot()
            #expect(snapshot.tv.id == tv.tvID && snapshot.revision == 26)
            #expect(tv.requests == ["GET /info", "GET /state"])
        }
    }

    @Test func session() async throws {
        try await paired { _, tv, client in
            try await client.setPrivateSession(true)
            #expect(try await client.snapshot().you.privateSession)
            try await client.signOut()
            #expect(await failure { () throws(ReceiverError) in try await client.snapshot() }?.isRevoked == true)
            #expect(tv.count(of: "DELETE /session") == 1)
        }
    }

    @Test func casting() async throws {
        try await paired { pair, tv, client in
            tv.permit(["interrupt": "play_now"])
            let command = try await pair.cast()
            #expect(
                tv.bodies(of: "POST /resolve") == [
                    ["input": ["kind": "url", "url": "https://youtu.be/ALPINELIGHT?t=734"]]
                ])
            let result = try await client.send(command)
            #expect(result.status == .playing && result.commandID == command.commandID)
            #expect(try await client.send(command) == result, "the same id has the same outcome")
            #expect(tv.commandIDs == [command.commandID])
            #expect(try await client.command(id: command.commandID).status == .playing)
            #expect(try await client.showCommand(id: command.commandID).status == .playing)
            let late = await failure { () throws(ReceiverError) in try await client.cancelCommand(id: command.commandID)
            }
            #expect(late?.code == .conflict && late?.refusal?.command?.status == .playing)
            #expect(tv.snapshot["now_playing"]["command_id"].string == command.commandID)
        }
    }

    @Test func askingAndWaiting() async throws {
        try await paired { pair, tv, client in
            let asked = try await pair.cast()
            #expect(try await client.send(asked).status == .awaitingApproval)
            #expect(try await client.snapshot().requests.map(\.commandID) == [asked.commandID])
            #expect(try await client.moveCommandToQueue(id: asked.commandID).status == .queued)
            let queue = try await client.snapshot().queue
            #expect(queue.items.last?.value?.commandID == asked.commandID)
            #expect(try await client.cancelCommand(id: asked.commandID).status == .canceled)
            let another = try await pair.cast(.ask)
            _ = try await client.send(another)
            #expect(try await client.cancelCommand(id: another.commandID).status == .canceled)
            #expect(try await client.snapshot().requests.isEmpty)
        }
    }

    @Test func queue() async throws {
        try await paired { pair, tv, client in
            _ = try await client.send(try await pair.cast(.queue))
            var queue = try await client.snapshot().queue
            let ids = queue.items.compactMap { $0.value?.itemID }
            #expect(ids.count == 2)
            queue = try await client.moveQueueItem(
                id: ids[1], before: ids[0], baseRevision: try #require(queue.revision))
            #expect(queue.items.compactMap { $0.value?.itemID } == ids.reversed())
            queue = try await client.moveQueueItem(id: ids[1], before: nil, baseRevision: try #require(queue.revision))
            #expect(queue.items.compactMap { $0.value?.itemID } == ids)

            let old = try #require(queue.revision)
            tv.setQueue(tv.snapshot["queue"]["items"].array.reversed(), quietly: true)
            let stale = await failure { () throws(ReceiverError) in
                try await client.moveQueueItem(id: ids[0], before: nil, baseRevision: old)
            }
            #expect(stale?.code == .staleRevision)
            #expect(stale?.latestQueue?.items.compactMap { $0.value?.itemID } == ids.reversed())

            #expect(try await client.retryQueueItem(id: ids[0]).items.count == 2)
            #expect(try await client.removeQueueItem(id: ids[0]).items.count == 1)
            #expect(try await client.skipQueue().items.isEmpty)
            #expect(try await client.snapshot().nowPlaying?.value?.itemID == ids[1])
            #expect(try await client.clearQueue().items.isEmpty)
        }
    }

    @Test func control() async throws {
        try await paired { _, tv, client in
            let item = try #require(try await client.snapshot().nowPlaying?.value?.itemID)
            try await client.control(.pause, itemID: item)
            try await client.control(.seekBy(-10), itemID: item)
            try await client.control(.setVolume(0.5), itemID: item)
            let playing = try #require(try await client.snapshot().nowPlaying?.value)
            #expect(playing.status == .paused && playing.position == 724 && playing.volume?.level == 0.5)
            #expect(
                await failure { () throws(ReceiverError) in try await client.control(.next, itemID: item) }?.code
                    == .unsupported)
            #expect(
                await failure { () throws(ReceiverError) in try await client.control(.play, itemID: "i-old") }?.code
                    == .conflict)
            let ids = Set(tv.bodies(of: "POST /control").compactMap { $0["command_id"].string })
            #expect(ids.count == 5, "each press is its own")
        }
    }

    @Test func remote() async throws {
        try await paired { _, tv, client in
            for key in RemoteKey.allCases { try await client.press(key) }
            try await client.type("Hello")
            try await client.setPower(on: false)
            #expect(
                await failure { () throws(ReceiverError) in try await client.setPower(on: true) }?.code == .forbidden)
            tv.set("text_input", to: ["focused": false, "authorized": false, "label": nil])
            #expect(await failure { () throws(ReceiverError) in try await client.type("x") }?.code == .conflict)
            #expect(tv.count(of: "POST /remote") == 7)
        }
    }

    @Test func photos() async throws {
        try await paired { _, tv, client in
            #expect(try await client.immichAlbums().map(\.id) == ["al-italian-summer", "al-red-bicycle"])
            let album = try await client.immichAlbum(id: "al-italian-summer")
            let thumb = try #require(album.items.first?.thumb)
            #expect(try await !client.artwork(path: thumb).isEmpty)
            #expect(
                await failure { () throws(ReceiverError) in try await client.controlPhotos(.next) }?.code == .conflict)
            tv.showPhotos()
            #expect(try await client.controlPhotos(.previous).index == 3)
            #expect(try await client.controlPhotos(.go(to: 1)).index == 1)
            #expect(try await !client.controlPhotos(.pause).playing)
            let options = try await client.controlPhotos(.options(PhotoOptionsChange(duration: 20, fit: "fill")))
                .options
            #expect(options.duration == 20 && options.fit == "fill" && options.loop)
        }
    }

    @Test(arguments: [
        "https://evil.example/x", "/api/v1/state", "/api/v1/art/", "/api/v1/art/../state", "/api/v1/art/a/b",
        "/api/v1/art/a?b",
    ])
    func onlyTheTVsOwnPicturesAreLoaded(_ path: String) async throws {
        try await paired { _, tv, client in
            #expect(
                await failure { () throws(ReceiverError) in try await client.artwork(path: path) }?.code == .notFound)
            #expect(tv.requests.isEmpty)
        }
    }

    @Test func mirroring() async throws {
        try await paired { _, _, client in
            let start = MirrorStart(commandID: CastCommand.newID(), audio: true)
            let mirror = try await client.startMirror(start)
            #expect(mirror.audio == true)
            #expect(try await client.startMirror(start) == mirror)
            #expect(try await client.mirrorStats(id: mirror.mirrorID).video.codec == "H264")
            try await client.stopMirror(id: mirror.mirrorID)
            #expect(
                await failure { () throws(ReceiverError) in try await client.stopMirror(id: mirror.mirrorID) }?.code
                    == .notFound)
        }
    }

    @Test func history() async throws {
        try await paired { _, tv, client in
            let row = try #require(try await client.history().items.first)
            _ = try await client.resolve(.history(id: row.historyID))
            try await client.deleteHistoryRow(id: row.historyID)
            #expect(try await client.history().items.isEmpty)
            try await client.clearHistory()
            #expect(tv.count(of: "DELETE /history") == 1 && tv.count(of: "DELETE /history/*") == 1)
        }
    }

    @Test func playersAndTheAssistant() async throws {
        try await paired { _, tv, client in
            let players = try await client.players(for: nil).players
            #expect(players.count > 3)
            #expect(try await client.players(for: .movie).players.map(\.id) == ["stremio"])
            #expect(tv.queries(of: "GET /players") == ["", "type=movie"])
            #expect(await failure { () throws(ReceiverError) in try await client.assistStatus() }?.code == .notFound)
            tv.offerAssist(allowed: false)
            #expect(try await client.info().offersAssist)
            #expect(try await !client.assistStatus().allowed.use)
        }
    }

    @Test func otherWaysToResolve() async throws {
        try await paired { _, tv, client in
            tv.resolve(to: "resolve-choices.json")
            #expect(try await client.resolve(.immich(albumID: "al-1", assetIDs: [], live: true)).ambiguous)
            _ = try await client.resolve(.transfer(id: "t-1"))
            #expect(tv.bodies(of: "POST /resolve").map { $0["input"]["kind"] } == ["immich", "transfer"])
        }
    }

    @Test func aCastThatNothingCanOpen() async throws {
        try await paired { pair, tv, client in
            tv.permit(["interrupt": "play_now"])
            tv.resolve(to: "resolve-uncontrollable.json")
            let command = try await pair.cast()
            let error = await failure { () throws(ReceiverError) in try await client.send(command) }
            #expect(error?.code == .unavailable && error?.refusal?.problem?.code == .playerUnreachable)
            tv.permit(["interrupt": "block"])
            #expect(await failure { () throws(ReceiverError) in try await client.send(command) }?.code == .forbidden)
        }
    }

    @Test func anIDCannotLeaveItsPlaceInThePath() async throws {
        try await paired { _, tv, client in
            _ = await failure { () throws(ReceiverError) in try await client.command(id: "../state?x#y") }
            #expect(tv.requests == ["GET /commands/..%2Fstate%3Fx%23y"])
        }
    }
}
