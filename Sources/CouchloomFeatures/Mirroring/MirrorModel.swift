import CouchloomClient
import CouchloomProtocol
import Observation

/// Mirroring to the TV. This app does not mirror; iOS does, with AirPlay. The model says how the TV's AirPlay
/// stands and ends a session.
@MainActor @Observable public final class MirrorModel {
    public enum Standing: Sendable, Equatable {
        /// No connection to the TV, so nobody knows.
        case unknown
        case notInstalled
        case off
        case starting
        /// It is on and cannot be used; nil when the TV does not say why.
        case problem(AirPlayReason?)
        case ready
        /// Some device uses it.
        case inUse
    }

    /// What is mirrored on the TV now.
    public struct Session: Sendable, Equatable {
        public var id: String
        /// The name the device gives itself.
        public var sender: String?
        /// An app's video, not a screen.
        public var isVideo: Bool
        /// With AirPlay; else by the Android app.
        public var isAirPlay: Bool
    }

    public private(set) var isStopping = false
    private let context: FeatureContext

    public init(_ context: FeatureContext) { self.context = context }

    private var snapshot: Snapshot? { context.tv.status == .connected ? context.tv.snapshot : nil }

    public var tvName: String { context.tv.tv.name }
    /// What the TV is called under Screen Mirroring.
    public var airPlayName: String { context.tv.snapshot?.receiver.airplay.name ?? tvName }
    public var access: AirPlayAccess? { snapshot?.receiver.airplay.access }

    public var standing: Standing { snapshot.map { Standing($0.receiver.airplay) } ?? .unknown }

    public var session: Session? {
        snapshot?.mirror.map {
            Session(
                id: $0.mirrorID, sender: $0.sender.name, isVideo: $0.content == "video", isAirPlay: $0.kind == .airplay)
        }
    }

    /// Ends the session. That it is over already is as good.
    public func stop(_ session: Session) async {
        isStopping = true
        defer { isStopping = false }
        do throws(ReceiverError) { try await context.client.stopMirror(id: session.id) } catch {
            if error.code != .notFound { context.navigator.say(error.sentence) }
        }
    }
}

extension MirrorModel.Standing {
    init(_ airplay: AirPlayState) {
        if airplay.available == false || airplay.reason == .notInstalled {
            self = .notInstalled
        } else if !airplay.enabled {
            self = .off
        } else if airplay.active == true {
            self = .inUse
        } else if airplay.reachable {
            self = .ready
        } else {
            self = airplay.reason == .starting ? .starting : .problem(airplay.reason)
        }
    }
}
