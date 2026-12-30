import CouchloomFeatures
import CouchloomUI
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

/// The app's screens, with what the system tells the app: that it is in front, and the quick action of the
/// Home Screen.
struct AppView: View {
    let model: AppModel
    let parts: AppParts
    var actions = QuickActions.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        RootView(model: model, parts: parts)
            .task { await model.start() }
            // Not while it is only inactive, as under one of the system's own questions.
            .onChange(of: scenePhase == .background, initial: true) { model.setActive(scenePhase != .background) }
            .onChange(of: next, initial: true) { if next != nil { act() } }
            // What the share sheet left while no TV could take it.
            .onChange(of: isInFront, initial: true) { if isInFront { Task { await model.takeWaitingShare() } } }
    }

    private var isInFront: Bool { scenePhase == .active && model.phase != .loading }
    /// The action itself, so that one right after another is not missed.
    private var next: QuickAction? { model.phase == .loading ? nil : actions.pending }

    /// Without a TV there is nothing to control or to send to: the app just opens.
    private func act() {
        guard let action = actions.take(), model.phase == .ready else { return }
        switch action {
        case .remote: model.navigator.select(.remote)
        case .sendLink: model.navigator.open(.sendLink, in: .home)
        }
    }
}
