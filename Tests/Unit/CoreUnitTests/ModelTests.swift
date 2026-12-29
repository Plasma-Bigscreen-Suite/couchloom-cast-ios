import CouchloomCore
import CouchloomTestSupport
import Foundation
import Testing

@Suite struct ModelTests {
    @Test func endpointWritesItsAuthority() {
        #expect(ReceiverEndpoint(host: "192.168.1.20").authority == "192.168.1.20:8771")
        #expect(ReceiverEndpoint(host: "tv.home.arpa", port: 9000).authority == "tv.home.arpa:9000")
        #expect(ReceiverEndpoint(host: "fd00::20", port: 8771).authority == "[fd00::20]:8771")
    }

    @Test func pairedTVKeepsWhatPairingGaveIt() throws {
        let tv = PairedTV(
            id: "0b6f6a9e-5d0c-4a52-9d0e-6f0a4f1c2d3e", name: "Living Room TV",
            endpoint: ReceiverEndpoint(host: "10.20.0.5"), pin: TestIdentity.tvA.pin, deviceID: "device-1")
        #expect(!tv.preferred && !tv.identityChanged && !tv.revoked)
        let copy = try JSONDecoder().decode(PairedTV.self, from: JSONEncoder().encode(tv))
        #expect(copy == tv)
        #expect(copy.endpoint.port == ReceiverEndpoint.defaultPort)
    }

    @Test func aDiscoveredTVIsKnownByItsID() {
        let endpoint = ReceiverEndpoint(host: "192.168.1.20")
        let found = DiscoveredTV(
            id: "tv-1", name: "Living Room TV", endpoint: endpoint, pinPrefix: "KizLbsZ3YUFXd4Ti", protocolVersion: 1)
        #expect(
            found
                == DiscoveredTV(
                    id: "tv-1", name: "Living Room TV", endpoint: endpoint, pinPrefix: "KizLbsZ3YUFXd4Ti",
                    protocolVersion: 1))
        #expect(DiscoveredTV(id: "tv-2", name: "Den", endpoint: endpoint).pinPrefix == nil)
        #expect(DiscoveryState.searching([found]) != .denied)
    }

    @Test func requestsAndResponsesHaveTheirDefaults() {
        let request = HTTPRequest(path: "/api/v1/info")
        #expect(request.method == "GET" && request.headers.isEmpty && request.body == nil && request.timeout == nil)
        let response = HTTPResponse(status: 204)
        #expect(response.body.isEmpty && response.headers.isEmpty && response.peerPin == nil)
        #expect(WebSocketClose(code: 4401) == WebSocketClose(code: 4401, reason: nil))
    }

    @Test func theVoiceFormatIsTheOneOfTheContract() {
        #expect(VoiceAudioFormat.bytesPerSecond == VoiceAudioFormat.sampleRate * VoiceAudioFormat.channels * 2)
        #expect(VoiceAudioFormat.frameBytes * 50 == VoiceAudioFormat.bytesPerSecond)
    }
}
