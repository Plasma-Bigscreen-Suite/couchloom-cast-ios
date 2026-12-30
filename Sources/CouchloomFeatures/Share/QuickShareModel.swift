import CouchloomClient
import CouchloomProtocol
import CouchloomShare
import Observation

/// One link on its way to the TV without a preview. It stops where there is something to choose.
@MainActor @Observable public final class QuickShareModel {
    public enum Step: Sendable, Equatable {
        case connecting, resolving
        /// The TV did not answer; nothing was sent.
        case offline
        /// Nothing was sent, and why.
        case trouble(String)
        /// The TV cannot open it, and why. Nothing was sent.
        case blocked(String)
        /// It was sent: `outgoing`.
        case casting
        case undoing
        case undone(stopped: Bool)
        /// It was too late.
        case cannotUndo
    }

    /// How long a TV may take to answer at all.
    static let patience = Duration.seconds(6)
    /// How long the news that a cast plays may be behind the answer to it.
    static let delay = Duration.seconds(2)

    public private(set) var step = Step.connecting
    public private(set) var outgoing: OutgoingCommand?
    /// The app's screen is being asked for again, and how that went.
    private(set) var isShowing = false
    private(set) var showFailed = false
    private(set) var player: String?
    private(set) var title: String?

    @ObservationIgnored private let context: FeatureContext
    @ObservationIgnored private let link: SharedLink
    @ObservationIgnored private let preview: @MainActor () -> Void
    @ObservationIgnored private var delivery: CommandDelivery?
    @ObservationIgnored private var following: Task<Void, Never>?
    @ObservationIgnored private var working: Task<Void, Never>?

    /// `preview`: the person has to look at it first.
    init(_ context: FeatureContext, link: SharedLink, preview: @escaping @MainActor () -> Void) {
        self.context = context
        self.link = link
        self.preview = preview
    }

    deinit {
        working?.cancel()
        following?.cancel()
    }

    public var words: QuickShareWords {
        QuickShareWords(
            step, outgoing, tv: context.tv.tv.name, player: outgoing?.result?.detail?.playerName ?? player,
            title: title, isShowing: isShowing, showFailed: showFailed)
    }

    func start() { working = Task { await run() } }

    /// Follows it no longer; what the TV has goes on.
    func stop() {
        working?.cancel()
        following?.cancel()
        Task { [delivery] in await delivery?.stop() }
    }

    // MARK: Sending

    private func run() async {
        step = .connecting
        guard await connect() else { return }
        step = .resolving
        do throws(ReceiverError) {
            let resolved = try await context.client.resolve(.url(link.url))
            switch QuickShare.decide(resolved, you: context.tv.snapshot?.you) {
            case .preview: preview()
            case .blocked(let reason): step = .blocked(reason)
            case .send(let action, let player): await cast(resolved, action, player)
            }
        } catch {
            failed(error)
        }
    }

    /// True when the TV is there; else `step` says what is wrong.
    private func connect() async -> Bool {
        guard context.tv.hasCredential else {
            step = .trouble(
                "The pairing with this TV can’t be read right now. Unlock this phone, or open Couchloom Cast, and try again."
            )
            return false
        }
        let state = await state(within: Self.patience) {
            switch $0.connection {
            case .connected, .identityChanged, .revoked, .offline(.unsupportedVersion), .offline(.refused): true
            // It may still wake up.
            case .offline(.unreachable), .connecting, .idle: false
            }
        }
        switch state?.connection {
        case .connected?: return true
        case .identityChanged?, .revoked?: distrust()
        case .offline(.unsupportedVersion)?:
            step = .trouble(
                "This TV and this app speak different versions of Couchloom Cast. Update the older one.")
        case .offline(.refused)?:
            step = .trouble("Your TV answered, but can’t be used right now. Try again in a moment.")
        default: step = .offline
        }
        return false
    }

    /// The first state of the TV that fits; nil when the time is up.
    private func state(within limit: Duration, _ fits: @escaping @Sendable (TVState) -> Bool) async -> TVState? {
        let waiting = Task { [states = context.events.states()] in
            for await state in states where fits(state) { return state as TVState? }
            return nil
        }
        let limit = Task { [timing = context.timing] in
            try await timing.sleep(limit)
            waiting.cancel()
        }
        defer { limit.cancel() }
        return await waiting.value
    }

    private func failed(_ error: ReceiverError) {
        switch error {
        case .identityChanged: distrust()
        case .refused where error.isRevoked: distrust()
        case .refused: step = .trouble(error.sentence)
        case .unreachable, .timedOut, .cancelled, .unreadable: step = .offline
        }
    }

    /// Nothing is sent until the TV is paired again.
    private func distrust() { context.navigator.sheet = .trust }

    private func cast(_ resolved: Resolved, _ action: CastAction, _ player: String) async {
        let candidate = resolved.candidates[0]
        self.player = candidate.players.first { $0.id == player }?.name
        title = QuickShare.title(candidate.media)
        let delivery = CommandDelivery(
            command: CastCommand(
                tvID: context.tv.tv.id, previewID: resolved.previewID ?? "", candidate: 0, action: action,
                player: player, startTime: candidate.startTime, isPrivate: context.tv.isPrivate),
            client: context.client, events: context.events, timing: context.timing)
        self.delivery = delivery
        outgoing = await delivery.outgoing
        step = .casting
        let states = await delivery.states()
        following = Task { [weak self] in for await state in states { self?.outgoing = state } }
        await delivery.start()
    }

    // MARK: What the person does

    public func press(_ action: QuickShareWords.Action) {
        switch action {
        case .undo: working = Task { await undo() }
        case .change: working = Task { await change() }
        case .show: working = Task { await show() }
        case .again: working = Task { await again() }
        case .remote: context.navigator.select(.remote)
        case .cancel, .close, .done: break
        }
    }

    /// Takes it back while it waits, or ends it when it plays already.
    private func undo() async {
        guard step == .casting, let delivery else { return }
        step = .undoing
        for await state in await delivery.states() where state.phase != .sending { break }
        let now = await delivery.outgoing
        outgoing = now
        guard now.phase == .confirmed, let result = now.result, !result.status.isTerminal else {
            // Nothing arrived, or it is over or in doubt, which it says by itself.
            return step = now.phase == .notReceived ? .undone(stopped: false) : .casting
        }
        if QuickShare.canCancel(result.status), (try? await delivery.cancel()) != nil {
            return step = .undone(stopped: false)
        }
        // That it plays comes separately, and may be a moment behind the answer.
        let id = now.command.commandID
        let state = await state(within: Self.delay) { $0.snapshot?.nowPlaying?.value?.commandID == id }
        guard let playing = state?.snapshot?.nowPlaying?.value, playing.can(.stop),
            (try? await context.client.control(.stop, itemID: playing.itemID)) != nil
        else { return step = .cannotUndo }
        step = .undone(stopped: true)
    }

    private func change() async {
        if let status = outgoing?.result?.status, QuickShare.canCancel(status) { try? await delivery?.cancel() }
        preview()
    }

    private func show() async {
        isShowing = true
        showFailed = false
        let worked = (try? await delivery?.show()) != nil
        if let now = await delivery?.outgoing { outgoing = now }
        isShowing = false
        showFailed = !worked || outgoing?.stage == .partial
    }

    private func again() async {
        if step == .casting, outgoing?.stage == .notReceived {
            await delivery?.resend()
        } else {
            context.tv.retry()
            await run()
        }
    }
}
