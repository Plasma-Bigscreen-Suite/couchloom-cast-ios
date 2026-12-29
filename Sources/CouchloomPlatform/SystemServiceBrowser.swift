import CouchloomCore
import Foundation
import Network

/// Bonjour through the Network framework.
struct SystemServiceBrowser: ServiceBrowser {
    var type: String
    /// Tests stay on the machine; the app looks on every interface.
    var interface: NWInterface.InterfaceType?
    var timeout: DispatchTimeInterval = .seconds(5)

    private static let queue = DispatchQueue(label: "couchloom.discovery")

    init(type: String, interface: NWInterface.InterfaceType? = nil, timeout: DispatchTimeInterval = .seconds(5)) {
        self.type = type
        self.interface = interface
        self.timeout = timeout
    }

    func updates() -> AsyncStream<ServiceBrowserUpdate> {
        AsyncStream { continuation in
            let parameters = NWParameters()
            if let interface { parameters.requiredInterfaceType = interface }
            let browser = NWBrowser(for: .bonjourWithTXTRecord(type: type, domain: nil), using: parameters)
            browser.stateUpdateHandler = { state in
                if let update = Self.update(for: state) { continuation.yield(update) }
            }
            browser.browseResultsChangedHandler = { results, _ in
                continuation.yield(.services(Set(results.map { Self.service($0.endpoint, $0.metadata) })))
            }
            continuation.onTermination = { _ in browser.cancel() }
            browser.start(queue: Self.queue)
        }
    }

    func address(of service: NWEndpoint) async -> ReceiverEndpoint? {
        let parameters = NWParameters.tcp
        if let interface { parameters.requiredInterfaceType = interface }
        // The receiver listens on IPv4 only.
        (parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
        let connection = NWConnection(to: service, using: parameters)
        let answers = AsyncStream<ReceiverEndpoint?> { continuation in
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    continuation.yield(Self.endpoint(connection.currentPath?.remoteEndpoint))
                    continuation.finish()
                case .failed, .cancelled: continuation.finish()
                default: break
                }
            }
            continuation.onTermination = { _ in connection.cancel() }
        }
        connection.start(queue: Self.queue)
        Self.queue.asyncAfter(deadline: .now() + timeout) { connection.cancel() }
        for await answer in answers { return answer }
        return nil
    }

    static func update(for state: NWBrowser.State) -> ServiceBrowserUpdate? {
        switch state {
        case .ready: .ready
        case .waiting(let error): .waiting(error)
        case .failed(let error): .failed(error)
        default: nil
        }
    }

    static func service(_ endpoint: NWEndpoint, _ metadata: NWBrowser.Result.Metadata) -> AnnouncedService {
        if case .bonjour(let record) = metadata { return AnnouncedService(endpoint: endpoint, text: record.dictionary) }
        return AnnouncedService(endpoint: endpoint, text: [:])
    }

    /// The address of a connected endpoint, without the interface the system appends (`%en0`).
    static func endpoint(_ remote: NWEndpoint?) -> ReceiverEndpoint? {
        guard case .hostPort(let host, let port) = remote else { return nil }
        return ReceiverEndpoint(host: String("\(host)".prefix { $0 != "%" }), port: Int(port.rawValue))
    }
}
