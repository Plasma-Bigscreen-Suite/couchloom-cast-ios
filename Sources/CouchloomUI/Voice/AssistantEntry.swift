import CouchloomFeatures
import SwiftUI

/// The way to the TV's assistant on another feature's screen; nothing when the TV has none.
///
/// Once the microphone is allowed, a press speaks at once and the panel opens over it. Until then, or when the
/// assistant cannot be used, a tap opens the panel, which explains.
struct AssistantEntry: View {
    enum Place {
        /// A tile among those of "Send to TV".
        case home
        /// The microphone button of the remote.
        case remote
    }

    let context: FeatureContext
    let place: Place
    @State private var isOpen = false

    init(context: FeatureContext, place: Place) {
        self.context = context
        self.place = place
    }

    var body: some View {
        let model = AssistantModel.of(context)
        if model.isOffered {
            let words = VoiceWords.button(model)
            face(isTyping: model.block == nil && !model.canSpeak, isDimmed: model.block != nil)
                .modifier(
                    PressToTalk(
                        label: words.label, value: words.value, down: { press(model) },
                        up: { release(model, after: $0) },
                        lost: model.losePress)
                )
                .assistantPanel(isOpen: $isOpen, model: model)
        }
    }

    private func press(_ model: AssistantModel) {
        guard model.isLive else { return }
        isOpen = true
        model.press()
    }

    private func release(_ model: AssistantModel, after held: Duration?) {
        if isOpen { return model.release(after: held) }
        model.open()
        isOpen = true
    }

    @ViewBuilder private func face(isTyping: Bool, isDimmed: Bool) -> some View {
        let icon = Image(systemName: isTyping ? "keyboard" : "mic")
            .font(.title2)
            .foregroundStyle(isDimmed ? AnyShapeStyle(.secondary) : AnyShapeStyle(.loom))
        switch place {
        case .home:
            VStack(spacing: 8) {
                icon
                Text("Ask").font(.headline).foregroundStyle(isDimmed ? .secondary : .primary)
            }
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, minHeight: 88)
            .background(.raised, in: .rect(cornerRadius: 18))
        case .remote:
            icon
                .frame(width: 66, height: 66)
                .background(.loomTint.opacity(isDimmed ? 0.5 : 1), in: .rect(cornerRadius: 16))
        }
    }
}

/// The assistant's section in More; nothing when the TV has none. The microphone can always be turned off, so
/// the section stays while it is on.
struct AssistantSettings: View {
    let context: FeatureContext
    @State private var isOpen = false
    @Environment(\.openURL) private var openURL

    init(context: FeatureContext) { self.context = context }

    var body: some View {
        let model = AssistantModel.of(context)
        if model.isOffered || model.usesMicrophone {
            Section {
                if model.isOffered { entry(model) }
                microphone(model)
                if model.canChooseDestination { DestinationToggle(model: model) }
            } header: {
                Text("Assistant")
            } footer: {
                Text(VoiceWords.whereAnswersGo)
            }
        }
    }

    @ViewBuilder private func entry(_ model: AssistantModel) -> some View {
        let block = model.block.map { VoiceWords.block($0, tv: context.tv.tv.name) }
        Button {
            model.open()
            isOpen = true
        } label: {
            RowLabel(
                title: block?.heading ?? VoiceWords.button(model).label,
                subtitle: block?.note ?? "Ask with your voice or type",
                icon: block != nil ? "exclamationmark.triangle" : model.canSpeak ? "mic" : "keyboard",
                isCaution: block != nil
            )
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .assistantPanel(isOpen: $isOpen, model: model)
    }

    @ViewBuilder private func microphone(_ model: AssistantModel) -> some View {
        Toggle(
            isOn: Binding {
                model.usesMicrophone
            } set: { on in
                Task { await model.setMicrophone(on) }
            }
        ) {
            RowLabel(
                title: VoiceWords.microphoneSwitch(ThisDevice.name),
                subtitle: model.usesMicrophone ? VoiceWords.microphoneInUse : "Off: requests can only be typed",
                icon: "waveform")
        }
        if model.isMicrophoneDenied {
            Button {
                openURL(.appSettings)
            } label: {
                RowLabel(
                    title: "Microphone not allowed", subtitle: "Tap to allow it in Settings", icon: "mic.slash",
                    isCaution: true
                )
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }
}

/// Where the TV gives the answer; the panel shows it as text either way.
struct DestinationToggle: View {
    let model: AssistantModel

    var body: some View {
        Toggle(
            isOn: Binding {
                model.destination == .tv
            } set: { on in
                Task { await model.setDestination(on ? .tv : .silent) }
            }
        ) {
            RowLabel(
                title: "Answer on the TV",
                subtitle: VoiceWords.destination(model.destination, tv: model.context.tv.tv.name), icon: "tv")
        }
    }
}
