import Foundation
import SwiftUI
import Testing

@testable import CouchloomPlatform

@MainActor private final class FakeCamera: QRCamera {
    struct Broken: Error {}

    var authorization = CameraAuthorization.granted
    var answer = true
    var isBroken = false
    var isRunning = false
    var asked = 0
    private var onCode: (@MainActor (String) -> Void)?

    func requestAuthorization() async -> Bool {
        asked += 1
        return answer
    }

    func start(onCode: @escaping @MainActor (String) -> Void) throws {
        if isBroken { throw Broken() }
        self.onCode = onCode
        isRunning = true
    }

    func stop() { isRunning = false }

    func show(_ code: String) { onCode?(code) }
}

@MainActor @Suite struct QRScanTests {
    @MainActor private final class Seen {
        var codes: [String] = []
        var problems: [QRCodeScannerProblem] = []
        var time = Date(timeIntervalSince1970: 0)
    }

    private let camera = FakeCamera()
    private let seen = Seen()

    private func scan() -> QRScan {
        QRScan(
            camera: camera, now: { [seen] in MainActor.assumeIsolated { seen.time } },
            onCode: { [seen] in seen.codes.append($0) }, onProblem: { [seen] in seen.problems.append($0) })
    }

    @Test func aCodeInThePictureIsPassedOnOnce() async {
        let scan = scan()
        await scan.start()
        for _ in 0..<5 {
            camera.show("one")
            seen.time += 1.5
        }
        camera.show("two")
        #expect(seen.codes == ["one", "two"])
        seen.time += QRScan.forgetsAfter + 1
        camera.show("two")
        #expect(seen.codes == ["one", "two", "two"])
        #expect(seen.problems.isEmpty)
        #expect(camera.asked == 0)
        scan.stop()
        #expect(!camera.isRunning)
    }

    @Test func theCameraIsAskedForWhenTheAnswerIsNotKnown() async {
        camera.authorization = .undetermined
        let scan = scan()
        await scan.start()
        #expect(camera.asked == 1)
        #expect(camera.isRunning)
    }

    @Test func aRefusalIsReported() async {
        camera.authorization = .undetermined
        camera.answer = false
        await scan().start()
        camera.authorization = .denied
        await scan().start()
        #expect(seen.problems == [.denied, .denied])
        #expect(camera.asked == 1)
        #expect(!camera.isRunning)
    }

    @Test func aDeviceWithoutACameraIsReported() async {
        camera.isBroken = true
        await scan().start()
        #expect(seen.problems == [.unavailable])
    }

    @Test func aScannerThatIsGoneDoesNotStartTheCamera() async {
        let scan = scan()
        let task = Task { await scan.start() }
        task.cancel()
        await task.value
        #expect(!camera.isRunning)
        #expect(seen.problems.isEmpty)
    }

    @Test func theDefaultClockForgetsNothingAtOnce() async {
        let seen = seen
        let scan = QRScan(camera: camera, onCode: { seen.codes.append($0) }, onProblem: { _ in })
        await scan.start()
        camera.show("one")
        camera.show("one")
        #expect(seen.codes == ["one"])
    }

    @Test func aReaderCanBeReplacedByAView() {
        let seen = seen
        let reader = QRCodeReader { onCode, _ in
            onCode("scripted")
            return AnyView(EmptyView())
        }
        _ = reader.view({ seen.codes.append($0) }, { _ in })
        #expect(seen.codes == ["scripted"])
    }

    @Test func hapticsPlayWhatIsAsked() {
        var played: [Haptic] = []
        let haptics = Haptics { haptic in MainActor.assumeIsolated { played.append(haptic) } }
        for haptic in Haptic.allCases { haptics.play(haptic) }
        #expect(played == [.press, .hold, .confirm, .reject])
    }
}
