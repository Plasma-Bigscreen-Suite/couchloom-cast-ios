import CouchloomFeatures
import CouchloomProtocol
import SwiftUI

/// The TV shows the page of a film: a person chooses a source there (P18). It does not play yet, and
/// nothing here says that it does.
struct ReadyInAppView: View {
    let context: FeatureContext
    let media: Media
    let player: String
    let openRemote: () -> Void
    /// Nil: there is no other match to choose.
    var chooseAnother: (() -> Void)?

    var body: some View {
        ActionScreen {
            TVArtwork(context: context, path: media.artwork, icon: "film")
                .frame(width: 206, height: 298)
                .clipShape(.rect(cornerRadius: 16))
            VStack(spacing: 6) {
                Text(media.title ?? "").font(.title.bold()).accessibilityAddTraits(.isHeader)
                if let subtitle = media.subtitle { Text(subtitle).foregroundStyle(.secondary) }
            }
            .multilineTextAlignment(.center)
            StatusPanel(
                title: "Ready in \(player)",
                text: "Choose a source on \(context.tv.tv.name) to start the \(isMovie ? "movie" : "episode").")
        } actions: {
            WideButton("Open remote", icon: "appletvremote.gen4", action: openRemote)
            if let chooseAnother {
                WideButton("Choose another match", icon: "magnifyingglass", kind: .secondary, action: chooseAnother)
            }
        }
        .navigationTitle(isMovie ? "Movie details" : "Episode details")
    }

    private var isMovie: Bool { media.type == .movie }
}

/// What the TV says about a cast. VoiceOver reads it when it changes.
struct StatusPanel: View {
    let title: String
    var text: String?
    var isCaution = false
    var isWaiting = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            if isWaiting {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: isCaution ? "exclamationmark.triangle" : "checkmark.circle")
                    .foregroundStyle(isCaution ? .caution : .loom)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                if let text { Text(text).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(18)
        .background(isCaution ? .cautionTint : .loomTint, in: .rect(cornerRadius: 18))
        .accessibilityElement(children: .combine)
        .onChange(of: title) { AccessibilityNotification.Announcement(title).post() }
    }
}
