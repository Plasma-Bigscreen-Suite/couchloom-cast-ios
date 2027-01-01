import CouchloomClient
import CouchloomCore
import CouchloomProtocol
import CouchloomVoice
import Foundation
import Observation

// What the screens need by name; they depend on this module only.
public typealias AssistantProblem = VoiceProblem
public typealias AssistantReason = VoiceAvailability.Reason
public typealias AssistantDestination = VoiceDestination

/// Why the assistant cannot be used at all.
public enum AssistantBlock: Sendable, Equatable {
    /// No connection to the TV.
    case offline
    /// The owner has not allowed this device. They do that on the TV.
    case notAllowed
    case unavailable(AssistantReason)
    /// The TV takes neither speech nor typed requests from this device.
    case nothingOffered
}

/// The TV's assistant, used from this device: whether it can be, one turn at a time, and what the panel
/// shows. The microphone is on only between a press and the end of the speech, after the person turned it on
/// in this app and in iOS. Nothing that was said, typed or answered is kept once the panel is closed, but
/// for a typed request that failed.
@MainActor @Observable public final class AssistantModel {
    /// What the panel is about.
    public enum Step: Sendable, Equatable {
        case blocked(AssistantBlock)
        case typing
        /// First use: may this app use the microphone for the assistant?
        case optIn
        /// iOS has not allowed the microphone. `isDenied`: only the Settings app can change it.
        case permission(isDenied: Bool)
        /// A request, or the invitation to make one.
        case turn
    }

    /// How many measurements of the level are kept.
    public static let levelCount = 33
    static let askAgain = Duration.seconds(5)

    /// The request going on, or the last one until the panel is closed. Its level is in `levels`.
    public internal(set) var state = VoiceTurnState()
    /// How loud the speech is, 0 to 1, the newest last.
    public internal(set) var levels = quiet
    /// The typed request that `state` is about; nil when it is spoken.
    public internal(set) var typed: String?
    public internal(set) var isTyping = false
    public internal(set) var draft = ""
    /// The assistant asked something back and still waits for the answer.
    public internal(set) var canAnswer = false
    var facts = VoiceAvailability.Facts()
    var preferred = VoiceDestination.tv

    public let context: FeatureContext
    @ObservationIgnored private var asked: Question?
    @ObservationIgnored private var asking: Task<Void, Never>?
    @ObservationIgnored private var turn: VoiceTurn?
    /// The TV takes one socket from a device at a time: the next turn waits for this one's to be gone.
    @ObservationIgnored private var last: VoiceTurn?
    @ObservationIgnored private var waitingForAnswer: Task<Void, Never>?
    @ObservationIgnored private var newConversation = false
    /// The press going on began a request, and does not end one.
    @ObservationIgnored private var pressBegan = false

    private static let quiet = [Double](repeating: 0, count: levelCount)
    private static var current: AssistantModel?

    /// The one for this TV: Home, the remote and More share it, so a device has one request at a time and a
    /// setting that is changed on one screen holds on the others.
    public static func of(_ context: FeatureContext) -> AssistantModel {
        if let current, current.context.tv === context.tv { return current }
        let model = AssistantModel(context)
        current = model
        model.start()
        return model
    }

    init(_ context: FeatureContext) { self.context = context }

    func start() {
        Task {
            facts.microphoneOptIn = await context.settings.value(forKey: SettingKey.assistantMicrophone) ?? false
            preferred = await context.settings.value(forKey: destinationKey) ?? .tv
            await refreshMicrophone()
        }
        follow()
    }

    private var destinationKey: String { SettingKey.assistantDestination(tvID: context.tv.tv.id) }

    // MARK: Whether it can be used

    /// What the TV says by itself. When it changes, the TV is asked for the rest.
    private struct Question: Equatable {
        var isConnected: Bool
        var use: Bool?
        var audio: Bool?
        var text: Bool?
        var assist: AssistAvailability?

        @MainActor init(_ tv: TVConnection) {
            isConnected = tv.status == .connected
            let permissions = tv.snapshot?.you.permissions
            use = permissions?.assistUse
            audio = permissions?.assistRemoteAudio
            text = permissions?.assistText
            assist = tv.snapshot?.assist
        }
    }

    private func follow() {
        let question = withObservationTracking {
            Question(context.tv)
        } onChange: { [weak self] in
            Task { @MainActor in self?.follow() }
        }
        guard question != asked else { return }
        asked = question
        if question.isConnected {
            facts.mayUse = question.use
            ask()
        } else {
            asking?.cancel()
        }
    }

    /// Asks what the TV offers this device; one without the assistant is asked nothing about it.
    private func ask() {
        asking?.cancel()
        asking = Task { [weak self, client = context.client, timing = context.timing] in
            while !Task.isCancelled {
                do throws(ReceiverError) {
                    let info = try await client.info()
                    guard self?.adopt(info) == true else { return }
                    let status = try await client.assistStatus()
                    self?.facts.status = VoiceAvailability.Status(status)
                    return
                } catch {
                    guard error == .unreachable || error == .timedOut else { return self?.adopt(error) ?? () }
                    try? await timing.sleep(Self.askAgain)
                }
            }
        }
    }

