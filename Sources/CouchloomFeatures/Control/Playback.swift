import CouchloomClient
import CouchloomProtocol
import Foundation
import Observation

/// What is on the TV now, and controlling it: for every screen that shows it.
@MainActor @Observable public final class Playback {
    /// The screen with the controls for what is on the TV.
    public enum Detail: Sendable, Hashable, Identifiable {
        case music
        case slideshow
        /// An app shows a title, and a person starts it at the TV.
        case ready
        public var id: Self { self }
    }

    @ObservationIgnored private let context: FeatureContext

    public init(_ context: FeatureContext) { self.context = context }

    private var snapshot: Snapshot? { context.tv.snapshot }

    /// Nil when nothing is on the TV, and for somebody's private session.
    public var item: NowPlaying? { snapshot?.nowPlaying?.value }
    /// Somebody else plays something and keeps it private.
    public var isPrivate: Bool { snapshot?.nowPlaying == .hidden }
    public var isPlaying: Bool { item?.status == .playing }

    /// Nil: the remote is the place for it.
    public var detail: Detail? {
        if snapshot?.photos?.value != nil { return .slideshow }
        guard let item else { return nil }
        if item.media.type.rawValue.hasPrefix("music") { return .music }
        return item.status == .ready && item.media.type.isFilm ? .ready : nil
    }

    // MARK: Where it is

    /// In seconds, now.
    public var position: Double? { item?.position(at: context.timing.now()) }

    /// How much of it has played, 0 to 1; nil for what has no length.
    public var fraction: Double? {
        guard let duration = item?.duration, duration > 0 else { return nil }
        return min(max((position ?? 0) / duration, 0), 1)
    }

    // MARK: Controlling it

    /// The player says that it can do this.
    public func can(_ control: PlaybackControl) -> Bool {
        guard let item else { return false }
        let hasVolume = item.volume?.mode == .absolute || item.volume?.mode == .step
        return switch control {
        case .play: item.can(.play)
        case .pause: item.can(.pause)
        case .stop: item.can(.stop)
        case .next: item.can(.next)
        case .previous: item.can(.previous)
        case .seek, .seekBy: item.can(.seek) && !item.media.live
        case .setVolume: item.volume?.mode == .absolute
        case .volumeUp, .volumeDown, .mute, .unmute: hasVolume
        case .captions: item.can(.captions)
        case .shuffle: item.can(.shuffle)
        case .repeat: item.can(.repeat)
        }
    }

    /// Pause while it plays, else play.
    public var toggle: PlaybackControl { isPlaying ? .pause : .play }
    public var muting: PlaybackControl { item?.volume?.muted == true ? .unmute : .mute }

    /// For the item the person sees: the TV refuses when another took its place meanwhile.
    public func send(_ control: PlaybackControl) {
        guard let id = item?.itemID, can(control) else { return }
        context.feedback(.press)
        Task { await context.request { client throws(ReceiverError) in try await client.control(control, itemID: id) } }
    }

    /// One step of the volume for VoiceOver's swipe up or down.
    public func stepVolume(up: Bool) { send(.setVolume((item?.volume?.level ?? 0) + (up ? 0.05 : -0.05))) }

    /// Ten seconds of the position for VoiceOver's swipe up or down.
    public func stepPosition(forward: Bool) { send(.seekBy(forward ? 10 : -10)) }
}

extension MediaType {
    /// A film, a series or an episode: an app shows its page first.
    public var isFilm: Bool { self == .movie || self == .series || self == .episode }
}
