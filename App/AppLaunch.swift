import CouchloomFeatures
import CouchloomPlatform
import CouchloomUI
import SwiftUI

/// What one start of the app consists of: the environment it runs in and the first view.
@MainActor struct AppLaunch {
    let environment: AppEnvironment
    let root: AnyView

    init(environment variables: [String: String]) {
        #if DEBUG
            // Only a debug build can be pointed at a test's receiver.
            if let scenario = UITestScenario(environment: variables) {
                environment = .uiTest(scenario)
                if let shared = scenario.shared {
                    root = AnyView(ShareSheetStage(environment: environment, shared: shared, storage: scenario.storage))
                    return
                }
                root =
                    scenario.showsProbe ? AnyView(ReceiverProbeView(environment: environment)) : Self.app(environment)
                return
            }
        #endif
        environment = .live()
        root = Self.app(environment)
    }

    private static func app(_ environment: AppEnvironment) -> AnyView {
        AnyView(AppView(model: AppModel(services: AppServices(environment)), parts: AppParts(environment)))
    }
}

extension AppServices {
    @MainActor init(_ environment: AppEnvironment) {
        self.init(
            pairedTVs: environment.pairedTVs, credentials: environment.credentials, settings: environment.settings,
            discovery: environment.discovery, resolver: environment.resolver, transports: environment.transports,
            microphone: environment.microphone,
            feedback: { [haptics = environment.haptics] in haptics.play(Haptic($0)) },
            deviceName: UIDevice.current.name)
    }
}

extension AppParts {
    init(_ environment: AppEnvironment) {
        self.init(
            scanner: { [reader = environment.scanner] onCode, onProblem in
                reader.view(onCode) { onProblem(ScannerProblem($0)) }
            },
            version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as! String)
    }
}

extension Haptic {
    init(_ feedback: Feedback) {
        self =
            switch feedback {
            case .press: .press
            case .hold: .hold
            case .confirm: .confirm
            case .reject: .reject
            }
    }
}

extension ScannerProblem {
    init(_ problem: QRCodeScannerProblem) {
        self =
            switch problem {
            case .denied: .denied
            case .unavailable: .unavailable
            }
    }
}
