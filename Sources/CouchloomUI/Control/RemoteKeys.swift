import CouchloomFeatures
import CouchloomProtocol
import SwiftUI

/// The keys of the remote: a ring with OK in the middle, and four buttons around it. It is the same in
/// every language: right is right on the TV too.
struct RemoteKeys: View {
    let model: RemoteModel

    var body: some View {
        ZStack {
            ring
            VStack {
                HStack {
                    corner("arrow.uturn.backward", "Back", isOn: model.isUsable) { model.press(.back) }
                    Spacer()
                    corner("house", "Home", isOn: model.isUsable) { model.press(.home) }
                }
                Spacer()
                HStack {
                    corner(
                        "keyboard", model.canType ? "Type on TV" : "Typing is available when the TV shows a text field",
                        isOn: model.canType
                    ) { model.isTyping = true }
                    Spacer()
                    corner("power", "TV power", isOn: true, action: model.power)
                }
            }
        }
        .frame(maxWidth: 380)
        .frame(height: 250)
        .controlsStayWhole()
        .environment(\.layoutDirection, .leftToRight)
    }

    private var ring: some View {
        ZStack {
            Circle().fill(.raised)
            key(.up, "chevron.up", "Up").frame(maxHeight: .infinity, alignment: .top)
            key(.left, "chevron.left", "Left").frame(maxWidth: .infinity, alignment: .leading)
            key(.right, "chevron.right", "Right").frame(maxWidth: .infinity, alignment: .trailing)
            key(.down, "chevron.down", "Down").frame(maxHeight: .infinity, alignment: .bottom)
            Button {
                model.press(.ok)
            } label: {
                Text("OK")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.onLoom)
                    .frame(width: 92, height: 92)
                    .background(.loom, in: .circle)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .disabled(!model.isUsable)
        }
        .frame(width: 230, height: 230)
        .opacity(model.isUsable ? 1 : 0.4)
    }

    private func key(_ key: RemoteKey, _ icon: String, _ label: String) -> some View {
        Button {
            model.press(key)
        } label: {
            Image(systemName: icon).font(.title2.weight(.semibold)).frame(width: 66, height: 66).contentShape(.circle)
        }
        .buttonStyle(.plain)
        .disabled(!model.isUsable)
        .accessibilityLabel(label)
    }

    private func corner(
        _ icon: String, _ label: String, isOn: Bool, action: @escaping () -> Void
    ) -> some View {
        RoundButton(icon: icon, label: label, action: action).disabled(!isOn).opacity(isOn ? 1 : 0.4)
    }
}
