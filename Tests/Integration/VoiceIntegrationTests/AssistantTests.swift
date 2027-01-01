import CouchloomCore
import CouchloomTestSupport
import CouchloomVoice
import Foundation
import Testing

@testable import CouchloomFeatures

/// The assistant's model with a TV that speaks the contract.
@MainActor @Suite struct AssistantTests {
    private func withPhone(
        _ microphone: AskedMicrophone = AskedMicrophone(), offer: Bool = true,
        _ body: (Phone, FakeReceiver) async throws -> Void
    ) async throws {
        let tv = try await FakeReceiver.paired()
        defer { tv.stop() }
        if offer { tv.offerAssist() }
        try await body(try await Phone(tv, microphone), tv)
    }

    // MARK: Whether it can be used

    @Test func aTVWithoutAnAssistantIsAskedNothingAboutIt() async throws {
        try await withPhone(offer: false) { phone, tv in
            let model = AssistantModel(phone.context)
            model.start()
            try await eventually { model.facts.infoIsKnown }
            #expect(!model.isOffered)
            #expect(model.block == .unavailable(.other))
            #expect(tv.count(of: "GET /assist") == 0)
        }
    }

    @Test func theOwnerAllowsItWhileTheAppLooks() async throws {
        try await withPhone(offer: false) { phone, tv in
            tv.offerAssist(allowed: false)
            let model = AssistantModel(phone.context)
            model.start()
            try await eventually { model.block == .notAllowed }
            #expect(model.isOffered)
            #expect(model.step == .blocked(.notAllowed))
            #expect(tv.count(of: "GET /assist") == 0)
            tv.offerAssist()
            try await eventually { model.block == nil }
            #expect(model.canSpeak && model.canType)
            #expect(model.canChooseDestination)
        }
    }

    @Test func theTVSaysWhyNot() async throws {
        try await withPhone(offer: false) { phone, tv in
            tv.offerAssist(status: "assist-status-unavailable.json")
            let model = AssistantModel(phone.context)
            model.start()
            try await eventually { if case .unavailable(let reason) = model.block { reason != .other } else { false } }
            #expect(!model.isLive)
        }
    }

    @Test func aTVThatRefusesOrAnswersNonsense() async throws {
        try await withPhone { phone, tv in
            tv.refuse("GET /assist", "forbidden")
            let model = AssistantModel(phone.context)
            model.start()
            try await eventually { model.block == .notAllowed }
            tv.clearFaults()
            tv.answer("GET /assist", with: ["hello": 1])
            let other = AssistantModel(phone.context)
            other.start()
            try await eventually { other.isOffered && other.block == .unavailable(.other) }
        }
    }

    @Test func itIsAskedAgainUntilItAnswers() async throws {
        try await withPhone { phone, tv in
            tv.cut("GET /assist", times: .max)
            let model = AssistantModel(phone.context)
            model.start()
            try await eventually { tv.count(of: "GET /assist") > 4 }
            #expect(!model.isOffered)
            tv.clearFaults()
            try await eventually { model.isOffered && model.block == nil }
        }
    }

    @Test func withoutAConnectionNothingIsAsked() async throws {
        try await withPhone { phone, tv in
            let model = try await phone.assistant()
            #expect(model.isLive)
            tv.cut("GET /events", times: .max)
            tv.dropSockets()
            try await eventually { model.block == .offline }
            #expect(model.isOffered, "it stays, and says why")
            #expect(model.step == .blocked(.offline))
            model.press()
            model.release()
            #expect(model.state.phase == .idle)
            tv.clearFaults()
            try await eventually { model.block == nil }
        }
    }

    @Test func aTVThatTakesNothingFromThisDevice() async throws {
        try await withPhone { phone, _ in
            let model = try await phone.assistant()
            model.facts.status?.sources = ["telepathy"]
            #expect(model.block == .nothingOffered)
        }
    }

