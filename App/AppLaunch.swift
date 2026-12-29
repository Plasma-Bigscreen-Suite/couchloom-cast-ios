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
                root = scenario.showsProbe ? AnyView(ReceiverProbeView(environment: environment)) : Self.firstScreen
                return
            }
        #endif
        environment = .live()
        root = Self.firstScreen
    }

    private static var firstScreen: AnyView { AnyView(WelcomeView()) }
}
