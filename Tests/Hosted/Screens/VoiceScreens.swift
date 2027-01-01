import CouchloomCore
import CouchloomTestSupport
import CouchloomVoice
import Foundation
import SwiftUI
import Testing
import UIKit

@testable import CouchloomCast
@testable import CouchloomFeatures
@testable import CouchloomUI

/// The app connected to a TV with an assistant.
@MainActor private func withApp(
    microphone: MicrophoneAuthorization = .granted, _ body: (FeatureContext, FakeReceiver) async throws -> Void
) async throws {
    let tv = try await FakeReceiver.paired()
    defer { tv.stop() }
    tv.offerAssist()
    var scenario = UITestScenario()
    scenario.paired = [tv.pairedTV]
    scenario.tokens = [tv.tvID: FakeReceiver.token]
    var environment = AppEnvironment.uiTest(scenario)
    environment.microphone = NoSound(answer: microphone)
    let app = AppModel(services: AppServices(environment))
    await app.start()
    let context = try #require(app.context)
    try await eventually { context.tv.status == .connected }
    try await body(context, tv)
}

/// A microphone with a permission and nothing to hear.
private struct NoSound: MicrophoneCapture {
    let answer: MicrophoneAuthorization
    func authorization() async -> MicrophoneAuthorization { answer }
    func requestAuthorization() async -> Bool { false }
    func start() async throws -> AsyncThrowingStream<Data, any Error> { throw MicrophoneError.notAuthorized }
    func stop() async {}
}

/// Every state of the assistant's panel, its entries and its settings.
@MainActor @Suite(.serialized) struct VoiceScreens {
    /// The model for this TV once it knows everything, with the microphone turned on.
    private func assistant(
        _ context: FeatureContext, microphone: MicrophoneAuthorization = .granted
    ) async throws -> AssistantModel {
        await context.settings.set(value: true, forKey: SettingKey.assistantMicrophone)
        let model = AssistantModel.of(context)
        try await eventually {
            model.block == nil && model.usesMicrophone && model.facts.microphoneAuthorization == microphone
        }
        return model
    }

    private func render(_ name: String, _ model: AssistantModel) async throws {
        try await ScreenRenderer.render(name, NavigationStack { AssistantPanel(model: model) {} })
    }

    private func state(_ phase: VoiceTurnState.Phase, _ change: (inout VoiceTurnState) -> Void = { _ in })
        -> VoiceTurnState
    {
        var state = VoiceTurnState()
        state.phase = phase
        change(&state)
        return state
    }

    private func answer(_ question: String, _ answer: String) -> VoiceTurnState {
        state(.ended(.answered(VoiceAnswer(transcript: question, response: answer, action: false)))) {
            $0.transcript = question
            $0.transcriptIsFinal = true
            $0.response = answer
        }
    }

    @Test func requests() async throws {
        try await withApp { context, _ in
            let model = try await assistant(context)
            try await render("assistant-ask", model)
            model.levels = (0..<AssistantModel.levelCount).map { abs(sin(Double($0) / 3)) }
            model.state = state(.listening) {
                $0.isRecording = true
                $0.isHeld = true
            }
            try await render("assistant-listening", model)
            model.state = state(.processing) { $0.transcript = "Turn off the hallway light" }
            try await render("assistant-thinking", model)
            model.state = answer("Turn off the hallway light", "Turned off the light")
            try await render("assistant-answer", model)
            model.state = answer("Set a timer", "For how long?")
            model.canAnswer = true
            try await render("assistant-question", model)
            model.canAnswer = false
            model.state = state(.ended(.failed(VoiceProblem(.connectionLost, mayHaveBeenCarriedOut: true))))
            try await render("assistant-problem", model)
            model.state = state(.ended(.cancelled(mayHaveBeenCarriedOut: true)))
            let late = VoiceWords.panel(model, device: "iPhone")
            #expect(late.heading == "Request stopped")
            #expect(late.note?.contains("may already have been carried out") == true)
            model.state = state(.ended(.cancelled(mayHaveBeenCarriedOut: false)))
            try await render("assistant-interrupted", model)
            model.state = VoiceTurnState()
            model.type()
            model.edit("Turn off the hallway light")
            try await render("assistant-type", model)
        }
    }

    @Test func whatIsMissing() async throws {
        try await withApp { context, _ in
            let model = try await assistant(context)
            model.facts.microphoneOptIn = false
            try await render("assistant-opt-in", model)
        }
        for (name, permission) in [("allow", MicrophoneAuthorization.undetermined), ("denied", .denied)] {
            try await withApp(microphone: permission) { context, _ in
                try await render("assistant-microphone-\(name)", try await assistant(context, microphone: permission))
            }
        }
    }

