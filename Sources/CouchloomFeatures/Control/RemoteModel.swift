import CouchloomClient
import CouchloomProtocol
import Observation

/// The TV's remote: its keys, typing into a field of the TV, and its power.
@MainActor @Observable public final class RemoteModel {
    /// The question before the TV is turned off.
    public var isAskingToTurnOff = false
    /// Typing on the TV. What is typed is kept only until it is sent.
    public var isTyping = false
    public var text = ""

    @ObservationIgnored private let context: FeatureContext
    /// Pressed and not sent yet.
    @ObservationIgnored private var keys: [RemoteKey] = []
    @ObservationIgnored private var isSending = false

    public init(_ context: FeatureContext) { self.context = context }

    private var snapshot: Snapshot? { context.tv.snapshot }

    /// The owner does not let this device use the remote. False while that is not known.
    public var isForbidden: Bool { snapshot?.you.permissions.remote == false }
    public var isUsable: Bool { context.tv.status == .connected && snapshot?.you.permissions.remote == true }

    // MARK: Keys

    /// One after another, in the order they were pressed: the TV must not see OK before Down. When one
    /// does not get through, the ones after it are dropped, or they would act on a screen nobody looks at.
    public func press(_ key: RemoteKey) {
        guard isUsable else { return }
        context.feedback(.press)
        keys.append(key)
        guard !isSending else { return }
        isSending = true
        Task {
            while !keys.isEmpty {
                let key = keys.removeFirst()
                if await !context.request({ client throws(ReceiverError) in try await client.press(key) }) { keys = [] }
            }
            isSending = false
        }
    }

    // MARK: Typing

    /// A field has the focus on the TV, and this device may type into it.
    public var canType: Bool { snapshot?.textInput.map { $0.focused && $0.authorized } ?? false }
    /// What the TV calls the field.
    public var fieldName: String? { snapshot?.textInput?.label }

    public func sendText() {
        let text = String(String.UnicodeScalarView(text.unicodeScalars.prefix(Wire.remoteTextLength)))
        self.text = ""
        guard canType, !text.isEmpty else { return }
        Task { await context.request { client throws(ReceiverError) in try await client.type(text) } }
    }

    // MARK: Power

    public var isStandby: Bool { snapshot?.receiver.cec.tvPower == "standby" }
    public var canWake: Bool { snapshot?.you.permissions.wake == true }

    /// Turns the TV on, or asks before it is turned off.
    public func power() { if isStandby { setPower(on: true) } else { isAskingToTurnOff = true } }

    public func setPower(on: Bool) {
        context.feedback(.press)
        Task { await context.request { client throws(ReceiverError) in try await client.setPower(on: on) } }
    }
}
