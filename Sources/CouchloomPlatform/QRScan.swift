import Foundation

public enum QRCodeScannerProblem: Sendable, Equatable {
    /// The person does not let the app use the camera; only Settings can change that.
    case denied
    /// This device has no camera the app can use.
    case unavailable
}

enum CameraAuthorization: Sendable, Equatable {
    case undetermined
    case denied
    case granted
}

/// The calls into the camera, so that the scanner is tested without one.
@MainActor protocol QRCamera: AnyObject {
    var authorization: CameraAuthorization { get }
    func requestAuthorization() async -> Bool
    /// Starts the camera; `onCode` is called again and again while a code is in the picture.
    func start(onCode: @escaping @MainActor (String) -> Void) throws
    func stop()
}

/// One showing of the scanner: asks for the camera, runs it, and passes each code on once.
@MainActor final class QRScan {
    /// A code that was out of the picture for this long counts as shown again.
    static let forgetsAfter: TimeInterval = 2

    private let camera: any QRCamera
    private let now: () -> Date
    private let onCode: @MainActor (String) -> Void
    private let onProblem: @MainActor (QRCodeScannerProblem) -> Void
    private var last: (code: String, seen: Date)?

    init(
        camera: any QRCamera, now: @escaping () -> Date = { Date() }, onCode: @escaping @MainActor (String) -> Void,
        onProblem: @escaping @MainActor (QRCodeScannerProblem) -> Void
    ) {
        self.camera = camera
        self.now = now
        self.onCode = onCode
        self.onProblem = onProblem
    }

    func start() async {
        guard await isAllowed() else { return onProblem(.denied) }
        // The screen may have gone while the system's question was open.
        if Task.isCancelled { return }
        do {
            try camera.start { [weak self] in self?.saw($0) }
        } catch {
            onProblem(.unavailable)
        }
    }

    func stop() {
        camera.stop()
    }

    private func isAllowed() async -> Bool {
        switch camera.authorization {
        case .granted: true
        case .denied: false
        case .undetermined: await camera.requestAuthorization()
        }
    }

    private func saw(_ code: String) {
        let time = now()
        let isNew = last.map { $0.code != code || time.timeIntervalSince($0.seen) > Self.forgetsAfter } ?? true
        last = (code, time)
        if isNew { onCode(code) }
    }
}