    @Test func theScreensShareOneForATV() async throws {
        try await withPhone { phone, _ in
            let one = AssistantModel.of(phone.context)
            #expect(AssistantModel.of(phone.context) === one)
            try await withPhone { other, _ in #expect(AssistantModel.of(other.context) !== one) }
        }
    }

    // MARK: The microphone

    @Test func theAppAsksBeforeIOSDoes() async throws {
        let microphone = AskedMicrophone(.undetermined)
        try await withPhone(microphone) { phone, tv in
            let model = try await phone.assistant(optedIn: false)
            #expect(model.step == .optIn)
            #expect(!model.isLive)
            model.press()
            #expect(model.state.phase == .idle)
            #expect(await microphone.asked == 0, "never before the person turned it on here")
            await model.setMicrophone(true)
            #expect(await microphone.asked == 1)
            #expect(model.isLive)
            #expect(model.step == .turn)
            #expect(await phone.storage.value(forKey: SettingKey.assistantMicrophone) == true)
            #expect(tv.voiceTurns.isEmpty)
            #expect(microphone.sound.log.isEmpty)
        }
    }

    @Test func iOSSaysNo() async throws {
        let microphone = AskedMicrophone(.undetermined, answer: false)
        try await withPhone(microphone) { phone, _ in
            let model = try await phone.assistant()
            #expect(model.step == .permission(isDenied: false))
            #expect(!model.isMicrophoneDenied)
            await model.allowMicrophone()
            #expect(model.step == .permission(isDenied: true))
            #expect(model.isMicrophoneDenied)
            await model.allowMicrophone()
            #expect(await microphone.asked == 1)
        }
    }

    @Test func iOSTakesThePermissionBackUnseen() async throws {
        let microphone = AskedMicrophone()
        try await withPhone(microphone) { phone, _ in
            let model = try await phone.assistant()
            await microphone.set(.denied)
            model.press()
            try await eventually { model.problem?.code == .microphoneNotPermitted }
            #expect(model.step == .permission(isDenied: true))
        }
    }

    @Test func turningTheMicrophoneOffEndsTheSpeech() async throws {
        try await withPhone { phone, _ in
            let model = try await phone.assistant()
            model.press()
            #expect(model.isSpeaking)
            await model.setMicrophone(false)
            #expect(model.problem?.code == .microphoneNotOptedIn)
            #expect(!model.usesMicrophone)
        }
    }

    // MARK: Speaking

    @Test func aTap() async throws {
        try await withPhone { phone, tv in
            let model = try await phone.assistant()
            phone.speak()
            model.press()
            model.release()
            #expect(model.isSpeaking)
            #expect(model.step == .turn)
            #expect(phone.felt == [.press])
            try await eventually { model.isAnswered }
            #expect(tv.voiceTurns[0].messages[0]["mode"] == "tap")
            #expect(tv.voiceTurns[0].messages[0]["destination"] == "tv")
            #expect(model.state.transcript == "turn off the hallway light")
            #expect(model.state.response == "Turned off the light")
            #expect(model.levels.last != 0)
            #expect(model.levels.count == AssistantModel.levelCount)
            #expect(phone.felt == [.press, .confirm])
            #expect(!model.canAnswer)
            #expect(model.close() == false)
            #expect(model.state == VoiceTurnState())
        }
    }

    @Test func aHold() async throws {
        try await withPhone { phone, tv in
            let model = try await phone.assistant()
            model.press()
            try await eventually { model.state.isHeld }
            phone.speak()
            try await eventually { model.state.phase == .listening }
            model.release()
            try await eventually { model.isAnswered }
            #expect(tv.voiceTurns[0].messages.map { $0["type"] } == ["start", "audio_end"])
            #expect(tv.voiceTurns[0].messages[0]["mode"] == "hold")
            #expect(phone.felt == [.press, .hold, .confirm])
        }
    }

    @Test func theSecondTapSendsWhatWasSaid() async throws {
        try await withPhone { phone, tv in
            let model = try await phone.assistant()
            model.press()
            model.release()
            try await eventually { model.state.phase == .listening }
            model.press()
            // Losing the button takes nothing back now.
            model.losePress()
            try await eventually { model.isAnswered }
            #expect(tv.voiceTurns[0].messages.map { $0["type"] } == ["start", "audio_end"])
        }
    }

    /// The panel that opens over the button makes the system take a quick tap's touch.
    @Test func aTapWhoseEndIsTakenIsStillATap() async throws {
        try await withPhone { phone, tv in
            let model = try await phone.assistant()
            phone.speak()
            model.press()
            model.losePress()
            #expect(model.isSpeaking)
            try await eventually { model.isAnswered }
            #expect(tv.voiceTurns[0].messages[0]["mode"] == "tap")
        }
    }

    /// A busy phone hears of the end of a quick tap when the press has long passed for a hold.
    @Test(arguments: [true, false])
    func aTapToldLateGoesOnListening(isTaken: Bool) async throws {
        try await withPhone { phone, tv in
            let model = try await phone.assistant()
            model.press()
            try await eventually { model.state.phase == .listening && model.state.isHeld }
            if isTaken { model.losePress(after: .milliseconds(50)) } else { model.release(after: .milliseconds(50)) }
            #expect(!model.state.isHeld)
            #expect(model.state.phase == .listening)
            // The next tap sends it.
            model.press()
            model.release(after: .milliseconds(50))
            try await eventually { model.isAnswered }
            #expect(tv.voiceTurns[0].messages.map { $0["type"] } == ["start", "audio_end"])
        }
    }

    @Test func aHoldEndsWhenTheFingerLeaves() async throws {
        try await withPhone { phone, tv in
            let model = try await phone.assistant()
            model.press()
            try await eventually { model.state.phase == .listening && model.state.isHeld }
            model.release(after: .seconds(1))
            try await eventually { model.isAnswered }
            model.press()
            try await eventually { model.state.phase == .listening && model.state.isHeld }
            model.losePress(after: .seconds(1))
            #expect(model.state.outcome == .cancelled(mayHaveBeenCarriedOut: false))
        }
    }

    @Test func losingTheHeldButtonSendsNothing() async throws {
        try await withPhone { phone, tv in
            let model = try await phone.assistant()
            model.press()
            try await eventually { model.state.phase == .listening && model.state.isHeld }
            model.losePress()
            #expect(model.state.outcome == .cancelled(mayHaveBeenCarriedOut: false))
            #expect(model.step == .turn)
            try await eventually { tv.voiceTurns[0].messages.last?["type"] == "cancel" }
        }
    }

    @Test func leavingTheAppEndsTheSpeech() async throws {
        try await withPhone { phone, _ in
            let model = try await phone.assistant()
            model.leaveForeground()
            model.press()
            model.leaveForeground()
            #expect(model.state.outcome == .cancelled(mayHaveBeenCarriedOut: false))
        }
    }

    @Test func theAssistantAsksBack() async throws {
        try await withPhone { phone, tv in
            let model = try await phone.assistant()
            tv.playVoice("follow-up")
            phone.speak()
            model.press()
            model.release()
            try await eventually { model.canAnswer }
            #expect(model.state.response == "For how long?")
            try await eventually("no longer") { !model.canAnswer }
            #expect(model.isAnswered)
            phone.speak()
            model.press()
            model.release()
            #expect(model.state.response == nil, "the new request has the panel")
            try await eventually { model.isAnswered }
            #expect(model.state.response == "Timer set for ten minutes")
            #expect(tv.voiceTurns.count == 2)
        }
    }

    @Test func aProblemAsksTheTVHowItIsNow() async throws {
        try await withPhone { phone, tv in
            let model = try await phone.assistant()
            tv.playVoice("busy")
            let before = tv.count(of: "GET /assist")
            model.press()
            model.release()
            try await eventually { model.problem?.code == .busy }
            #expect(model.step == .turn)
            #expect(phone.felt.last == .reject)
            try await eventually { tv.count(of: "GET /assist") == before + 1 }
            model.type()
            #expect(model.step == .typing)
            model.speak()
            #expect(model.step == .turn)
        }
    }

    // MARK: Typing

    @Test func aTypedRequestNeedsNoMicrophone() async throws {
        try await withPhone(AskedMicrophone(.denied)) { phone, tv in
            let model = try await phone.assistant(optedIn: false)
            await model.setDestination(.silent)
            #expect(model.destination == .silent)
            model.type()
            #expect(model.step == .typing)
            #expect(!model.canSend)
            model.send()
            #expect(!model.isActive)
            model.edit("turn off\nthe light")
            #expect(model.draft == "turn off the light")
            #expect(model.draftLength == 18)
            model.edit(model.draft + "\n")
            #expect(model.typed == "turn off the light")
            #expect(!model.isSpeaking)
            #expect(!model.canSend, "one at a time")
            model.press()
            #expect(model.typed != nil)
            try await eventually { model.isAnswered }
            #expect(model.draft.isEmpty)
            let start = tv.voiceTurns[0].messages[0]
            #expect(start["source"] == "text")
            #expect(start["text"] == "turn off the light")
            #expect(start["destination"] == "silent")
            #expect(phone.felt.isEmpty)
            #expect(phone.microphone.sound.log.isEmpty)
            let again = try await phone.assistant(optedIn: false)
            try await eventually("kept") { again.destination == .silent }
        }
    }

    @Test func openingItWithoutAPress() async throws {
        try await withPhone { phone, _ in
            let model = try await phone.assistant()
            model.open()
            #expect(model.step == .turn)
            model.facts.status?.allowsAudio = false
            model.open()
            #expect(model.step == .typing, "typing is all there is")
        }
    }

    @Test func aRequestThatFailedCanBeChangedAndSentAgain() async throws {
        try await withPhone { phone, tv in
            let model = try await phone.assistant()
            tv.playVoice("busy")
            model.edit("lights off")
            model.send()
            try await eventually { model.problem != nil }
            #expect(model.draft == "lights off")
            _ = model.close()
            #expect(model.draft == "lights off")
        }
    }

    @Test func aNewConversationIsAskedForOnce() async throws {
        try await withPhone { phone, tv in
            let model = try await phone.assistant()
            for _ in 0..<2 {
                model.edit("hello")
                model.send()
                try await eventually { model.isAnswered }
                if tv.voiceTurns.count == 1 { model.startNewConversation() }
            }
            #expect(tv.voiceTurns.map { $0.messages[0]["new_conversation"] } == [false, true])
            model.edit("hello")
            model.send()
            try await eventually { tv.voiceTurns.count == 3 && model.isAnswered }
            #expect(tv.voiceTurns[2].messages[0]["new_conversation"] == false)
        }
    }

    @Test func closingALateRequestSaysSo() async throws {
        try await withPhone { phone, tv in
            let model = try await phone.assistant()
            tv.answerVoice { socket in
                _ = await socket.receive()
                await socket.send(text: JSON.fixture("voice/flows/text.json").array[1]["message"].text)
                while await socket.receive() != nil {}
            }
            model.edit("lights off")
            model.send()
            try await eventually { model.state.phase == .processing }
            #expect(model.close())
            #expect(model.state.phase == .idle)
            #expect(!model.close())
        }
    }
}
