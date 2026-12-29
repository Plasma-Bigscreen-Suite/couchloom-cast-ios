import Foundation

/// The little of DER that is needed to find the public key in an X.509 certificate.
enum DER {
    struct Element: Equatable {
        let tag: UInt8
        /// The whole element: tag, length and content.
        let bytes: Data
        let content: Data
    }

    /// Reads the element at the start of `data` and returns it with what follows it.
    static func read(_ data: Data) -> (element: Element, rest: Data)? {
        let bytes = [UInt8](data.prefix(6))
        guard bytes.count >= 2 else { return nil }
        var header = 2
        var length = Int(bytes[1])
        if bytes[1] & 0x80 != 0 {
            let count = Int(bytes[1] & 0x7F)
            guard (1...4).contains(count), bytes.count >= 2 + count else { return nil }
            length = bytes[2..<(2 + count)].reduce(0) { $0 << 8 | Int($1) }
            header += count
        }
        guard data.count >= header + length else { return nil }
        let start = data.startIndex
        let element = Element(
            tag: bytes[0],
            bytes: data[start..<(start + header + length)],
            content: data[(start + header)..<(start + header + length)]
        )
        return (element, data[(start + header + length)...])
    }

    static let sequence: UInt8 = 0x30
    static let explicitVersion: UInt8 = 0xA0
}

public enum CertificateError: Error, Equatable, Sendable {
    /// The data is not an X.509 certificate this reader understands.
    case malformed
}

extension Data {
    /// The SubjectPublicKeyInfo (DER) of an X.509 certificate (DER), whatever the key type.
    ///
    /// `Certificate ::= SEQUENCE { tbsCertificate SEQUENCE { [0] version OPTIONAL, serialNumber,
    /// signature, issuer, validity, subject, subjectPublicKeyInfo, … }, … }`
    public func subjectPublicKeyInfo() throws -> Data {
        guard let certificate = DER.read(self)?.element, certificate.tag == DER.sequence,
            let tbs = DER.read(certificate.content)?.element, tbs.tag == DER.sequence
        else { throw CertificateError.malformed }
        var rest = tbs.content
        var fields: [DER.Element] = []
        while fields.count < 7, let (element, after) = DER.read(rest) {
            fields.append(element)
            rest = after
        }
        if fields.first?.tag == DER.explicitVersion { fields.removeFirst() }
        guard fields.count >= 6, fields[5].tag == DER.sequence else { throw CertificateError.malformed }
        return Data(fields[5].bytes)
    }
}
