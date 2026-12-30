import CouchloomFeatures
import Foundation

/// What the pairing says, in the Android app's words.
enum PairingWords {
    /// `q3Vt 8bW1 fixt ureZ`: in fours, to compare with the TV's screen.
    static func identity(_ prefix: String) -> String {
        stride(from: 0, to: prefix.count, by: 4)
            .map { String(prefix.dropFirst($0).prefix(4)) }
            .joined(separator: " ")
    }

    static func verify(matchesDiscovery: Bool) -> String {
        matchesDiscovery
            ? "Matches the TV found on this network. Next, type the code shown on the TV; this phone and the TV will then show the same confirmation code."
            : "Next, type the code shown on the TV. Pairing only completes if both screens then show the same confirmation code."
    }

    static func code(_ issue: PairingModel.CodeIssue) -> String {
        switch issue {
        case .malformed: "The code has 8 letters and numbers. Check the TV and try again."
        case .wrong: "That code didn’t match. Check the TV and try again."
        case .expired: "That code has expired. Choose New code on the TV."
        case .unreachable: "Couldn’t reach the TV. Try again."
        }
    }

    static func address(_ issue: PairingModel.AddressIssue) -> String {
        switch issue {
        case .malformed: "Use an address like 192.168.1.20 or tv.home.arpa"
        case .notWhereTheCodeSays: "Couldn’t reach the TV with the scanned code alone. Type its address too."
        }
    }

    /// `0:42`, nil once it is over.
    static func remaining(until end: Date, now: Date) -> String? {
        let seconds = Int(end.timeIntervalSince(now).rounded(.up))
        guard seconds > 0 else { return nil }
        let rest = seconds % 60
        return "\(seconds / 60):\(rest < 10 ? "0" : "")\(rest)"
    }

    static func title(_ problem: PairingProblem) -> String {
        if case .identityMismatch = problem { "Identity doesn’t match" } else { "Not paired" }
    }

    static func problem(_ problem: PairingProblem, name: String?, hasWaitingShare: Bool) -> String {
        text(problem, name) + (hasWaitingShare ? " Your shared item is still waiting." : "")
    }

    private static func text(_ problem: PairingProblem, _ name: String?) -> String {
        switch problem {
        case .declined: "Pairing was declined on \(name ?? "the TV"). Nothing was shared."
        case .expired: "The code expired. Choose New code on the TV and try again."
        case .canceled: "Pairing canceled."
        case .closed: "\(name ?? "The TV") isn’t accepting new phones right now. On the TV, open Pair a phone."
        case .tooManyTries: "Too many wrong codes. Choose New code on the TV and start again."
        case .tooManyDevices:
            "\(name ?? "The TV") has as many phones as it can take. Remove one on the TV, then try again."
        case .unsupportedVersion:
            "This TV and this app speak different versions of Couchloom Cast. Update the older one."
        case .unreachable: "Couldn’t reach the TV. Check that both are on the same Wi-Fi, or enter the TV’s address."
        case .localNetworkDenied: TVWords.localNetwork
        case .failed: "Something went wrong and nothing was paired. Choose New code on the TV and try again."
        case .notSaved: "This device couldn’t keep the pairing. Choose New code on the TV and try again."
        case .identityMismatch(let host):
            "The device at \(host) didn’t prove it is \(name ?? "your TV"). Nothing was sent. Scan the code on the TV again or check you’re on the right network."
        }
    }
}
