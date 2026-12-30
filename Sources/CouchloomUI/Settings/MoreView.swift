import CouchloomFeatures
import SwiftUI

/// More (P21): the TVs, what else the app does, and its settings. The sections of sharing and of the
/// assistant belong to those features.
struct MoreView: View {
    let model: AppModel
    let context: FeatureContext
    @Environment(\.openURL) private var openURL

    var body: some View {
        List {
            Section {
                link(.yourTVs, "Your TVs", tvs, "tv")
                link(.history, "Cast history", nil, "clock.arrow.circlepath")
                link(.mirror, "Mirror screen", nil, "rectangle.on.rectangle")
            }
            Section("Privacy & controls") {
                Toggle(
                    isOn: Binding {
                        context.tv.isPrivate
                    } set: { on in
                        Task { await setPrivate(on) }
                    }
                ) {
                    RowLabel(title: "Private session", subtitle: "Keep new casts out of history", icon: "eye.slash")
                }
                .disabled(context.tv.status != .connected)
                Toggle(
                    isOn: Binding {
                        model.nearby.isEnabled
                    } set: { on in
                        Task { await model.nearby.setEnabled(on) }
                    }
                ) {
                    RowLabel(
                        title: "Nearby discovery", subtitle: "Find TVs on this network",
                        icon: "dot.radiowaves.left.and.right")
                }
            }
            SharingSettings(context: context)
            AssistantSettings(context: context)
            Section("Help") { link(.help, "Phone setup & shortcuts", nil, "book") }
        }
        .navigationTitle("More")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("App permissions in Settings", systemImage: "gear") { openURL(.appSettings) }
            }
        }
    }

    /// "Living Room TV and 1 more".
    private var tvs: String {
        let others = model.roster.tvs.count - 1
        return context.tv.tv.name + (others > 0 ? " and \(others) more" : "")
    }

    private func link(_ destination: AppDestination, _ title: String, _ subtitle: String?, _ icon: String) -> some View
    {
        NavigationLink(value: destination) { RowLabel(title: title, subtitle: subtitle, icon: icon) }
    }

    private func setPrivate(_ on: Bool) async {
        do { try await context.tv.setPrivate(on) } catch { model.navigator.say(error.sentence) }
    }
}
