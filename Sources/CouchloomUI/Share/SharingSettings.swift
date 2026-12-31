import CouchloomFeatures
import SwiftUI

/// The Sharing section in More: quick share and the default TV.
struct SharingSettings: View {
    @State private var settings: ShareSettings

    init(context: FeatureContext) { _settings = State(initialValue: ShareSettings(context)) }

    var body: some View {
        Section("Sharing") {
            Toggle(
                isOn: Binding {
                    settings.isQuick
                } set: { on in
                    Task { await settings.setQuick(on) }
                }
            ) {
                RowLabel(
                    title: "Quick share",
                    subtitle: "Send shared links straight to the TV when there’s nothing to choose", icon: "bolt")
            }
            if settings.offersDefault {
                NavigationLink(value: AppDestination.shareTV) {
                    RowLabel(
                        title: "Default TV for sharing", subtitle: settings.summary, icon: "square.and.arrow.up")
                }
            }
        }
        // Also when it comes back from choosing the TV.
        .onAppear { Task { await settings.load() } }
    }
}
