import CouchloomCore
import CouchloomTestSupport
import Foundation
import Testing

@testable import CouchloomProtocol

@Suite struct PairingTests {
    static let pin = "q3Vt8bW1fixtureZp0Lk7Hn2xYcR5sDmA9eJ4uGvT6o"
    static let tv = "5a1e7c1e-0000-4000-8000-00000000c457"
    static let offer = "fixture-offer-not-a-secret"

    @Test(arguments: ["7kq4 mxd2", "7KQ4-MXD2", " 7KQ4MXD2\n", "7KQ4\u{2013}MXD2", "7 K Q 4 M X D 2"])
    func aTypedCode(_ typed: String) {
        #expect(PairingCode(typed)?.formatted == "7KQ4-MXD2")
        #expect(PairingCode(typed)?.value == "7KQ4MXD2")
    }

    @Test(arguments: ["", "7KQ4-MXD", "7KQ4-MXD22", "0OIL-1234", "7KQ4_MXD2", "7KQ4-MXDU", "ÄKQ4-MXD2"])
    func whatIsNoCode(_ typed: String) { #expect(PairingCode(typed) == nil) }

    @Test func theConfirmCodeIsTheContracts() throws {
        // Worked out with another HMAC implementation: "couchloom-pair-v1|pin|nonce" keyed with the code.
        let code = try #require(PairingCode("7KQ4-MXD2"))
        let pin = try #require(TVPin(Self.pin))
        #expect(code.confirmCode(pin: pin, clientNonce: "0123456789abcdef") == "A53K-PXDY")
        #expect(code.confirmCode(pin: pin, clientNonce: "0123456789abcdeg") != "A53K-PXDY")
        let other = try #require(TVPin("Q" + Self.pin.dropFirst()))
        #expect(code.confirmCode(pin: other, clientNonce: "0123456789abcdef") != "A53K-PXDY")
    }

    private static func link(
        _ start: String = "https://cast.home.example/pair", v: String = "1", tv: String = tv, pin: String = pin,
        offer: String = offer
    ) -> String { "\(start)#v=\(v)&tv=\(tv)&pin=\(pin)&o=\(offer)" }

    @Test func aQRCode() throws {
        let qr = try #require(PairingQR(Self.link(tv: Self.tv.uppercased())))
        #expect(qr.host == "cast.home.example" && qr.port == nil && qr.tvID == Self.tv)
        #expect(qr.pin.value == Self.pin && qr.offer == Self.offer)
        let local = try #require(PairingQR(" " + Self.link("https://couchloom-cast.local:8771/pair/") + "&later=1\n"))
        #expect(local.host == "couchloom-cast.local" && local.port == 8771)
        #expect(PairingQR(Self.link("https://[fd00::1]:8771/pair"))?.host == "fd00::1")
    }

    @Test(arguments: [
        link("http://cast.home.example/pair"), link("https://cast.home.example/other"), link("https:///pair"),
        link("https://evil@cast.home.example/pair"), link("https://a:b@cast.home.example/pair"), link(v: "2"),
        link(tv: "not-a-uuid"), link(pin: "short"), link(offer: "tooshort"), link(offer: "an offer with spaces"),
        link(offer: String(repeating: "a", count: 129)), link() + "&x=" + String(repeating: "a", count: 1024),
        "https://cast.home.example/pair", "https://cast.home.example/pair#v=1&tv=\(tv)&pin=\(pin)", "not a url", "",
    ])
    func whatIsNoPairingCode(_ text: String) { #expect(PairingQR(text) == nil) }

    @Test func theFakeReceiverShowsOne() throws {
        let qr = try #require(PairingQR(FakeReceiver().pairingQR))
        #expect(qr.pin == TestIdentity.tvA.pin && qr.tvID == FakeReceiver().tvID)
    }
}
