import CouchloomCore
import CouchloomProtocol
import Foundation

// The public API of this module: what features, the share extension and tests build on. The types are
// here; what does the work is named below and documented where it is written.
//
//  HTTPReceiverClient    a `ReceiverClient` for one TV:
//                          HTTPReceiverClient(tv: PairedTV, token: String, factory:, resolver:)
//  EventStream           the state of one paired TV, live:
//                          EventStream(client: any ReceiverClient, tvID: String)
//                          hold() -> Hold                      connect while anybody holds it
//                          states() -> AsyncStream<TVState>    the current one first, then each change
//                          commandChanges() -> AsyncStream<CommandUpdate>
//                          retryNow(), suspend(), resume()
//  CommandDelivery       one cast, from the confirmation to its last status, sent at most once unless
//                        the person asks again:
//                          CommandDelivery(command:, client:, events:)
//                          start(), states() -> AsyncStream<OutgoingCommand>
//                          resend(), cancel(), moveToQueue(), show(), stop()
//  PairingSession        pairing with one TV:
//                          PairingSession(target:, deviceName:, factory:, resolver:)
//                          states() -> AsyncStream<PairingState>
//                          start(), confirmIdentity(), enter(code:), cancel()
//  TransferUpload        one file to the TV:
//                          TransferUpload(client:, source:, name:, mime:)
//                          run(progress:) async throws(UploadError) -> Transfer
//
// Every request is a method of `ReceiverClient`, whose errors are `ReceiverError`. No type here logs,
// and none keeps a token, a typed text or an answer longer than the request needs it.

// MARK: - Requests

/// One paired TV: one method per route that version 1 of the app uses (contract sections 4 to 7, 17.2).
///
/// Reads, `resolve`, `send` and `startMirror` are repeated once after half a second when the link
/// breaks before an answer; those are safe to repeat. Nothing else is: a key or a seek that is sent
/// twice acts twice.
public protocol ReceiverClient: Sendable {
    /// `GET /info`. Needs no credential.
    func info() async throws(ReceiverError) -> ReceiverInfo

    // Pairing: used by `PairingSession`.

    /// `POST /pair/start`. `forbidden`: the code is wrong. `expired`: no offer, or five wrong codes.
    func startPairing(_ request: PairStart) async throws(ReceiverError) -> PairStarted
    /// `GET /pair/{id}`: the TV answers when something changes, or after 25 seconds.
    func pairing(id: String) async throws(ReceiverError) -> PairState
    /// `POST /pair/{id}/cancel`.
    func cancelPairing(id: String) async throws(ReceiverError)

    // This device's session.

    /// `PUT /session/private`: whether other people see what this device casts.
    func setPrivateSession(_ on: Bool) async throws(ReceiverError)
    /// `DELETE /session`: the TV forgets this device.
    func signOut() async throws(ReceiverError)

    // State: used by `EventStream`.

    /// `GET /state`.
    func snapshot() async throws(ReceiverError) -> Snapshot
    /// `GET /events`: the socket whose first message is the snapshot.
    func openEvents() async throws(ReceiverError) -> any WebSocketConnection

    // Casting.

    /// `POST /resolve`. Shows nothing on the TV.
    func resolve(_ input: ResolveInput) async throws(ReceiverError) -> Resolved
    /// `POST /commands`. Use `CommandDelivery`, which also finds out what became of it.
    func send(_ command: CastCommand) async throws(ReceiverError) -> CommandResult
    /// `GET /commands/{id}`. `not_found`: the TV does not know the command.
    func command(id: String) async throws(ReceiverError) -> CommandResult
    /// `POST /commands/{id}/cancel`.
    func cancelCommand(id: String) async throws(ReceiverError) -> CommandResult
    /// `POST /commands/{id}/queue`: do not wait for the answer at the TV, put it in the queue.
    func moveCommandToQueue(id: String) async throws(ReceiverError) -> CommandResult
    /// `POST /commands/{id}/show`: open the app's screen again. Plays nothing.
    func showCommand(id: String) async throws(ReceiverError) -> CommandResult

    // The queue. Each answers with the queue afterwards.

    /// `POST /queue/move`. `before` nil: to the end. `baseRevision` is `PlayQueue.revision` of the queue
    /// the person saw; when it is no longer the latest, the error is `stale_revision` and
    /// `ReceiverError.latestQueue` has the current one.
    func moveQueueItem(id: String, before: String?, baseRevision: Int) async throws(ReceiverError) -> PlayQueue
    func removeQueueItem(id: String) async throws(ReceiverError) -> PlayQueue
    func retryQueueItem(id: String) async throws(ReceiverError) -> PlayQueue
    func skipQueue() async throws(ReceiverError) -> PlayQueue
    func clearQueue() async throws(ReceiverError) -> PlayQueue

    // Control. Never repeated.

