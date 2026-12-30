import CouchloomClient
import CouchloomCore
import Observation

/// The app: the paired TVs, the connection to the current one, and where the person is.
///
/// It connects while the app is in front, marks a TV that changed its identity or removed this device,
/// and follows a TV that has another address. The screens of a feature get a `FeatureContext`.
@MainActor @Observable public final class AppModel {
    public enum Phase: Sendable, Equatable {
        /// The stored TVs are not read yet.
        case loading
        /// No TV is paired.
        case welcome
        case ready
    }

    public let roster = TVRoster()
    public let navigator = Navigator()
    public let nearby: Nearby
    public private(set) var phase = Phase.loading
    /// The current TV; nil without one.
    public private(set) var context: FeatureContext?

    @ObservationIgnored private let services: AppServices
    @ObservationIgnored private var isActive = true
    /// Counts the connections: a slower one that was overtaken is dropped.
    @ObservationIgnored private var turn = 0
    @ObservationIgnored private var waitingShare: AppDestination?
    @ObservationIgnored private var storing: Task<Bool, Never>?
    /// The address that is being tried for the current TV.
    @ObservationIgnored private var trying: ReceiverEndpoint?

    public init(services: AppServices) {
        self.services = services
        nearby = Nearby(services: services)
        nearby.changed = { [weak self] in self?.follow() }
    }

    private var connection: TVConnection? { context?.tv }

    /// Reads what is stored and connects. Once, when the app starts.
    public func start() async {
        guard phase == .loading else { return }
        await nearby.load()
        roster.tvs = (try? await services.pairedTVs.all()) ?? []
        await connect(to: roster.first?.id)
    }

    /// The app comes to the front or leaves it.
    public func setActive(_ active: Bool) {
        isActive = active
        guard let connection else { return }
        guard active else { return connection.suspend() }
        connection.resume()
        connection.open()
        // The credential could not be read before, such as right after the device started.
        if !connection.hasCredential, !connection.tv.needsPairing { Task { await connect(to: connection.tv.id) } }
    }

    // MARK: The current TV

    /// Makes a TV the current one.
    public func select(_ id: String) async {
        if id == roster.currentID, connection?.status == .connected { return }
        await connect(to: id)
    }

    private func connect(to id: String?) async {
        turn += 1
        let turn = turn
        guard let tv = roster.tvs.first(where: { $0.id == id }) else {
            replaceConnection(nil)
            navigator.reset()
            phase = .welcome
            return
        }
        let token = tv.needsPairing ? nil : try? await services.credentials.token(forTV: tv.id)
        guard turn == self.turn else { return }
        let connection = TVConnection(tv: tv, token: token, services: services)
        replaceConnection(connection)
        phase = .ready
        connection.changed = { [weak self] in self?.changed($0) }
        if isActive { connection.open() }
        if tv.needsPairing { presentTrust() }
    }

    private func replaceConnection(_ new: TVConnection?, signingOut: Bool = false) {
        connection?.close(signingOut: signingOut)
        nearby.stop(.following)
        trying = nil
        roster.currentID = new?.tv.id
        context = new.map { FeatureContext(tv: $0, roster: roster, navigator: navigator, services: services) }
    }

    private func presentTrust() { if navigator.sheet == nil { navigator.sheet = .trust } }

    private func changed(_ connection: TVConnection) {
        if let name = connection.snapshot?.tv.name, name != connection.tv.name { update(connection) { $0.name = name } }
        switch connection.status {
        case .connected:
            nearby.stop(.following)
            if case .connectionLost = navigator.sheet { navigator.sheet = nil }
        case .offline(.unreachable):
            nearby.start(.following)
            follow()
        case .identityChanged:
            update(connection) { $0.identityChanged = true }
            presentTrust()
        case .removed:
            update(connection) { $0.revoked = true }
            let id = connection.tv.id
            Task { try? await services.credentials.removeToken(forTV: id) }
            presentTrust()
        case .notConnected, .connecting, .offline: break
        }
    }

    private func update(_ connection: TVConnection, _ change: (inout PairedTV) -> Void) {
        connection.update(change)
        roster.replace(connection.tv)
        let tv = connection.tv
        keep { try await $0.save(tv) }
    }

    /// Changes the stored TVs, one change after another in the order they were made. True when it worked.
    @discardableResult private func keep(
        _ change: @escaping @Sendable (any PairedTVStore) async throws -> Void
    ) -> Task<Bool, Never> {
        let task = Task { [storing, store = services.pairedTVs] in
            _ = await storing?.value
            return (try? await change(store)) != nil
        }
        storing = task
        return task
    }

