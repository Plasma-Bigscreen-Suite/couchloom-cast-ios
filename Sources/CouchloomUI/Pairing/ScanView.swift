import CouchloomFeatures
import SwiftUI

/// Why the scanner shows no picture.
public enum ScannerProblem: Sendable, Equatable {
    /// The person does not let the app use the camera.
    case denied
    /// This device has no camera the app can use.
    case unavailable
}

/// Makes the view that reads QR codes: the app gives the camera, a test what it wants.
public typealias ScannerMaker =
    @MainActor (
        _ onCode: @escaping @MainActor (String) -> Void, _ onProblem: @escaping @MainActor (ScannerProblem) -> Void
    ) -> AnyView

/// Scan the TV code. The camera runs only while this is on screen.
struct ScanView: View {
    let model: PairingModel
    let scanner: ScannerMaker
    @State private var problem: ScannerProblem?
    @Environment(\.openURL) private var openURL

    init(model: PairingModel, scanner: @escaping ScannerMaker) {
        self.model = model
        self.scanner = scanner
    }

    var body: some View {
        ActionScreen {
            Text("On the TV, open Pair a phone and point your camera at the code.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            switch problem {
            case nil:
                scanner({ model.scanned($0) }, { problem = $0 })
                    .aspectRatio(1, contentMode: .fit)
                    .clipShape(.rect(cornerRadius: 20))
                    .overlay { RoundedRectangle(cornerRadius: 20).stroke(.loom, lineWidth: 2) }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Camera viewfinder")
            case .denied:
                InfoNote(
                    "Camera access is off. Allow it to scan, or type the code shown on the TV. The camera is used only on this screen and nothing is uploaded.",
                    icon: "camera", isCaution: true)
            case .unavailable:
                InfoNote("The camera can’t be used right now. Type the code shown on the TV instead.", icon: "camera")
            }
            if model.isWrongCode {
                InfoNote(
                    "That isn’t a Couchloom Cast pairing code. On the TV choose Pair a phone.",
                    icon: "exclamationmark.circle", isCaution: true)
            }
        } actions: {
            if problem == .denied { WideButton("Allow camera", icon: "camera") { openURL(.appSettings) } }
            WideButton("Enter the code instead", kind: .secondary) { model.leaveScanner() }
        }
        .navigationTitle("Scan the TV code")
    }
}
