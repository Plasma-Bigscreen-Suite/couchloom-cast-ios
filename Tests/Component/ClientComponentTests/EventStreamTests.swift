import CouchloomClient
import CouchloomCore
import CouchloomProtocol
import CouchloomTestSupport
import CouchloomTransport
import Foundation
import Testing

@Suite struct EventStreamTests {
    /// A connected stream.
    private func connected(
        _ waits: Waits = Waits(), _ body: (Pair, EventStream, EventStream.Hold) async throws -> Void
    ) async throws {
        let pair = try await Pair(waits)
        defer { pair.stop() }
        let events = pair.events()
        let hold = events.hold()
        _ = try await events.states().reach { $0.connection == .connected }
        try await body(pair, events, hold)
        hold.release()
        events.suspend()
    }

    private func reach(_ events: EventStream, _ fits: @escaping @Sendable (Snapshot) -> Bool) async throws {
        _ = try await events.states().reach { $0.connection == .connected && $0.snapshot.map(fits) == true }
    }

    @Test func theSnapshotAndWhatFollows() async throws {
        try await connected { pair, events, _ in
            let tv = pair.tv
            #expect(events.current.snapshot?.nowPlaying?.value?.media.title == "Alpine Light")
            tv.set("now_playing", to: nil)
            try await reach(events) { $0.nowPlaying == nil }
            tv.showPhotos()
            try await reach(events) { $0.photos?.value?.items.count == 4 }
            tv.ask()
            try await reach(events) { $0.requests.map(\.requestID) == ["r-airplay"] }
            tv.answerRequest("r-airplay", "declined")
            try await reach(events) { $0.requests.isEmpty }
            tv.offerAssist()
            try await reach(events) { $0.assist?.available == true && $0.you.permissions.assistUse }
            tv.permit(["assist_use": false])
            try await reach(events) { $0.assist == nil }
            tv.hiddenChange()
            tv.hideFromPhone()
            try await reach(events) { $0.queue.items == [.hidden] && $0.nowPlaying == .hidden }
            #expect(events.current.snapshot?.revision == tv.revision)
            #expect(tv.requests == ["GET /events"], "no change was missed")
        }
    }

    @Test func aGapIsFilled() async throws {
        try await connected { pair, events, _ in
            pair.tv.changeQuietly { $0["you"]["private_session"] = true }
            pair.tv.hiddenChange()
            try await reach(events) { $0.you.privateSession }
            #expect(pair.tv.requests == ["GET /events", "GET /state"])
            pair.tv.hiddenChange()
            let revision = pair.tv.revision
            try await reach(events) { $0.revision == revision }
            #expect(pair.tv.requests.count == 2, "and then it goes on")
        }
    }

    @Test func whatCannotBeReadIsAGapToo() async throws {
        try await connected { pair, events, _ in
            pair.tv.emit("queue", ["items": "none"])
            pair.tv.send(["type": "pong"])
            let revision = pair.tv.revision
            try await reach(events) { $0.revision == revision }
            #expect(pair.tv.requests == ["GET /events", "GET /state"])
        }
    }

    @Test func aGapThatCannotBeFilledReconnects() async throws {
        try await connected { pair, events, _ in
            pair.tv.cut("GET /state", times: .max)
            pair.tv.skipRevision()
            pair.tv.hiddenChange()
            let revision = pair.tv.revision
            try await reach(events) { $0.revision == revision }
            #expect(pair.tv.count(of: "GET /events") == 2)
        }
    }

    @Test func aDroppedSocketComesBack() async throws {
        try await connected(Waits(holding: .seconds(1))) { pair, events, _ in
            pair.tv.dropSockets()
            let lost = try await events.states().reach { $0.connection == .offline(.unreachable) }
            #expect(lost.snapshot?.tv.id == pair.tv.tvID, "what was known stays")
            pair.tv.changeQuietly { $0["you"]["private_session"] = true }
            pair.waits.finish(.seconds(1))
            try await reach(events) { $0.you.privateSession }
            #expect(pair.tv.count(of: "GET /events") == 2)
        }
    }

    @Test func aRestartedTVHasANewSession() async throws {
        try await connected { pair, events, _ in
            pair.tv.restartSession()
            try await reach(events) { $0.revision == 1 }
        }
    }

    @Test func theWaitDoublesUpToThirtySeconds() async throws {
        let pair = try await Pair(Waits(holding: .seconds(30)))
        defer { pair.stop() }
        pair.tv.refuse("GET /events", "unavailable")
        let events = pair.events()
        let hold = events.hold()
        try await eventually { pair.waits.recorded.last == .seconds(30) }
        #expect(pair.waits.recorded == [1, 2, 4, 8, 16, 30].map { .seconds($0) })
        #expect(events.current == TVState(connection: .offline(.refused(status: 503))))
        pair.tv.clearFaults()
        events.retryNow()
        _ = try await events.states().reach { $0.connection == .connected }
        pair.tv.dropSockets(code: 1001)
        try await eventually { pair.waits.recorded.count == 7 }
        #expect(pair.waits.recorded.last == .seconds(1), "after a connection it begins again")
        hold.release()
    }