    // MARK: The address follows the TV

    /// The current TV does not answer, and discovery sees it somewhere else: take that address, if what
    /// answers there has the TV's key.
    private func follow() {
        guard trying == nil, let connection, connection.isLost,
            let found = nearby.tvs.first(where: { $0.id.lowercased() == connection.tv.id.lowercased() }),
            found.endpoint != connection.tv.endpoint
        else { return }
        trying = found.endpoint
        Task {
            let isIt = await answers(connection.tv, at: found.endpoint)
            guard connection === self.connection else { return }
            trying = nil
            guard isIt, connection.status != .connected else { return }
            update(connection) { $0.endpoint = found.endpoint }
            await connect(to: connection.tv.id)
        }
    }

    /// Asks without the credential.
    private func answers(_ tv: PairedTV, at endpoint: ReceiverEndpoint) async -> Bool {
        guard let address = try? await services.resolver.addresses(for: endpoint.host).first else { return false }
        let client = HTTPReceiverClient(
            transport: services.transports.transport(
                address: address, port: endpoint.port, trust: .pinned(tv.pin, bearerToken: nil)),
            timing: services.timing)
        defer { client.invalidate() }
        return (try? await client.info())?.tvID.lowercased() == tv.id.lowercased()
    }

    // MARK: Pairing

    /// The model of a sheet for connecting that opens now.
    public func pairing(_ start: ConnectStart) -> PairingModel {
        PairingModel(start: start, services: services, nearby: nearby, hasWaitingShare: waitingShare != nil) {
            [weak self] in await self?.adopt($0) ?? false
        }
    }

    /// Something was shared with the app. Without a TV it waits for the pairing, and is opened once.
    public func receive(_ share: AppDestination) {
        guard phase != .ready else { return navigator.open(share) }
        waitingShare = share
        navigator.sheet = .connect(.find)
    }

    /// Keeps what a pairing gave and connects. False when it could not be kept.
    private func adopt(_ grant: PairingGrant) async -> Bool {
        var tv = grant.tv
        tv.preferred = !roster.tvs.contains { $0.preferred && $0.id != tv.id }
        do {
            try await services.credentials.setToken(grant.token, forTV: tv.id)
        } catch {
            return false
        }
        guard await keep({ [tv] in try await $0.save(tv) }).value else {
            try? await services.credentials.removeToken(forTV: tv.id)
            return false
        }
        roster.replace(tv)
        navigator.sheet = nil
        await connect(to: tv.id)
        if let share = waitingShare {
            waitingShare = nil
            navigator.open(share)
        }
        return true
    }

    // MARK: Your TVs

    /// The paired TVs as the lists show them.
    public var rows: [TVRow] {
        roster.tvs.map { tv in
            TVRow(
                id: tv.id, name: tv.name, standing: standing(of: tv), isCurrent: tv.id == roster.currentID,
                isPreferred: tv.preferred)
        }
    }

    private func standing(of tv: PairedTV) -> TVRow.Standing {
        if tv.revoked { return .removed }
        if tv.identityChanged { return .identityChanged }
        if let connection, connection.tv.id == tv.id { return .current(connection.status) }
        return nearby.tvs.contains { $0.id == tv.id } ? .nearby : .paired
    }

    /// Makes a TV the one the app begins with.
    public func prefer(_ id: String) async {
        for var tv in roster.tvs where tv.preferred != (tv.id == id) {
            tv.preferred.toggle()
            roster.replace(tv)
            if let connection, connection.tv.id == tv.id { connection.update { $0.preferred = tv.preferred } }
            _ = await keep { [tv] in try await $0.save(tv) }.value
        }
    }

    /// Removes a TV and its credential from this device. The TV forgets this device too, when it is
    /// connected.
    public func forget(_ id: String) async {
        let wasPreferred = roster.tvs.contains { $0.id == id && $0.preferred }
        roster.tvs.removeAll { $0.id == id }
        try? await services.credentials.removeToken(forTV: id)
        _ = await keep { try await $0.remove(id: id) }.value
        for key in SettingKey.all(forTV: id) { await services.settings.set(nil, forKey: key) }
        if wasPreferred, let next = roster.tvs.first { await prefer(next.id) }
        guard id == roster.currentID else { return }
        if connection?.status == .connected { replaceConnection(nil, signingOut: true) }
        await connect(to: roster.first?.id)
    }
}
