import CouchloomCore
import CryptoKit
import Foundation

/// The TV's pairing code: eight characters without look-alikes, shown as `7KQ4-MXD2`.
public struct PairingCode: Hashable, Sendable {
    /// No 0, O, 1, I, L and U.
    public static let alphabet = "23456789ABCDEFGHJKMNPQRSTVWXYZ"
    public static let length = 8

    /// The eight characters without the dash.
    public let value: String

    /// What a person typed, in any case, with or without the dash and spaces; nil when it cannot be a code.
    public init?(_ typed: String) {
        let kept = typed.uppercased().filter { !$0.isWhitespace && !Self.dashes.contains($0) }
        guard kept.count == Self.length, kept.allSatisfy(Self.alphabet.contains) else { return nil }
        value = kept
    }

    /// `XXXX-XXXX`, as the TV shows it.
    public var formatted: String { Self.grouped(value) }

    /// The confirm code of a pairing that began with this typed code (contract section 4): bound to the
    /// key this device saw, so that somebody between the two makes the TV show another one.
    public func confirmCode(pin: TVPin, clientNonce: String) -> String {
        let mac = HMAC<SHA256>.authenticationCode(
            for: Data("couchloom-pair-v1|\(pin.value)|\(clientNonce)".utf8), using: SymmetricKey(data: Data(value.utf8))
        )
        let letters = Array(Self.alphabet)
        return Self.grouped(String(mac.prefix(Self.length).map { letters[Int($0) % letters.count] }))
    }

    private static func grouped(_ eight: String) -> String { "\(eight.prefix(4))-\(eight.suffix(4))" }

    /// The hyphen, and what a keyboard makes of it.
    private static let dashes: Set<Character> = [
        "-", "\u{2010}", "\u{2011}", "\u{2012}", "\u{2013}", "\u{2014}", "\u{2212}",
    ]
}

/// What the TV's pairing QR code says: `https://<host>[:port]/pair#v=1&tv=<tv_id>&pin=<pin>&o=<offer>`.
/// It does not carry the TV's address: `host` is where a browser finds the TV.
public struct PairingQR: Hashable, Sendable {
    /// The longest text that is read.
    public static let maximumLength = 1024

    public var host: String
    public var port: Int?
    public var tvID: String
    public var pin: TVPin
    /// Good for one pairing, for a short time. Never log it.
    public var offer: String

    /// Nil unless `text` is a pairing link of version 1 with everything in it.
    public init?(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.utf8.count <= Self.maximumLength,
            let url = URLComponents(string: text, encodingInvalidCharacters: false),
            url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
            let host = url.host, !host.isEmpty, url.path == "/pair" || url.path == "/pair/"
        else { return nil }
        let values = URLText.parameters(url.percentEncodedFragment)
        guard values["v"] == "1", let id = values["tv"], UUID(uuidString: id) != nil,
            let pin = values["pin"].flatMap(TVPin.init), let offer = values["o"], Self.isOffer(offer)
        else { return nil }
        self.host = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        port = url.port
        tvID = id.lowercased()
        self.pin = pin
        self.offer = offer
    }

    private static func isOffer(_ text: String) -> Bool {
        (16...128).contains(text.utf8.count)
            && text.utf8.allSatisfy {
                switch $0 {
                case UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "a")...UInt8(ascii: "z"),
                    UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "-"), UInt8(ascii: "_"):
                    true
                default: false
                }
            }
    }
}
