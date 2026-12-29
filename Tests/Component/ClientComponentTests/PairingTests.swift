import CouchloomClient
import CouchloomCore
import CouchloomProtocol
import CouchloomTestSupport
import CouchloomTransport
import Foundation
import Testing

@Suite struct PairingTests {
    private func with(
        identity: TestIdentity = .tvA, waits: Waits = Waits(),
        target: (FakeReceiver) -> PairingTarget = { .init(discovered: $0.discovered) },
        name: String = "Ada’s iPhone", _ body: (FakeReceiver, PairingSession) async throws -> Void
    ) async throws {
        let tv = FakeReceiver(identity: identity)
        try await tv.start()
        defer { tv.stop() }
        let session = PairingSession(
            target: target(tv), deviceName: name, factory: URLSessionTransportFactory(), resolver: Addresses(),
            timing: waits.timing)
        try await body(tv, session)
        await session.cancel()
    }

    private static func scanned(_ tv: FakeReceiver) -> PairingTarget {
        .init(qr: PairingQR(tv.pairingQR)!, discovered: [tv.discovered])
    }

    /// Starts and goes on to where the code is typed.
    private func toCode(_ session: PairingSession) async throws -> PairingTV {
        await session.start()
        let state = try await session.states().reach { if case .verify = $0 { true } else { $0.isFinal } }
        guard case .verify(let tv, _) = state else { throw TimedOut() }
        await session.confirmIdentity()
        return tv
    }

    private func enter(_ code: String, _ session: PairingSession) async throws -> PairingState {
        await session.enter(code: code)
        return try await session.states().reach { if case .checkingCode = $0 { false } else { true } }
    }

    // MARK: The ways to pair

    @Test func byCode() async throws {
        try await with { tv, session in
            let states = await session.states()
            await session.start()
            let verify = try await session.states().reach { $0 != .contacting }
            let shown = PairingTV(id: tv.tvID, name: tv.name, pin: tv.pin)
            #expect(verify == .verify(shown, matchesDiscovery: true))
            await session.enter(code: tv.pairingCode)
            #expect(await session.state == verify, "not before the person has compared the pin")
            await session.confirmIdentity()
            #expect(await session.state == .enterCode(shown, problem: nil, triesLeft: 5))
            let waiting = try await enter(tv.pairingCode.lowercased(), session)
            guard case .waiting(shown, let confirm, _) = waiting else { throw TimedOut() }
            #expect(confirm != tv.pairingCode, "bound to this connection")
            tv.approve()
            let approved = try await session.states().reach(\.isFinal)
            guard case .approved(let grant) = approved else { throw TimedOut() }
            #expect(grant.token == FakeReceiver.token)
            #expect(
                grant.tv
                    == PairedTV(
                        id: tv.tvID, name: tv.name, endpoint: tv.endpoint, pin: tv.pin, deviceID: FakeReceiver.deviceID)
            )
            #expect(
                !"\(approved)".contains(FakeReceiver.token) && !String(reflecting: grant).contains(FakeReceiver.token))
            await session.cancel()
            #expect(await session.state == approved, "too late to give up")

