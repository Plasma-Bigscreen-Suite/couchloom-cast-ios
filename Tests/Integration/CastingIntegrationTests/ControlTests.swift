import CouchloomClient
import CouchloomProtocol
import CouchloomTestSupport
import Foundation
import Testing

@testable import CouchloomFeatures

/// Controlling what is on the TV, and the TV itself.
@MainActor @Suite(.serialized) struct ControlTests {
    // MARK: What plays

    @Test func whatPlaysCanBePausedAndMoved() async throws {
        try await withPhone { tv, phone in
            let playback = Playback(phone.context)
            #expect(playback.item?.media.title == "Alpine Light")
            #expect(playback.isPlaying && !playback.isPrivate)
            #expect(playback.detail == nil)
            #expect(playback.can(.seekBy(10)) && playback.can(.stop) && playback.can(.mute))
            #expect(!playback.can(.next) && !playback.can(.previous) && !playback.can(.shuffle))
            playback.send(playback.toggle)
            try await eventually { playback.toggle == .play }
            playback.send(.play)
            try await eventually { playback.isPlaying }
            playback.send(.seek(100))
            try await eventually { playback.item?.position == 100 }
            playback.stepPosition(forward: true)
            try await eventually { playback.item?.position == 110 }
            playback.stepPosition(forward: false)
            try await eventually { playback.item?.position == 100 }
            #expect(phone.feedback.allSatisfy { $0 == .press })
        }
    }

    @Test func theVolume() async throws {
        try await withPhone { tv, phone in
            let playback = Playback(phone.context)
            playback.stepVolume(up: true)
            try await eventually { playback.item?.volume?.level.map { abs($0 - 0.41) < 0.001 } == true }
            playback.stepVolume(up: false)
            try await eventually { playback.item?.volume?.level.map { abs($0 - 0.36) < 0.001 } == true }
            #expect(playback.muting == .mute)
            playback.send(.mute)
            try await eventually { playback.muting == .unmute }
            var item = tv.snapshot["now_playing"]
            item["volume"] = ["mode": "step", "level": nil, "muted": false, "target": nil]
            tv.set("now_playing", to: item)
            try await eventually { !playback.can(.setVolume(0.5)) }
            #expect(playback.can(.volumeUp) && playback.can(.volumeDown) && playback.can(.unmute))
            item["volume"] = ["mode": "none", "level": nil, "muted": nil, "target": nil]
            tv.set("now_playing", to: item)
            try await eventually { !playback.can(.volumeUp) }
        }
    }

    @Test func whatThePlayerCannotDoIsNotSent() async throws {
        try await withPhone { tv, phone in
            let playback = Playback(phone.context)
            #expect(!playback.can(.captions) && !playback.can(.repeat))
            playback.send(.next)
            tv.refuse("POST /control", "conflict", message: "Something else is on the TV now")
            playback.send(.pause)
            try await phone.hears("Something else is on the TV now")
            #expect(tv.count(of: "POST /control") == 1)
            #expect(phone.feedback == [.press, .reject])
        }
    }

    @Test func nothingAndAPrivateSession() async throws {
        try await withPhone { tv, phone in
            let playback = Playback(phone.context)
            tv.hideFromPhone()
            try await eventually { playback.isPrivate }
            #expect(playback.item == nil && playback.detail == nil && playback.fraction == nil)
            #expect(playback.position == nil && !playback.can(.play))
            tv.set("now_playing", to: nil)
            try await eventually { !playback.isPrivate }
        }
    }

    @Test func eachKindHasItsControls() async throws {
        try await withPhone { tv, phone in
            let playback = Playback(phone.context)
            #expect(playback.fraction == 1, "the time of the fixture is long past")
            var item = tv.snapshot["now_playing"]
            item["media"]["type"] = "music_track"
            item["duration"] = nil
            tv.set("now_playing", to: item)
            try await eventually { playback.detail == .music }
            #expect(playback.fraction == nil)
            #expect(playback.detail?.id == .music)
            item["media"]["type"] = "movie"
            tv.set("now_playing", to: item)
            try await eventually { playback.detail == nil }
            item["status"] = "ready"
            tv.set("now_playing", to: item)
            try await eventually { playback.detail == .ready }
            tv.showPhotos()
            try await eventually { playback.detail == .slideshow }
        }
    }

    // MARK: The slideshow