    @Test func theTVSaysHowLongToWait() async throws {
        let pair = try await Pair(Waits(holding: .seconds(9)))
        defer { pair.stop() }
        pair.tv.refuse("GET /events", "rate_limited", retryAfter: 9)
        let events = pair.events()
        let hold = events.hold()
        try await eventually { pair.waits.recorded == [.seconds(9)] }
        hold.release()
        events.suspend()
        #expect(events.current.connection == .idle)
    }

    // MARK: What is final

    @Test func aRemovedPhone() async throws {
        try await connected { pair, events, _ in
            pair.tv.revoke()
            let state = try await events.states().reach { $0.connection == .revoked }
            #expect(state.snapshot == nil && state.connection.isFinal)
            events.retryNow()
            events.resume()
            let again = events.hold()
            try await Task.sleep(for: .milliseconds(100))
            #expect(events.current == state && pair.tv.count(of: "GET /events") == 1)
            again.release()
        }
    }

    @Test func aRemovalWithOnlyTheCloseCode() async throws {
        try await connected { pair, events, _ in
            pair.tv.dropSockets(code: 4401)
            _ = try await events.states().reach { $0.connection == .revoked }
        }
    }

    @Test func aPhoneThatWasRemovedWhileAway() async throws {
        let pair = try await Pair(token: "another-token-0123456789")
        defer { pair.stop() }
        let events = pair.events()
        let hold = events.hold()
        _ = try await events.states().reach { $0.connection == .revoked }
        hold.release()
    }

    @Test func anotherKey() async throws {
        let tv = try await FakeReceiver.paired(identity: .tvB)
        defer { tv.stop() }
        var known = tv.pairedTV
        known.pin = TestIdentity.tvA.pin
        let client = HTTPReceiverClient(
            tv: known, token: FakeReceiver.token, factory: URLSessionTransportFactory(), resolver: Addresses())
        defer { client.invalidate() }
        let events = EventStream(client: client, tvID: known.id)
        let hold = events.hold()
        _ = try await events.states().reach { $0.connection == .identityChanged }
        #expect(tv.requests.isEmpty)
        hold.release()
    }

    @Test func anotherTVBehindTheSameKey() async throws {
        let pair = try await Pair()
        defer { pair.stop() }
        let events = pair.events(of: "another")
        let hold = events.hold()
        let state = try await events.states().reach { $0.connection == .identityChanged }
        #expect(state.snapshot == nil)
        hold.release()
    }

    @Test(arguments: ["protocol", "queue"]) func aTVThatSpeaksAnotherVersion(_ key: String) async throws {
        let pair = try await Pair(Waits(holding: .seconds(1)))
        defer { pair.stop() }
        pair.tv.changeQuietly { $0[key] = 2 }
        let events = pair.events()
        let hold = events.hold()
        _ = try await events.states().reach { $0.connection == .offline(.unsupportedVersion) }
        hold.release()
        events.suspend()
    }

    // MARK: Holding

    @Test func itStaysForAWhileAfterTheLastHolder() async throws {
        let waits = Waits(holding: .seconds(15))
        try await connected(waits) { pair, events, hold in
            let second = events.hold()
            hold.release()
            hold.release()
            #expect(waits.recorded.isEmpty, "somebody still holds it")
            second.release()
            try await eventually { waits.recorded == [.seconds(15)] }
            let third = events.hold()
            try await eventually { pair.tv.openSockets == 1 }
            #expect(events.current.connection == .connected && pair.tv.count(of: "GET /events") == 1)
            waits.finish(.seconds(15))
            try await Task.sleep(for: .milliseconds(50))
            #expect(events.current.connection == .connected, "it was held again in time")
            third.release()
            let idle = try await events.states().reach { $0.connection == .idle }
            #expect(idle.snapshot != nil)
            try await eventually { pair.tv.openSockets == 0 }
        }
    }

    @Test func aHoldThatIsForgottenLetsGo() async throws {
        let pair = try await Pair()
        defer { pair.stop() }
        let events = pair.events()
        do {
            let hold = events.hold()
            _ = try await events.states().reach { $0.connection == .connected }
            withExtendedLifetime(hold) {}
        }
        _ = try await events.states().reach { $0.connection == .idle }
    }

    @Test func inTheBackgroundThereIsNoConnection() async throws {
        try await connected { pair, events, _ in
            events.suspend()
            #expect(events.current.connection == .idle && events.current.snapshot != nil)
            try await eventually { pair.tv.openSockets == 0 }
            let other = events.hold()
            #expect(events.current.connection == .idle)
            events.resume()
            _ = try await events.states().reach { $0.connection == .connected }
            #expect(pair.tv.count(of: "GET /events") == 2)
            other.release()
        }
    }

    @Test func newsAboutCasts() async throws {
        try await connected { pair, events, _ in
            let news = events.commandChanges()
            let command = try await pair.cast()
            _ = try await pair.client.send(command)
            let update = try await news.reach { $0.change.commandID == command.commandID }
            #expect(update.change.status == .awaitingApproval && update.revision == pair.tv.revision)
        }
    }
}