    /// False when there is nothing more to ask.
    private func adopt(_ info: ReceiverInfo) -> Bool {
        facts.infoIsKnown = true
        facts.assistProtocol = info.capabilities?.assist?.protocolVersion
        return info.offersAssist && facts.mayUse != false
    }

    private func adopt(_ error: ReceiverError) {
        switch error {
        case .cancelled: break
        case _ where error.code == .forbidden: facts.mayUse = false
        default: facts.status = .unknown
        }
    }

    private var availability: VoiceAvailability { VoiceAvailability(facts) }

    /// This TV has an assistant for phones. Without it nothing about one is shown.
    public var isOffered: Bool { ![.unknown, .notOffered].contains(availability.access) }

    /// Why it cannot be used now; nil when it can.
    public var block: AssistantBlock? {
        guard context.tv.status == .connected else { return .offline }
        switch availability.access {
        case .unknown, .notOffered: return .unavailable(.other)
        case .notAllowed: return .notAllowed
        case .unavailable(let reason): return .unavailable(reason)
        case .ready: return canSpeak || canType ? nil : .nothingOffered
        }
    }

    /// The TV takes speech from this device; whether the microphone may be used here is another question.
    public var canSpeak: Bool { ![.notOffered, .notAllowed].contains(availability.speech) }
    public var canType: Bool { availability.canType }
    /// A press on the assistant's button speaks at once. Otherwise it opens the panel, which explains.
    public var isLive: Bool { block == nil && availability.speech == .ready }

    // MARK: Settings

    /// The person's own switch for the microphone.
    public var usesMicrophone: Bool { facts.microphoneOptIn }
    /// They turned it on, and iOS does not allow it.
    public var isMicrophoneDenied: Bool { usesMicrophone && facts.microphoneAuthorization == .denied }

    /// Turning it on is what makes iOS ask, once.
    public func setMicrophone(_ on: Bool) async {
        facts.microphoneOptIn = on
        if !on { tell { $0.microphoneWithdrawn(.optIn) } }
        await context.settings.set(value: on, forKey: SettingKey.assistantMicrophone)
        if on { await allowMicrophone() }
    }

    /// Lets iOS ask, if it has not yet.
    public func allowMicrophone() async {
        if await context.microphone.authorization() == .undetermined {
            _ = await context.microphone.requestAuthorization()
        }
        await refreshMicrophone()
    }

    public func refreshMicrophone() async {
        facts.microphoneAuthorization = await context.microphone.authorization()
    }

    /// Where the TV gives the answer.
    public var destination: AssistantDestination { availability.destination(preferred: preferred) }
    public var canChooseDestination: Bool { availability.destinations.count > 1 }

    public func setDestination(_ new: AssistantDestination) async {
        preferred = new
        await context.settings.set(value: new, forKey: destinationKey)
    }

    // MARK: What the panel shows

    /// A request is going on.
    public var isActive: Bool {
        switch state.phase {
        case .idle, .ended: false
        case .connecting, .listening, .processing, .executing, .responding: true
        }
    }

    /// The person speaks: a press or letting go ends that.
    public var isSpeaking: Bool { typed == nil && [.connecting, .listening].contains(state.phase) }

    public var problem: AssistantProblem? {
        if case .failed(let problem) = state.outcome { problem } else { nil }
    }

    public var isAnswered: Bool { if case .answered = state.outcome { true } else { false } }

    public var step: Step {
        if isActive { return .turn }
        let isRefused = problem?.code == .microphoneNotPermitted
        // What went wrong is shown even when it also closed the assistant to this device.
        if problem != nil, !isTyping, !isRefused { return .turn }
        if let block, !isAnswered { return .blocked(block) }
        if isTyping { return .typing }
        if isAnswered { return .turn }
        switch availability.speech {
        case .needsOptIn: return .optIn
        case .needsPermission: return .permission(isDenied: false)
        case .permissionDenied: return .permission(isDenied: true)
        case .ready: return isRefused ? .permission(isDenied: true) : .turn
        case .notOffered, .notAllowed: return .turn
        }
    }

    // MARK: The button

    /// The button went down: speak, or that was all.
    public func press() {
        pressBegan = !isSpeaking
        guard pressBegan else {
            context.feedback(.press)
            tell { $0.press() }
            return
        }
        guard isLive, !isActive else { return }
        context.feedback(.press)
        begin(typed: nil) { $0.press() }
    }

    /// The button went up. `held`: how long the finger was on it, when that is known.
    public func release(after held: Duration? = nil) {
        tell { if let held { $0.release(after: held) } else { $0.release() } }
    }

