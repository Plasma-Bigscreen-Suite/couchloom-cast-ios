import SwiftUI
import Testing
import UIKit

@testable import CouchloomPlatform

/// The parts of CouchloomPlatform that need a window or the device's own feedback.
@MainActor @Suite(.serialized) struct PlatformViewTests {
    private final class FakeCamera: PreviewingQRCamera {
        let preview = UIView()
        let authorization = CameraAuthorization.granted
        var isRunning = false
        private var onCode: (@MainActor (String) -> Void)?

        func requestAuthorization() async -> Bool { true }

        func start(onCode: @escaping @MainActor (String) -> Void) throws {
            self.onCode = onCode
            isRunning = true
        }

        func stop() { isRunning = false }

        func show(_ code: String) { onCode?(code) }
    }

    @Test func theScannerShowsTheCameraWhileItIsOnScreen() async throws {
        let camera = FakeCamera()
        var codes: [String] = []
        let scanner = QRCodeScanner(camera: camera, onCode: { codes.append($0) }, onProblem: { _ in })
        try await withWindow(scanner) {
            try await eventually { camera.isRunning }
            #expect(camera.preview.window != nil)
            camera.show("code")
            #expect(codes == ["code"])
        }
        try await eventually { !camera.isRunning }
    }

    /// The simulator has no camera, so all the real one can do here is to say so. Its permission is
    /// not asked for: nobody would answer.
    @Test func theSimulatorsCameraIsUnavailable() {
        let camera = SystemQRCamera()
        #expect(throws: (any Error).self) { try camera.start { _ in } }
        camera.stop()
    }

    @Test func theCameraReaderShowsTheScanner() {
        _ = QRCodeReader.camera.view({ _ in }, { _ in })
    }

    @Test(arguments: Haptic.allCases) func everyHapticPlays(haptic: Haptic) {
        Haptics.system.play(haptic)
    }
}
