import UIKit

/// The Home Screen quick actions (`UIApplicationShortcutItems` in `Info.plist`).
enum QuickAction: String, Sendable, CaseIterable {
    case remote = "io.github.plasmabigscreensuite.couchloomcast.remote"
    case sendLink = "io.github.plasmabigscreensuite.couchloomcast.send-link"
}

/// Holds the quick action the person chose until the screens take it, which may be only after the
/// app has started and connected.
@MainActor final class QuickActions {
    static let shared = QuickActions()

    private(set) var pending: QuickAction?
    private var arrived: AsyncStream<Void>.Continuation?

    /// False for an item that is not one of ours.
    @discardableResult func choose(_ item: UIApplicationShortcutItem?) -> Bool {
        guard let action = item.flatMap({ QuickAction(rawValue: $0.type) }) else { return false }
        pending = action
        arrived?.yield()
        return true
    }

    /// Ticks once at the beginning and then for every action. For one listener, the newest: the app has one
    /// window. Not an observed property: SwiftUI's `onChange` misses an action that comes in the same frame
    /// as the one before it, which then waits for ever.
    func arrivals() -> AsyncStream<Void> {
        let (ticks, arrived) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        arrived.yield()
        self.arrived = arrived
        return ticks
    }

    /// The chosen action, once.
    func take() -> QuickAction? {
        defer { pending = nil }
        return pending
    }
}

/// SwiftUI has no quick actions: the one that starts the app arrives with the scene's options, one
/// for the running app at the scene's delegate.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication, configurationForConnecting session: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        QuickActions.shared.choose(options.shortcutItem)
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
}

final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(
        _ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem,
        completionHandler: @escaping (Bool) -> Void
    ) {
        completionHandler(QuickActions.shared.choose(shortcutItem))
    }
}
