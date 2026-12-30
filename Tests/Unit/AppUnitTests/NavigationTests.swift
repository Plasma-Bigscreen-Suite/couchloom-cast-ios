import CouchloomClient
import CouchloomCore
import CouchloomProtocol
import Foundation
import Testing

@testable import CouchloomFeatures

@MainActor @Suite struct NavigatorTests {
    @Test func eachSectionKeepsItsScreens() {
        let navigator = Navigator()
        #expect(navigator.tab == .home)
        navigator.open(.sendLink)
        navigator.select(.more)
        navigator.open(.yourTVs)
        navigator.select(.home)
        #expect(navigator.paths == [.home: [.sendLink], .more: [.yourTVs]])
        navigator.back()
        #expect(navigator.paths[.home] == [])
        navigator.back()
        navigator.setPath([.history], of: .home)
        #expect(navigator.paths[.home] == [.history])
    }

    @Test func theSectionInFrontGoesToItsFirstScreen() {
        let navigator = Navigator()
        navigator.open(.sendLink)
        navigator.select(.home)
        #expect(navigator.paths[.home] == nil)
    }

    @Test func aScreenOfAnotherSection() {
        let navigator = Navigator()
        navigator.open(.sendLink)
        navigator.select(.more)
        navigator.open(.photos, in: .home)
        #expect(navigator.tab == .home)
        #expect(navigator.paths[.home] == [.photos])
    }

    @Test func aSentenceIsTakenAwayOnlyByItsOwn() throws {
        let navigator = Navigator()
        navigator.say("Sent")
        let first = try #require(navigator.notice)
        navigator.say("Sent")
        navigator.dismiss(first)
        #expect(navigator.notice?.text == "Sent")
        navigator.dismiss(try #require(navigator.notice))
        #expect(navigator.notice == nil)
    }

    @Test func nothingIsLeftAfterTheLastTV() {
        let navigator = Navigator()
        navigator.open(.yourTVs, in: .more)
        navigator.sheet = .trust
        navigator.reset()
        #expect(navigator.tab == .home)
        #expect(navigator.paths.isEmpty)
        #expect(navigator.sheet == nil)
    }

    /// Two previews of one link are two screens.
    @Test func requestsAreNeverTheSame() {
        let one = PreviewRequest(.url("https://example.org"))
        let other = PreviewRequest(.url("https://example.org"))
        #expect(one == one)
        #expect(one != other)
        #expect(Set([one, other, one]).count == 2)
        #expect(AppSheet.connect(.find).id != AppSheet.connect(.scan).id)
        #expect(AppTab.allCases.map(\.id) == AppTab.allCases)
        let file = PickedFile(url: URL(fileURLWithPath: "/a"), name: "a", mime: "image/png")
        #expect(AppDestination.sendFiles([file]) == .sendFiles([file]))
    }
}

@Suite struct SettingKeyTests {
    @Test func aValueIsKeptUnderItsKey() async {
        let settings = Storage()
        #expect(await settings.value(Bool.self, forKey: SettingKey.quickShare) == nil)
        await settings.set(value: false, forKey: SettingKey.quickShare)
        #expect(await settings.value(forKey: SettingKey.quickShare) == false)
        #expect(await settings.value(String.self, forKey: SettingKey.quickShare) == nil, "another kind of value")
        await settings.set(value: Bool?.none, forKey: SettingKey.quickShare)
        #expect(await settings.data(forKey: SettingKey.quickShare) == nil)
    }

    @Test func noTwoKeysAreTheSame() {
        let keys = [
            SettingKey.nearbyDiscovery, SettingKey.quickShare, SettingKey.shareTV, SettingKey.assistantMicrophone,
            SettingKey.assistantDestination(tvID: "one"), SettingKey.assistantDestination(tvID: "two"),
        ]
        #expect(Set(keys).count == keys.count)
    }
}

@Suite struct TypedAddressTests {
    @Test(arguments: [
        ("192.168.1.20", "192.168.1.20", 8771),
        ("  tv.home.arpa:9000 \n", "tv.home.arpa", 9000),
        ("https://tv.local:8771/pair#v=1", "tv.local", 8771),
        ("HTTP://tv", "tv", 8771),
        ("fd00::7", "fd00::7", 8771),
        ("[fd00::7]", "fd00::7", 8771),
        ("[fd00::7]:9000", "fd00::7", 9000),
    ])
    func anAddress(_ typed: String, _ host: String, _ port: Int) {
        #expect(TypedAddress.parse(typed) == ReceiverEndpoint(host: host, port: port))
    }

    @Test(arguments: [
        "", " ", "https://", "two words", "tv:0", "tv:65536", "tv:port", "-tv", "[fd00::7", "tv?", "ftp://tv",
        String(repeating: "a", count: 254),
    ])
    func noAddress(_ typed: String) {
        #expect(TypedAddress.parse(typed) == nil)
    }
}

@Suite struct SentenceTests {
    private func sentence(_ code: ErrorCode, _ message: String = "The TV says so") -> String {
        ReceiverError.refused(Refusal(code: code, message: message, status: 400)).sentence
    }

