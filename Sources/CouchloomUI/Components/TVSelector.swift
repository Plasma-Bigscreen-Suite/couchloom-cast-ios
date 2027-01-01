import SwiftUI

/// Which TV this is about and how it stands; a tap chooses another one.
struct TVSelector: View {
    let name: String
    /// Such as "Connected": `TVWords.status`.
    let status: String
    let isConnected: Bool
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                // Beside words this large the picture would leave no room for a whole word.
                let layout =
                    textSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 14))
                layout {
                    Image(systemName: "tv").font(.title3).foregroundStyle(.loom)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name).font(.headline)
                        Text(status).font(.subheadline).foregroundStyle(isConnected ? .loom : .caution)
                    }
                }
                Spacer()
                Image(systemName: "chevron.down").foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(minHeight: 66)
            .background(isConnected ? .loomTint : .raised, in: .rect(cornerRadius: 16))
            .contentShape(.rect(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(name)
        .accessibilityValue(status)
        .accessibilityHint("Choose a TV")
    }
}
