import CouchloomClient
import CouchloomCore
import CouchloomProtocol
import CouchloomTestSupport
import CouchloomTransport
import Foundation
import Testing

@Suite struct ErrorTests {
    @Test(arguments: [
        (ErrorCode.invalidRequest, 400), (.unauthorized, 401), (.forbidden, 403), (.notFound, 404), (.conflict, 409),
        (.staleRevision, 409), (.rateLimited, 429), (.expired, 410), (.unavailable, 503), (.unsupported, 422),
        (.tooLarge, 413), (.internalError, 500),
    ])
    func everyCode(_ code: ErrorCode, _ status: Int) async throws {
        let pair = try await Pair()
        defer { pair.stop() }
        pair.tv.refuse("GET /history", code.rawValue, message: "Because", retryAfter: status == 429 ? 7 : nil)
        let error = await failure { () throws(ReceiverError) in try await pair.client.history() }
        #expect(
            error
                == .refused(
                    Refusal(code: code, message: "Because", status: status, retryAfter: status == 429 ? 7 : nil)))
        #expect(error?.isRevoked == (code == .unauthorized))
        #expect(pair.tv.count(of: "GET /history") == 1, "an answer is an answer")
    }

    @Test func anErrorWithoutABody() async throws {
        let pair = try await Pair()
        defer { pair.stop() }
        pair.tv.answer("GET /state", status: 502, body: Data("<html>".utf8))
        let error = await failure { () throws(ReceiverError) in try await pair.client.snapshot() }
        #expect(error == .refused(Refusal(code: .internalError, status: 502)))
    }

    @Test func anAnswerThatMakesNoSense() async throws {
        let pair = try await Pair()
        defer { pair.stop() }
        pair.tv.answer("GET /state", body: Data("{}".utf8))
        #expect(await failure { () throws(ReceiverError) in try await pair.client.snapshot() } == .unreadable)
    }

    @Test func aRemovedPhone() async throws {
        let pair = try await Pair(token: "another-token-0123456789")
        defer { pair.stop() }
        #expect(await failure { () throws(ReceiverError) in try await pair.client.snapshot() }?.isRevoked == true)
        #expect(await failure { () throws(ReceiverError) in try await pair.client.openEvents() }?.isRevoked == true)
    }

    @Test func anotherKeyGetsNothing() async throws {
        let tv = try await FakeReceiver.paired(identity: .tvB)
        defer { tv.stop() }
        var known = tv.pairedTV
        known.pin = TestIdentity.tvA.pin
        let client = HTTPReceiverClient(
            tv: known, token: FakeReceiver.token, factory: URLSessionTransportFactory(), resolver: Addresses())
        defer { client.invalidate() }
        let changed = ReceiverError.identityChanged(presented: TestIdentity.tvB.pin)
        #expect(await failure { () throws(ReceiverError) in try await client.press(.ok) } == changed)
        #expect(await failure { () throws(ReceiverError) in try await client.openEvents() } == changed)
        #expect(tv.requests.isEmpty)
    }

    // MARK: Repeating

    @Test func whatIsSafeToRepeatIsRepeatedOnce() async throws {
        let pair = try await Pair()
        defer { pair.stop() }
        let command = try await pair.cast()
        pair.tv.cut("POST /resolve")
        _ = try await pair.cast()
        pair.tv.loseAnswer("POST /commands")
        #expect(try await pair.client.send(command).status == .awaitingApproval)
        #expect(pair.tv.count(of: "POST /commands") == 2 && pair.tv.commandIDs.count == 1, "sent twice, taken once")
        pair.tv.loseAnswer("POST /mirror")
        _ = try await pair.client.startMirror(MirrorStart(commandID: "mirror-command"))
        #expect(pair.waits.recorded == Array(repeating: .milliseconds(500), count: 3))

        pair.tv.cut("POST /resolve", times: 2)
        let error = await failure { () throws(ReceiverError) in try await pair.client.resolve(.url("https://a.example"))
        }
        #expect(error == .unreachable && error?.isUncertain == true)
        pair.tv.cut("GET /history", times: .max)
        #expect(await failure { () throws(ReceiverError) in try await pair.client.history() } == .unreachable)
        #expect(pair.waits.recorded.count == 5)
    }

    @Test func aPressIsNeverRepeated() async throws {
        let pair = try await Pair()
        defer { pair.stop() }
        pair.tv.loseAnswer("POST /remote")
        #expect(await failure { () throws(ReceiverError) in try await pair.client.press(.up) } == .unreachable)
        pair.tv.loseAnswer("POST /control")
        #expect(
            await failure { () throws(ReceiverError) in try await pair.client.control(.pause, itemID: "i-1") }
                == .unreachable)
        #expect(pair.tv.requests == ["POST /remote", "POST /control"])
        #expect(pair.waits.recorded.isEmpty)
    }

    @Test func aTVThatIsAway() async throws {
        let pair = try await Pair()
        pair.tv.stop()
        try await Task.sleep(for: .milliseconds(100))
        #expect(await failure { () throws(ReceiverError) in try await pair.client.snapshot() } == .unreachable)
        pair.client.invalidate()
        #expect(await failure { () throws(ReceiverError) in try await pair.client.snapshot() } == .cancelled)
    }

    @Test func aTaskThatIsCancelled() async throws {
        let pair = try await Pair(Waits(holding: .milliseconds(500)))
        defer { pair.stop() }
        pair.tv.cut("POST /resolve")
        let task = Task {
            await failure { () throws(ReceiverError) in try await pair.client.resolve(.transfer(id: "t")) }
        }
        try await eventually { pair.waits.recorded.count == 1 }
        task.cancel()
        #expect(await task.value == .cancelled)
        #expect(pair.tv.count(of: "POST /resolve") == 1)
    }

    // MARK: Addresses

    @Test func theAddressThatAnswersIsUsed() async throws {
        let tv = try await FakeReceiver.paired()
        defer { tv.stop() }
        var known = tv.pairedTV
        known.endpoint.host = "living-room.local"
        // Nothing listens at the second loopback address.
        let client = HTTPReceiverClient(
            tv: known, token: FakeReceiver.token, factory: URLSessionTransportFactory(),
            resolver: Addresses(found: ["::2", "127.0.0.1"]))
        defer { client.invalidate() }
        #expect(try await client.snapshot().tv.id == tv.tvID)
        #expect(try await client.history().enabled)
        // On a slow machine the first question can take longer than the client waits for one address. Then the
        // client asks once more, which is right.
        #expect((1...2).contains(tv.count(of: "GET /info")))
        #expect(tv.requests.drop { $0 == "GET /info" } == ["GET /state", "GET /history"], "one lookup is enough")
    }
}
