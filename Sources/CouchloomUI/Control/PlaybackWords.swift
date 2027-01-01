import CouchloomProtocol

/// How the app speaks about what is on the TV.
enum PlaybackWords {
    /// Only what plays as far as the TV knows is "Now playing".
    static func status(_ status: CastStatus) -> String {
        switch status {
        case .playing: "Now playing"
        case .paused: "Paused"
        case .ready: "Ready"
        case .opening: "Opening…"
        case .queued: "Queued"
        case .awaitingApproval: "Waiting for the TV"
        case .ended: "Ended"
        case .declined: "Declined on the TV"
        case .expired: "Expired"
        case .canceled: "Canceled"
        case .failed: "Couldn’t play"
        default: status.rawValue
        }
    }

    /// The parts that are there, with a dot between them.
    static func line(_ parts: String?...) -> String {
        parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    static func count(_ number: Int, _ one: String, _ many: String) -> String {
        "\(number) \(number == 1 ? one : many)"
    }
}