    @Test func thePicturesOnTheTV() async throws {
        try await withPhone { tv, phone in
            let model = SlideshowModel(phone.context)
            #expect(model.count == 0 && model.index == 0 && model.current == nil && model.nearby.isEmpty)
            tv.showPhotos()
            try await eventually { model.count == 4 }
            #expect(model.location == "Vernazza")
            #expect(model.nearby.map(\.index) == [0, 1, 2, 3])
            model.toggle()
            model.swiped(by: 20)
            model.swiped(by: -100)
            try await eventually { tv.count(of: "POST /photos/control") == 2 }
            model.swiped(by: 100)
            try await eventually { tv.count(of: "POST /photos/control") == 3 }
            let actions = tv.bodies(of: "POST /photos/control").compactMap { $0["action"].string }
            #expect(Set(actions) == ["pause", "next", "previous"])
            tv.permit(["private_albums": false])
            try await eventually { model.location == nil }
            var photos = tv.snapshot["photos"]
            photos["playing"] = false
            photos["index"] = 99
            photos["items"] = .array((0..<9).map { photos["items"][0].merging(["asset_id": .string("a\($0)")]) })
            tv.set("photos", to: photos)
            try await eventually { model.index == 8 }
            #expect(model.nearby.map(\.index) == [4, 5, 6, 7, 8])
            model.toggle()
            try await eventually { tv.bodies(of: "POST /photos/control").last?["action"] == "play" }
            model.showOptions()
            #expect(phone.notice == "Slideshow options are on the TV for now.")
        }
    }

    // MARK: The remote

    @Test func keysArriveInTheirOrder() async throws {
        try await withPhone { tv, phone in
            let model = RemoteModel(phone.context)
            #expect(model.isUsable && !model.isForbidden)
            tv.delay("POST /remote", by: .milliseconds(20))
            let keys: [RemoteKey] = [.down, .down, .right, .ok, .back]
            for key in keys { model.press(key) }
            try await eventually { tv.count(of: "POST /remote") == 5 }
            #expect(tv.bodies(of: "POST /remote").map { $0["key"].string } == keys.map(\.rawValue))
        }
    }

    @Test func afterAKeyThatDidNotGetThroughTheRestIsDropped() async throws {
        try await withPhone { tv, phone in
            let model = RemoteModel(phone.context)
            tv.refuse("POST /remote", "rate_limited", times: 1)
            for key in [RemoteKey.down, .down, .ok] { model.press(key) }
            try await phone.hears("Slow down a moment, then try again.")
            #expect(tv.count(of: "POST /remote") == 1)
            model.press(.up)
            try await eventually { tv.count(of: "POST /remote") == 2 }
        }
    }

    @Test func withoutPermissionThereAreNoKeys() async throws {
        try await withPhone { tv, phone in
            let model = RemoteModel(phone.context)
            tv.permit(["remote": false])
            try await eventually { model.isForbidden }
            #expect(!model.isUsable)
            model.press(.ok)
            #expect(phone.feedback.isEmpty)
        }
    }

    @Test func typingIntoAFieldOfTheTV() async throws {
        try await withPhone { tv, phone in
            let model = RemoteModel(phone.context)
            #expect(model.canType && model.fieldName == nil)
            model.text = String(repeating: "é", count: 300)
            model.sendText()
            #expect(model.text.isEmpty)
            try await eventually { tv.count(of: "POST /remote/text") == 1 }
            #expect(tv.bodies(of: "POST /remote/text")[0]["text"].string?.unicodeScalars.count == 256)
            model.sendText()
            tv.set("text_input", to: ["focused": false, "authorized": true, "label": "Search"])
            try await eventually { !model.canType }
            #expect(model.fieldName == "Search")
            model.text = "late"
            model.sendText()
            #expect(model.text.isEmpty)
            #expect(tv.count(of: "POST /remote/text") == 1)
        }
    }

    @Test func thePowerIsAskedAboutBeforeItGoesOff() async throws {
        try await withPhone { tv, phone in
            let model = RemoteModel(phone.context)
            model.power()
            #expect(model.isAskingToTurnOff)
            #expect(tv.count(of: "POST /remote/power") == 0)
            model.setPower(on: false)
            try await eventually { tv.count(of: "POST /remote/power") == 1 }
            var receiver = tv.snapshot["receiver"]
            receiver["cec"]["tv_power"] = "standby"
            tv.set("receiver", to: receiver)
            tv.permit(["wake": true])
            try await eventually { model.isStandby && model.canWake }
            model.isAskingToTurnOff = false
            model.power()
            #expect(!model.isAskingToTurnOff)
            try await eventually { tv.count(of: "POST /remote/power") == 2 }
            #expect(tv.bodies(of: "POST /remote/power").map { $0["on"] } == [false, true])
        }
    }

    /// The app says that everywhere already.
    @Test func aRemovedPhoneIsNotToldAgain() async throws {
        try await withPhone { tv, phone in
            tv.refuse("POST /control", "unauthorized")
            let context = phone.context
            let worked = await context.request { client throws(ReceiverError) in
                try await client.control(.pause, itemID: "i")
            }
            #expect(!worked)
            #expect(phone.notice == nil)
        }
    }
}
