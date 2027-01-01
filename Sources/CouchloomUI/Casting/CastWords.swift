import CouchloomClient
import CouchloomProtocol

/// How far a cast has come, in words, from what the TV reports. Nothing here says that something is on
/// the TV before the TV does.
struct CastWords {
    let stage: CastStage
    var detail: CastDetail?
    let tv: String
    /// The name of the app, or "the TV app".
    let player: String

    var headline: String {
        switch stage {
        case .sending: "Sending to \(tv)…"
        case .checking: "Checking with \(tv)…"
        case .awaitingApproval:
            detail?.code == "choose_match" ? "Choose the right title on the TV." : "Waiting for approval on the TV."
        case .resolving: "Finding it on \(tv)…"
        case .opening: "Opening in \(player)…"
        case .searching: "Searching in \(player)…"
        case .queued: "Added to the queue on \(tv)."
        case .ready:
            switch detail?.shown {
            case .search?: "Searching in \(player)."
            case .app?: "Opened \(player)."
            default: "Opened in \(player)."
            }
        case .playing: "Playing in \(player)."
        case .paused: "Paused in \(player)."
        case .partial: "Partly opened on \(tv)"
        case .ended: "Finished on \(tv)."
        case .declined: "Declined on \(tv)."
        case .expired: "Nobody answered on \(tv) in time."
        case .canceled: "Canceled on \(tv)."
        case .failed: "Couldn’t open on \(tv)"
        case .notReceived: "\(tv) doesn’t have this cast"
        case .unconfirmed: "\(tv) hasn’t confirmed this"
        }
    }

    /// What there is to know beyond the headline.
    var note: String? {
        switch stage {
        case .queued: said ?? "It will play when its turn comes."
        case .checking: "It may already be there, so it isn’t sent again."
        case .awaitingApproval: "Someone at the TV can play this now, queue it or decline."
        case .searching: "Pick the right result on the TV."
        case .ready: detail?.shown == .search ? "Pick the right result on the TV." : nil
        case .partial:
            detail?.partial.flatMap { $0.message.isEmpty ? nil : $0.message }
                ?? "It is playing, but \(player) could not open."
        case .failed: said ?? "\(player.prefix(1).uppercased() + player.dropFirst()) couldn’t open this."
        case .notReceived: "It probably never arrived. You can send it again: the TV won’t open it twice."
        case .unconfirmed: "Look at the TV before you send it again: it may have opened."
        default: nil
        }
    }

    private var said: String? { detail.flatMap { $0.message.isEmpty ? nil : $0.message } }

    /// It is, or may still be, all right.
    var isCaution: Bool { !stage.isPending && !stage.isSuccess }
}

/// How the app speaks about something before it is sent.
enum PreviewWords {
    /// Where it comes from; for a search, where it searches.
    static func source(_ media: Media, _ player: String?) -> String? {
        guard media.isSearch else { return media.source }
        return PlaybackWords.line(player.map { "Search in \($0)" } ?? "Search", media.source)
    }

    static func line(_ media: Media, _ player: String?) -> String {
        let subtitle = media.isSearch ? nil : media.subtitle?.components(separatedBy: " · ").first
        return PlaybackWords.line(source(media, player), subtitle)
    }

    static func label(_ media: Media) -> String { media.label ?? "Untitled" }

    /// Why an app cannot open anything now.
    static func problem(_ player: PlayerChoice) -> String? {
        switch player.availability {
        case .uncontrollable?: "\(player.name) is installed but cannot be controlled."
        case .unreachable?: "\(player.name) isn’t answering right now."
        case .missing?: "\(player.name) isn’t installed on this TV."
        default: nil
        }
    }

    static func about(_ player: PlayerChoice) -> String {
        if let known = player.note ?? problem(player) { return known }
        if player.isDefault { return "Current default" }
        return player.verified ? "Plays on the TV" : "Opens the page; playback isn’t confirmed"
    }

    /// What the choice of an app is kept for.
    static func kind(_ media: Media) -> String {
        media.source ?? media.type.rawValue.replacingOccurrences(of: "_", with: " ")
    }
}
