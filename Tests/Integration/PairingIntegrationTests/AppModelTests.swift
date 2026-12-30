import CouchloomClient
import CouchloomCore
import CouchloomTestSupport
import Foundation
import Testing

@testable import CouchloomFeatures

/// The app with its paired TVs, against receivers over TLS.
@MainActor @Suite struct AppModelTests {
    private func with(_ body: (FakeReceiver, Phone) async throws -> Void) async throws {
        let tv = try await FakeReceiver.paired()
        defer { tv.stop() }
        try await body(tv, Phone(paired: [tv.pairedTV]))
    }

    /// Another paired TV that is never there.
    private static func away(_ id: String = "away") -> PairedTV {
        PairedTV(
            id: id, name: "Bedroom TV", endpoint: ReceiverEndpoint(host: "gone.local"), pin: TestIdentity.tvB.pin,
            deviceID: "device")
    }

    // MARK: Connecting

    @Test func itConnectsToThePreferredTV() async throws {
        let tv = try await FakeReceiver.paired()
        defer { tv.stop() }
        let phone = Phone(paired: [Self.away(), tv.pairedTV])
        #expect(phone.app.phase == .loading)
        phone.app.setActive(true)
        try await phone.start()
        await phone.app.start()
        #expect(phone.app.roster.current == tv.pairedTV)
        #expect(tv.openSockets == 1, "a second start does nothing")
        #expect(phone.app.context?.tv.snapshot?.tv.name == tv.name)
    }

    @Test func aNewNameIsTakenOver() async throws {
        try await with { tv, phone in
            tv.changeQuietly { $0["tv"]["name"] = "Den TV" }
            try await phone.start()
            #expect(phone.app.roster.current?.name == "Den TV")
            try await eventually { await phone.storage.tvs.first?.name == "Den TV" }
        }
    }

    @Test func itIsConnectedOnlyInFront() async throws {
        try await with { tv, phone in
            try await phone.start()
            phone.app.setActive(false)
            try await phone.reach(.notConnected)
            try await eventually { tv.openSockets == 0 }
            #expect(phone.app.context?.tv.snapshot != nil)
            phone.app.setActive(true)
            try await phone.reach(.connected)
        }
    }

    @Test func itStartsInTheBackgroundWithoutConnecting() async throws {
        try await with { tv, phone in
            phone.app.setActive(false)
            await phone.app.start()
            #expect(phone.status == .notConnected)
            phone.app.setActive(true)
            try await phone.reach(.connected)
        }
    }

    /// Right after the device started the Keychain gives nothing: that is no reason to forget a TV.
    @Test func aCredentialThatCannotBeReadIsReadLater() async throws {
        try await with { tv, phone in
            await phone.storage.fail(tokens: true)
            await phone.app.start()
            #expect(phone.app.phase == .ready)
            #expect(phone.status == .notConnected)
            #expect(tv.requests.isEmpty)
            await phone.storage.fail()
            phone.app.setActive(true)
            try await phone.reach(.connected)
        }
    }

    @Test func theLatestChoiceCounts() async throws {
        let tv = try await FakeReceiver.paired()
        defer { tv.stop() }
        let phone = Phone(paired: [tv.pairedTV, Self.away()])
        try await phone.start()
        let before = phone.app.context?.tv
        async let first: Void = phone.app.select("away")
        async let second: Void = phone.app.select(tv.tvID)
        _ = await (first, second)
        try await eventually { phone.status != nil && phone.status != .connecting }
        await phone.app.select("away")
        #expect(phone.app.roster.currentID == "away")
        try await phone.reach(.offline(.unreachable))
        await phone.app.select(tv.tvID)
        try await phone.reach(.connected)
        let now = phone.app.context?.tv
        #expect(now !== before)
        await phone.app.select(tv.tvID)
        #expect(phone.app.context?.tv === now, "it is the current one already")
    }

    // MARK: The TV goes and comes

    @Test func aLostConnectionComesBackAndTakesItsSheetAway() async throws {
        try await with { tv, phone in
            try await phone.start()
            tv.cut("GET /events", times: .max)
            tv.dropSockets()
            try await phone.reach(.offline(.unreachable))
            let connection = try #require(phone.app.context?.tv)
            #expect(connection.isLost)
            #expect(connection.snapshot != nil)
            phone.app.navigator.sheet = .connectionLost(PendingCast(title: "Alpine Light", state: "Not confirmed"))
            tv.clearFaults()
            connection.retry()
            try await phone.reach(.connected)
            #expect(!connection.isLost)
            #expect(phone.app.navigator.sheet == nil)
        }
    }