            var all: [PairingState] = []
            for await state in states { all.append(state) }
            #expect(all.first == .contacting && all.last == approved && all.count == 6)
            let body = try #require(tv.bodies(of: "POST /pair/start").first)
            #expect(body["device_name"] == "Ada’s iPhone" && body["platform"] == "ios")
            #expect(tv.count(of: "POST /pair/*/cancel") == 0)
        }
    }

    @Test func byQRCode() async throws {
        try await with(target: Self.scanned) { tv, session in
            await session.start()
            let waiting = try await session.states().reach { $0 != .contacting }
            guard case .waiting(_, tv.pairingCode, _) = waiting else { throw TimedOut() }
            tv.approve()
            guard case .approved = try await session.states().reach(\.isFinal) else { throw TimedOut() }
            #expect(tv.requests.prefix(2) == ["GET /info", "POST /pair/start"])
        }
    }

    @Test func byAddress() async throws {
        try await with(target: { .init(endpoint: $0.endpoint) }, name: " \u{7} ") { tv, session in
            tv.approveByItself()
            #expect(try await toCode(session).pin == tv.pin)
            _ = try await enter(tv.pairingCode, session)
            guard case .approved = try await session.states().reach(\.isFinal) else { throw TimedOut() }
            #expect(tv.bodies(of: "POST /pair/start").first?["device_name"] == "iPhone")
        }
    }

    @Test func theGrantIsGoodForTheTV() async throws {
        try await with { tv, session in
            tv.approveByItself()
            _ = try await toCode(session)
            _ = try await enter(tv.pairingCode, session)
            guard case .approved(let grant) = try await session.states().reach(\.isFinal) else { throw TimedOut() }
            let client = HTTPReceiverClient(
                tv: grant.tv, token: grant.token, factory: URLSessionTransportFactory(), resolver: Addresses())
            defer { client.invalidate() }
            #expect(try await client.snapshot().tv.id == grant.tv.id)
        }
    }

    // MARK: Who answers

    @Test func anotherKeyThanTheQRCodes() async throws {
        try await with(
            identity: .tvB,
            target: {
                var target = Self.scanned($0)
                target.pin = TestIdentity.tvA.pin
                return target
            }
        ) { tv, session in
            await session.start()
            let end = try await session.states().reach(\.isFinal)
            #expect(end == .identityMismatch)
            #expect(tv.requests.isEmpty)
        }
    }

    @Test(arguments: ["pinPrefix", "tvID", "pin"]) func anotherTVThanTheExpectedOne(_ what: String) async throws {
        try await with(target: {
            var target = PairingTarget(discovered: $0.discovered)
            if what == "pinPrefix" { target.pinPrefix = "AAAAAAAAAAAAAAAA" }
            if what == "tvID" { target.tvID = "another" }
            return target
        }) { tv, session in
            // A TV that names another key than the one it has: somebody passes its answer on.
            if what == "pin" { tv.changeInfo(["pin": .string(TestIdentity.tvB.pin.value)]) }
            await session.start()
            let end = try await session.states().reach(\.isFinal)
            #expect(end == .identityMismatch)
            #expect(tv.requests == ["GET /info"])
        }
    }

    @Test func aWrongConfirmCodeIsSomebodyInBetween() async throws {
        try await with { tv, session in
            tv.tellConfirmCode("AAAA-AAAA")
            _ = try await toCode(session)
            #expect(try await enter(tv.pairingCode, session) == .identityMismatch)
            try await eventually { tv.pairingStates == ["canceled"] }
            tv.approve()
            #expect(await session.state == .identityMismatch)
        }
    }

    @Test func aTVThatIsNotReady() async throws {
        try await with { tv, session in
            tv.showPairing(false)
            await session.start()
            let end = try await session.states().reach(\.isFinal)
            #expect(end == .ended(.closed))
        }
        try await with { tv, session in
            tv.changeInfo(["protocol": 2])
            await session.start()
            let end = try await session.states().reach(\.isFinal)
            #expect(end == .ended(.unsupportedVersion))
        }
        try await with { tv, session in
            tv.stop()
            try await Task.sleep(for: .milliseconds(100))
            await session.start()
            let end = try await session.states().reach(\.isFinal)
            #expect(end == .ended(.unreachable))
        }
        try await with { tv, session in
            tv.answer("GET /info", with: ["hello": "there"])
            await session.start()
            let end = try await session.states().reach(\.isFinal)
            #expect(end == .ended(.failed))
        }
    }

    // MARK: Codes

    @Test func fiveWrongCodes() async throws {
        try await with { tv, session in
            let shown = try await toCode(session)
            #expect(try await enter("nonsense!", session) == .enterCode(shown, problem: .malformed, triesLeft: 5))
            for left in [4, 3, 2, 1] {
                #expect(try await enter("2222-2222", session) == .enterCode(shown, problem: .wrong, triesLeft: left))
            }
            #expect(try await enter("2222-2222", session) == .ended(.tooManyTries))
            #expect(tv.count(of: "POST /pair/start") == 5)
        }
    }

    @Test func aCodeThatIsTooOld() async throws {
        try await with { tv, session in
            let shown = try await toCode(session)
            _ = try await enter("2222-2222", session)
            tv.showPairing(false)
            #expect(try await enter("2222-2222", session) == .enterCode(shown, problem: .expired, triesLeft: 5))
            tv.showPairing(true)
            guard case .waiting = try await enter("9wxy3478", session) else { throw TimedOut() }
        }
    }

    @Test func aBrokenLinkCostsNoTry() async throws {
        try await with { tv, session in
            let shown = try await toCode(session)
            tv.cut("POST /pair/start")
            #expect(try await enter(tv.pairingCode, session) == .enterCode(shown, problem: .unreachable, triesLeft: 5))
        }
    }

    @Test(arguments: [
        ("rate_limited", PairingEnd.tooManyTries), ("conflict", .tooManyDevices), ("internal", .failed),
    ])
    func refusals(_ code: String, _ expected: PairingEnd) async throws {
        try await with { tv, session in
            tv.refuse("POST /pair/start", code)
            _ = try await toCode(session)
            #expect(try await enter(tv.pairingCode, session) == .ended(expected))
        }
        try await with(target: Self.scanned) { tv, session in
            tv.refuse("POST /pair/start", code)
            await session.start()
            let end = try await session.states().reach(\.isFinal)
            #expect(end == .ended(expected))
        }
    }

    @Test func anOfferThatIsTooOld() async throws {
        try await with(target: Self.scanned) { tv, session in
            tv.showPairing(false)
            await session.start()
            let end = try await session.states().reach(\.isFinal)
            #expect(end == .ended(.expired))
        }
    }

    // MARK: At the TV

    private func waiting(_ waits: Waits = Waits(), _ body: (FakeReceiver, PairingSession) async throws -> Void)
        async throws
    {
        try await with(waits: waits, target: Self.scanned) { tv, session in
            await session.start()
            _ = try await session.states().reach { $0 != .contacting }
            try await body(tv, session)
        }
    }

    @Test func theAnswerAtTheTV() async throws {
        try await waiting { tv, session in
            tv.decline()
            let end = try await session.states().reach(\.isFinal)
            #expect(end == .ended(.declined))
        }
        try await waiting { tv, session in
            tv.expirePairing()
            let end = try await session.states().reach(\.isFinal)
            #expect(end == .ended(.expired))
        }
        try await waiting { tv, session in
            tv.forgetPairings()
            let end = try await session.states().reach(\.isFinal)
            #expect(end == .ended(.expired))
        }
    }

    @Test func aLostPollIsRepeatedAfterTwoSeconds() async throws {
        let waits = Waits()
        try await with(waits: waits, target: Self.scanned) { tv, session in
            tv.refuse("GET /pair/*", "unavailable", times: 3)
            tv.approveByItself()
            await session.start()
            guard case .approved = try await session.states().reach(\.isFinal) else { throw TimedOut() }
            #expect(waits.recorded == Array(repeating: .seconds(2), count: 3))
        }
    }

    @Test func givingUpTakesTheQuestionBack() async throws {
        try await waiting { tv, session in
            await session.cancel()
            #expect(await session.state == .ended(.canceled))
            #expect(tv.pairingStates == ["canceled"])
            await session.start()
            await session.confirmIdentity()
            #expect(await session.state == .ended(.canceled))
            var after: [PairingState] = []
            for await state in await session.states() { after.append(state) }
            #expect(after == [.ended(.canceled)])
        }
    }

    @Test func givingUpWhileTheQuestionIsOnItsWay() async throws {
        try await with(target: Self.scanned) { tv, session in
            tv.delay("POST /pair/start", by: .milliseconds(150))
            await session.start()
            try await eventually { tv.count(of: "POST /pair/start") == 1 }
            await session.cancel()
            try await eventually { tv.pairingStates == ["canceled"] }
        }
    }

    @Test func theTVTakesItBack() async throws {
        try await with(target: Self.scanned) { tv, session in
            tv.answer("GET /pair/*", with: ["state": "canceled"])
            await session.start()
            let end = try await session.states().reach(\.isFinal)
            #expect(end == .ended(.canceled))
        }
        try await with(target: Self.scanned) { tv, session in
            tv.answer("GET /pair/*", with: ["state": "approved", "device_id": "d"])
            await session.start()
            let end = try await session.states().reach(\.isFinal)
            #expect(end == .ended(.failed), "a token that was lost")
        }
    }
}
