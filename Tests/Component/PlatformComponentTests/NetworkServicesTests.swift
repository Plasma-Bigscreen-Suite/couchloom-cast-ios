import CouchloomCore
import Foundation
import Network
import Testing

@testable import CouchloomPlatform

@Suite struct SystemHostResolverTests {
    @Test(arguments: [("192.0.2.7", "192.0.2.7"), ("2001:db8::1", "2001:db8::1"), ("[2001:db8::1]", "2001:db8::1")])
    func anAddressIsItsOwnAnswer(host: String, address: String) async throws {
        #expect(try await SystemHostResolver().addresses(for: host) == [address])
    }

    @Test func aNameIsLookedUpWithIPv4First() async throws {
        let addresses = try await SystemHostResolver().addresses(for: "localhost")
        #expect(addresses.first == "127.0.0.1")
        #expect(Set(addresses).count == addresses.count)
    }

    @Test func aNameNobodyKnowsIsAnError() async {
        // Longer than a name can be, so no DNS server is asked.
        let name = String(repeating: "a", count: 300)
        do {
            let addresses = try await SystemHostResolver().addresses(for: name)
            Issue.record("resolved to \(addresses)")
        } catch HostResolverError.notFound(let host, let reason) {
            #expect(host == name)
            #expect(!reason.isEmpty)
        } catch {
            Issue.record(error)
        }
    }
}

/// Bonjour for real, on the loopback interface only and under a type of its own, so that no phone
/// nearby ever lists the TV of a test.
@Suite(.serialized, .timeLimit(.minutes(1))) struct BonjourLoopbackTests {
    static let type = "_couchloom-test._tcp"

    private func announce(_ name: String, _ text: [String: String]) throws -> NWListener {
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        let listener = try NWListener(using: parameters, on: .any)
        listener.service = .init(name: name, type: Self.type, txtRecord: NWTXTRecord(text))
        listener.newConnectionHandler = { $0.start(queue: .global()) }
        listener.start(queue: .global())
        return listener
    }

    @Test func anAnnouncedTVIsFoundWithItsAddressAndGoesAwayAgain() async throws {
        let id = UUID().uuidString
        let listener = try announce("TV \(id)", ["tv_id": id, "name": "Living Room TV", "protocol": "1", "fp": "abc"])
        defer { listener.cancel() }
        let discovery = BonjourDiscovery(
            browser: SystemServiceBrowser(type: Self.type, interface: .loopback), retryDelay: .milliseconds(100))
        var found: DiscoveredTV?
        for await state in discovery.browse() {
            guard case .searching(let tvs) = state else {
                Issue.record("\(state)")
                break
            }
            if let tv = tvs.first(where: { $0.id == id }) {
                #expect(found == nil || found == tv)
                if found == nil { listener.cancel() }
                found = tv
            } else if found != nil {
                break
            }
        }
        let tv = try #require(found)
        #expect(tv.name == "Living Room TV")
        #expect(tv.pinPrefix == "abc")
        #expect(tv.endpoint.host == "127.0.0.1")
        #expect(tv.endpoint.port > 0)
    }

    @Test func aServiceNobodyAnnouncesHasNoAddress() async {
        let browser = SystemServiceBrowser(type: Self.type, interface: .loopback, timeout: .milliseconds(200))
        let nobody = NWEndpoint.service(name: UUID().uuidString, type: Self.type, domain: "local.", interface: nil)
        #expect(await browser.address(of: nobody) == nil)
    }
}
