import CouchloomClient
import CouchloomCore
import CouchloomProtocol
import Observation

/// How this device stands with a TV.
public enum TVStatus: Sendable, Equatable {
    /// The app is not looking: it is in the background, or has just started.
    case notConnected
    case connecting
    case connected
    /// The next try comes by itself.
    case offline(Cause)
    /// Another key answered. Nothing is sent until the TV is paired again.
    case identityChanged
    /// The TV removed this device.
    case removed

    public enum Cause: Sendable, Equatable {
        case unreachable
        /// The TV and the app do not speak the same version.
        case unsupportedVersion
        /// The TV answered, with an error.
        case refused
    }

    init(_ connection: ConnectionState) {
        self =
            switch connection {
            case .idle: .notConnected
            case .connecting: .connecting
            case .connected: .connected
            case .offline(.unreachable): .offline(.unreachable)
            case .offline(.unsupportedVersion): .offline(.unsupportedVersion)
            case .offline(.refused): .offline(.refused)
            case .identityChanged: .identityChanged
            case .revoked: .removed
            }
    }
}

extension PairedTV {
    /// Nothing may be sent to it until it is paired again.
    public var needsPairing: Bool { identityChanged || revoked }
}

/// The current TV, live. One is made for each TV that is chosen, and a new one when the TV was paired
/// again or has another address; it is never used for another TV.
@MainActor @Observable public final class TVConnection {
    public private(set) var tv: PairedTV
    /// The connection and the last snapshot, which stays while the TV is offline.
    public private(set) var state: TVState
    /// Offline, and not connected again since: true also during the next try.
    public private(set) var isLost = false

    @ObservationIgnored public let client: any ReceiverClient
    @ObservationIgnored public let events: EventStream
    /// False when the credential could not be read: then nothing is sent.
    @ObservationIgnored let hasCredential: Bool
    @ObservationIgnored var changed: (@MainActor (TVConnection) -> Void)?

    private var chosenPrivacy: Bool?
    @ObservationIgnored private let timing: ClientTiming
    @ObservationIgnored private var hold: EventStream.Hold?
    @ObservationIgnored private var watching: Task<Void, Never>?

    init(tv: PairedTV, token: String?, services: AppServices) {
        self.tv = tv
        hasCredential = token != nil
        timing = services.timing
        client = HTTPReceiverClient(
            tv: tv, token: token ?? "", factory: services.transports, resolver: services.resolver,
            timing: services.timing)
        events = EventStream(client: client, tvID: tv.id, timing: services.timing)
        state = TVState(connection: .idle)
    }

    public var status: TVStatus {
        if tv.revoked { return .removed }
        if tv.identityChanged { return .identityChanged }
        return TVStatus(state.connection)
    }

    public var snapshot: Snapshot? { state.snapshot }

    /// Tries again now.
    public func retry() { events.retryNow() }

    /// Whether other people see what this device casts.
    public var isPrivate: Bool { chosenPrivacy ?? snapshot?.you.privateSession ?? false }

    /// Asks the TV to keep this device's casts private, or to stop. The TV tells nobody of the change, so
    /// what it agreed to counts until the next connection.
    public func setPrivate(_ on: Bool) async throws(ReceiverError) {
        let before = chosenPrivacy
        chosenPrivacy = on
        do throws(ReceiverError) { try await client.setPrivateSession(on) } catch {
            chosenPrivacy = before
            throw error
        }
    }

    // MARK: For AppModel

    /// Connects and stays so until `close`. Does nothing for a TV that must not be talked to.
    func open() {
        guard hold == nil, hasCredential, !tv.needsPairing else { return }
        hold = events.hold()
        watching = Task { [weak self, states = events.states()] in
            for await state in states { self?.adopt(state) }
        }
    }

    func suspend() { events.suspend() }
    func resume() { events.resume() }

    func update(_ change: (inout PairedTV) -> Void) { change(&tv) }

    /// Ends it. `signingOut`: the TV forgets this device too, if it can be told.
    func close(signingOut: Bool = false) {
        changed = nil
        watching?.cancel()
        hold?.release()
        events.suspend()
        Task { [client, timing] in
            if signingOut { try? await client.signOut() }
            // What a screen has just begun gets to its transport before that ends.
            try? await timing.sleep(.seconds(1))
            client.invalidate()
        }
    }

    private func adopt(_ new: TVState) {
        if new.connection == .connected, state.connection != .connected { chosenPrivacy = nil }
        state = new
        switch new.connection {
        case .offline: isLost = true
        case .connected, .identityChanged, .revoked: isLost = false
        case .idle, .connecting: break
        }
        changed?(self)
    }
}
