import CouchloomFeatures
import CouchloomProtocol

/// What the mirroring screen says. The reasons are in the TV app's words.
enum MirrorWords {
    static let network =
        "Both have to be on the same network. AirPlay doesn’t reach another network, even where this app does."
    static let ending =
        "Pressing Home on the TV ends mirroring. To go on, start it again from Control Center."
    static let wake = "Turn the TV on first: mirroring doesn’t wake it."

    static func steps(_ name: String, device: String) -> [String] {
        [
            device == "iPad"
                ? "Open Control Center: swipe down from the top right corner."
                : "Open Control Center: swipe down from the top right corner, or up from the bottom on an iPhone with a Home button.",
            "Tap Screen Mirroring.",
            "Choose \(name).",
        ]
    }

    /// Who may use it, when that needs something of the person.
    static func access(_ access: AirPlayAccess?) -> String? {
        switch access {
        case .pin?: "The first time, enter the PIN the TV shows."
        case .password?: "Then enter the TV’s AirPlay password."
        default: nil
        }
    }

    static func title(_ standing: MirrorModel.Standing) -> String {
        switch standing {
        case .unknown: "AirPlay: not known"
        case .notInstalled: "AirPlay isn’t installed"
        case .off: "AirPlay is off"
        case .starting: "AirPlay is starting…"
        case .problem: "AirPlay isn’t working"
        case .ready: "AirPlay is on"
        case .inUse: "AirPlay is in use"
        }
    }

    static func detail(_ standing: MirrorModel.Standing, tv: String) -> String {
        switch standing {
        case .unknown: "There is no connection to \(tv) to ask."
        case .notInstalled: "AirPlay needs the uxplay package, which isn’t on \(tv)."
        case .off: "Turn it on at \(tv), in Couchloom Cast’s Receiver settings."
        case .starting: "It is ready in a moment."
        case .ready: "\(tv) is ready to show your screen."
        case .inUse: "A device is connected to \(tv) now."
        case .problem(let reason): problem(reason, tv)
        }
    }

    private static func problem(_ reason: AirPlayReason?, _ tv: String) -> String {
        switch reason {
        case .codecs?: "\(tv) lacks the video or sound decoders AirPlay needs."
        case .passwordMissing?: "Set a password in Receiver settings on \(tv) to start AirPlay."
        case .accessUnsupported?: "The uxplay on \(tv) is too old for this kind of access."
        case .portInUse?: "Another program on \(tv) uses AirPlay’s network ports."
        case .noMDNS?: "Phones can’t find \(tv): its Avahi service isn’t running."
        case .stopped?: "AirPlay stopped and is being started again."
        case .notAnswering?: "AirPlay stopped answering and is being started again."
        case .failing?: "AirPlay keeps stopping. \(tv) tries again every few minutes."
        default: "\(tv) can’t be reached with AirPlay right now. Check that it is on the same network."
        }
    }

    static func session(_ session: MirrorModel.Session) -> String {
        let sender = session.sender ?? "A device"
        return session.isVideo ? "\(sender) is playing a video" : "\(sender) is mirroring"
    }
}
