import CouchloomClient

extension ReceiverError {
    /// What to say when something a person asked for did not work, for `Navigator.say`.
    public var sentence: String {
        switch self {
        case .refused(let refusal) where refusal.code == .forbidden:
            "This phone doesn’t have permission for that on this TV."
        case .refused(let refusal) where refusal.code == .unsupported: "The current player doesn’t support that."
        case .refused(let refusal) where refusal.code == .rateLimited: "Slow down a moment, then try again."
        case .refused(let refusal) where !refusal.message.isEmpty: refusal.message
        default: "Couldn’t reach the TV."
        }
    }
}
