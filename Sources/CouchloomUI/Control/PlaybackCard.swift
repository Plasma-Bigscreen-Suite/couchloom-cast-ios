import CouchloomFeatures
import SwiftUI

/// What is on the TV as the large card of Home and of the queue; nothing when nothing is.
/// A tap opens its controls: a sheet for music, pictures and a film's page, else the remote.
struct PlaybackCard: View {
    let context: FeatureContext
    let playback: Playback
    @State private var detail: Playback.Detail?

    init(context: FeatureContext, playback: Playback) {
        self.context = context
        self.playback = playback
    }

    var body: some View {
        if let item = playback.item {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                NowPlayingCard(
                    status: PlaybackWords.status(item.status), isPlaying: playback.isPlaying,
                    title: item.media.title ?? "Private",
                    subtitle: PlaybackWords.line(item.player.name, item.sender.name), progress: playback.fraction,
                    toggle: toggle, open: open
                ) { TVArtwork(context: context, path: item.media.artwork) }
            }
            .sheet(item: $detail) { PlaybackSheet(context: context, playback: playback, detail: $0) }
        }
    }

    private var toggle: NowPlayingCard<TVArtwork>.Toggle? {
        guard playback.can(playback.toggle) else { return nil }
        return .init(
            label: playback.isPlaying ? "Pause" : "Play", icon: playback.isPlaying ? "pause.fill" : "play.fill"
        ) { playback.send(playback.toggle) }
    }

    private func open() {
        if let there = playback.detail { detail = there } else { context.navigator.select(.remote) }
    }
}

/// The controls of what is on the TV. They go away when something of another kind takes its place.
struct PlaybackSheet: View {
    let context: FeatureContext
    let playback: Playback
    let detail: Playback.Detail
    @Environment(\.dismiss) private var dismiss

    init(context: FeatureContext, playback: Playback, detail: Playback.Detail) {
        self.context = context
        self.playback = playback
        self.detail = detail
    }

    var body: some View {
        NavigationStack {
            content
                .toolbar { CloseButton { dismiss() } }
                .toolbarTitleDisplayMode(.inline)
        }
        .noticesInSheet(context.navigator)
        .onChange(of: playback.detail) { if playback.detail != detail { dismiss() } }
    }

    @ViewBuilder private var content: some View {
        switch detail {
        case .music: MusicView(context: context, playback: playback) { leave(for: .queue) }
        case .slideshow: SlideshowView(context: context)
        case .ready:
            if let item = playback.item {
                ReadyInAppView(context: context, media: item.media, player: item.player.name) { leave(for: .remote) }
            }
        }
    }

    private func leave(for tab: AppTab) {
        dismiss()
        context.navigator.select(tab)
    }
}

extension View {
    /// Notices are shown under every sheet: one that stays open shows them itself.
    func noticesInSheet(_ navigator: Navigator) -> some View {
        overlay(alignment: .bottom) {
            if let notice = navigator.notice { NoticeBanner(text: notice.text).id(notice.id) }
        }
    }
}
