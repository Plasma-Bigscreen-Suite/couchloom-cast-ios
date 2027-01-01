import CouchloomFeatures
import CouchloomProtocol
import SwiftUI

/// The volume as far as the TV can set it: a slider when it knows the level, buttons when it only knows
/// louder and quieter, else nothing. Never a guessed percentage.
struct VolumeControl: View {
    let playback: Playback
    @State private var scrubbing = Scrubbing()

    init(playback: Playback) { self.playback = playback }

    var body: some View {
        if let volume = playback.item?.volume {
            switch volume.mode {
            case .absolute: absolute(volume)
            case .step: steps(volume)
            default: EmptyView()
            }
        }
    }

    private func absolute(_ volume: Volume) -> some View {
        HStack(spacing: 10) {
            mute(volume)
            ControlSlider(
                label: "Volume on \(volume.target ?? "the TV")", value: volume.level ?? 0,
                words: { "\(Self.percent($0)) percent" }, commit: { playback.send(.setVolume($0)) },
                step: playback.stepVolume(up:), scrubbing: $scrubbing)
            Text("\(Self.percent(scrubbing.value ?? volume.level ?? 0))")
                .font(.headline.monospacedDigit())
                .frame(minWidth: 40)
                .accessibilityHidden(true)
        }
        .padding(10)
        .background(.raised, in: .rect(cornerRadius: 18))
    }

    private func steps(_ volume: Volume) -> some View {
        HStack {
            RoundButton(icon: "minus", label: "Volume down") { playback.send(.volumeDown) }
            VStack {
                Text(volume.target ?? "Volume").font(.subheadline.weight(.semibold))
                Text(volume.muted == true ? "Muted" : "Step volume").font(.footnote).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            mute(volume)
            RoundButton(icon: "plus", label: "Volume up") { playback.send(.volumeUp) }
        }
        .padding(10)
        .background(.raised, in: .rect(cornerRadius: 18))
    }

    private func mute(_ volume: Volume) -> some View {
        let muted = volume.muted == true
        return RoundButton(icon: muted ? "speaker.slash" : "speaker.wave.2", label: muted ? "Unmute" : "Mute") {
            playback.send(playback.muting)
        }
    }

    private static func percent(_ level: Double) -> Int { Int((min(max(level, 0), 1) * 100).rounded()) }
}
