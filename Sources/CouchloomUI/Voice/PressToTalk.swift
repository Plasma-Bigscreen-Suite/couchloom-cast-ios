import SwiftUI

/// One button for tap and hold: it says when the finger goes down and when it goes up, and leaves the
/// difference to the request. The finger may slide while it holds, and a panel that opens over the button
/// does not take the press away. VoiceOver and a keyboard make a tap, so holding is never needed.
struct PressToTalk: ViewModifier {
    let label: String
    var value = ""
    let down: () -> Void
    /// With the time the finger was on it, by the touch's own clock: a busy app hears of both ends late, and
    /// not equally late. Nil when it is not known.
    let up: (Duration?) -> Void
    /// The button went away under the finger, or the system took the touch.
    let lost: (Duration?) -> Void

    func body(content: Content) -> some View {
        content
            .overlay { touches }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityValue(value)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, tap)
    }

    /// What VoiceOver and a keyboard do instead of touching.
    func tap() {
        down()
        up(.zero)
    }

    @ViewBuilder private var touches: some View {
        #if os(iOS)
            TouchArea(down: down, up: up, lost: lost)
        #endif
    }
}

#if os(iOS)
    import UIKit

    /// SwiftUI's gestures end without a word when a scroll view or a sheet takes them; UIKit always says how
    /// a touch ended.
    private struct TouchArea: UIViewRepresentable {
        let down: () -> Void
        let up: (Duration?) -> Void
        let lost: (Duration?) -> Void

        func makeUIView(context: Context) -> TouchControl {
            let control = TouchControl()
            // The view under it speaks for both.
            control.isAccessibilityElement = false
            return control
        }

        func updateUIView(_ control: TouchControl, context: Context) {
            control.isOn = context.environment.isEnabled
            control.down = down
            control.up = up
            control.lost = lost
        }
    }

    final class TouchControl: UIControl {
        var isOn = true
        var down = {}
        var up: (Duration?) -> Void = { _ in }
        var lost: (Duration?) -> Void = { _ in }
        private var isPressed = false
        private var began: TimeInterval?

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard isOn, !isPressed else { return }
            isPressed = true
            began = event?.timestamp
            down()
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {}

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { end(event, up) }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { end(event, lost) }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { end(nil, lost) }
        }

        /// Neither scrolling nor pulling the panel down begins on a finger that talks. A quick swipe that only
        /// starts here still scrolls: a scroll view keeps such a touch to itself.
        override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool { !isPressed }

        private func end(_ event: UIEvent?, _ tell: (Duration?) -> Void) {
            guard isPressed else { return }
            isPressed = false
            if let began, let ended = event?.timestamp { tell(.seconds(ended - began)) } else { tell(nil) }
        }
    }
#endif
