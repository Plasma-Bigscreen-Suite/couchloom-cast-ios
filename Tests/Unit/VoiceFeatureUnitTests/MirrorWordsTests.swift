import CouchloomProtocol
import Foundation
import Testing

@testable import CouchloomFeatures
@testable import CouchloomUI

@Suite struct MirrorWordsTests {
    private func standing(_ json: String) throws -> MirrorModel.Standing {
        MirrorModel.Standing(try JSONDecoder().decode(AirPlayState.self, from: Data(json.utf8)))
    }

    @Test func howAirPlayStands() throws {
        let cases: [(String, MirrorModel.Standing)] = [
            (#"{"enabled":false,"reachable":false}"#, .off),
            (#"{"enabled":true,"reachable":true}"#, .ready),
            (#"{"enabled":true,"reachable":true,"active":true}"#, .inUse),
            (#"{"enabled":true,"reachable":false,"available":false}"#, .notInstalled),
            (#"{"enabled":true,"reachable":false,"reason":"not_installed"}"#, .notInstalled),
            (#"{"enabled":true,"reachable":false,"reason":"starting"}"#, .starting),
            (#"{"enabled":true,"reachable":false,"reason":"codecs"}"#, .problem(.codecs)),
            (#"{"enabled":true,"reachable":false,"reason":null}"#, .problem(nil)),
        ]
        for (json, expected) in cases { #expect(try standing(json) == expected) }
    }

    @Test func whatIsSaidAboutIt() {
        let words: [(MirrorModel.Standing, String, String)] = [
            (.unknown, "AirPlay: not known", "There is no connection to Den TV to ask."),
            (.notInstalled, "AirPlay isn’t installed", "uxplay package"),
            (.off, "AirPlay is off", "Receiver settings"),
            (.starting, "AirPlay is starting…", "in a moment"),
            (.ready, "AirPlay is on", "ready to show your screen"),
            (.inUse, "AirPlay is in use", "A device is connected"),
            (.problem(.codecs), "AirPlay isn’t working", "decoders"),
            (.problem(.passwordMissing), "AirPlay isn’t working", "Set a password"),
            (.problem(.accessUnsupported), "AirPlay isn’t working", "too old"),
            (.problem(.portInUse), "AirPlay isn’t working", "network ports"),
            (.problem(.noMDNS), "AirPlay isn’t working", "Avahi"),
            (.problem(.stopped), "AirPlay isn’t working", "AirPlay stopped and"),
            (.problem(.notAnswering), "AirPlay isn’t working", "stopped answering"),
            (.problem(.failing), "AirPlay isn’t working", "keeps stopping"),
            (.problem(.notVisible), "AirPlay isn’t working", "on the same network"),
            (.problem(nil), "AirPlay isn’t working", "on the same network"),
        ]
        for (standing, title, detail) in words {
            #expect(MirrorWords.title(standing) == title)
            #expect(MirrorWords.detail(standing, tv: "Den TV").contains(detail))
        }
    }

    @Test func theSteps() {
        #expect(MirrorWords.steps("Den", device: "iPhone")[0].contains("Home button"))
        #expect(!MirrorWords.steps("Den", device: "iPad")[0].contains("Home button"))
        #expect(MirrorWords.steps("Den", device: "iPad").last == "Choose Den.")
        #expect(MirrorWords.access(.pin) == "The first time, enter the PIN the TV shows.")
        #expect(MirrorWords.access(.password) == "Then enter the TV’s AirPlay password.")
        #expect(MirrorWords.access(.anyone) == nil)
        #expect(MirrorWords.access(nil) == nil)
    }

    @Test func whoMirrors() {
        func words(_ sender: String?, video: Bool) -> String {
            MirrorWords.session(.init(id: "", sender: sender, isVideo: video, isAirPlay: true))
        }
        #expect(words("Ada’s iPhone", video: false) == "Ada’s iPhone is mirroring")
        #expect(words(nil, video: true) == "A device is playing a video")
    }
}
