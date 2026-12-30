import CouchloomCore
import CouchloomProtocol

/// Quick share: a shared link goes straight to the TV when there is nothing to choose. Whenever there is a
/// choice the person gets the preview instead, and nothing is sent until they decide.
public enum QuickShare {
    /// Which TV a share goes to.
    public enum Target: Sendable, Equatable {
        case tv(PairedTV)
        /// It was removed, or its identity changed.
        case needsPairing(PairedTV)
        case choose
        case noTV
    }

    /// The default TV for sharing, else the only one. A default that is no longer paired is never replaced by
    /// another TV, and there is no guess between several: the person chooses.
    public static func target(_ tvs: [PairedTV], defaultID: String?) -> Target {
        if tvs.isEmpty { return .noTV }
        let named = tvs.first { $0.id == defaultID } ?? (defaultID == nil && tvs.count == 1 ? tvs[0] : nil)
        return named.map(target) ?? .choose
    }

    public static func target(_ tv: PairedTV) -> Target {
        tv.identityChanged || tv.revoked ? .needsPairing(tv) : .tv(tv)
    }

    public enum Decision: Sendable, Equatable {
        /// The first candidate, with this action and its default player.
        case send(CastAction, player: String)
        /// There is something to choose.
        case preview
        /// The TV cannot open it and offers no choice: why. Nothing is sent.
        case blocked(String)
    }

    static let nothingFound = "This TV can’t open that link."

    /// Sends only one unambiguous candidate with a default player and an action this device may use. A search
    /// the TV puts first counts as that one, whatever follows it: it plays nothing.
    public static func decide(_ resolved: Resolved, you: You?) -> Decision {
        let reason = resolved.problem.flatMap { $0.message.isEmpty ? nil : $0.message }
        guard let first = resolved.candidates.first, resolved.previewID != nil else {
            return .blocked(reason ?? nothingFound)
        }
        let unusable = resolved.candidates.compactMap { blocked($0.players) }
        if unusable.count == resolved.candidates.count { return .blocked(reason ?? unusable[0]) }
        guard resolved.problem == nil, !resolved.ambiguous,
            resolved.candidates.count == 1 || first.media.isSearch,
            let player = first.players.first(where: { $0.isDefault && $0.isUsable }),
            let you, you.role != .guest, let action = action(first.actions, you.permissions.interrupt)
        else { return .preview }
        return .send(action, player: player.id)
    }

    /// What the first button of the preview does.
    private static func action(_ offered: [CastAction], _ rule: InterruptRule) -> CastAction? {
        if rule == .playNow, offered.contains(.playNow) { return .playNow }
        return (rule == .playNow || rule == .ask) && offered.contains(.ask) ? .ask : nil
    }

    /// When none of the players can be used: what is wrong, of an installed one if there is one.
    private static func blocked(_ players: [PlayerChoice]) -> String? {
        guard !players.contains(where: \.isUsable),
            let player = players.first(where: { $0.availability != .missing }) ?? players.first
        else { return nil }
        return switch player.availability {
        case .uncontrollable?: "\(player.name) is installed but cannot be controlled."
        case .missing?: "\(player.name) isn’t installed on this TV."
        default: "\(player.name) isn’t answering right now."
        }
    }

    /// A cast with this status can still be taken back with a cancel.
    public static func canCancel(_ status: CastStatus) -> Bool {
        [.awaitingApproval, .queued, .opening].contains(status)
    }

    // MARK: Names

    /// "Alpine Light (2025)" for films and series whose subtitle starts with the year; a search's words.
    public static func title(_ media: Media) -> String? {
        guard let title = media.title, [.movie, .series, .episode].contains(media.type),
            let year = media.subtitle?.prefix(while: { $0.isASCII && $0.isNumber }), year.count == 4
        else { return media.label }
        return "\(title) (\(year))"
    }

    /// Where it comes from. A search says that it is one, and in which app.
    public static func source(_ media: Media, player: String?) -> String? {
        guard media.isSearch else { return media.source }
        let search = "Search" + (player.map { " in \($0)" } ?? "")
        return [search, media.source].compactMap { $0 }.joined(separator: "  ·  ")
    }
}
