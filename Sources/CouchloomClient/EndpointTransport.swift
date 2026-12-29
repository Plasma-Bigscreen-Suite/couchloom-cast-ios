import CouchloomCore
import CouchloomProtocol
import Foundation

/// The transport to a TV whose address may be a name. The name is looked up before the first
/// connection and again after a connection failed, because the TV may have another address by then.
/// When a name has several addresses, the first one that answers as the right TV is used.
final class EndpointTransport: ReceiverTransport, @unchecked Sendable {
    private struct Route {
        var address: String
        var transport: any ReceiverTransport
    }

    /// Seconds one address of several may take to answer.
    private static let probeTimeout: TimeInterval = 5

    private let endpoint: ReceiverEndpoint
    private let trust: ReceiverTrust
    private let factory: any ReceiverTransportFactory
    private let resolver: any HostResolver

    private let lock = NSLock()
    private var route: Route?
    private var stale = false
    private var opening: Task<any ReceiverTransport, any Error>?
    private var ended = false

    init(
        endpoint: ReceiverEndpoint, trust: ReceiverTrust, factory: any ReceiverTransportFactory,
        resolver: any HostResolver
    ) {
        self.endpoint = endpoint
        self.trust = trust
        self.factory = factory
        self.resolver = resolver
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        try await using { try await $0.send(request) }
    }

    func connect(path: String) async throws -> any WebSocketConnection {
        try await using { try await $0.connect(path: path) }
    }

    func invalidate() {
        let old = lock.withLock {
            ended = true
            defer { route = nil }
            return route
        }
        old?.transport.invalidate()
    }

    private func using<Value: Sendable>(
        _ body: @Sendable (any ReceiverTransport) async throws -> Value
    ) async throws -> Value {
        let transport = try await current().value
        do {
            return try await body(transport)
        } catch let error as TransportError {
            switch error {
            case .unreachable, .timedOut, .identityMismatch: lock.withLock { stale = true }
            case .cancelled, .upgradeRefused: break
            }
            throw error
        }
    }

    /// The transport to use now. Requests that come together share one lookup.
    private func current() -> Task<any ReceiverTransport, any Error> {
        lock.withLock {
            if let opening { return opening }
            let known = route
            if ended { return Task { throw TransportError.cancelled } }
            if let known, !stale { return Task { known.transport } }
            let task = Task { () throws -> any ReceiverTransport in
                let found: Result<Route, any Error>
                do { found = .success(try await open(known)) } catch { found = .failure(error) }
                return try adopt(found, insteadOf: known).transport
            }
            opening = task
            return task
        }
    }

    private func adopt(_ found: Result<Route, any Error>, insteadOf known: Route?) throws -> Route {
        let (result, unused) = lock.withLock { () -> (Result<Route, any Error>, Route?) in
            opening = nil
            guard case .success(let new) = found else { return (found, nil) }
            if ended { return (.failure(TransportError.cancelled), new) }
            route = new
            stale = false
            return (found, known?.address == new.address ? nil : known)
        }
        unused?.transport.invalidate()
        return try result.get()
    }

    private func open(_ known: Route?) async throws -> Route {
        let addresses = try await resolver.addresses(for: endpoint.host)
        let routes = addresses.map { address -> Route in
            if let known, known.address == address { return known }
            return Route(
                address: address, transport: factory.transport(address: address, port: endpoint.port, trust: trust))
        }
        guard let first = routes.first else { throw TransportError.unreachable("no address") }
        if routes.count == 1 { return first }

        let chosen = await firstAnswering(routes)
        for route in routes where route.address != chosen.address && route.address != known?.address {
            route.transport.invalidate()
        }
        return chosen
    }

    /// Asks every address at once. When none answers as the right TV, one where another TV answered is
    /// better than one where nobody did: the request then says what is wrong.
    private func firstAnswering(_ routes: [Route]) async -> Route {
        await withTaskGroup(of: (Int, Bool, Bool).self) { group in
            for (index, route) in routes.enumerated() {
                group.addTask {
                    do {
                        _ = try await route.transport.send(
                            HTTPRequest(path: Wire.api + "/info", timeout: Self.probeTimeout))
                        return (index, true, false)
                    } catch {
                        if case .identityMismatch? = error as? TransportError { return (index, false, true) }
                        return (index, false, false)
                    }
                }
            }
            var fallback = 0
            for await (index, answered, other) in group {
                if answered {
                    group.cancelAll()
                    return routes[index]
                }
                if other { fallback = index }
            }
            return routes[fallback]
        }
    }
}
