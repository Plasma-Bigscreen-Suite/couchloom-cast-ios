import Foundation

/// Where a TV's native TLS listener is: an address and a port (contract section 2).
///
/// `host` is what the person typed, the QR code carried or discovery found: an IPv4 or IPv6
/// literal, or a name. Connections are always made to an IP literal (docs/TRANSPORT.md), so a
/// name is resolved first (`HostResolver`).
public struct ReceiverEndpoint: Hashable, Sendable, Codable {
    public static let defaultPort = 8771

    public var host: String
    public var port: Int

    public init(host: String, port: Int = ReceiverEndpoint.defaultPort) {
        self.host = host
        self.port = port
    }

    /// `host:port` as a URL authority; an IPv6 literal gets its brackets.
    public var authority: String {
        host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)"
    }
}

/// Turns the `host` of an endpoint into IP literals, best first.
public protocol HostResolver: Sendable {
    func addresses(for host: String) async throws -> [String]
}
