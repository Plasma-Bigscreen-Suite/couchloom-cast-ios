import Foundation

/// A TV announced on this network as `_couchloom-cast._tcp` (contract section 2). Never trusted
/// by itself: `pinPrefix` is a hint to compare with what the TV presents.
public struct DiscoveredTV: Sendable, Hashable, Identifiable {
    /// The TXT record's `tv_id`.
    public var id: String
    public var name: String
    public var endpoint: ReceiverEndpoint
    /// TXT `fp`: the first 16 characters of the pin.
    public var pinPrefix: String?
    /// TXT `protocol`; a TV that announces another number than 1 is not listed.
    public var protocolVersion: Int?

    public init(
        id: String, name: String, endpoint: ReceiverEndpoint, pinPrefix: String? = nil,
        protocolVersion: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.endpoint = endpoint
        self.pinPrefix = pinPrefix
        self.protocolVersion = protocolVersion
    }
}

public enum DiscoveryState: Sendable, Equatable {
    case searching([DiscoveredTV])
    /// iOS does not let the app see the local network (the person declined the prompt).
    case denied
    case failed(String)
}

public protocol TVDiscovery: Sendable {
    /// Browses while the stream is read; ending the task stops the browser.
    func browse() -> AsyncStream<DiscoveryState>
}
