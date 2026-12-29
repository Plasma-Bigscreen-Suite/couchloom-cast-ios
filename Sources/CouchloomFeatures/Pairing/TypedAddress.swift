import CouchloomCore
import Foundation

/// The address of a TV as a person types it: `192.168.1.20`, `tv.home.arpa:8771`, `[fd00::7]:8771`, also
/// with the `https://` and the path of a copied link.
public enum TypedAddress {
    public static func parse(_ typed: String) -> ReceiverEndpoint? {
        var text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        for scheme in ["https://", "http://"] where text.lowercased().hasPrefix(scheme) {
            text.removeFirst(scheme.count)
        }
        text = String(text.prefix { $0 != "/" })
        guard text.utf8.count <= 253 else { return nil }
        if let match = text.wholeMatch(of: /\[([0-9A-Fa-f:.]+)\](?::(\d{1,5}))?/) {
            return endpoint(match.1, port: match.2)
        }
        // An address of IPv6 without brackets has no port.
        if text.wholeMatch(of: /[0-9A-Fa-f:]*:[0-9A-Fa-f:]*:[0-9A-Fa-f:.]*/) != nil {
            return endpoint(text[...], port: nil)
        }
        guard let match = text.wholeMatch(of: /([A-Za-z0-9][A-Za-z0-9.\-]*)(?::(\d{1,5}))?/) else { return nil }
        return endpoint(match.1, port: match.2)
    }

    private static func endpoint(_ host: Substring, port: Substring?) -> ReceiverEndpoint? {
        guard let port else { return ReceiverEndpoint(host: String(host)) }
        guard let number = Int(port), (1...65535).contains(number) else { return nil }
        return ReceiverEndpoint(host: String(host), port: number)
    }
}