    /// `POST /control`. `itemID` is the item the person saw playing; when another took its place the TV
    /// refuses.
    func control(_ control: PlaybackControl, itemID: String) async throws(ReceiverError)
    /// `POST /remote`.
    func press(_ key: RemoteKey) async throws(ReceiverError)
    /// `POST /remote/text`: only while `Snapshot.textInput` is focused and authorized.
    func type(_ text: String) async throws(ReceiverError)
    /// `POST /remote/power`.
    func setPower(on: Bool) async throws(ReceiverError)
    /// `POST /photos/control`.
    func controlPhotos(_ control: PhotosControl) async throws(ReceiverError) -> PhotosPosition

    // Photos and files.

    /// `GET /immich/albums`.
    func immichAlbums() async throws(ReceiverError) -> [Album]
    /// `GET /immich/albums/{id}`.
    func immichAlbum(id: String) async throws(ReceiverError) -> ImmichAlbum
    /// The bytes of a picture the TV serves: `Media.artwork`, `PhotoItem.thumb`. Any path that is not one
    /// of the TV's own pictures is refused without a request.
    func artwork(path: String) async throws(ReceiverError) -> Data
    /// `POST /transfers`. Use `TransferUpload`.
    func createTransfer(_ request: TransferCreate) async throws(ReceiverError) -> TransferCreated
    /// `PUT /transfers/{id}?offset=`.
    func sendChunk(_ data: Data, transferID: String, offset: Int64) async throws(ReceiverError) -> Transfer
    /// `DELETE /transfers/{id}`.
    func deleteTransfer(id: String) async throws(ReceiverError)

    // Mirroring: version 1 only stops one (`Snapshot.mirror`).

    /// `POST /mirror`.
    func startMirror(_ request: MirrorStart) async throws(ReceiverError) -> MirrorStarted
    /// `DELETE /mirror/{id}`.
    func stopMirror(id: String) async throws(ReceiverError)
    /// `GET /mirror/{id}/stats`.
    func mirrorStats(id: String) async throws(ReceiverError) -> MirrorStats

    // History, players, the assistant.

    /// `GET /history`: what this device has cast.
    func history() async throws(ReceiverError) -> History
    /// `DELETE /history/{id}`.
    func deleteHistoryRow(id: String) async throws(ReceiverError)
    /// `DELETE /history`.
    func clearHistory() async throws(ReceiverError)
    /// `GET /players`, all or those for one type.
    func players(for type: MediaType?) async throws(ReceiverError) -> Players
    /// `GET /assist`. Only for a TV whose `ReceiverInfo.offersAssist` is true.
    func assistStatus() async throws(ReceiverError) -> AssistStatus

    /// Opens WebSockets to the same TV with the same credential: what a voice turn is given.
    var webSockets: any WebSocketTransport { get }

    /// Ends every connection. The client cannot be used afterwards.
    func invalidate()
}

/// Why a request came to nothing.
public enum ReceiverError: Error, Sendable, Equatable {
    /// The TV said no.
    case refused(Refusal)
    /// Another key answered at the TV's address. Nothing was sent to it: pair again.
    case identityChanged(presented: TVPin?)
    /// No connection, or it broke before the answer: the TV may or may not have got the request.
    case unreachable
    case timedOut
    /// The task was cancelled, or the client invalidated.
    case cancelled
    /// The answer is not what the contract says.
    case unreadable

    /// The contract's code; nil when the TV gave none.
    public var code: ErrorCode? {
        if case .refused(let refusal) = self { refusal.code } else { nil }
    }

    /// The TV removed this device (401): its token is worth nothing any more.
    public var isRevoked: Bool { code == .unauthorized }

    /// The request may have reached the TV although there is no answer.
    public var isUncertain: Bool { self == .unreachable || self == .timedOut || self == .unreadable }

    /// With `stale_revision`: the queue as it is now.
    public var latestQueue: PlayQueue? {
        if case .refused(let refusal) = self { refusal.queue } else { nil }
    }
}

/// An error answer of the TV.
public struct Refusal: Sendable, Equatable {
    public var code: ErrorCode
    /// Short and in English, for a person. May be empty.
    public var message: String
    public var status: Int
    /// Seconds to wait, with `rate_limited`.
    public var retryAfter: TimeInterval?
    /// With `unavailable` for a cast that no player can open.
    public var problem: Problem?
    /// With `conflict` about a command: how it stands.
    public var command: CommandResult?
    /// With `stale_revision`.
    public var queue: PlayQueue?

    public init(
        code: ErrorCode, message: String = "", status: Int, retryAfter: TimeInterval? = nil, problem: Problem? = nil,
        command: CommandResult? = nil, queue: PlayQueue? = nil
    ) {
        self.code = code
        self.message = message
        self.status = status
        self.retryAfter = retryAfter
        self.problem = problem
        self.command = command
        self.queue = queue
    }
}

// MARK: - Live state

/// What is known about a paired TV: the connection, and the last snapshot with every event since.
public struct TVState: Sendable, Equatable {
    public var connection: ConnectionState
    /// Kept while the connection is lost, so that a screen can go on showing it as old; nil before the
    /// first one, and after `identityChanged` and `revoked`.
    public var snapshot: Snapshot?

    public init(connection: ConnectionState, snapshot: Snapshot? = nil) {
        self.connection = connection
        self.snapshot = snapshot
    }
}

