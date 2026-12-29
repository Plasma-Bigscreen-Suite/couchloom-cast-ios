import CouchloomCore
import CouchloomTestSupport
import Foundation
import Testing

@Suite struct TVPinTests {
    @Test func pinOfACertificateIsWhatOpenSSLComputed() throws {
        for identity in [TestIdentity.tvA, .tvB] {
            #expect(try TVPin(certificateDER: identity.certificateDER) == identity.pin)
        }
        #expect(TestIdentity.tvA.pin != TestIdentity.tvB.pin)
    }

    @Test func pinHasThePrefixThatDiscoveryAnnounces() {
        let pin = TestIdentity.tvA.pin
        #expect(pin.value.count == 43)
        #expect(pin.prefix == String(pin.value.prefix(16)))
        #expect(pin.description == pin.value)
    }

    @Test func onlyFortyThreeBase64URLCharactersAreAPin() {
        let good = TestIdentity.tvA.pin.value
        #expect(TVPin(good)?.value == good)
        #expect(TVPin(String(good.dropLast())) == nil)
        #expect(TVPin(good + "A") == nil)
        #expect(TVPin(String(good.dropLast()) + "+") == nil)
        #expect(TVPin(String(good.dropLast()) + "=") == nil)
        #expect(TVPin(String(good.dropLast()) + "é") == nil)
        #expect(TVPin(String(repeating: "-", count: 21) + String(repeating: "_", count: 22)) != nil)
    }

    @Test func pinTravelsAsAPlainString() throws {
        let pin = TestIdentity.tvB.pin
        let json = try JSONEncoder().encode([pin])
        #expect(String(decoding: json, as: UTF8.self) == "[\"\(pin.value)\"]")
        #expect(try JSONDecoder().decode([TVPin].self, from: json) == [pin])
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode([TVPin].self, from: Data("[\"short\"]".utf8))
        }
    }

    @Test func whatIsNotACertificateHasNoPin() {
        let certificate = TestIdentity.tvA.certificateDER
        let broken: [Data] = [
            Data(), Data([0x30]), Data([0x02, 0x01, 0x00]),
            // A length that takes more bytes than a certificate can have, and one that is cut off.
            Data([0x30, 0x85, 1, 1, 1, 1, 1]), Data([0x30, 0x82, 0x01]),
            // Longer than what is there.
            Data(certificate.prefix(100)),
            // An outer sequence whose first element is not one.
            Data([0x30, 0x03, 0x02, 0x01, 0x00]),
            // A certificate body with too few fields.
            Data([0x30, 0x05, 0x30, 0x03, 0x02, 0x01, 0x00]),
        ]
        for data in broken {
            #expect(throws: CertificateError.malformed) { try TVPin(certificateDER: data) }
        }
    }

    @Test func aVersionOneCertificateWithoutTheVersionFieldIsRead() throws {
        // tbsCertificate without [0] version: serial, signature, issuer, validity, subject, key.
        let key = Data([0x30, 0x03, 0x03, 0x01, 0x00])
        let fields =
            Data([0x02, 0x01, 0x01]) + Data(repeating: 0, count: 0)
            + Data([0x30, 0x00, 0x30, 0x00, 0x30, 0x00, 0x30, 0x00]) + key
        let tbs = Data([0x30, UInt8(fields.count)]) + fields
        let certificate = Data([0x30, UInt8(tbs.count)]) + tbs
        #expect(try certificate.subjectPublicKeyInfo() == key)
    }
}
