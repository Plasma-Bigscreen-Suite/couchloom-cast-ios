import CouchloomFeatures
import SwiftUI

/// A link on its way to the TV without a preview: how far it is, and what can still be done.
struct QuickShareView: View {
    let words: QuickShareWords
    let press: (QuickShareWords.Action) -> Void
    /// Closes the sheet.
    let close: () -> Void
    @Environment(\.accessibilityVoiceOverEnabled) private var isSpoken

    /// How long the good news stays.
    static let stay = Duration.seconds(8)

    var body: some View {
        ActionScreen {
            VStack(spacing: 16) {
                if words.look == .working {
                    ProgressView().controlSize(.large).frame(height: 104)
                } else {
                    HeroIcon(icon: icon, isCaution: words.look == .caution)
                }
                Text(words.heading).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                if let title = words.title { Text(title) }
                if let note = words.note { Text(note).foregroundStyle(.secondary) }
            }
            .multilineTextAlignment(.center)
            .padding(.top, 24)
        } actions: {
            ForEach(words.actions) { action in
                WideButton(action.rawValue, kind: action == words.actions.first ? .primary : .secondary) {
                    switch action {
                    case .cancel, .close, .done: close()
                    case .undo, .change, .again, .show, .remote: press(action)
                    }
                }
            }
        }
        .onChange(of: words.heading) { _, heading in AccessibilityNotification.Announcement(heading).post() }
        .task(id: words.closesByItself) {
            // Somebody who listens needs more time, and closes it.
            guard words.closesByItself, !isSpoken else { return }
            if (try? await Task.sleep(for: Self.stay)) != nil { close() }
        }
    }

    private var icon: String {
        switch words.look {
        case .success: "checkmark"
        case .caution: "exclamationmark.triangle"
        case .working, .neutral: "tv"
        }
    }
}
