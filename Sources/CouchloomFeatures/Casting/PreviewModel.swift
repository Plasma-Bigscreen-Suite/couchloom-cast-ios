import CouchloomClient
import CouchloomProtocol
import Foundation
import Observation

/// One thing on its way to the TV: what it is there and where it opens, the choices the person has, and,
/// once it is sent, how far the TV has got. Nothing is sent before the person says so.
@MainActor @Observable public final class PreviewModel {
    public enum Step: Sendable, Equatable {
        /// The TV is asked what it can do with it.
        case checking
        /// The TV did not answer.
        case offline
        /// It cannot be cast: the TV's reason, if it gave one.
        case blocked(String?)
        /// The TV's problem, and what it can open instead: the person picks one.
        case choices(String)
        /// Ready to be sent: `candidate`.
        case ready(Candidate)
        /// Sent.
        case cast(OutgoingCommand)
    }

    public let request: PreviewRequest
    private let context: FeatureContext
    private var resolved: Resolved?
    private var failure: ReceiverError?
    private var index = 0
    private var hasChosen = false
    private var outgoing: OutgoingCommand?
    @ObservationIgnored private var delivery: CommandDelivery?
    @ObservationIgnored private var checking: Task<Void, Never>?

    /// The app it opens with; nil when the TV has none.
    public private(set) var player: PlayerChoice?
    /// The TV is asked to keep this choice for everything of the kind.
    public private(set) var remembersPlayer = false
    /// Start where the link or the saved progress says.
    public var usesStartTime = true

    public init(_ context: FeatureContext, request: PreviewRequest) {
        self.context = context
        self.request = request
    }

    /// The model of a screen that opens or is made again.
    ///
    /// A screen is made again when an iPad changes its layout and when the TV gets a new connection. A cast
    /// that was sent must not look like one that was not, so a model is kept while its request is open.
    /// For another TV everything begins again.
    public static func of(_ request: PreviewRequest, in context: FeatureContext) -> PreviewModel {
        kept = kept.filter { $0.value.isOpen }
        if let known = kept[request.id], known.belongs(to: context.tv) { return known }
        let model = PreviewModel(context, request: request)
        kept[request.id] = model
        return model
    }
    private static var kept: [UUID: PreviewModel] = [:]

    private func belongs(to tv: TVConnection) -> Bool {
        tv === context.tv || (outgoing != nil && tv.tv.id == context.tv.tv.id)
    }

    private var isOpen: Bool { context.navigator.paths.values.contains { $0.contains(.preview(request)) } }

    // MARK: What it is

    public var step: Step {
        if let outgoing { return .cast(outgoing) }
        if let failure {
            return switch failure {
            case .refused: .blocked(failure.sentence)
            case .unreadable: .blocked("The TV’s answer couldn’t be read.")
            default: .offline
            }
        }
        guard let resolved else { return .checking }
        if let problem = resolved.problem, !hasChosen {
            return resolved.candidates.isEmpty ? .blocked(problem.message) : .choices(problem.message)
        }
        guard let candidate, resolved.previewID != nil else { return .blocked(nil) }
        return .ready(candidate)
    }

    public var candidates: [Candidate] { resolved?.candidates ?? [] }
    private var candidate: Candidate? { candidates.indices.contains(index) ? candidates[index] : nil }

    /// Asks the TV, once.
    public func check() {
        guard checking == nil else { return }
        checking = Task {
            do throws(ReceiverError) {
                let answer = try await context.client.resolve(request.input)
                resolved = answer
                choose(player: answer.candidates.first)
            } catch {
                failure = error
            }
        }
    }

    public func checkAgain() {
        checking = nil
        resolved = nil
        failure = nil
        index = 0
        hasChosen = false
        context.tv.retry()
        check()
    }

    // MARK: Choosing

    /// How many there are when the TV will ask which one; nil when it will not.
    public var openMatches: Int? {
        guard resolved?.ambiguous == true, !hasChosen, candidates.count > 1 else { return nil }
        return candidates.count
    }

    /// The candidates to choose from below the one that is shown, with their place: every match while none
    /// is chosen, afterwards the other ones, and what the TV offers beside a search.
    public var others: [(index: Int, candidate: Candidate)] {
        guard resolved?.problem == nil else { return [] }
        guard resolved?.ambiguous == true || candidates.first?.media.isSearch == true else { return [] }
        return candidates.enumerated()
            .filter { openMatches != nil || $0.offset != index }
            .map { ($0.offset, $0.element) }
    }

    public func choose(_ index: Int) {
        guard candidates.indices.contains(index) else { return }
        self.index = index
        hasChosen = true
        choose(player: candidate)
    }

    /// The default one, else one that works, else any.
    private func choose(player candidate: Candidate?) {
        let players = candidate?.players ?? []
        player = players.first(where: \.isDefault) ?? players.first(where: \.isUsable) ?? players.first
        remembersPlayer = false
    }

    public func use(_ player: PlayerChoice, remember: Bool) {
        self.player = player
        remembersPlayer = remember && canRemember
    }

    /// Only a phone that may play at once may set what the TV uses from now on.
    public var canRemember: Bool { interrupt == .playNow }

    private var interrupt: InterruptRule { context.tv.snapshot?.you.permissions.interrupt ?? .ask }

    /// What the first button does: play, or ask at the TV; nil when this device may do neither.
    public var primary: CastAction? { Self.primary(of: candidate?.actions ?? [], interrupt) }

    static func primary(of actions: [CastAction], _ interrupt: InterruptRule) -> CastAction? {
        if interrupt == .playNow, actions.contains(.playNow) { return .playNow }
        if interrupt == .playNow || interrupt == .ask, actions.contains(.ask) { return .ask }
        return nil
    }

