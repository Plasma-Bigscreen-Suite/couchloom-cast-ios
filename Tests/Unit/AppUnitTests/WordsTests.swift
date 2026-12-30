import CouchloomFeatures
import Foundation
import Testing

@testable import CouchloomUI

/// Every sentence that depends on what happened.
@Suite struct WordsTests {
    // MARK: TVs

    @Test func howATVStands() {
        let words: [(TVStatus, String)] = [
            (.notConnected, "Not connected"), (.connecting, "Connecting…"), (.connected, "Connected"),
            (.offline(.unreachable), "Offline"), (.identityChanged, "Identity changed"),
            (.removed, "Removed this phone"),
        ]
        for (status, text) in words { #expect(TVWords.status(status) == text) }
    }

    @Test func theLineInAList() {
        func line(_ standing: TVRow.Standing, preferred: Bool = false) -> String {
            TVWords.line(TVRow(id: "", name: "", standing: standing, isCurrent: false, isPreferred: preferred))
        }
        #expect(line(.current(.connected)) == "Connected")
        #expect(line(.current(.connected), preferred: true) == "Connected · Preferred TV")
        #expect(line(.current(.offline(.unreachable)), preferred: true) == "Offline")
        #expect(line(.identityChanged) == "Identity changed · pair again")
        #expect(line(.removed) == "Removed this phone")
        #expect(line(.nearby) == "Online")
        #expect(line(.paired) == "Paired")
        #expect(line(.paired, preferred: true) == "Preferred TV")
    }

    @Test func theBanner() {
        func banner(_ status: TVStatus, lost: Bool = false) -> String? {
            TVWords.banner(status, isLost: lost, name: "Den TV")
        }
        #expect(banner(.connected) == nil)
        #expect(banner(.connecting) == nil, "not at the start")
        #expect(banner(.connecting, lost: true) == "Den TV is offline")
        #expect(banner(.offline(.unreachable), lost: true) == "Den TV is offline")
        #expect(banner(.identityChanged) == "TV identity changed")
        #expect(banner(.removed) == "Removed from TV")
    }

    @Test func whyTheTVIsNotThere() {
        #expect(TVWords.lost(.offline(.unreachable), localNetworkDenied: true) == TVWords.localNetwork)
        #expect(
            TVWords.lost(.connecting, localNetworkDenied: false)
                == "Check that your TV is on and connected to the same Wi-Fi network as this phone.")
        #expect(
            TVWords.lost(.offline(.unsupportedVersion), localNetworkDenied: false)
                == "This TV and this app speak different versions of Couchloom Cast. Update the older one.")
        #expect(
            TVWords.lost(.offline(.refused), localNetworkDenied: false)
                == "Your TV answered, but can’t be used right now. Try again in a moment.")
    }

    @Test func trust() {
        #expect(TVWords.trustTitle(removed: true) == "Removed from TV")
        #expect(TVWords.trustTitle(removed: false) == "TV identity changed")
        #expect(TVWords.trust("Den TV", removed: true).hasPrefix("Den TV removed this phone."))
        #expect(TVWords.trust("Den TV", removed: false).hasPrefix("Den TV answered with a different identity"))
    }

    // MARK: Pairing

    @Test func theIdentityIsReadInFours() {
        #expect(PairingWords.identity("q3Vt8bW1fixtureZ") == "q3Vt 8bW1 fixt ureZ")
        #expect(PairingWords.identity("") == "")
    }

    @Test func howLongACodeIsGood() {
        let now = Date(timeIntervalSince1970: 0)
        func remaining(_ seconds: TimeInterval) -> String? {
            PairingWords.remaining(until: now + seconds, now: now)
        }
        #expect(remaining(120) == "2:00")
        #expect(remaining(64.2) == "1:05")
        #expect(remaining(9) == "0:09")
        #expect(remaining(0) == nil)
        #expect(remaining(-5) == nil)
    }

    @Test func whatIsWrongWithACodeOrAnAddress() {
        #expect(PairingWords.code(.malformed) == "The code has 8 letters and numbers. Check the TV and try again.")
        #expect(PairingWords.code(.wrong) == "That code didn’t match. Check the TV and try again.")
        #expect(PairingWords.code(.expired) == "That code has expired. Choose New code on the TV.")
        #expect(PairingWords.code(.unreachable) == "Couldn’t reach the TV. Try again.")
        #expect(PairingWords.address(.malformed) == "Use an address like 192.168.1.20 or tv.home.arpa")
        #expect(PairingWords.address(.notWhereTheCodeSays).hasSuffix("Type its address too."))
        #expect(PairingWords.verify(matchesDiscovery: true).hasPrefix("Matches the TV found on this network."))
        #expect(PairingWords.verify(matchesDiscovery: false).hasPrefix("Next, type the code shown on the TV."))
    }

    @Test func whyNothingWasPaired() {
        func text(_ problem: PairingProblem, _ name: String? = nil, waiting: Bool = false) -> String {
            PairingWords.problem(problem, name: name, hasWaitingShare: waiting)
        }
        #expect(text(.declined, "Den TV") == "Pairing was declined on Den TV. Nothing was shared.")
        #expect(
            text(.declined, waiting: true)
                == "Pairing was declined on the TV. Nothing was shared. Your shared item is still waiting.")
        #expect(text(.expired) == "The code expired. Choose New code on the TV and try again.")
        #expect(text(.canceled) == "Pairing canceled.")
        #expect(
            text(.closed) == "The TV isn’t accepting new phones right now. On the TV, open Pair a phone.")
        #expect(text(.tooManyTries) == "Too many wrong codes. Choose New code on the TV and start again.")
        #expect(text(.tooManyDevices).hasPrefix("The TV has as many phones as it can take."))
        #expect(text(.unsupportedVersion).hasSuffix("Update the older one."))
        #expect(
            text(.unreachable)
                == "Couldn’t reach the TV. Check that both are on the same Wi-Fi, or enter the TV’s address.")
        #expect(text(.localNetworkDenied) == TVWords.localNetwork)
        #expect(text(.failed).hasPrefix("Something went wrong and nothing was paired."))
        #expect(text(.notSaved).hasPrefix("This device couldn’t keep the pairing."))
        #expect(
            text(.identityMismatch(host: "192.0.2.7")).hasPrefix("The device at 192.0.2.7 didn’t prove it is your TV."))
        #expect(PairingWords.title(.failed) == "Not paired")
        #expect(PairingWords.title(.identityMismatch(host: "")) == "Identity doesn’t match")
    }
}