    /// The touch was taken away: the button went, or the system took it. Nobody meant to send what was said
    /// so far while holding. A short press stays the tap it was: the panel that opens over the button takes
    /// its touch, and the panel shows that the microphone is on.
    public func losePress(after held: Duration? = nil) {
        let isTap = held.map(VoiceTurn.isTap) ?? !state.isHeld
        if pressBegan, isSpeaking, !isTap { tell { $0.cancel() } } else { release(after: held) }
    }

    // MARK: Typing

    /// The panel opens without a press: with the text field, when that is all there is.
    public func open() { isTyping = block == nil && !canSpeak && canType }

    /// Opens the panel's text field.
    public func type() { isTyping = true }
    public func speak() { isTyping = false }

    public var textLimit: Int { availability.textLimit }
    /// As the TV counts.
    public var draftLength: Int { VoiceRequestText.length(of: draft) }
    public var canSend: Bool { block == nil && canType && !isActive && (1...textLimit).contains(draftLength) }

    /// What the field holds now. A request is one line: the return key at its end sends it.
    public func edit(_ text: String) {
        if text == draft + "\n" { return send() }
        draft = text.replacingOccurrences(of: "\n", with: " ")
    }

    public func send() {
        guard canSend, let text = try? VoiceRequestText(draft, limit: textLimit) else { return }
        begin(typed: text.value) { $0.send(text) }
    }

    // MARK: A turn

    private func begin(typed: String?, _ input: (VoiceTurn) -> Void) {
        let turn = VoiceTurn(
            transport: context.client.webSockets, microphone: context.microphone,
            options: .init(
                destination: destination, newConversation: newConversation, microphoneOptIn: usesMicrophone),
            after: last)
        clear()
        self.typed = typed
        self.turn = turn
        last = turn
        tell(input)
        Task { [weak self] in
            // The state now, not the one that came: an input may already have shown a later one.
            for await _ in turn.states { self?.show(turn) }
        }
    }

    /// An input shows at once.
    private func tell(_ input: (VoiceTurn) -> Void) {
        guard let turn else { return }
        input(turn)
        show(turn)
    }

    private func show(_ turn: VoiceTurn) {
        guard turn === self.turn else { return }
        let new = turn.state
        let before = state
        let wasSpeaking = isSpeaking
        // Many times a second: only the meter is drawn again.
        if new.isRecording { levels = levels.dropFirst() + [new.level] }
        var shown = new
        shown.level = 0
        guard shown != before else { return }
        state = shown
        if new.isHeld, !before.isHeld { context.feedback(.hold) }
        switch new.phase {
        case .idle, .connecting, .ended(.cancelled): return
        case .ended(.failed):
            context.feedback(.reject)
            // It may have been about what this device may do.
            return ask()
        case .ended(.answered(let answer)):
            draft = ""
            if let time = answer.tapToAnswer { awaitAnswer(time) }
        case .listening, .processing, .executing, .responding: break
        }
        // The TV has taken the request, and forgot what was before.
        newConversation = false
        if wasSpeaking, new.phase != .listening { context.feedback(.confirm) }
    }

    private func awaitAnswer(_ time: Duration) {
        canAnswer = true
        waitingForAnswer = Task { [weak self, timing = context.timing] in
            guard (try? await timing.sleep(time)) != nil else { return }
            self?.canAnswer = false
        }
    }

    private func clear() {
        waitingForAnswer?.cancel()
        canAnswer = false
        turn = nil
        typed = nil
        isTyping = false
        levels = Self.quiet
        state = VoiceTurnState()
    }

    /// The next request does not go on with what was said before.
    public func startNewConversation() {
        newConversation = true
        clear()
    }

    /// The app is no longer in front: ends what has not left this device. A request that is out runs on.
    public func leaveForeground() { tell { $0.leftForeground() } }

    /// The panel goes away, and with it whatever still goes on. True: the request had already left, so it may
    /// be carried out all the same. Say so.
    public func close() -> Bool {
        let turn = isActive ? turn : nil
        turn?.cancel()
        clear()
        return turn?.state.outcome == .cancelled(mayHaveBeenCarriedOut: true)
    }
}

extension VoiceAvailability.Status {
    init(_ status: AssistStatus) {
        self.init(
            available: status.available, reason: status.reason?.rawValue, allowsUse: status.allowed.use,
            allowsAudio: status.allowed.audio, allowsText: status.allowed.text, sources: status.sources,
            destinations: status.destinations, encoding: status.audio.encoding, sampleRate: status.audio.sampleRate,
            channels: status.audio.channels)
        isBusy = status.busy
        textLimit = status.limits.textCharacters
    }

    /// The TV did not say how the assistant is, or not so that this app understands it.
    static let unknown = Self(
        available: false, reason: nil, allowsUse: true, allowsAudio: true, allowsText: true, sources: [],
        destinations: [], encoding: "", sampleRate: 0, channels: 0)
}
