import CouchloomCore
import Foundation
import Network

public enum HostResolverError: Error, Sendable, Equatable {
    /// The name has no address here. `reason` is the system's sentence.
    case notFound(host: String, reason: String)
}

/// Resolves a stored name with `getaddrinfo`, which knows the network's DNS and `.local` names.
public struct SystemHostResolver: HostResolver {
    public init() {}

    /// IPv4 first, because the receiver listens on IPv4 only (contract section 2). An address is
    /// returned as it is, without asking anybody.
    public func addresses(for host: String) async throws -> [String] {
        let name = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if IPv4Address(name) != nil || IPv6Address(name) != nil { return [name] }
        // getaddrinfo blocks for as long as the network takes, so it gets a thread of its own.
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try Self.lookUp(name) })
            }
        }
    }

    private static func lookUp(_ name: String) throws -> [String] {
        var hints = addrinfo()
        hints.ai_socktype = SOCK_STREAM
        var first: UnsafeMutablePointer<addrinfo>?
        let status = getaddrinfo(name, nil, &hints, &first)
        guard status == 0 else {
            throw HostResolverError.notFound(host: name, reason: String(cString: gai_strerror(status)))
        }
        defer { freeaddrinfo(first) }
        var found: [Int32: [String]] = [:]
        for entry in sequence(first: first!.pointee, next: { $0.ai_next?.pointee }) {
            var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            getnameinfo(entry.ai_addr, entry.ai_addrlen, &text, socklen_t(text.count), nil, 0, NI_NUMERICHOST)
            let address = String(decoding: text.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
            if found[entry.ai_family]?.contains(address) != true { found[entry.ai_family, default: []].append(address) }
        }
        return found[AF_INET, default: []] + found[AF_INET6, default: []]
    }
}
