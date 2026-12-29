/// What the person feels, by meaning.
public enum Haptic: Sendable, CaseIterable {
    /// A key of the remote, the microphone button going down.
    case press
    /// The press became a hold.
    case hold
    /// It worked, or the TV took over.
    case confirm
    /// It did not work.
    case reject
}

/// Plays a `Haptic`. A value and not a protocol, so a test passes a closure that collects them.
public struct Haptics: Sendable {
    public let play: @MainActor @Sendable (Haptic) -> Void

    public init(play: @escaping @MainActor @Sendable (Haptic) -> Void) {
        self.play = play
    }
}

#if os(iOS)
    import UIKit

    extension Haptics {
        /// The device's own, where it has them; an iPad plays nothing.
        public static let system = Haptics { haptic in
            switch haptic {
            case .press: UIImpactFeedbackGenerator(style: .light).impactOccurred()
            case .hold: UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            case .confirm: UINotificationFeedbackGenerator().notificationOccurred(.success)
            case .reject: UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
        }
    }
#endif
