import CouchloomClient
import CouchloomProtocol

/// What the sheet says while a link goes to the TV, and what can be done, in the Android app's words.
public struct QuickShareWords: Sendable, Equatable {
    public enum Action: String, Sendable, Hashable, CaseIterable, Identifiable {
        case undo = "Undo"
        case change = "Change"
        case again = "Try again"
        case show = "Try opening it again"
        case remote = "Open remote"
        case cancel = "Cancel"
        case close = "Close"
        case done = "Done"

        public var id: Self { self }
    }

    public enum Look: Sendable, Equatable {
        case working, success, caution, neutral
    }

    public var look: Look
    public var heading: String
    public var note: String?
    /// The first is the main one.
    public var actions: [Action]
    /// What is cast, when it is known.
    public var title: String?

    /// It worked and nothing is asked of the person.
    public var closesByItself: Bool { look == .success }

    private init(_ look: Look, _ heading: String, _ note: String? = nil, _ actions: [Action]) {
        self.look = look
        self.heading = heading
        self.note = note
        self.actions = actions
    }

    init(
        _ step: QuickShareModel.Step, _ outgoing: OutgoingCommand?, tv: String, player: String?, title: String?,
        isShowing: Bool = false, showFailed: Bool = false
    ) {
        self =
            switch step {
            case .connecting: Self(.working, "Connecting to \(tv)…", [.cancel])
            case .resolving: Self(.working, "Checking where this opens…", "On \(tv)", [.cancel])
            case .offline:
                Self(
                    .caution, "\(tv) didn’t answer",
                    "Nothing was sent. Check that the TV is on and on the same network.", [.again, .change])
            case .trouble(let why): Self(.caution, "Nothing was sent", why, [.again, .close])
            case .blocked(let why): Self(.caution, "Can’t open this on \(tv)", why, [.change, .done])
            case .undoing: Self(.working, "Undoing…", "On \(tv)", [])
            case .undone(false): Self(.success, "Canceled on \(tv)", "Nothing plays from this share.", [.done])
            case .undone(true): Self(.success, "Stopped on \(tv)", "Playback stopped.", [.done])
            case .cannotUndo:
                Self(
                    .caution, "Can’t undo this one",
                    "It’s already open or opening on \(tv). Use the remote to go back.", [.remote, .done])
            case .casting: Self(outgoing, tv, player ?? "the TV app")
            }
        self.title = title
        if isShowing {
            look = .working
            note = "Asking \(tv) again…"
            actions = []
        } else if showFailed, step == .casting, outgoing?.stage == .partial {
            note = "\(Self.capitalized(player ?? "the TV app")) still could not open. What plays goes on."
        }
        if note == nil, !heading.contains(tv) { note = "On \(tv)" }
    }

    /// How far the cast is.
    private init(_ outgoing: OutgoingCommand?, _ tv: String, _ player: String) {
        let detail = outgoing?.result?.detail
        let couldNot = "\(Self.capitalized(player)) couldn’t open this."
        let sent: [Action] = [.undo, .change]
        let pick = "Pick the right result on the TV."
        self =
            switch outgoing?.stage {
            case nil, .sending?: Self(.working, "Sending to \(tv)…", [.undo])
            case .checking?:
                Self(.working, "Checking with \(tv)…", "It may already be there, so it isn’t sent again.", [.close])
            case .awaitingApproval?:
                Self(
                    .working,
                    detail?.code == "choose_match"
                        ? "Choose the right title on the TV." : "Waiting for approval on the TV.", sent)
            case .resolving?: Self(.working, "Finding it on \(tv)…", sent)
            case .opening?: Self(.working, "Opening in \(player)…", sent)
            case .searching?: Self(.working, "Searching in \(player)…", pick, sent)
            case .queued?: Self(.success, "Added to the queue on \(tv).", detail?.message.nonEmpty, sent)
            case .ready? where detail?.shown == .search: Self(.success, "Searching in \(player).", pick, sent)
            case .ready? where detail?.shown == .app: Self(.success, "Opened \(player).", sent)
            case .ready?: Self(.success, "Opened in \(player).", sent)
            case .playing?: Self(.success, "Playing in \(player).", sent)
            case .paused?: Self(.success, "Paused in \(player).", sent)
            case .partial?:
                Self(
                    .caution, "Partly opened on \(tv)",
                    detail?.partial?.message.nonEmpty ?? "It is playing, but \(player) could not open.",
                    detail?.partial?.canShow == true ? [.show, .done] : [.remote, .done])
            case .ended?: Self(.neutral, "Finished on \(tv).", [.done])
            case .declined?: Self(.neutral, "Declined on \(tv).", [.done])
            case .expired?: Self(.neutral, "Nobody answered on \(tv) in time.", [.done])
            case .canceled?: Self(.neutral, "Canceled on \(tv).", [.done])
            case .failed?:
                Self(
                    .caution, "Couldn’t open on \(tv)",
                    (detail?.message ?? outgoing?.refusal?.message)?.nonEmpty ?? couldNot, [.change, .done])
            case .notReceived?:
                Self(
                    .caution, "\(tv) doesn’t have this cast",
                    "It probably never arrived. You can send it again: the TV won’t open it twice.",
                    [.again, .change])
            case .unconfirmed?:
                Self(
                    .caution, "\(tv) hasn’t confirmed this",
                    "Look at the TV before you send it again: it may have opened.", [.remote, .done])
            }
    }

    private init(_ look: Look, _ heading: String, _ actions: [Action]) { self.init(look, heading, nil, actions) }

    private static func capitalized(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }
}

extension String {
    fileprivate var nonEmpty: String? { isEmpty ? nil : self }
}