    /// The queue asks nobody, so one of several matches has to be chosen first.
    public var canQueue: Bool {
        interrupt != .block && candidate?.actions.contains(.queue) == true && openMatches == nil
    }

    // MARK: Sending

    public func send(_ action: CastAction) {
        guard case .ready(let candidate) = step, let previewID = resolved?.previewID else { return }
        guard context.tv.status == .connected else {
            return context.navigator.say("Reconnect to \(context.tv.tv.name) first.")
        }
        let asksAtTV = openMatches != nil
        let command = CastCommand(
            tvID: context.tv.tv.id, previewID: previewID, candidate: asksAtTV ? nil : index, action: action,
            // With no app that works now the TV decides: it waits for one that is only away, or says why not.
            player: asksAtTV || !candidate.players.contains(where: \.isUsable) ? nil : player?.id,
            startTime: usesStartTime ? candidate.startTime : nil, rememberPlayer: remembersPlayer && !asksAtTV,
            isPrivate: context.tv.isPrivate)
        let delivery = CommandDelivery(
            command: command, client: context.client, events: context.events, timing: context.timing)
        self.delivery = delivery
        outgoing = OutgoingCommand(command: command)
        // Neither task keeps the model, so the delivery ends with it; what is being sent still gets out.
        Task { [weak self] in
            let states = await delivery.states()
            Task { [weak self] in for await state in states { self?.adopt(state) } }
            await delivery.start()
        }
    }

    private func adopt(_ new: OutgoingCommand) {
        let before = outgoing?.stage
        if new.phase == .rejected { return refused(new.refusal) }
        outgoing = new
        guard new.stage != before else { return }
        switch new.stage {
        case .playing: succeeded(.home)
        case .queued where new.command.action == .queue:
            context.navigator.say("Added to the queue on \(context.tv.tv.name).")
            succeeded(.queue)
        case .queued, .ready: context.feedback(.confirm)
        case .failed, .declined, .expired, .notReceived, .unconfirmed: context.feedback(.reject)
        default: break
        }
    }

    /// The TV said no and has nothing of it: back to the preview, to send something else.
    private func refused(_ refusal: Refusal?) {
        outgoing = nil
        delivery = nil
        let error = refusal.map(ReceiverError.refused)
        context.feedback(.reject)
        context.navigator.say(refusal?.message.isEmpty == false ? error!.sentence : "The TV refused this cast.")
        if error?.code == .expired { checkAgain() }
    }

    private func succeeded(_ tab: AppTab) {
        context.feedback(.confirm)
        if isInFront { context.navigator.leave(for: tab) }
    }

    /// The person still looks at it.
    private var isInFront: Bool {
        let navigator = context.navigator
        return navigator.paths[navigator.tab]?.last == .preview(request)
    }

    // MARK: After it was sent

    /// The name of the app the TV uses, as far as it is known.
    public var playerName: String {
        let named = outgoing?.result?.detail
        let id = named?.player ?? outgoing?.command.player
        let known = candidates.flatMap(\.players).first { $0.id == id }?.name
        return known ?? named?.playerName.flatMap { $0.isEmpty ? nil : $0 } ?? "the TV app"
    }

    /// What was sent. When a person chose another match at the TV, that one.
    public var media: Media? {
        if let playing = context.tv.snapshot?.nowPlaying?.value, playing.commandID != nil,
            playing.commandID == outgoing?.command.commandID
        {
            return playing.media
        }
        return candidate?.media
    }

    /// It opened the page of a film: the person starts it at the TV.
    public var isReadyInApp: Bool {
        outgoing?.stage == .ready && outgoing?.result?.detail?.shown != .search && media?.type.isFilm == true
    }

    /// The connection broke before the TV said that it has the cast.
    public var isLost: Bool { outgoing?.stage == .checking && context.tv.isLost }

    /// Says what did not get through, until the TV is back.
    public func showConnectionLost() {
        guard isLost, isInFront else { return }
        let start = outgoing?.command.startTime.map { " · Start at \(TimeText.of($0))" } ?? ""
        context.navigator.sheet = .connectionLost(
            PendingCast(title: media?.label ?? "Cast", state: "Not confirmed" + start))
    }

    public func cancel() { ask { delivery throws(ReceiverError) in try await delivery.cancel() } }
    public func moveToQueue() { ask { delivery throws(ReceiverError) in try await delivery.moveToQueue() } }
    /// Only when the TV does not know it: it keeps its id, so the TV would not open it twice.
    public func sendAgain() { ask { delivery throws(ReceiverError) in await delivery.resend() } }

    /// Opens the app's screen for what plays without it. Nothing is played again.
    public func showAgain() {
        context.navigator.say("Asking \(context.tv.tv.name) again…")
        ask { [context] delivery throws(ReceiverError) in
            try await delivery.show()
            if await delivery.outgoing.stage == .partial {
                context.navigator.say("\(self.playerName) still could not open. What plays goes on.")
            }
        }
    }

    private func ask(_ body: @escaping @MainActor (CommandDelivery) async throws(ReceiverError) -> Void) {
        guard let delivery else { return }
        Task { await context.request { _ throws(ReceiverError) in try await body(delivery) } }
    }

    /// Leaves for the first screen of the section. What the TV does goes on.
    public func done() { context.navigator.leave(for: context.navigator.tab) }
}

extension Navigator {
    /// Closes what is open in the section in front and shows the first screen of another, or of the same one.
    public func leave(for tab: AppTab) {
        setPath([], of: self.tab)
        setPath([], of: tab)
        if tab != self.tab { select(tab) }
    }
}
