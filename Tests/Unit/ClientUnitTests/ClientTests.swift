import CouchloomCore
import CouchloomProtocol
import CouchloomTestSupport
import Foundation
import Testing

@testable import CouchloomClient

@Suite struct ClientTests {
    // MARK: Repeating

    private func requests(failing error: TransportError, _ body: (HTTPReceiverClient) async -> ReceiverError?) async
        -> (count: Int, error: ReceiverError?)
    {
        let transport = StubTransport { _ in throw error }
        let result = await body(HTTPReceiverClient(transport: transport, timing: atOnce))
        return (transport.requests.count, result)
    }

    @Test func aReadIsRepeatedOnlyWhenTheLinkBroke() async {
        let read: (HTTPReceiverClient) async -> ReceiverError? = { client in
            await failure { () throws(ReceiverError) in try await client.history() }
        }
        #expect(await requests(failing: .unreachable("x"), read) == (2, .unreachable))
        #expect(await requests(failing: .timedOut, read) == (1, .timedOut))
        #expect(await requests(failing: .cancelled, read) == (1, .cancelled))
        #expect(
            await requests(failing: .identityMismatch(presented: nil), read) == (1, .identityChanged(presented: nil)))
    }

    @Test func whatActsTwiceIsNotRepeated() async {
        let calls: [(HTTPReceiverClient) async -> ReceiverError?] = [
            { client in await failure { () throws(ReceiverError) in try await client.press(.ok) } },
            { client in await failure { () throws(ReceiverError) in try await client.control(.next, itemID: "i") } },
            { client in await failure { () throws(ReceiverError) in try await client.type("x") } },
            { client in await failure { () throws(ReceiverError) in try await client.skipQueue() } },
            { client in await failure { () throws(ReceiverError) in try await client.pairing(id: "p") } },
            { client in
                await failure { () throws(ReceiverError) in
                    try await client.sendChunk(Data(), transferID: "t", offset: 0)
                }
            },
        ]
        for call in calls { #expect(await requests(failing: .unreachable("x"), call) == (1, .unreachable)) }
    }

    @Test func errorsOfOtherKinds() {
        #expect(ReceiverError(CancellationError()) == .cancelled)
        #expect(ReceiverError(ReceiverError.unreadable) == .unreadable)
        #expect(ReceiverError(CocoaError(.fileNoSuchFile)) == .unreachable)
        #expect(ReceiverError.unreachable.code == nil && ReceiverError.unreachable.latestQueue == nil)
        #expect(!ReceiverError.cancelled.isUncertain && !ReceiverError.timedOut.isRevoked)
    }

    @Test func aNumberThatIsNoNumberIsNotSent() async {
        let transport = StubTransport()
        let client = HTTPReceiverClient(transport: transport)
        let error = await failure { () throws(ReceiverError) in try await client.control(.seekBy(.nan), itemID: "i") }
        #expect(error?.code == .invalidRequest && transport.requests.isEmpty)
    }

    @Test func theSystemsClock() async throws {
        try await ClientTiming.system.sleep(.zero)
        #expect(abs(ClientTiming.system.now().timeIntervalSinceNow) < 5)
    }

    // MARK: Addresses

    private func transport(_ factory: StubFactory, _ resolver: StubResolver) -> EndpointTransport {
        EndpointTransport(
            endpoint: ReceiverEndpoint(host: "tv.local"), trust: .firstContact, factory: factory, resolver: resolver)
    }

    @Test func anAddressIsLookedUpOnce() async throws {
        let factory = StubFactory { _ in StubTransport() }
        let resolver = StubResolver(["10.0.0.2"])
        let transport = transport(factory, resolver)
        async let first = transport.send(HTTPRequest(path: "/a"))
        async let second = transport.send(HTTPRequest(path: "/b"))
        _ = try await (first, second)
        _ = try await transport.send(HTTPRequest(path: "/c"))
        #expect(resolver.count == 1 && factory.addresses == ["10.0.0.2"])
        transport.invalidate()
        #expect(factory.transports("10.0.0.2").first?.invalidated == true)
        await #expect(throws: TransportError.cancelled) { try await transport.send(HTTPRequest(path: "/d")) }
    }

    @Test func aTVThatMovedIsFoundAgain() async throws {
        let away = Box(false)
        let factory = StubFactory { address in
            StubTransport { _ in
                if address == "10.0.0.2", away.value { throw TransportError.unreachable("gone") }
                return HTTPResponse(status: 200)
            }
        }
        let resolver = StubResolver(["10.0.0.2"], ["10.0.0.2"], ["10.0.0.3"])
        let transport = transport(factory, resolver)
        _ = try await transport.send(HTTPRequest(path: "/"))
        away.change { $0 = true }
        for _ in 0..<2 {
            await #expect(throws: TransportError.self) { try await transport.send(HTTPRequest(path: "/")) }
        }
        #expect(factory.addresses == ["10.0.0.2"], "the same address keeps its connections")
        _ = try await transport.send(HTTPRequest(path: "/"))
        #expect(factory.addresses == ["10.0.0.2", "10.0.0.3"])
        #expect(factory.transports("10.0.0.2").first?.invalidated == true)
        #expect(factory.transports("10.0.0.3").first?.invalidated == false)
    }

    @Test func anAnswerDoesNotMakeItLookAgain() async throws {
        let resolver = StubResolver(["10.0.0.2"])
        let transport = transport(
            StubFactory { _ in StubTransport { _ in throw TransportError.cancelled } }, resolver)
        for _ in 0..<2 { _ = try? await transport.send(HTTPRequest(path: "/")) }
        #expect(resolver.count == 1)
    }

    @Test func aNameWithoutAnAddress() async {
        let transport = transport(StubFactory { _ in StubTransport() }, StubResolver([]))
        await #expect(throws: TransportError.unreachable("no address")) {
            _ = try await transport.connect(path: "/")
        }
    }

    @Test func ofManyAddressesTheTVsIsUsed() async throws {
        let factory = StubFactory { address in
            StubTransport { _ in
                if address == "10.0.0.9" { return HTTPResponse(status: 200) }
                try await Task.sleep(for: .seconds(20))
                throw TransportError.timedOut
            }
        }
        let transport = transport(factory, StubResolver(["10.0.0.7", "10.0.0.8", "10.0.0.9"]))
        _ = try await transport.send(HTTPRequest(path: "/x"))
        #expect(factory.transports("10.0.0.9").first?.requests.map(\.path) == ["/api/v1/info", "/x"])
        #expect(factory.transports("10.0.0.7").first?.invalidated == true)
        #expect(factory.transports("10.0.0.9").first?.invalidated == false)
    }

    @Test func anotherTVSaysMoreThanNobody() async {
        let factory = StubFactory { address in
            StubTransport { _ in
                throw address == "10.0.0.8"
                    ? TransportError.identityMismatch(presented: nil) : TransportError.unreachable("x")
            }
        }
        let transport = transport(factory, StubResolver(["10.0.0.7", "10.0.0.8"]))
        await #expect(throws: TransportError.identityMismatch(presented: nil)) {
            try await transport.send(HTTPRequest(path: "/x"))
        }
    }

    @Test func invalidatedWhileLookingForTheAddress() async throws {
        let factory = StubFactory { _ in
            StubTransport { _ in
                try await Task.sleep(for: .milliseconds(100))
                return HTTPResponse(status: 200)
            }
        }
        let transport = transport(factory, StubResolver(["10.0.0.7", "10.0.0.8"]))
        let request = Task { try await transport.send(HTTPRequest(path: "/x")) }
        while factory.addresses.count < 2 { try await Task.sleep(for: .milliseconds(1)) }
        transport.invalidate()
        await #expect(throws: TransportError.cancelled) { try await request.value }
        #expect(factory.addresses.allSatisfy { factory.transports($0).first?.invalidated == true })
    }

    // MARK: What to pair with

    @Test func pairingTargets() throws {
        let tv = FakeReceiver()
        let qr = try #require(PairingQR(tv.pairingQR))
        var found = tv.discovered
        found.id = found.id.uppercased()
        let near = PairingTarget(qr: qr, discovered: [found])
        #expect(near.endpoint == found.endpoint && near.name == found.name && near.pin == qr.pin)
        let far = PairingTarget(qr: qr)
        #expect(far.endpoint == ReceiverEndpoint(host: "couchloom-cast.local") && far.endpoint.port == 8771)
        #expect(far.name == nil && far.offer == qr.offer && far.tvID == qr.tvID)
    }
}
