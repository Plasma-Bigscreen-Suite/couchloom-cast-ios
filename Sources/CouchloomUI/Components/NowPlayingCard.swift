import SwiftUI

/// The large card of what is on the TV. It only draws: the words, the picture and what the button does come
/// from the screen that shows it.
struct NowPlayingCard<Artwork: View>: View {
    /// The button on the card: "Pause" or "Play".
    struct Toggle {
        var label: String
        var icon: String
        var action: () -> Void
    }

    /// Such as "Now playing". Only for what the TV has confirmed.
    let status: String
    /// The status is marked as going on.
    var isPlaying = false
    let title: String
    var subtitle: String?
    /// 0 to 1; nil for what has no length.
    var progress: Double?
    var toggle: Toggle?
    let open: () -> Void
    @ViewBuilder let artwork: Artwork

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(status, systemImage: isPlaying ? "waveform" : "tv")
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(.black.opacity(0.7), in: .capsule)
            Spacer(minLength: 40)
            HStack(alignment: .bottom, spacing: 12) {
                Button(action: open) { words }.buttonStyle(.plain).accessibilityHint("Opens the controls")
                if let toggle {
                    RoundButton(icon: toggle.icon, label: toggle.label, isPrimary: true, action: toggle.action)
                }
            }
            if let progress {
                ProgressView(value: min(max(progress, 0), 1))
                    .accessibilityLabel("Played")
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, minHeight: 208)
        // Light text on a darkened picture, whatever the appearance.
        .foregroundStyle(.white)
        .background { artwork.overlay(shade).accessibilityHidden(true) }
        .clipShape(.rect(cornerRadius: 20))
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.title2.bold())
            if let subtitle { Text(subtitle).font(.callout) }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(.rect)
    }

    private var shade: some View {
        LinearGradient(colors: [.black.opacity(0.35), .black.opacity(0.85)], startPoint: .top, endPoint: .bottom)
    }
}
