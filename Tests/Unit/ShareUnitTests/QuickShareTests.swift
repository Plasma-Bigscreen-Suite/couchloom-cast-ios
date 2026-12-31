import CouchloomCore
import CouchloomProtocol
import CouchloomTestSupport
import Foundation
import Testing

@testable import CouchloomShare

private func tv(_ id: String, usable: Bool = true) -> PairedTV {
    PairedTV(
        id: id, name: id, endpoint: ReceiverEndpoint(host: "192.0.2.7"), pin: TestIdentity.tvA.pin, deviceID: "device",
        revoked: !usable)
}

/// Which TV, and whether the TV's answer may be sent without asking.
@Suite struct QuickShareTests {
    private let living = tv("living")
    private let bedroom = tv("bedroom")
    private let removed = tv("removed", usable: false)

    private func resolved(_ name: String, _ change: (inout JSON) -> Void = { _ in }) throws -> Resolved {
        var json = JSON.fixture("responses/\(name).json")
        change(&json)
        return try JSONDecoder().decode(Resolved.self, from: json.data)
    }

    /// The one match, with other players.
    private func matched(_ players: JSON...) throws -> Resolved {
        try resolved("resolve-matched") {
            $0["candidates"] = [$0["candidates"][0].merging(["players": .array(players)])]
        }
    }

    private func you(_ interrupt: String, role: String = "device") throws -> You {
        let json = JSON.fixture("responses/snapshot-device.json")["you"]
        let permissions = json["permissions"].merging(["interrupt": .string(interrupt)])
        return try JSONDecoder().decode(
            You.self, from: json.merging(["role": .string(role), "permissions": permissions]).data)
    }

    @Test func theOnlyTVOrTheDefaultOne() {
        #expect(QuickShare.target([], defaultID: nil) == .noTV)
        #expect(QuickShare.target([living], defaultID: nil) == .tv(living))
        #expect(QuickShare.target([living, bedroom], defaultID: nil) == .choose)
        #expect(QuickShare.target([living, bedroom], defaultID: "bedroom") == .tv(bedroom))
    }

    @Test func aNamedTVIsNeverReplacedByAnother() {
        #expect(QuickShare.target([living, bedroom], defaultID: "gone") == .choose)
        #expect(QuickShare.target([living], defaultID: "gone") == .choose)
        #expect(QuickShare.target([living, removed], defaultID: "removed") == .needsPairing(removed))
        #expect(QuickShare.target([removed], defaultID: nil) == .needsPairing(removed))
        var changed = living
        changed.identityChanged = true
        #expect(QuickShare.target(changed) == .needsPairing(changed))
    }

