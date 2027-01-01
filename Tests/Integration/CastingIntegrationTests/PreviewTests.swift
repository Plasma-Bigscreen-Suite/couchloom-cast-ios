import CouchloomClient
import CouchloomProtocol
import CouchloomTestSupport
import Foundation
import Testing

@testable import CouchloomFeatures

/// What the TV can do with something, before anything is sent.
@MainActor @Suite(.serialized) struct PreviewTests {
    @Test func aLinkIsShownAndNothingIsSent() async throws {
        try await withPhone { tv, phone in
            let model = try await phone.preview()
            guard case .ready(let candidate) = model.step else { return #expect(Bool(false), "\(model.step)") }
            #expect(candidate.media.title == "Alpine Light")
            #expect(model.player?.name == "VacuumTube")
            #expect(model.primary == .ask)
            #expect(model.canQueue)
            #expect(model.others.isEmpty && model.openMatches == nil)
            model.check()
            #expect(tv.count(of: "POST /resolve") == 1)
            #expect(tv.bodies(of: "POST /resolve")[0]["input"]["url"] == "https://youtu.be/ALPINELIGHT")
            #expect(tv.count(of: "POST /commands") == 0)
        }
    }

    @Test func whatThisPhoneMayDoDecidesTheButtons() async throws {
        try await withPhone { tv, phone in
            tv.resolve(to: "resolve-matched.json")
            tv.permit(["interrupt": "queue_only"])
            let model = try await phone.preview()
            try await eventually { model.primary == nil }
            #expect(model.canQueue && !model.canRemember)
            tv.permit(["interrupt": "block"])
            try await eventually { !model.canQueue }
            tv.permit(["interrupt": "play_now"])
            try await eventually { model.primary == .playNow }
            #expect(model.canRemember)
        }
    }

    @Test func aProblemWithoutChoicesBlocks() async throws {
        try await withPhone { tv, phone in
            var answer = JSON.fixture("responses/resolve-choices.json")
            answer["candidates"] = []
            tv.resolve(to: answer)
            let step1 = try await phone.preview().step
            #expect(step1 == .blocked("Stremio TV has no exact match for Alpine Light (2025)"))
            answer["problem"] = nil
            tv.resolve(to: answer)
            let step2 = try await phone.preview().step
            #expect(step2 == .blocked(nil))
        }
    }

    @Test func aProblemWithChoicesAsksThePerson() async throws {
        try await withPhone { tv, phone in
            tv.permit(["interrupt": "play_now"])
            tv.resolve(to: "resolve-choices.json")
            let model = try await phone.preview()
            #expect(model.step == .choices("Stremio TV has no exact match for Alpine Light (2025)"))
            #expect(model.candidates.count == 2)
            #expect(model.others.isEmpty)
            model.send(.playNow)
            #expect(tv.count(of: "POST /commands") == 0)
            model.choose(7)
            model.choose(1)
            guard case .ready(let page) = model.step else { return #expect(Bool(false), "\(model.step)") }
            #expect(page.media.type == .webpage)
            #expect(model.player?.id == "browser")
        }
    }

    /// The TV has to ask anyway, so nothing is chosen for the person; the queue asks nobody.
    @Test func ofSeveralMatchesTheTVAsksWhich() async throws {
        try await withPhone { tv, phone in
            tv.resolve(to: .twoMatches)
            let model = try await phone.preview()
            #expect(model.openMatches == 2)
            #expect(!model.canQueue)
            #expect(model.others.map(\.index) == [0, 1], "also the one that is shown can be chosen")
            model.send(.ask)
            try await eventually { tv.count(of: "POST /commands") == 1 }
            let body = tv.bodies(of: "POST /commands")[0]
            #expect(body["candidate"] == .null)
            #expect(body["player"] == .null)
        }
    }

    @Test func aChosenMatchIsSentAsThat() async throws {
        try await withPhone { tv, phone in
            tv.resolve(to: .twoMatches)
            let model = try await phone.preview()
            model.choose(1)
            #expect(model.openMatches == nil && model.canQueue)
            #expect(model.others.map(\.index) == [0])
            #expect(model.media?.title == "Alpine Light 2")
            model.send(.queue)
            try await eventually { phone.navigator.tab == .queue }
            #expect(tv.bodies(of: "POST /commands")[0]["candidate"] == 1)
        }
    }

    @Test func aSearchOffersWhatElseWasFound() async throws {
        try await withPhone { tv, phone in
            tv.resolve(to: "resolve-music-search.json")
            let model = try await phone.preview()
            #expect(model.others.map(\.candidate.media.source) == ["Apple Music"])
            #expect(model.canQueue)
        }
    }

    @Test func withoutTheTVItCanBeTriedAgain() async throws {
        try await withPhone { tv, phone in
            tv.cut("POST /resolve", times: .max)
            let model = try await phone.preview()
            #expect(model.step == .offline)
            tv.clearFaults()
            model.checkAgain()
            try await eventually { if case .ready = model.step { true } else { false } }
        }
    }

    @Test func aRefusalAndAnAnswerNobodyCanRead() async throws {
        try await withPhone { tv, phone in
            tv.refuse("POST /resolve", "unsupported", message: "Not here")
            let step3 = try await phone.preview().step
            #expect(step3 == .blocked("The current player doesn’t support that."))
            tv.clearFaults()
            tv.answer("POST /resolve", body: Data("?".utf8))
            let step4 = try await phone.preview().step
            #expect(step4 == .blocked("The TV’s answer couldn’t be read."))
        }
    }

    // MARK: Open with

    @Test func anotherAppAndTheStartAreSentAlong() async throws {
        try await withPhone { tv, phone in
            tv.permit(["interrupt": "play_now"])
            tv.resolve(
                to: .resolved {
                    let player = $0["candidates"][0]["players"][0]
                    let other = player.merging(["id": "browser", "name": "Web browser", "default": false])
                    var candidate = $0["candidates"][0]
                    candidate["players"] = [player, other]
                    candidate["actions"] = ["play_now", "queue"]
                    $0["candidates"] = [candidate]
                })
            let model = try await phone.preview()
            try await eventually { model.canRemember }
            guard case .ready(let candidate) = model.step else { return #expect(Bool(false)) }
            model.use(candidate.players[1], remember: true)
            #expect(model.remembersPlayer)
            model.usesStartTime = false
            model.send(.playNow)
            try await eventually { tv.count(of: "POST /commands") == 1 }
            let body = tv.bodies(of: "POST /commands")[0]
            #expect(body["player"] == "browser")
            #expect(body["remember_player"] == true)
            #expect(body["start_time"] == .null)
            #expect(body["candidate"] == 0)
            #expect(body["private"] == false)
        }
    }

    @Test func aPhoneThatMayNotPlayAtOnceCannotSetTheDefault() async throws {
        try await withPhone { _, phone in
            let model = try await phone.preview()
            guard let player = model.player else { return #expect(Bool(false)) }
            model.use(player, remember: true)
            #expect(!model.remembersPlayer)
        }
    }

    /// The TV decides then: it says itself what is wrong with the app.
    @Test func withNoAppThatWorksTheTVDecides() async throws {
        try await withPhone { tv, phone in
            tv.permit(["interrupt": "play_now"])
            tv.resolve(to: "resolve-uncontrollable.json")
            let model = try await phone.preview()
            try await eventually { model.canRemember }
            model.choose(0)
            #expect(model.player?.isUsable == false)
            model.send(.playNow)
            try await phone.hears("Stremio TV is installed but cannot be controlled; its control hook is missing")
            #expect(tv.bodies(of: "POST /commands")[0]["player"] == .null)
            guard case .ready = model.step else { return #expect(Bool(false), "\(model.step)") }
        }
    }

    // MARK: Which model a screen gets

    @Test func aScreenThatIsMadeAgainGoesOnWithTheSameModel() async throws {
        try await withPhone { _, phone in
            let model = try await phone.preview()
            #expect(PreviewModel.of(model.request, in: phone.context) === model)
            let another = try await phone.preview()
            #expect(another !== model)
            #expect(PreviewModel.of(model.request, in: phone.context) === model, "it is still open under the other")
            phone.navigator.setPath([], of: .home)
            #expect(PreviewModel.of(model.request, in: phone.context) !== model)
        }
    }

    @Test func forAnotherTVItBeginsAgain() async throws {
        let one = try await FakeReceiver.paired()
        let two = FakeReceiver(identity: .tvB)
        two.trust()
        two.changeInfo(["tv_id": "two"])
        try await two.start()
        defer {
            one.stop()
            two.stop()
        }
        let phone = try await Phone(one, two)
        let model = try await phone.preview()
        model.send(.ask)
        try await model.reach(.awaitingApproval)
        await phone.app.select("two")
        #expect(PreviewModel.of(model.request, in: phone.context) !== model)
    }
}
