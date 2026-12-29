import CouchloomCore
import Foundation
import Network

/// A service the browser sees, before it is known to be a TV.
struct AnnouncedService: Sendable, Hashable {
    var endpoint: NWEndpoint
    var text: [String: String]
}

enum ServiceBrowserUpdate: Sendable, Equatable {
    case ready
    /// Everything announced now.
    case services(Set<AnnouncedService>)
    /// The browser is up but may not or cannot look; it goes on by itself when that changes.
    case waiting(NWError)
    /// The browser is dead.
    case failed(NWError)
}

/// The calls into Bonjour, so that what discovery makes of them is tested without a network.
protocol ServiceBrowser: Sendable {
    /// Browses while the stream is read.
    func updates() -> AsyncStream<ServiceBrowserUpdate>
    /// Where the service listens; nil when it could not be reached.
    func address(of service: NWEndpoint) async -> ReceiverEndpoint?
}

/// Finds TVs announced as `_couchloom-cast._tcp` on this network (contract section 2).
///
/// A TV is listed once its address is known, which takes a TCP connection to it that is closed
/// again at once: that is how the Network framework resolves a service. One that cannot be reached
/// yet is tried again for as long as it is announced.
public struct BonjourDiscovery: TVDiscovery {
    public static let serviceType = "_couchloom-cast._tcp"

    private enum Step: Sendable {
        case browser(ServiceBrowserUpdate)
        case resolved(AnnouncedService, DiscoveredTV)
    }

    private let browser: any ServiceBrowser
    private let retryDelay: Duration

    public init() {
        self.init(browser: SystemServiceBrowser(type: Self.serviceType), retryDelay: .seconds(2))
    }

    init(browser: any ServiceBrowser, retryDelay: Duration) {
        self.browser = browser
        self.retryDelay = retryDelay
    }

    public func browse() -> AsyncStream<DiscoveryState> {
        AsyncStream { continuation in
            let task = Task {
                await run(continuation)
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func run(_ output: AsyncStream<DiscoveryState>.Continuation) async {
        let (steps, inbox) = AsyncStream.makeStream(of: Step.self)
        var resolving: [AnnouncedService: Task<Void, Never>] = [:]
        var found: [AnnouncedService: DiscoveredTV] = [:]
        let watching = Task { await watch(inbox) }
        defer {
            watching.cancel()
            for task in resolving.values { task.cancel() }
        }
        output.yield(.searching([]))
        for await step in steps {
            switch step {
            case .browser(.ready):
                break
            case .browser(.services(let services)):
                for (service, task) in resolving where !services.contains(service) {
                    task.cancel()
                    resolving[service] = nil
                    found[service] = nil
                }
                for service in services where resolving[service] == nil {
                    guard let tv = Self.tv(from: service.text) else { continue }
                    resolving[service] = Task { await resolve(service, as: tv, inbox) }
                }
            case .browser(.waiting(let error)), .browser(.failed(let error)):
                output.yield(Self.state(for: error))
                continue
            case .resolved(let service, let tv):
                // It may have gone while its address was on the way.
                if resolving[service] != nil { found[service] = tv }
            }
            output.yield(.searching(Self.list(found.values)))
        }
    }

    /// Keeps a browser running. iOS takes its connection to the Bonjour service away while the app
    /// is suspended; that one failure means "start again", not "give up".
    private func watch(_ inbox: AsyncStream<Step>.Continuation) async {
        while !Task.isCancelled {
            for await update in browser.updates() {
                if case .failed(.dns(DNSServiceErrorType(kDNSServiceErr_DefunctConnection))) = update { break }
                inbox.yield(.browser(update))
                if case .failed = update { return inbox.finish() }
            }
            try? await Task.sleep(for: retryDelay)
        }
    }

    private func resolve(
        _ service: AnnouncedService, as tv: DiscoveredTV, _ inbox: AsyncStream<Step>.Continuation
    ) async {
        while !Task.isCancelled {
            if let endpoint = await browser.address(of: service.endpoint) {
                var tv = tv
                tv.endpoint = endpoint
                inbox.yield(.resolved(service, tv))
                return
            }
            try? await Task.sleep(for: retryDelay)
        }
    }

    /// The TV a TXT record describes, still without its address; nil for a record that is not one
    /// or speaks another protocol.
    static func tv(from text: [String: String]) -> DiscoveredTV? {
        guard let id = text["tv_id"], !id.isEmpty else { return nil }
        if let version = text["protocol"], version != "1" { return nil }
        return DiscoveredTV(
            id: id, name: text["name"] ?? "", endpoint: ReceiverEndpoint(host: ""), pinPrefix: text["fp"],
            protocolVersion: text["protocol"].flatMap { Int($0) })
    }

    static func state(for error: NWError) -> DiscoveryState {
        switch error {
        case .dns(DNSServiceErrorType(kDNSServiceErr_PolicyDenied)): .denied
        default: .failed(error.localizedDescription)
        }
    }

    /// One entry per TV, by name, however many services announce it (a renamed TV is announced
    /// under both names for a moment).
    static func list(_ found: some Sequence<DiscoveredTV>) -> [DiscoveredTV] {
        Dictionary(found.map { ($0.id, $0) }) { first, second in first.name <= second.name ? first : second }
            .values.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
    }
}