    @Test func oneMatchIsSentWithItsDefaultPlayer() throws {
        let one = try resolved("resolve-matched")
        #expect(QuickShare.decide(one, you: try you("play_now")) == .send(.playNow, player: "stremio"))
        #expect(QuickShare.decide(try resolved("resolve"), you: try you("ask")) == .send(.ask, player: "vacuumtube"))
        #expect(
            QuickShare.decide(try resolved("resolve"), you: try you("play_now")) == .send(.ask, player: "vacuumtube"))
    }

    @Test func whateverHasAChoiceIsNot() throws {
        let device = try you("play_now")
        for name in ["resolve-unconfirmed", "resolve-choices"] {
            #expect(QuickShare.decide(try resolved(name), you: device) == .preview, "\(name)")
        }
        let one = try resolved("resolve-matched")
        let two = try resolved("resolve-matched") { $0["candidates"] = [$0["candidates"][0], $0["candidates"][0]] }
        #expect(QuickShare.decide(two, you: device) == .preview)
        #expect(QuickShare.decide(one, you: try you("play_now", role: "guest")) == .preview)
        #expect(QuickShare.decide(one, you: nil) == .preview)
        #expect(QuickShare.decide(one, you: try you("ask")) == .preview, "this one cannot be asked for")
        #expect(QuickShare.decide(try resolved("resolve"), you: try you("queue_only")) == .preview)
        #expect(QuickShare.decide(try matched(), you: device) == .preview)
        #expect(
            QuickShare.decide(
                try matched(["id": "stremio", "name": "Stremio TV", "verified": true, "default": false]), you: device)
                == .preview)
    }

    @Test func aSearchInFrontOfOtherMatchesIsSent() throws {
        let device = try you("play_now")
        #expect(
            QuickShare.decide(try resolved("resolve-music-search"), you: device) == .send(.playNow, player: "couchside")
        )
        let doubted = try resolved("resolve-music-search") { $0["ambiguous"] = true }
        #expect(QuickShare.decide(doubted, you: device) == .preview)
        let behind = try resolved("resolve-music-search") {
            $0["candidates"] = .array($0["candidates"].array.reversed())
        }
        #expect(QuickShare.decide(behind, you: device) == .preview)
    }

    @Test func aTVThatCannotOpenItSaysWhy() throws {
        let device = try you("play_now")
        let none = try resolved("resolve-matched") { $0["candidates"] = [] }
        #expect(QuickShare.decide(none, you: device) == .blocked("This TV can’t open that link."))
        for message in ["Music Assistant is not connected.", ""] {
            let problem = try resolved("resolve-matched") {
                $0["preview_id"] = nil
                $0["problem"] = ["code": "provider_unavailable", "message": .string(message)]
            }
            #expect(
                QuickShare.decide(problem, you: device)
                    == .blocked(message.isEmpty ? "This TV can’t open that link." : message))
        }
        #expect(
            QuickShare.decide(try resolved("resolve-uncontrollable"), you: device)
                == .blocked("Stremio TV is installed but cannot be controlled; its control hook is missing"))
    }

    @Test func aPlayerThatCannotBeUsed() throws {
        let device = try you("play_now")
        func player(_ name: String, _ availability: String, isDefault: Bool = false) -> JSON {
            [
                "id": .string(name), "name": .string(name), "verified": true, "default": .bool(isDefault),
                "availability": .string(availability),
            ]
        }
        let kodi = player("Kodi", "missing")
        let stremio = player("Stremio TV", "uncontrollable", isDefault: true)
        #expect(QuickShare.decide(try matched(kodi), you: device) == .blocked("Kodi isn’t installed on this TV."))
        #expect(
            QuickShare.decide(try matched(kodi, stremio), you: device)
                == .blocked("Stremio TV is installed but cannot be controlled."))
        #expect(
            QuickShare.decide(try matched(player("Kodi", "unreachable")), you: device)
                == .blocked("Kodi isn’t answering right now."))
        #expect(QuickShare.decide(try matched(stremio, player("Browser", "ready")), you: device) == .preview)
    }

    @Test func whatCanStillBeTakenBack() {
        #expect([.awaitingApproval, .queued, .opening].allSatisfy(QuickShare.canCancel))
        #expect(![.playing, .ready, .ended].contains(where: QuickShare.canCancel))
    }

    @Test func names() throws {
        #expect(QuickShare.title(try resolved("resolve-matched").candidates[0].media) == "Alpine Light (2025)")
        #expect(QuickShare.title(try resolved("resolve").candidates[0].media) == "Alpine Light")
        #expect(QuickShare.title(Media(type: .movie, title: "Alpine Light")) == "Alpine Light")
        #expect(
            QuickShare.title(Media(type: .musicTrack, title: "Alpine Light", subtitle: "2025 · Single"))
                == "Alpine Light")
        let found = try resolved("resolve-music-search").candidates.map(\.media)
        #expect(QuickShare.title(found[0]) == "June Vale Violet Hour")
        #expect(QuickShare.source(found[0], player: "Couchside") == "Search in Couchside  ·  Spotify")
        #expect(QuickShare.source(Media(type: .musicSearch), player: nil) == "Search")
        #expect(QuickShare.source(found[1], player: "Couchside") == "Apple Music")
    }
}
