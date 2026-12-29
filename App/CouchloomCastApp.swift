import SwiftUI

@main
struct CouchloomCastApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate
    private let launch = AppLaunch(environment: ProcessInfo.processInfo.environment)

    var body: some Scene {
        WindowGroup {
            launch.root
        }
    }
}