    @Test func aTVThatRefusesOrSpeaksAnotherVersionIsOffline() async throws {
        try await with { tv, phone in
            tv.changeQuietly { $0["protocol"] = 99 }
            await phone.app.start()
            try await phone.reach(.offline(.unsupportedVersion))
        }
        try await with { tv, phone in
            tv.refuse("GET /events", "unavailable")
            await phone.app.start()
            try await eventually { if case .offline = phone.status { true } else { false } }
        }
    }

    @Test func theAddressFollowsTheTV() async throws {
        let tv = try await FakeReceiver.paired()
        defer { tv.stop() }
        let phone = Phone(paired: [tv.pairedTV.with { $0.endpoint.host = "gone.local" }])
        await phone.app.start()
        try await phone.reach(.offline(.unreachable))
        phone.network.announce(tv.discovered)
        try await phone.reach(.connected)
        #expect(phone.app.roster.current?.endpoint == tv.endpoint)
        try await eventually { await phone.storage.tvs == [tv.pairedTV] }
    }

    /// Whoever announces the TV's id gets neither the credential nor the stored address.
    @Test func theAddressDoesNotFollowAnotherKey() async throws {
        let tv = try await FakeReceiver.paired()
        defer { tv.stop() }
        let liar = try await FakeReceiver.paired(identity: .tvB)
        defer { liar.stop() }
        let stored = tv.pairedTV.with { $0.endpoint.host = "gone.local" }
        let phone = Phone(paired: [stored])
        await phone.app.start()
        try await phone.reach(.offline(.unreachable))
        var nowhere = tv.discovered
        nowhere.endpoint.host = "gone.too"
        phone.network.announce(nowhere)
        try await Task.sleep(for: .milliseconds(100))
        phone.network.announce(liar.discovered)
        try await Task.sleep(for: .milliseconds(300))
        #expect(phone.app.roster.current == stored)
        #expect(liar.requests.isEmpty)
        #expect(phone.status != .connected)
        // The right one is still taken.
        phone.network.announce(tv.discovered)
        try await phone.reach(.connected)
    }

    /// Another TV was chosen while the new address was tried.
    @Test func aNewAddressOfATVThatIsNotTheCurrentOneAnyMore() async throws {
        let tv = try await FakeReceiver.paired()
        defer { tv.stop() }
        tv.delay("GET /info", by: .milliseconds(300))
        let phone = Phone(paired: [tv.pairedTV.with { $0.endpoint.host = "gone.local" }, Self.away()])
        await phone.app.start()
        try await phone.reach(.offline(.unreachable))
        phone.network.announce(tv.discovered)
        try await eventually { tv.count(of: "GET /info") > 0 }
        await phone.app.select("away")
        try await Task.sleep(for: .milliseconds(500))
        #expect(phone.app.roster.currentID == "away")
        #expect(await phone.storage.tvs.first?.endpoint.host == "gone.local")
    }

    // MARK: Trust

    @Test func anotherIdentityStopsEverything() async throws {
        let tv = try await FakeReceiver.paired(identity: .tvB)
        defer { tv.stop() }
        let phone = Phone(paired: [tv.pairedTV.with { $0.pin = TestIdentity.tvA.pin }])
        await phone.app.start()
        try await phone.reach(.identityChanged)
        #expect(phone.app.navigator.sheet == .trust)
        #expect(tv.requests.isEmpty)
        try await eventually { await phone.storage.tvs.first?.identityChanged == true }
        phone.app.setActive(false)
        phone.app.setActive(true)
        // The app starts again: it knows, and asks nothing.
        let again = Phone(paired: await phone.storage.tvs)
        await again.app.start()
        #expect(again.status == .identityChanged)
        #expect(again.app.navigator.sheet == .trust)
        try await Task.sleep(for: .milliseconds(100))
        #expect(tv.requests.isEmpty)
        // Pairing it again makes it right.
        let sheet = again.connect()
        sheet.pick(tv.discovered)
        try await sheet.pairByCode(tv)
        try await again.reach(.connected)
        #expect(await again.storage.tvs == [tv.pairedTV])
    }

