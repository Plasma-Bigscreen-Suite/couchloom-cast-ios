import SwiftUI

/// A button as wide as its place, at least 52 points high. The first action of a screen is `.primary`.
struct WideButton: View {
    enum Kind { case primary, secondary }

    let title: String
    var icon: String?
    var kind = Kind.primary
    let action: () -> Void

    init(_ title: String, icon: String? = nil, kind: Kind = .primary, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.kind = kind
        self.action = action
    }

    var body: some View { Button(action: action) { label }.buttonStyle(WideButtonStyle(kind: kind)) }

    @ViewBuilder private var label: some View {
        if let icon { Label(title, systemImage: icon) } else { Text(title) }
    }
}

private struct WideButtonStyle: ButtonStyle {
    let kind: WideButton.Kind
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .multilineTextAlignment(.center)
            .foregroundStyle(kind == .primary ? AnyShapeStyle(.onLoom) : AnyShapeStyle(.primary))
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(
                kind == .primary ? AnyShapeStyle(.loom) : AnyShapeStyle(.raised), in: .rect(cornerRadius: 14)
            )
            .contentShape(.rect(cornerRadius: 14))
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
    }
}

/// A round button with a picture, at least 44 points. The label is for VoiceOver.
struct RoundButton: View {
    let icon: String
    let label: String
    var isPrimary = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(isPrimary ? AnyShapeStyle(.onLoom) : AnyShapeStyle(.primary))
                .frame(minWidth: 50, minHeight: 50)
                .background(isPrimary ? AnyShapeStyle(.loom) : AnyShapeStyle(.raised), in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
