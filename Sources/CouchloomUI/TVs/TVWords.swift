import CouchloomFeatures

/// How the app speaks about a TV, in the Android app's words.
enum TVWords {
    /// One or two words beside the TV's name.
    static func status(_ status: TVStatus) -> String {
        switch status {
        case .notConnected: "Not connected"
        case .connecting: "Connecting…"
        case .connected: "Connected"
        case .offline: "Offline"
        case .identityChanged: "Identity changed"
        case .removed: "Removed this phone"
        }
    }

    /// The line under a TV in a list.
    static func line(_ row: TVRow) -> String {
        switch row.standing {
        case .current(.connected): row.isPreferred ? "Connected · Preferred TV" : "Connected"
        case .current(let status): self.status(status)
        case .identityChanged: "Identity changed · pair again"
        case .removed: "Removed this phone"
        case .nearby: "Online"
        case .paired: row.isPreferred ? "Preferred TV" : "Paired"
        }
    }

    /// The strip over the screens while something is wrong with the TV; nil while nothing is.
    static func banner(_ status: TVStatus, isLost: Bool, name: String) -> String? {
        switch status {
        case .identityChanged: "TV identity changed"
        case .removed: "Removed from TV"
        case .connected: nil
        case .offline, .connecting, .notConnected: isLost ? "\(name) is offline" : nil
        }
    }

    static func trustTitle(removed: Bool) -> String { removed ? "Removed from TV" : "TV identity changed" }

    static func trust(_ name: String, removed: Bool) -> String {
        removed
            ? "\(name) removed this phone. Nothing more will be sent until you pair again and someone at the TV approves."
            : "\(name) answered with a different identity than the one you approved. This can happen after a reinstall or key rotation, or if another device is pretending to be your TV. Nothing was sent. Pair again and check the code on the TV."
    }

    static func lost(_ status: TVStatus, localNetworkDenied: Bool) -> String {
        if localNetworkDenied { return localNetwork }
        return switch status {
        case .offline(.unsupportedVersion):
            "This TV and this app speak different versions of Couchloom Cast. Update the older one."
        case .offline(.refused): "Your TV answered, but can’t be used right now. Try again in a moment."
        default: "Check that your TV is on and connected to the same Wi-Fi network as this phone."
        }
    }

    /// Without the local network nothing works, neither finding a TV nor its address.
    static let localNetwork =
        "iOS isn’t letting Couchloom Cast use your local network, so it can’t find or reach your TV. In Settings, turn on Local Network for Couchloom Cast."
}
