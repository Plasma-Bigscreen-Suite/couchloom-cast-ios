import CouchloomCore
import CouchloomFeatures
import CouchloomPlatform
import CouchloomTestSupport
import Foundation
import SwiftUI
import Testing

@testable import CouchloomCast

/// What the UI tests start the app with (App/UITesting).
@MainActor @Suite struct UITestEnvironmentTests {
    private static let tv = PairedTV(
        id: "tv-a", name: "Living Room TV", endpoint: ReceiverEndpoint(host: "127.0.0.1"), pin: TestIdentity.tvA.pin,
        deviceID: "device")

    @Test func aScenarioTravelsInTheLaunchEnvironment() {
        #expect(UITestScenario(environment: [:]) == nil)
        var scenario = UITestScenario()
        #expect(UITestScenario(environment: scenario.environment) == scenario)
        scenario.paired = [Self.tv]
        scenario.tokens = ["tv-a": "token"]
        scenario.announced = [.init(id: "tv-a", name: "Living Room TV", port: 1)]
        scenario.scannedCode = "code"
        scenario.storage = "name"
        scenario.shared = .init(addresses: ["https://example.org"], texts: ["text"], files: [.init(name: "a.mp4")])
        #expect(UITestScenario(environment: scenario.environment) == scenario)
    }

    @Test func aScenarioStartsWithWhatItSaysAndNothingElse() async throws {
        var scenario = UITestScenario()
        scenario.paired = [Self.tv]
        scenario.tokens = ["tv-a": "token"]
        scenario.announced = [.init(id: "tv-b", name: "Bedroom TV", port: 8771, pinPrefix: "abc")]
        let environment = AppLaunch(environment: scenario.environment).environment

        #expect(try await environment.pairedTVs.all() == [Self.tv])
        var changed = Self.tv
        changed.revoked = true
        var other = Self.tv
        other.id = "tv-c"
        try await environment.pairedTVs.save(changed)
        try await environment.pairedTVs.save(other)
        #expect(try await environment.pairedTVs.all() == [changed, other])
        try await environment.pairedTVs.remove(id: "tv-a")
        #expect(try await environment.pairedTVs.all() == [other])

        #expect(try await environment.credentials.token(forTV: "tv-a") == "token")
        try await environment.credentials.setToken("new", forTV: "tv-c")
        #expect(try await environment.credentials.token(forTV: "tv-c") == "new")
        try await environment.credentials.removeToken(forTV: "tv-c")
        #expect(try await environment.credentials.token(forTV: "tv-c") == nil)

        await environment.settings.set(Data([1]), forKey: "key")
        #expect(await environment.settings.data(forKey: "key") == Data([1]))

        var states = environment.discovery.browse().makeAsyncIterator()
        let expected = DiscoveredTV(
            id: "tv-b", name: "Bedroom TV", endpoint: ReceiverEndpoint(host: "127.0.0.1", port: 8771), pinPrefix: "abc",
            protocolVersion: 1)
        #expect(await states.next() == .searching([expected]))
        environment.haptics.play(.press)
    }

    @Test func aNamedStorageIsStillThereAtTheNextStart() async throws {
        var scenario = UITestScenario()
        scenario.storage = UUID().uuidString
        let first = AppEnvironment.uiTest(scenario)
        try await first.pairedTVs.save(Self.tv)
        try await first.credentials.setToken("token", forTV: "tv-a")
        await first.settings.set(Data([1]), forKey: "key")
        let second = AppEnvironment.uiTest(scenario)
        #expect(try await second.pairedTVs.all() == [Self.tv])
        #expect(try await second.credentials.token(forTV: "tv-a") == "token")
        #expect(await second.settings.data(forKey: "key") == Data([1]))
        try await second.credentials.removeToken(forTV: "tv-a")
        await second.settings.set(nil, forKey: "key")
        try await second.pairedTVs.remove(id: "tv-a")
    }