public enum ConnectionState: Sendable, Equatable {
    /// Nobody holds the stream, or it is suspended.
    case idle
    /// The first try, or a new one.
    case connecting
    case connected
    /// The next try comes by itself; `EventStream.retryNow` makes it come now.
    case offline(OfflineReason)
    /// Another key, or another TV, answered. It stays so: pair again.
    case identityChanged
    /// The TV removed this device. It stays so.
    case revoked
}

public enum OfflineReason: Sendable, Equatable {
    case unreachable
    /// It speaks another version of the protocol: one of the two needs an update.
    case unsupportedVersion
    /// It answered with an error, such as `rate_limited` or `unavailable`.
    case refused(status: Int)
}

/// News about one of this device's casts, in the order the TV sent it.
public struct CommandUpdate: Sendable, Equatable {
    public var change: CommandChange
    public var revision: Int

    public init(change: CommandChange, revision: Int) {
        self.change = change
        self.revision = revision
    }
}

// MARK: - Pairing

/// The TV to pair with, and what is known about it before the first contact.
public struct PairingTarget: Sendable, Equatable {
    public var endpoint: ReceiverEndpoint
    /// Nil until the TV said it, when only an address was typed.
    public var name: String?
    public var tvID: String?
    /// From the QR code: the only key that is accepted.
    public var pin: TVPin?
    /// From discovery: the start of the pin that has to answer.
    public var pinPrefix: String?
    /// From the QR code: no code has to be typed.
    public var offer: String?

    /// A TV that discovery found.
    public init(discovered tv: DiscoveredTV) {
        endpoint = tv.endpoint
        name = tv.name
        tvID = tv.id
        pinPrefix = tv.pinPrefix
    }

    /// An address a person typed.
    public init(endpoint: ReceiverEndpoint) {
        self.endpoint = endpoint
    }

    /// A scanned QR code. It does not say where the TV is, so an address that discovery has for the same
    /// TV comes first; without one the code's own host is tried on the usual port.
    public init(qr: PairingQR, discovered: [DiscoveredTV] = []) {
        let found = discovered.first { $0.id.lowercased() == qr.tvID }
        endpoint = found?.endpoint ?? ReceiverEndpoint(host: qr.host)
        name = found?.name
        tvID = qr.tvID
        pin = qr.pin
        offer = qr.offer
    }
}

public enum PairingState: Sendable, Equatable {
    /// Finding out who answers at the address.
    case contacting
    /// A TV answered. The person compares `pin.prefix` with the TV's screen: `confirmIdentity`.
    /// `matchesDiscovery`: it is the one that discovery announced.
    case verify(PairingTV, matchesDiscovery: Bool)
    /// The code on the TV's screen: `enter(code:)`. `problem` is about the last one.
    case enterCode(PairingTV, problem: CodeProblem?, triesLeft: Int)
    case checkingCode(PairingTV)
    /// Somebody has to allow it at the TV. `confirmCode` has to be the one the TV shows.
    case waiting(PairingTV, confirmCode: String, expiresAt: Date)
    /// Done. The caller stores both parts of the grant.
    case approved(PairingGrant)
    case ended(PairingEnd)
    /// Another key, or another TV, than the expected one answered, or somebody is in between: nothing was
    /// granted, and nothing will be.
    case identityMismatch
}

/// The TV that answered.
public struct PairingTV: Sendable, Equatable {
    public var id: String
    public var name: String
    public var pin: TVPin

    public init(id: String, name: String, pin: TVPin) {
        self.id = id
        self.name = name
        self.pin = pin
    }
}

public enum CodeProblem: Sendable, Equatable {
    /// Not eight characters of the code's alphabet. Nothing was sent and no try is lost.
    case malformed
    case wrong
    /// The code on the TV is no longer valid: a new one has to be made there.
    case expired
    /// The TV could not be asked. No try is lost.
    case unreachable
}

public enum PairingEnd: Sendable, Equatable {
    case declined
    case expired
    case canceled
    /// The TV shows no pairing code now.
    case closed
    case tooManyTries
    /// The TV has as many devices as it takes.
    case tooManyDevices
    /// It speaks another version of the protocol.
    case unsupportedVersion
    case unreachable
    case failed
}

/// What an approved pairing gives. Its description does not show the token.
public struct PairingGrant: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    public var tv: PairedTV
    /// This device's credential: only for the `CredentialStore`.
    public var token: String

    public init(tv: PairedTV, token: String) {
        self.tv = tv
        self.token = token
    }

    public var description: String { "PairingGrant(\(tv.id))" }
    public var debugDescription: String { description }
}

// MARK: - Sending a file

/// Where the bytes of a file come from, a piece at a time.
public protocol UploadSource: Sendable {
    /// In bytes.
    func size() async throws -> Int64
    /// The bytes from `offset`, `count` of them; fewer mean that the file has changed.
    func read(offset: Int64, count: Int) async throws -> Data
}

/// Why a file did not get to the TV.
public enum UploadError: Error, Sendable, Equatable {
    case empty
    /// It cannot be read, or changed while it was sent.
    case sourceUnavailable
    /// The TV got all of it and cannot use it.
    case rejected
    case receiver(ReceiverError)
}
