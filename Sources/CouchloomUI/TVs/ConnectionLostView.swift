import CouchloomFeatures
import SwiftUI

/// The TV does not answer (P22). With `cast` it also says what did not get through; it goes away by itself
/// once the TV is back.
struct ConnectionLostView: View {
    let model: AppModel
    let cast: PendingCast?
    @Environment(\.openURL) private var openURL

    var body: some View {
        let status = model.context?.tv.status ?? .notConnected
        let denied = model.nearby.state == .denied
        ActionScreen {
            Message(
                icon: "wifi.slash", isCaution: true, title: "\(model.roster.current?.name ?? "Your TV") is offline",
                text: TVWords.lost(status, localNetworkDenied: denied))
            if let cast {
                RowLabel(title: cast.title, subtitle: cast.state, icon: "clock")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(.raised, in: .rect(cornerRadius: 18))
                InfoNote("Reconnect to review your cast. We’ll wait for you to press Play.")
            }
        } actions: {
            if denied { WideButton("Open Settings", icon: "gear") { openURL(.appSettings) } }
            WideButton(
                status == .connecting ? "Checking…" : "Try again", icon: "arrow.clockwise",
                kind: denied ? .secondary : .primary
            ) { model.context?.tv.retry() }
            .disabled(status == .connecting)
            WideButton("Choose another TV", icon: "tv", kind: .secondary) { model.navigator.sheet = .chooseTV }
        }
        .navigationTitle("Connection lost")
        .toolbar { CloseButton { model.navigator.sheet = nil } }
    }
}

extension URL {
    /// The app's own page in Settings: the value of `UIApplication.openSettingsURLString`.
    static let appSettings = URL(string: "app-settings:")!
}
