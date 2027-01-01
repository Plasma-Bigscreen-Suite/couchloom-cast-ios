import CouchloomFeatures
import SwiftUI

/// A slider for something at the TV. What it was moved to is sent once, when the finger leaves it.
struct ControlSlider: View {
    let label: String
    /// 0 to 1, as the TV says.
    let value: Double
    /// What VoiceOver says of a value.
    let words: (Double) -> String
    let commit: (Double) -> Void
    /// A step up or down with VoiceOver.
    let step: (Bool) -> Void
    @Binding var scrubbing: Scrubbing

    private var shown: Double { min(max(scrubbing.value ?? value, 0), 1) }

    var body: some View {
        Slider(
            value: Binding {
                shown
            } set: {
                scrubbing.drag(to: $0)
            }
        ) { held in
            if let new = scrubbing.hold(held) { commit(new) }
        }
        .frame(minHeight: 44)
        .onChange(of: value) { scrubbing.follow() }
        // When the TV refuses, its value does not change.
        .task(id: scrubbing.isHeld) {
            try? await Task.sleep(for: .seconds(3))
            scrubbing.follow()
        }
        .accessibilityLabel(label)
        .accessibilityValue(words(shown))
        .accessibilityAdjustableAction { step($0 == .increment) }
    }
}
