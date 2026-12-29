import Foundation

/// How this module waits and tells the time. Tests give one that does not really wait.
public struct ClientTiming: Sendable {
    /// Ends early, with an error, when the task is cancelled.
    public var sleep: @Sendable (Duration) async throws -> Void
    public var now: @Sendable () -> Date

    public init(
        sleep: @escaping @Sendable (Duration) async throws -> Void, now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.sleep = sleep
        self.now = now
    }

    public static let system = ClientTiming(sleep: { try await Task.sleep(for: $0) })

    /// Before a request that may be repeated is.
    static let repeatDelay = Duration.milliseconds(500)
    /// Between two tries of the pairing long poll when the link breaks.
    static let pollDelay = Duration.seconds(2)
    /// Before the first and the last kind of reconnect.
    static let firstReconnect = Duration.seconds(1)
    static let longestReconnect = Duration.seconds(30)
    /// How long the events socket stays open after the last holder let go.
    static let linger = Duration.seconds(15)
    /// How often a cast is looked up while the TV says nothing about it.
    static let commandPoll = Duration.seconds(5)
    /// How long the TV may say nothing new about a cast that is being opened, and about one that waits
    /// for a person.
    static let commandLimit = Duration.seconds(60)
    static let approvalLimit = Duration.seconds(330)
    /// How often and how many times a sent file is looked up until the TV has checked it.
    static let transferPoll = Duration.seconds(1)
    static let transferPolls = 60
}