    @Test func aDeclinedLocalNetworkIsDenied() async {
        var scenario = UITestScenario()
        scenario.localNetworkDenied = true
        #expect(scenario.discovered == .denied)
        #expect(await ReceiverProbeView.ask(.uiTest(scenario)) == "no TV")
    }

    @Test func theMicrophoneHearsSilenceUntilItIsStopped() async throws {
        let microphone = AppEnvironment.uiTest(UITestScenario()).microphone
        #expect(await microphone.authorization() == .granted)
        #expect(await microphone.requestAuthorization())
        var pieces = 0
        for try await piece in try await microphone.start() {
            #expect(piece == Data(count: VoiceAudioFormat.frameBytes))
            pieces += 1
            if pieces == 3 { await microphone.stop() }
        }
        #expect(pieces >= 3)
    }

    @Test func aRefusedMicrophoneDoesNotStart() async {
        var scenario = UITestScenario()
        scenario.microphoneAllowed = false
        let microphone = AppEnvironment.uiTest(scenario).microphone
        #expect(await microphone.authorization() == .denied)
        await #expect(throws: MicrophoneError.notAuthorized) { _ = try await microphone.start() }
    }

    @Test(arguments: [true, false])
    func aMicrophoneNobodyWasAskedAboutWaitsForTheAnswer(isAllowed: Bool) async {
        var scenario = UITestScenario()
        scenario.microphoneAsked = false
        scenario.microphoneAllowed = isAllowed
        let microphone = AppEnvironment.uiTest(scenario).microphone
        #expect(await microphone.authorization() == .undetermined)
        await #expect(throws: MicrophoneError.notAuthorized) { _ = try await microphone.start() }
        #expect(await microphone.requestAuthorization() == isAllowed)
        #expect(await microphone.authorization() == (isAllowed ? .granted : .denied))
    }

    @Test func theAssistantsMicrophoneIsOnWhenTheScenarioSaysSo() async {
        var scenario = UITestScenario()
        let untouched = AppEnvironment.uiTest(scenario).settings
        #expect(await untouched.value(Bool.self, forKey: SettingKey.assistantMicrophone) == nil)
        scenario.microphoneTurnedOn = true
        let turnedOn = AppEnvironment.uiTest(scenario).settings
        #expect(await turnedOn.value(Bool.self, forKey: SettingKey.assistantMicrophone) == true)
    }

    @Test func theScannerReadsTheScriptedCode() async throws {
        var scenario = UITestScenario()
        scenario.scannedCode = "https://tv.example/pair#v=1"
        var codes: [String] = []
        let view = AppEnvironment.uiTest(scenario).scanner.view({ codes.append($0) }, { _ in })
        try await withWindow(view) { try await eventually { codes == ["https://tv.example/pair#v=1"] } }
    }

    @Test func aDeclinedCameraReadsNothing() async throws {
        var scenario = UITestScenario()
        scenario.scannedCode = "https://tv.example/pair#v=1"
        scenario.cameraAllowed = false
        var codes: [String] = []
        var problems: [QRCodeScannerProblem] = []
        let view = AppEnvironment.uiTest(scenario).scanner.view({ codes.append($0) }, { problems.append($0) })
        try await withWindow(view) { try await eventually { problems == [.denied] } }
        #expect(codes.isEmpty)
    }

    @Test func theProbeSaysWhatWentWrong() async {
        var scenario = UITestScenario()
        // Port 1 on loopback: refused at once.
        scenario.announced = [.init(id: "tv-a", name: "Living Room TV", port: 1)]
        #expect(await ReceiverProbeView.ask(.uiTest(scenario)) == "failed")
        var silent = AppEnvironment.uiTest(scenario)
        silent.discovery = NoDiscovery()
        #expect(await ReceiverProbeView.ask(silent) == "no answer")
    }

    private struct NoDiscovery: TVDiscovery {
        func browse() -> AsyncStream<DiscoveryState> { AsyncStream { $0.finish() } }
    }
}
