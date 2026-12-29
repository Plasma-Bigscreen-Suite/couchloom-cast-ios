import CouchloomCore
import Foundation
import Network
import Synchronization
import Testing

@testable import CouchloomPlatform

/// A browser the test drives. Each `updates()` is one run of it.
private final class FakeBrowser: ServiceBrowser {
    private struct State {
        var addresses: [NWEndpoint: ReceiverEndpoint] = [:]
        var asked: [NWEndpoint: Int] = [:]
        var runs = 0
    }

    private let state = Mutex(State())
    private let started: AsyncStream<AsyncStream<ServiceBrowserUpdate>.Continuation>
    private let starting: AsyncStream<AsyncStream<ServiceBrowserUpdate>.Continuation>.Continuation

    init() {
        (started, starting) = AsyncStream.makeStream()
    }

    func updates() -> AsyncStream<ServiceBrowserUpdate> {
        let (stream, continuation) = AsyncStream.makeStream(of: ServiceBrowserUpdate.self)
        state.withLock { $0.runs += 1 }
        starting.yield(continuation)
        return stream
    }

    func address(of service: NWEndpoint) async -> ReceiverEndpoint? {
        state.withLock { state in
            state.asked[service, default: 0] += 1
            return state.addresses[service]
        }
    }

    /// The next run of the browser, once discovery starts it.
    func run() async -> AsyncStream<ServiceBrowserUpdate>.Continuation {
        var iterator = started.makeAsyncIterator()
        return await iterator.next()!
    }

    func place(_ service: AnnouncedService, at host: String) {
        state.withLock { $0.addresses[service.endpoint] = ReceiverEndpoint(host: host) }
    }

    func timesAsked(_ service: AnnouncedService) -> Int { state.withLock { $0.asked[service.endpoint] ?? 0 } }
}