    @Test func whyItCannotBeUsed() async throws {
        try await withApp { context, _ in
            let model = try await assistant(context)
            model.facts.mayUse = false
            try await render("assistant-not-allowed", model)
            model.facts.mayUse = true
            model.facts.status?.available = false
            model.facts.status?.reason = "not_installed"
            try await render("assistant-unavailable", model)
        }
    }

    @Test func entriesAndSettings() async throws {
        try await withApp { context, tv in
            _ = try await assistant(context)
            let screen = NavigationStack {
                List {
                    AssistantSettings(context: context)
                    Section {
                        AssistantEntry(context: context, place: .home)
                        AssistantEntry(context: context, place: .remote)
                    }
                }
            }
            try await ScreenRenderer.render("assistant-settings", screen)
            tv.offerAssist(allowed: false)
            // The screens of other tests may have the shared model meanwhile, so it is the TV that says no.
            try await eventually { AssistantModel.of(context).block == .notAllowed }
            try await ScreenRenderer.render("assistant-settings-not-allowed", screen)
        }
    }
}

/// The Mirror screen with the TV's AirPlay off, ready and in use.
@MainActor @Suite(.serialized) struct MirrorScreens {
    @Test func mirroring() async throws {
        try await withApp { context, tv in
            let screen = NavigationStack { MirrorScreen(context: context) }
            try await ScreenRenderer.render("mirror-airplay-off", screen)
            let on: JSON = ["enabled": true, "reachable": true, "name": "Den", "access": "pin", "active": false]
            tv.set("receiver", to: tv.snapshot["receiver"].merging(["airplay": on]))
            try await eventually { context.tv.snapshot?.receiver.airplay.reachable == true }
            try await ScreenRenderer.render("mirror-airplay-on", screen)
            tv.set(
                "mirror",
                to: [
                    "mirror_id": "m-1", "sender": ["id": nil, "name": "Ada’s iPhone", "role": "guest", "device": nil],
                    "kind": "airplay", "state": "live", "width": nil, "height": nil, "content": "screen",
                ])
            try await eventually { context.tv.snapshot?.mirror != nil }
            try await ScreenRenderer.render("mirror-running", screen)
        }
    }
}

/// How a finger on the button is told, whatever the system does with the touch.
@MainActor @Suite struct TouchControlTests {
    private final class Told { var all: [String] = [] }

    private func control() -> (TouchControl, Told) {
        let control = TouchControl()
        let told = Told()
        control.down = { told.all.append("down") }
        control.up = { told.all.append("up" + ($0.map { " \(Int(($0 / .milliseconds(1)).rounded()))" } ?? "")) }
        control.lost = { told.all.append("lost" + ($0.map { " \(Int(($0 / .milliseconds(1)).rounded()))" } ?? "")) }
        return (control, told)
    }

    @Test func aFingerThatSlidesAndLetsGo() {
        let (control, told) = control()
        #expect(control.gestureRecognizerShouldBegin(UIPanGestureRecognizer()))
        control.touchesBegan([], with: nil)
        control.touchesBegan([], with: nil)
        #expect(!control.gestureRecognizerShouldBegin(UIPanGestureRecognizer()), "it would scroll while one talks")
        control.touchesMoved([], with: nil)
        control.touchesEnded([], with: nil)
        control.touchesEnded([], with: nil)
        #expect(told.all == ["down", "up"])
    }

    private final class Moment: UIEvent {
        private let time: TimeInterval
        override var timestamp: TimeInterval { time }
        init(_ time: TimeInterval) { self.time = time }
    }

    /// The touch's own times count, not when the app gets to hear of them.
    @Test func itSaysHowLongTheFingerWasThere() {
        let (control, told) = control()
        control.touchesBegan([], with: Moment(10))
        control.touchesEnded([], with: Moment(10.05))
        control.touchesBegan([], with: Moment(20))
        control.touchesCancelled([], with: Moment(21))
        #expect(told.all == ["down", "up 50", "down", "lost 1000"])
    }

    @Test func aTouchTheSystemTakes() {
        let (control, told) = control()
        control.touchesBegan([], with: nil)
        control.touchesCancelled([], with: nil)
        #expect(told.all == ["down", "lost"])
    }

    @Test func aButtonThatGoesAwayUnderTheFinger() {
        let (control, told) = control()
        let window = UIWindow()
        window.addSubview(control)
        control.touchesBegan([], with: nil)
        control.removeFromSuperview()
        #expect(told.all == ["down", "lost"])
    }

    @Test func aButtonThatIsOff() {
        let (control, told) = control()
        control.isOn = false
        control.touchesBegan([], with: nil)
        control.touchesEnded([], with: nil)
        #expect(told.all.isEmpty)
    }
}
