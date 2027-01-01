import CouchloomFeatures
import CouchloomProtocol
import SwiftUI

/// The controls of music (P17): only what the player says it can do.
struct MusicView: View {
    let context: FeatureContext
    let playback: Playback
    let openQueue: () -> Void
    @State private var scrubbing = Scrubbing()

    init(context: FeatureContext, playback: Playback, openQueue: @escaping () -> Void) {
        self.context = context
        self.playback = playback
        self.openQueue = openQueue
    }

    var body: some View {
        ScrollView {
            if let item = playback.item {
                VStack(spacing: 24) {
                    TVArtwork(context: context, path: item.media.artwork, icon: "music.note")
                        .aspectRatio(1, contentMode: .fit)
                        .frame(maxWidth: 340)
                        .clipShape(.rect(cornerRadius: 18))
                    words(item)
                    TimelineView(.periodic(from: .now, by: 1)) { _ in position(item) }
                    buttons
                    VolumeControl(playback: playback)
                    if let target = item.volume?.target {
                        Label("Playing on \(target)", systemImage: "hifispeaker")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(20)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
        }
        .navigationTitle("Now playing")
    }

    private func words(_ item: NowPlaying) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(item.media.title ?? "").font(.title.bold()).accessibilityAddTraits(.isHeader)
                if let subtitle = item.media.subtitle { Text(subtitle).foregroundStyle(.secondary) }
                Text(PlaybackWords.line(context.tv.tv.name, item.player.name))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            RoundButton(icon: "music.note.list", label: "Queue", action: openQueue)
        }
    }

    @ViewBuilder private func position(_ item: NowPlaying) -> some View {
        if let duration = item.duration, let fraction = playback.fraction {
            VStack(spacing: 4) {
                if playback.can(.seekBy(0)) {
                    ControlSlider(
                        label: "Seek", value: fraction, words: { TimeText.of($0 * duration) },
                        commit: { playback.send(.seek($0 * duration)) }, step: playback.stepPosition(forward:),
                        scrubbing: $scrubbing)
                } else {
                    ProgressView(value: fraction).accessibilityLabel("Played")
                }
                HStack {
                    Text(TimeText.of((scrubbing.value ?? fraction) * duration))
                    Spacer()
                    Text(TimeText.of(duration))
                }
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
            }
        }
    }

    private var buttons: some View {
        HStack {
            button(.shuffle, "shuffle", "Shuffle")
            button(.previous, "backward.fill", "Previous")
            RoundButton(
                icon: playback.isPlaying ? "pause.fill" : "play.fill", label: playback.isPlaying ? "Pause" : "Play",
                isPrimary: true
            ) { playback.send(playback.toggle) }
            .disabled(!playback.can(playback.toggle))
            button(.next, "forward.fill", "Next")
            button(.repeat, "repeat", "Repeat")
        }
        .controlsStayWhole()
    }

    /// Keeps its place when the player cannot do it.
    private func button(_ control: PlaybackControl, _ icon: String, _ label: String) -> some View {
        RoundButton(icon: icon, label: label) { playback.send(control) }
            .opacity(playback.can(control) ? 1 : 0)
            .disabled(!playback.can(control))
            .accessibilityHidden(!playback.can(control))
            .frame(maxWidth: .infinity)
    }
}
