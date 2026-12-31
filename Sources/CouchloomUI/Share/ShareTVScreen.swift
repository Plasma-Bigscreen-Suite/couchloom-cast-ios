import CouchloomCore
import CouchloomFeatures
import SwiftUI

/// Where shared links go (P27).
struct ShareTVScreen: View {
    private let context: FeatureContext
    @State private var settings: ShareSettings

    init(context: FeatureContext) {
        self.context = context
        _settings = State(initialValue: ShareSettings(context))
    }

    var body: some View {
        List {
            Section {
                InfoNote("Links you share go straight to this TV when there’s nothing to choose.")
                choice(nil, "Ask each time", "Open the preview to pick a TV", "questionmark.circle")
                ForEach(context.roster.tvs) { tv in
                    choice(
                        tv.id, tv.name, tv.needsPairing ? "Needs pairing again" : "Paired", "tv",
                        isCaution: tv.needsPairing)
                }
            }
        }
        .navigationTitle("Default TV for sharing")
        .task { await settings.load() }
    }

    private func choice(
        _ id: String?, _ title: String, _ subtitle: String, _ icon: String, isCaution: Bool = false
    ) -> some View {
        let isChosen = settings.defaultID == id
        return Button {
            Task { await settings.setDefault(id) }
        } label: {
            HStack {
                RowLabel(title: title, subtitle: subtitle, icon: icon, isCaution: isCaution)
                Spacer()
                if isChosen { Image(systemName: "checkmark").foregroundStyle(.loom).accessibilityHidden(true) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
    }
}
