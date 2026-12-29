import CryptoKit
import Foundation

/// A TV's identity: the SHA-256 of its certificate's SubjectPublicKeyInfo (DER) in base64url
/// without padding, always 43 characters (contract section 10, "Pin").
public struct TVPin: Hashable, Sendable, Codable, CustomStringConvertible {
    public let value: String

    /// A pin as the TV, a QR code or the store gives it; nil unless it is 43 base64url characters.
    public init?(_ value: String) {
        guard value.utf8.count == 43, value.utf8.allSatisfy(TVPin.isBase64URL) else { return nil }
        self.value = value
    }

    /// The pin of a public key given as SubjectPublicKeyInfo (DER).
    public init(subjectPublicKeyInfo: Data) {
        let digest = Data(SHA256.hash(data: subjectPublicKeyInfo))
        value = digest.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// The pin of the key in an X.509 certificate (DER).
    public init(certificateDER: Data) throws {
        self.init(subjectPublicKeyInfo: try certificateDER.subjectPublicKeyInfo())
    }

    /// The first 16 characters: what mDNS announces as `fp` and the pairing screen shows.
    public var prefix: String { String(value.prefix(16)) }

    public var description: String { value }

    public init(from decoder: any Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let pin = TVPin(text) else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "not a 43-character pin")
            )
        }
        self = pin
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(value)
    }

    private static func isBase64URL(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "a")...UInt8(ascii: "z"),
            UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "-"), UInt8(ascii: "_"):
            true
        default: false
        }
    }
}
