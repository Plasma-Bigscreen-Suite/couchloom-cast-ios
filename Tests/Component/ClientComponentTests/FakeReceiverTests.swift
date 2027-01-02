import CouchloomClient
import CouchloomProtocol
import CouchloomTestSupport
import CouchloomTransport
import Foundation
import Testing

@Suite struct FakeReceiverTests {
    /// The TV answers the long poll in time by the clock, however slow the machine is: an answer after the
    /// phone gave up would take the credential with it, which is given once.
    @Test func thePairingPollEndsByTheClock() async throws {
        let tv = FakeReceiver()
        tv.pairingPoll = .milliseconds(200)
        try await tv.start()
        defer { tv.stop() }
        let client = HTTPReceiverClient(
            tv: tv.pairedTV, token: "", factory: URLSessionTransportFactory(), resolver: Addresses())
        defer { client.invalidate() }
        let proof = PairStart.Proof.code(try #require(PairingCode(tv.pairingCode)))
        let started = try await client.startPairing(
            PairStart(deviceName: "Phone", proof: proof, clientNonce: UUID().uuidString.lowercased()))
        let begin = ContinuousClock.now
        #expect(try await client.pairing(id: started.pairingID).state == .pending)
        #expect((.milliseconds(200)..<(.seconds(10))).contains(ContinuousClock.now - begin))
        tv.approve()
        #expect(try await client.pairing(id: started.pairingID).token == FakeReceiver.token)
    }
}