@Suite(.timeLimit(.minutes(1))) struct BonjourDiscoveryTests {
    private let browser = FakeBrowser()

    private func browse() -> AsyncStream<DiscoveryState> {
        BonjourDiscovery(browser: browser, retryDelay: .milliseconds(5)).browse()
    }

    private static func service(
        _ service: String, id: String? = "tv-a", name: String? = "Living Room TV", version: String? = "1"
    ) -> AnnouncedService {
        var text = ["fp": "abcdefghijklmnop"]
        text["tv_id"] = id
        text["name"] = name
        text["protocol"] = version
        return AnnouncedService(
            endpoint: .service(name: service, type: BonjourDiscovery.serviceType, domain: "local.", interface: nil),
            text: text)
    }

    /// Reads until a state satisfies the test; nil when the stream ended first.
    private func first(
        _ states: AsyncStream<DiscoveryState>, where matches: (DiscoveryState) -> Bool
    ) async -> DiscoveryState? {
        for await state in states where matches(state) { return state }
        return nil
    }

    private static func tvs(_ state: DiscoveryState?) -> [DiscoveredTV] {
        if case .searching(let tvs) = state { tvs } else { [] }
    }

    @Test func aTVIsListedWithItsAddressAndWhatItAnnounces() async {
        let service = Self.service("Living Room TV")
        browser.place(service, at: "192.0.2.7")
        let states = browse()
        let run = await browser.run()
        run.yield(.ready)
        run.yield(.services([service]))
        let found = await first(states) { !Self.tvs($0).isEmpty }
        #expect(
            found
                == .searching([
                    DiscoveredTV(
                        id: "tv-a", name: "Living Room TV", endpoint: ReceiverEndpoint(host: "192.0.2.7"),
                        pinPrefix: "abcdefghijklmnop", protocolVersion: 1)
                ]))
    }

    @Test func searchingIsTheFirstState() async {
        #expect(await first(browse()) { _ in true } == .searching([]))
    }

    @Test func aTVThatCannotBeReachedYetIsTriedAgain() async throws {
        let service = Self.service("Living Room TV")
        let states = browse()
        let run = await browser.run()
        run.yield(.services([service]))
        while browser.timesAsked(service) < 3 { try await Task.sleep(for: .milliseconds(2)) }
        browser.place(service, at: "192.0.2.7")
        let found = await first(states) { !Self.tvs($0).isEmpty }
        #expect(Self.tvs(found).map(\.endpoint.host) == ["192.0.2.7"])
    }

    @Test func aTVThatWasNeverReachedIsNotTriedAnyMoreOnceItIsGone() async throws {
        let service = Self.service("Living Room TV")
        let states = browse()
        let run = await browser.run()
        run.yield(.services([service]))
        while browser.timesAsked(service) < 2 { try await Task.sleep(for: .milliseconds(2)) }
        run.yield(.waiting(.posix(.ENETDOWN)))
        run.yield(.services([]))
        #expect(await first(states) { if case .failed = $0 { true } else { false } } != nil)
        #expect(await first(states) { _ in true } == .searching([]))
        try await Task.sleep(for: .milliseconds(20))
        let asked = browser.timesAsked(service)
        try await Task.sleep(for: .milliseconds(50))
        #expect(browser.timesAsked(service) == asked)
    }

    @Test func aTVThatIsGoneIsNotListed() async {
        let (kitchen, bedroom) = (
            Self.service("K", id: "k", name: "Kitchen"), Self.service("B", id: "b", name: "Bedroom")
        )
        browser.place(kitchen, at: "192.0.2.1")
        browser.place(bedroom, at: "192.0.2.2")
        let states = browse()
        let run = await browser.run()
        run.yield(.services([kitchen, bedroom]))
        #expect(Self.tvs(await first(states) { Self.tvs($0).count == 2 }).map(\.name) == ["Bedroom", "Kitchen"])
        run.yield(.services([kitchen]))
        #expect(Self.tvs(await first(states) { Self.tvs($0).count == 1 }).map(\.name) == ["Kitchen"])
    }

    @Test func anotherProtocolOrARecordWithoutATVIsNotListed() {
        #expect(BonjourDiscovery.tv(from: Self.service("x", version: "2").text) == nil)
        #expect(BonjourDiscovery.tv(from: Self.service("x", id: nil).text) == nil)
        #expect(BonjourDiscovery.tv(from: Self.service("x", id: "").text) == nil)
        let bare = BonjourDiscovery.tv(from: Self.service("x", name: nil, version: nil).text)
        #expect(bare?.id == "tv-a")
        #expect(bare?.name == "")
        #expect(bare?.protocolVersion == nil)
    }

    @Test func aServiceThatIsNoTVIsIgnoredBesideOneThatIs() async {
        let (other, tv) = (Self.service("other", id: nil), Self.service("tv"))
        browser.place(other, at: "192.0.2.1")
        browser.place(tv, at: "192.0.2.2")
        let states = browse()
        await browser.run().yield(.services([other, tv]))
        #expect(Self.tvs(await first(states) { !Self.tvs($0).isEmpty }).map(\.id) == ["tv-a"])
        #expect(browser.timesAsked(other) == 0)
    }

    @Test func oneTVUnderTwoNamesIsListedOnce() {
        let list = BonjourDiscovery.list([
            DiscoveredTV(id: "a", name: "New name", endpoint: ReceiverEndpoint(host: "192.0.2.1")),
            DiscoveredTV(id: "a", name: "Old name", endpoint: ReceiverEndpoint(host: "192.0.2.1")),
            DiscoveredTV(id: "a", name: "Changed", endpoint: ReceiverEndpoint(host: "192.0.2.1")),
        ])
        #expect(list.map(\.name) == ["Changed"])
    }

    @Test func aDeclinedPromptIsDeniedAndTheListComesBackWhenItIsAllowed() async {
        let states = browse()
        let run = await browser.run()
        run.yield(.waiting(.dns(DNSServiceErrorType(kDNSServiceErr_PolicyDenied))))
        #expect(await first(states) { $0 != .searching([]) } == .denied)
        run.yield(.ready)
        #expect(await first(states) { _ in true } == .searching([]))
    }

    @Test func aDeadBrowserEndsTheStreamWithItsReason() async {
        let states = browse()
        let error = NWError.dns(DNSServiceErrorType(kDNSServiceErr_NoAuth))
        await browser.run().yield(.failed(error))
        var seen: [DiscoveryState] = []
        for await state in states { seen.append(state) }
        #expect(seen == [.searching([]), .failed(error.localizedDescription)])
    }

    @Test func aBrowserTheSystemDisconnectedIsStartedAgain() async {
        let service = Self.service("Living Room TV")
        browser.place(service, at: "192.0.2.7")
        let states = browse()
        await browser.run().yield(.failed(.dns(DNSServiceErrorType(kDNSServiceErr_DefunctConnection))))
        await browser.run().yield(.services([service]))
        #expect(Self.tvs(await first(states) { $0 != .searching([]) }).map(\.id) == ["tv-a"])
    }

    @Test func theAppBrowsesForTheReceiversService() {
        _ = BonjourDiscovery()
        #expect(BonjourDiscovery.serviceType == "_couchloom-cast._tcp")
    }

    @Test func whatTheNetworkFrameworkReportsIsTranslated() {
        let error = NWError.posix(.ENETDOWN)
        #expect(SystemServiceBrowser.update(for: .ready) == .ready)
        #expect(SystemServiceBrowser.update(for: .waiting(error)) == .waiting(error))
        #expect(SystemServiceBrowser.update(for: .failed(error)) == .failed(error))
        #expect(SystemServiceBrowser.update(for: .setup) == nil)
        let endpoint = Self.service("x").endpoint
        #expect(SystemServiceBrowser.service(endpoint, .none).text.isEmpty)
        #expect(SystemServiceBrowser.endpoint(endpoint) == nil)
        #expect(SystemServiceBrowser.endpoint(nil) == nil)
    }
}
