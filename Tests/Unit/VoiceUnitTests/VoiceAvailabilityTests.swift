import CouchloomCore
import CouchloomTestSupport
import Foundation
import Testing

import CouchloomVoice

struct VoiceAvailabilityTests {
    /// What a client reads out of a status fixture.
    private func status(_ name: String) throws -> VoiceAvailability.Status {
        let value = try JSONSerialization.jsonObject(with: ContractFixtures.value("responses/\(name).json"))
        let object = try #require(value as? [String: Any])
        let allowed = try #require(object["allowed"] as? [String: Bool])
        let audio = try #require(object["audio"] as? [String: Any])
        return VoiceAvailability.Status(
            available: try #require(object["available"] as? Bool), reason: object["reason"] as? String,
            allowsUse: allowed["use"] == true, allowsAudio: try #require(allowed["audio"]),
            allowsText: allowed["text"] == true, sources: try #require(object["sources"] as? [String]),
            destinations: try #require(object["destinations"] as? [String]),
            encoding: try #require(audio["encoding"] as? String),
            sampleRate: try #require(audio["sample_rate"] as? Int),
            channels: try #require(audio["channels"] as? Int))
    }

    /// Everything granted on a TV where everything works.
    private func facts() throws -> VoiceAvailability.Facts {
        var facts = VoiceAvailability.Facts()
        facts.infoIsKnown = true
        facts.assistProtocol = 1
        facts.mayUse = true
        facts.status = try status("assist-status")
        facts.microphoneOptIn = true
        facts.microphoneAuthorization = .granted
        return facts
    }

    @Test func everythingGranted() throws {
        let voice = VoiceAvailability(try facts())
        #expect(voice.access == .ready)
        #expect(voice.speech == .ready)
        #expect(voice.canType)
        #expect(voice.destinations == [.tv, .silent])
        #expect(!voice.isBusy)
        #expect(voice.textLimit == 500)
    }

    @Test func withoutTheCapabilityThereIsNoVoice() throws {
        var facts = try facts()
        #expect(VoiceAvailability(.init()).access == .unknown)
        for other in [nil, 2] {
            facts.assistProtocol = other
            let voice = VoiceAvailability(facts)
            #expect(voice.access == .notOffered)
            #expect(voice.speech == .notOffered)
            #expect(!voice.canType)
            #expect(voice.destinations.isEmpty)
        }
    }

    @Test func theOwnerDecidesOnTheTV() throws {
        var facts = try facts()
        facts.status = nil
        #expect(VoiceAvailability(facts).access == .unknown, "allowed, and not asked yet")
        facts.mayUse = false
        #expect(VoiceAvailability(facts).access == .notAllowed)

        facts.mayUse = nil
        facts.status = try status("assist-status-not-allowed")
        #expect(VoiceAvailability(facts).access == .notAllowed)
        facts.status?.allowsUse = true
        #expect(VoiceAvailability(facts).access == .notAllowed, "neither speech nor text")

        facts.status?.allowsText = true
        #expect(VoiceAvailability(facts).access == .ready)
        #expect(VoiceAvailability(facts).speech == .notAllowed)
        #expect(VoiceAvailability(facts).canType)

        facts.status?.allowsText = false
        facts.status?.allowsAudio = true
        #expect(VoiceAvailability(facts).speech == .ready)
        #expect(!VoiceAvailability(facts).canType)
    }

    @Test func anUnavailableAssistantSaysWhy() throws {
        var facts = try facts()
        facts.status = try status("assist-status-unavailable")
        let voice = VoiceAvailability(facts)
        #expect(voice.access == .unavailable(.notInstalled))
        #expect(voice.speech == .notOffered)
        #expect(!voice.canType)
        for (reason, expected) in [
            ("outdated", VoiceAvailability.Reason.outdated), ("not_configured", .notConfigured),
            ("disconnected", .disconnected), ("locked", .locked), ("new", .other), (nil, .other),
        ] {
            facts.status?.reason = reason
            #expect(VoiceAvailability(facts).access == .unavailable(expected))
        }
    }

    @Test func speechNeedsTheSwitchFirstAndThenTheSystem() throws {
        var facts = try facts()
        facts.microphoneAuthorization = .undetermined
        #expect(VoiceAvailability(facts).speech == .needsPermission)
        facts.microphoneAuthorization = .denied
        #expect(VoiceAvailability(facts).speech == .permissionDenied)
        facts.microphoneOptIn = false
        #expect(VoiceAvailability(facts).speech == .needsOptIn, "a permission given elsewhere is no consent")
        #expect(VoiceAvailability(facts).canType, "typing needs neither")
    }

    @Test func onlySpeechInTheOneFormatIsOffered() throws {
        let changes: [(inout VoiceAvailability.Status) -> Void] = [
            { $0.sources = ["text"] }, { $0.encoding = "opus" }, { $0.sampleRate = 48_000 }, { $0.channels = 2 },
        ]
        for change in changes {
            var facts = try facts()
            change(&facts.status!)
            #expect(VoiceAvailability(facts).speech == .notOffered)
            #expect(VoiceAvailability(facts).canType)
        }
    }

    @Test func offersOnlyWhatTheTVOffersAndTheAppKnows() throws {
        var facts = try facts()
        facts.status?.destinations = ["hologram", "silent"]
        facts.status?.sources = ["phone_microphone"]
        facts.status?.isBusy = true
        facts.status?.textLimit = 100
        let voice = VoiceAvailability(facts)
        #expect(voice.destinations == [.silent])
        #expect(voice.destination(preferred: .tv) == .silent)
        #expect(!voice.canType)
        #expect(voice.isBusy)
        #expect(voice.textLimit == 100)
        facts.status?.textLimit = 9000
        #expect(VoiceAvailability(facts).textLimit == 500)
        facts.status?.destinations = ["tv", "silent"]
        #expect(VoiceAvailability(facts).destination(preferred: .silent) == .silent)
        facts.status?.destinations = []
        #expect(VoiceAvailability(facts).destination(preferred: .silent) == .silent)
    }
}