    @Test func aRemovedDeviceForgetsItsCredential() async throws {
        try await with { tv, phone in
            try await phone.start()
            tv.revoke()
            try await phone.reach(.removed)
            #expect(phone.app.navigator.sheet == .trust)
            #expect(phone.app.rows.map(\.standing) == [.removed])
            try await eventually { await phone.storage.tokens.isEmpty }
            #expect(await phone.storage.tvs.first?.revoked == true)
        }
    }

    // MARK: Your TVs

    @Test func theRowsSayHowEachTVStands() async throws {
        let tv = try await FakeReceiver.paired()
        defer { tv.stop() }
        let phone = Phone(paired: [
            tv.pairedTV, Self.away("near"), Self.away("far"), Self.away("changed").with { $0.identityChanged = true },
        ])
        try await phone.start()
        var near = tv.discovered
        near.id = "near"
        phone.network.announce(near)
        phone.app.nearby.start(.list)
        try await eventually { !phone.app.nearby.tvs.isEmpty }
        #expect(phone.app.rows.map(\.standing) == [.current(.connected), .nearby, .paired, .identityChanged])
        #expect(phone.app.rows.map(\.isCurrent) == [true, false, false, false])
        #expect(phone.app.rows.map(\.isPreferred) == [true, false, false, false])
        #expect(phone.app.rows.map(\.isProblem) == [false, false, false, true])
    }

    @Test func onlyOneTVIsPreferred() async throws {
        let tv = try await FakeReceiver.paired()
        defer { tv.stop() }
        let phone = Phone(paired: [tv.pairedTV, Self.away()])
        try await phone.start()
        await phone.app.prefer("away")
        #expect(phone.app.rows.map(\.isPreferred) == [false, true])
        #expect(phone.app.context?.tv.tv.preferred == false)
        #expect(await phone.storage.tvs.map(\.preferred) == [false, true])
    }

    @Test func forgettingTellsTheTVAndLeavesNothing() async throws {
        try await with { tv, phone in
            let key = SettingKey.assistantDestination(tvID: tv.tvID)
            await phone.storage.set(value: "phone", forKey: key)
            try await phone.start()
            await phone.app.forget(tv.tvID)
            #expect(phone.app.phase == .welcome)
            #expect(phone.app.context == nil)
            #expect(await phone.storage.tvs.isEmpty)
            #expect(await phone.storage.tokens.isEmpty)
            #expect(await phone.storage.settings.isEmpty)
            try await eventually { tv.count(of: "DELETE /session") == 1 }
        }
    }

    @Test func forgettingThePreferredTVMakesTheNextOnePreferred() async throws {
        let tv = try await FakeReceiver.paired()
        defer { tv.stop() }
        let phone = Phone(paired: [
            Self.away("one").with { $0.preferred = true }, tv.pairedTV.with { $0.preferred = false },
        ])
        await phone.app.start()
        #expect(phone.app.roster.currentID == "one")
        await phone.app.forget("one")
        try await phone.reach(.connected)
        #expect(phone.app.roster.tvs == [tv.pairedTV])
        #expect(await phone.storage.tvs == [tv.pairedTV])
    }

    @Test func forgettingAnotherTVLeavesTheCurrentOneAlone() async throws {
        let tv = try await FakeReceiver.paired()
        defer { tv.stop() }
        let phone = Phone(paired: [tv.pairedTV, Self.away()])
        try await phone.start()
        let connection = phone.app.context?.tv
        await phone.app.forget("away")
        #expect(phone.app.context?.tv === connection)
        #expect(tv.count(of: "DELETE /session") == 0)
    }

    // MARK: What a feature gets

    @Test func theContextReachesTheTV() async throws {
        try await with { tv, phone in
            try await phone.start()
            let context = try #require(phone.app.context)
            #expect(try await context.client.info().tvID == tv.tvID)
            #expect(context.events === context.tv.events)
            #expect(context.roster === phone.app.roster)
            context.feedback(.press)
        }
    }

    @Test func aPrivateSession() async throws {
        try await with { tv, phone in
            try await phone.start()
            let connection = try #require(phone.app.context?.tv)
            #expect(!connection.isPrivate)
            try await connection.setPrivate(true)
            #expect(connection.isPrivate)
            tv.refuse("PUT /session/private", "forbidden")
            await #expect(throws: ReceiverError.self) { try await connection.setPrivate(false) }
            #expect(connection.isPrivate, "the TV did not agree")
            // After a reconnect the TV's own word counts.
            tv.dropSockets()
            try await eventually { tv.count(of: "GET /events") == 2 && phone.status == .connected }
            #expect(connection.isPrivate)
        }
    }
}
