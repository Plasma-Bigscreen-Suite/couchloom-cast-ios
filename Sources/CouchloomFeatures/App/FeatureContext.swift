import CouchloomClient
import CouchloomCore

/// What a feature gets, and all it gets: the current TV and the seams around it.
///
/// A screen receives it from `DestinationView` or from its section and makes its own model from it:
///
///     public struct QueueScreen: View {
///         @State private var model: QueueModel
///         init(context: FeatureContext) { _model = State(initialValue: QueueModel(context)) }
///     }
///
/// It belongs to one `TVConnection`. When another TV is chosen, or this one is paired again or has moved,
/// there is a new context and every screen is made again, so a model may keep the one it was given.
/// The client is ended by the app, never by a feature.
@MainActor public struct FeatureContext {
    /// The TV: `status`, `snapshot`, `isPrivate`, `retry()`. Observable.
    public let tv: TVConnection
    /// Every paired TV and which is the current one. Observable.
    public let roster: TVRoster
    /// Opens screens and sheets and says short sentences.
    public let navigator: Navigator
    public let settings: any SettingsStore
    public let microphone: any MicrophoneCapture
    public let feedback: @MainActor @Sendable (Feedback) -> Void
    /// The clock, and how to wait; tests give one that does not.
    public let timing: ClientTiming

    /// Requests to the TV.
    public var client: any ReceiverClient { tv.client }
    /// The snapshot stream and the news about casts: `states()`, `commandChanges()`. `CommandDelivery`
    /// takes it.
    public var events: EventStream { tv.events }

    public init(tv: TVConnection, roster: TVRoster, navigator: Navigator, services: AppServices) {
        self.tv = tv
        self.roster = roster
        self.navigator = navigator
        settings = services.settings
        microphone = services.microphone
        feedback = services.feedback
        timing = services.timing
    }
}
