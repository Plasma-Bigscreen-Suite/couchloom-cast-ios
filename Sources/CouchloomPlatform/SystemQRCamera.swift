#if os(iOS)
    @preconcurrency import AVFoundation
    import UIKit

    /// `AVCaptureSession` reading QR codes. The simulator has no camera, so this file is left out of
    /// the coverage gate (docs/COVERAGE.md) and holds the calls and nothing else.
    @MainActor final class SystemQRCamera: NSObject, PreviewingQRCamera {
        private final class PreviewView: UIView {
            override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
            var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
        }

        private struct Unavailable: Error {}

        /// Starting and stopping a session blocks, so it happens here and in order.
        private static let queue = DispatchQueue(label: "couchloom.camera")

        private let view = PreviewView()
        private var session: AVCaptureSession?
        private var rotation: AVCaptureDevice.RotationCoordinator?
        private var rotationObserver: NSKeyValueObservation?
        private var onCode: (@MainActor (String) -> Void)?

        var preview: UIView { view }

        var authorization: CameraAuthorization {
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: .granted
            case .notDetermined: .undetermined
            default: .denied
            }
        }

        func requestAuthorization() async -> Bool {
            await AVCaptureDevice.requestAccess(for: .video)
        }

        func start(onCode: @escaping @MainActor (String) -> Void) throws {
            guard let device = AVCaptureDevice.default(for: .video) else { throw Unavailable() }
            let session = AVCaptureSession()
            let input = try AVCaptureDeviceInput(device: device)
            let output = AVCaptureMetadataOutput()
            guard session.canAddInput(input) else { throw Unavailable() }
            session.addInput(input)
            guard session.canAddOutput(output) else { throw Unavailable() }
            session.addOutput(output)
            guard output.availableMetadataObjectTypes.contains(.qr) else { throw Unavailable() }
            output.setMetadataObjectsDelegate(self, queue: .main)
            output.metadataObjectTypes = [.qr]

            self.onCode = onCode
            self.session = session
            view.previewLayer.session = session
            view.previewLayer.videoGravity = .resizeAspectFill
            let rotation = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: view.previewLayer)
            self.rotation = rotation
            rotationObserver = rotation.observe(
                \.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]
            ) { [weak self] _, _ in
                Task { @MainActor in self?.levelPreview() }
            }
            Self.run(session) { $0.startRunning() }
        }

        func stop() {
            onCode = nil
            rotationObserver = nil
            rotation = nil
            if let session { Self.run(session) { $0.stopRunning() } }
            session = nil
        }

        private func levelPreview() {
            guard let angle = rotation?.videoRotationAngleForHorizonLevelPreview,
                let connection = view.previewLayer.connection, connection.isVideoRotationAngleSupported(angle)
            else { return }
            connection.videoRotationAngle = angle
        }

        private func saw(_ codes: [String]) {
            for code in codes { onCode?(code) }
        }

        private static func run(
            _ session: AVCaptureSession, _ body: @escaping @Sendable (AVCaptureSession) -> Void
        ) {
            nonisolated(unsafe) let session = session
            queue.async { body(session) }
        }
    }

    extension SystemQRCamera: AVCaptureMetadataOutputObjectsDelegate {
        nonisolated func metadataOutput(
            _ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject],
            from connection: AVCaptureConnection
        ) {
            let codes = metadataObjects.compactMap { ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }
            // The delegate's queue is the main one.
            MainActor.assumeIsolated { saw(codes) }
        }
    }
#endif