    @Test func whatIsSaidWhenItDidNotWork() {
        #expect(sentence(.forbidden) == "This phone doesn’t have permission for that on this TV.")
        #expect(sentence(.unsupported) == "The current player doesn’t support that.")
        #expect(sentence(.rateLimited) == "Slow down a moment, then try again.")
        #expect(sentence(.conflict) == "The TV says so")
        #expect(sentence(.conflict, "") == "Couldn’t reach the TV.")
        #expect(ReceiverError.cancelled.sentence == "Couldn’t reach the TV.")
    }

    @Test func everyStateOfTheConnectionHasAStatus() {
        let all: [(ConnectionState, TVStatus)] = [
            (.idle, .notConnected), (.connecting, .connecting), (.connected, .connected),
            (.offline(.unreachable), .offline(.unreachable)),
            (.offline(.unsupportedVersion), .offline(.unsupportedVersion)),
            (.offline(.refused(status: 503)), .offline(.refused)), (.identityChanged, .identityChanged),
            (.revoked, .removed),
        ]
        for (state, status) in all { #expect(TVStatus(state) == status) }
    }

    @Test func everyEndOfAPairingHasItsProblem() {
        let all: [(PairingEnd, PairingProblem)] = [
            (.declined, .declined), (.expired, .expired), (.canceled, .canceled), (.closed, .closed),
            (.tooManyTries, .tooManyTries), (.tooManyDevices, .tooManyDevices),
            (.unsupportedVersion, .unsupportedVersion), (.unreachable, .unreachable),
            (.failed, .failed),
        ]
        for (end, problem) in all { #expect(PairingProblem(end) == problem) }
    }
}

@MainActor @Suite struct RosterTests {
    @Test func theTVToBeginWith() {
        #expect(TVRoster().first == nil)
        let one = PairedTV.sample()
        let two = PairedTV.sample("two") { $0.preferred = true }
        #expect(TVRoster(tvs: [one]).first == one)
        let roster = TVRoster(tvs: [one, two], currentID: "one")
        #expect(roster.first == two)
        #expect(roster.current == one)
        roster.replace(.sample { $0.name = "Den TV" })
        roster.replace(.sample("three"))
        #expect(roster.tvs.map(\.id) == ["one", "two", "three"])
        #expect(roster.current?.name == "Den TV")
    }
}

@MainActor @Suite struct NearbyTests {
    /// A clock whose only wait ends when the test says so.
    private final class Patience: Sendable {
        let stream: AsyncStream<Void>
        let end: AsyncStream<Void>.Continuation
        init() { (stream, end) = AsyncStream.makeStream(of: Void.self) }
        var timing: ClientTiming {
            ClientTiming(sleep: { [stream] _ in
                for await _ in stream { return }
                try Task.checkCancellation()
            })
        }
    }

    @Test func itSearchesWhileSomebodyNeedsIt() async throws {
        let network = Network(.searching([.sample()]))
        let nearby = Nearby(services: .offline(Storage(), network))
        #expect(nearby.state == .idle)
        nearby.restart()
        #expect(network.browsed == 0, "nobody needs it")
        nearby.start(.list)
        nearby.start(.connecting)
        try await eventually { nearby.tvs == [.sample()] }
        #expect(network.browsed == 1)
        nearby.stop(.list)
        #expect(nearby.state == .searching)
        nearby.stop(.connecting)
        #expect(nearby.state == .idle)
        #expect(nearby.tvs.isEmpty)
    }

    @Test func whatDiscoverySays() async throws {
        let network = Network()
        let nearby = Nearby(services: .offline(Storage(), network))
        var changes = 0
        nearby.changed = { changes += 1 }
        nearby.start(.connecting)
        network.say(.denied)
        try await eventually { nearby.state == .denied }
        network.say(.searching([.sample()]))
        try await eventually { nearby.state == .searching && !nearby.tvs.isEmpty }
        network.say(.failed("no network"))
        try await eventually { nearby.state == .failed }
        #expect(nearby.tvs.isEmpty)
        #expect(changes >= 3)
    }

    @Test func afterAWhileItSaysThatThereIsNothing() async throws {
        let network = Network()
        let patience = Patience()
        let nearby = Nearby(services: .offline(Storage(), network, timing: patience.timing))
        nearby.start(.connecting)
        #expect(nearby.state == .searching)
        patience.end.yield()
        try await eventually { nearby.state == .nothingFound }
        network.say(.searching([]))
        network.say(.searching([.sample()]))
        try await eventually { nearby.state == .searching }
        #expect(nearby.tvs == [.sample()])
    }

    @Test func turningItOffIsRemembered() async throws {
        let storage = Storage()
        let network = Network()
        let nearby = Nearby(services: .offline(storage, network))
        nearby.start(.connecting)
        await nearby.setEnabled(false)
        #expect(nearby.state == .off)
        nearby.stop(.connecting)
        #expect(nearby.state == .off)
        let next = Nearby(services: .offline(storage, network))
        await next.load()
        #expect(!next.isEnabled)
        next.start(.connecting)
        #expect(next.state == .off)
        #expect(network.browsed == 1)
        await next.setEnabled(true)
        #expect(next.state == .searching)
    }
}
