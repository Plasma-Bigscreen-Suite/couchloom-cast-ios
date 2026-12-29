import CouchloomProtocol

/// A cast of this device and what is known about it.
///
/// Its id is made once, when the person confirms, and stays for every repetition: the TV answers the
/// same id with the first outcome.
public struct OutgoingCommand: Sendable, Equatable {
    public enum Phase: Sendable, Equatable {
        /// Sent, no answer yet.
        case sending
        /// The link broke before an answer: the TV may or may not have it, and is being asked.
        case uncertain
        /// The TV has it: `result`.
        case confirmed
        /// The TV does not know it. Most likely it never arrived; only the person may send it again.
        case notReceived
        /// The TV does not take it: `refusal`.
        case rejected
    }

    public let command: CastCommand
    public internal(set) var phase = Phase.sending
    public internal(set) var result: CommandResult?
    public internal(set) var refusal: Refusal?
    /// The TV was asked for a while and never said how this ended. Any later word from it clears this.
    public internal(set) var unconfirmed = false
    /// It was sent before and may have arrived then.
    public internal(set) var resent = false
    /// The revision `result` is from; nil after a reconnect, when whatever comes next is newer.
    var revision: Int?

    public init(command: CastCommand) { self.command = command }

    /// The status is worth waiting for: the TV has not said yet where this ends.
    public var isPending: Bool { stage.isPending }

    // MARK: What happens to it

    /// The TV's answer to sending or changing it. The events about what followed can arrive first: they win.
    mutating func answered(_ new: CommandResult) {
        if phase == .confirmed, let known = result, let revision, new.revision < revision {
            result?.itemID = known.itemID ?? new.itemID
            result?.requestID = known.requestID ?? new.requestID
            return
        }
        if result?.status != new.status || result?.detail != new.detail { unconfirmed = false }
        phase = .confirmed
        result = new
        refusal = nil
        revision = new.revision
    }

    /// An event about it.
    mutating func heard(_ update: CommandUpdate) {
        guard update.change.commandID == command.commandID else { return }
        let change = update.change
        phase = .confirmed
        result = CommandResult(
            commandID: change.commandID, status: change.status, itemID: change.itemID ?? result?.itemID,
            requestID: result?.requestID, revision: update.revision, detail: change.detail)
        refusal = nil
        revision = update.revision
        unconfirmed = false
    }

    /// Sending it failed. Sent again, `conflict` means that the id was used already and `expired` that the
    /// preview is gone: neither says that it did not open the first time, so it stays in doubt.
    mutating func failed(_ error: ReceiverError) {
        guard phase != .confirmed else { return }
        switch error {
        case .refused(let refusal) where resent && (refusal.code == .conflict || refusal.code == .expired):
            if let known = refusal.command {
                answered(known)
            } else {
                phase = .uncertain
                unconfirmed = true
            }
        case .refused(let refusal):
            phase = .rejected
            self.refusal = refusal
        case .identityChanged: phase = .notReceived
        case .unreachable, .timedOut, .cancelled, .unreadable: phase = .uncertain
        }
    }

    /// Asking the TV about it failed. What the TV has taken stays taken.
    mutating func lookupFailed(_ error: ReceiverError) {
        if phase == .uncertain, !unconfirmed, error.code == .notFound { phase = .notReceived }
    }

    mutating func reconnected() { revision = nil }

    /// The TV said nothing new for too long.
    mutating func givenUp() { unconfirmed = true }

    /// The person wants it sent again. False when that could open it twice.
    mutating func sendAgain() -> Bool {
        guard phase == .notReceived else { return false }
        phase = .sending
        resent = true
        return true
    }
}

/// How far a cast has come, as one word for a screen. The TV taking a command is not success: it opens
/// the app afterwards.
public enum CastStage: Sendable, Equatable, CaseIterable {
    case sending
    /// The TV may have it and is being asked.
    case checking
    case awaitingApproval
    case resolving, opening, searching
    case queued, ready, playing, paused
    /// It plays, but the app's screen did not open: `CastDetail.Partial`.
    case partial
    case ended, declined, expired, canceled, failed
    /// The TV does not know it: it can be sent again.
    case notReceived
    /// The TV never said how it ended, or cannot tell. It may have worked: it is not sent again.
    case unconfirmed

    /// More is expected from the TV.
    public var isPending: Bool {
        switch self {
        case .sending, .checking, .awaitingApproval, .resolving, .opening, .searching: true
        default: false
        }
    }

    /// Something is on the TV or in its queue.
    public var isSuccess: Bool {
        switch self {
        case .queued, .ready, .playing, .paused: true
        default: false
        }
    }
}

extension OutgoingCommand {
    public var stage: CastStage {
        if unconfirmed { return .unconfirmed }
        switch phase {
        case .sending: return .sending
        case .uncertain: return .checking
        case .notReceived: return .notReceived
        case .rejected: return .failed
        case .confirmed: break
        }
        let detail = result?.detail
        switch result?.status {
        case .queued?: return .queued
        case .awaitingApproval?: return .awaitingApproval
        case .ready?: return detail?.partial == nil ? .ready : .partial
        case .playing?: return detail?.partial == nil ? .playing : .partial
        case .paused?: return detail?.partial == nil ? .paused : .partial
        case .ended?: return .ended
        case .declined?: return .declined
        case .expired?: return .expired
        case .canceled?: return .canceled
        case .failed?: return .failed
        default: break
        }
        // `opening`, and any status a newer TV may add: never taken for success.
        if detail?.code == "uncertain" { return .unconfirmed }
        switch detail?.phase {
        case .resolving?: return .resolving
        case .searching?: return .searching
        default: return .opening
        }
    }
}
