import CouchloomFeatures
import CouchloomProtocol
import SwiftUI

/// The Remote section (P09): the TV's keys, and the controls of what is on it.
struct RemoteScreen: View {
    private let context: FeatureContext
    @State private var model: RemoteModel
    @State private var playback: Playback
    @State private var detail: Playback.Detail?

    init(context: FeatureContext) {
        self.context = context
        _model = State(initialValue: RemoteModel(context))
        _playback = State(initialValue: Playback(context))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                HStack(spacing: 10) {
                    CurrentTV(context: context)
                    AssistantEntry(context: context, place: .remote)
                }
                if playback.item != nil { strip }
                if model.isForbidden {
                    InfoNote(
                        "Remote control isn’t allowed for this phone. Someone at the TV can turn it on under Phone permissions.",
                        icon: "exclamationmark.triangle", isCaution: true)
                }
                RemoteKeys(model: model)
                if playback.item != nil {
                    transport
                    VolumeControl(playback: playback)
                }
            }
            .padding(20)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Remote")
        .toolbar { ToolbarItem(placement: .primaryAction) { RemoteMenu(model: model, playback: playback) } }
        .modifier(RemoteQuestions(model: model, name: context.tv.tv.name))
        .sheet(item: $detail) { PlaybackSheet(context: context, playback: playback, detail: $0) }
    }

    /// What is on the TV; a tap opens its own controls, if it has any.
    private var strip: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            Group {
                if let there = playback.detail {
                    Button {
                        detail = there
                    } label: {
                        HStack {
                            title
                            Image(systemName: "chevron.forward").foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                } else {
                    title
                }
            }
            .padding(12)
            .background(.raised, in: .rect(cornerRadius: 18))
            .accessibilityElement(children: .combine)
        }
    }

    private var title: some View {
        ArtworkRow(
            context: context, title: playback.item?.media.title ?? "Private", subtitle: progress,
            artwork: playback.item?.media.artwork)
    }

    private var progress: String? {
        guard let item = playback.item else { return nil }
        guard let position = playback.position, let duration = item.duration else {
            return PlaybackWords.status(item.status)
        }
        return "\(TimeText.of(position)) / \(TimeText.of(duration))"
    }

    private var transport: some View {
        HStack(spacing: 36) {
            if playback.can(.seekBy(0)) {
                RoundButton(icon: "gobackward.10", label: "Back 10 seconds") { playback.send(.seekBy(-10)) }
            }
            if playback.can(playback.toggle) {
                RoundButton(
                    icon: playback.isPlaying ? "pause.fill" : "play.fill",
                    label: playback.isPlaying ? "Pause" : "Play", isPrimary: true
                ) { playback.send(playback.toggle) }
            }
            if playback.can(.seekBy(0)) {
                RoundButton(icon: "goforward.10", label: "Forward 10 seconds") { playback.send(.seekBy(10)) }
            }
        }
        .controlsStayWhole()
    }
}

/// The TV this is about; a tap chooses another one.
struct CurrentTV: View {
    let context: FeatureContext

    var body: some View {
        let tv = context.tv
        TVSelector(name: tv.tv.name, status: TVWords.status(tv.status), isConnected: tv.status == .connected) {
            context.navigator.sheet = .chooseTV
        }
    }
}

/// "More remote options".
struct RemoteMenu: View {
    let model: RemoteModel
    let playback: Playback

    var body: some View {
        Menu {
            if playback.can(.stop) { Button("Stop", systemImage: "stop") { playback.send(.stop) } }
            if playback.can(.next) { Button("Next", systemImage: "forward.end") { playback.send(.next) } }
            if playback.can(.mute) {
                Button(playback.muting == .mute ? "Mute" : "Unmute", systemImage: "speaker.slash") {
                    playback.send(playback.muting)
                }
            }
            if model.isStandby, model.canWake { Button("Turn TV on", systemImage: "power", action: model.power) }
        } label: {
            Label("More remote options", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
        }
    }
}

/// The questions of the remote: what to type, and whether the TV is to be turned off.
struct RemoteQuestions: ViewModifier {
    @Bindable var model: RemoteModel
    let name: String

    func body(content: Content) -> some View {
        content
            .alert("Turn off \(name)?", isPresented: $model.isAskingToTurnOff) {
                Button("Turn off", role: .destructive) { model.setPower(on: false) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Whatever is playing stops. You can turn it on again from here if this phone may wake the TV.")
            }
            .alert(model.fieldName ?? "Type on TV", isPresented: $model.isTyping) {
                TextField("Text", text: $model.text)
                Button("Send", action: model.sendText)
                Button("Cancel", role: .cancel) { model.text = "" }
            }
    }
}

extension View {
    /// Pictures of buttons in a row stop growing before they are larger than the buttons.
    func controlsStayWhole() -> some View { dynamicTypeSize(...DynamicTypeSize.accessibility1) }
}
