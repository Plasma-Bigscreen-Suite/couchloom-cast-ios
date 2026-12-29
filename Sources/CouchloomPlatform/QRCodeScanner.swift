import SwiftUI

/// Makes the view that reads QR codes. The features get this value, not the camera, so a UI test
/// can put a view in its place that "reads" what the test wants.
public struct QRCodeReader: Sendable {
    public typealias MakeView =
        @MainActor @Sendable (
            _ onCode: @escaping @MainActor (String) -> Void,
            _ onProblem: @escaping @MainActor (QRCodeScannerProblem) -> Void
        ) -> AnyView

    /// The view to show. `onCode` gets the text of each code once while it stays in the picture.
    public let view: MakeView

    public init(view: @escaping MakeView) {
        self.view = view
    }
}

#if os(iOS)
    import UIKit

    extension QRCodeReader {
        /// The device's camera.
        public static let camera = QRCodeReader { onCode, onProblem in
            AnyView(QRCodeScanner(onCode: onCode, onProblem: onProblem))
        }
    }

    /// The camera's picture, reading QR codes while it is on screen. It asks for the camera when it
    /// appears and uses it for nothing else: no picture is kept.
    public struct QRCodeScanner: View {
        // Both from the first init of this view: a later one, when a parent updates, is ignored.
        @State private var camera: any PreviewingQRCamera
        @State private var scan: QRScan

        public init(
            onCode: @escaping @MainActor (String) -> Void,
            onProblem: @escaping @MainActor (QRCodeScannerProblem) -> Void
        ) {
            self.init(camera: SystemQRCamera(), onCode: onCode, onProblem: onProblem)
        }

        init(
            camera: any PreviewingQRCamera, onCode: @escaping @MainActor (String) -> Void,
            onProblem: @escaping @MainActor (QRCodeScannerProblem) -> Void
        ) {
            _camera = State(initialValue: camera)
            _scan = State(initialValue: QRScan(camera: camera, onCode: onCode, onProblem: onProblem))
        }

        public var body: some View {
            CameraPreview(preview: camera.preview)
                .task { await scan.start() }
                .onDisappear { scan.stop() }
        }
    }

    /// A camera that shows what it sees.
    @MainActor protocol PreviewingQRCamera: QRCamera {
        var preview: UIView { get }
    }

    private struct CameraPreview: UIViewRepresentable {
        let preview: UIView

        func makeUIView(context: Context) -> UIView { preview }
        func updateUIView(_ view: UIView, context: Context) {}
    }
#endif
