import CouchloomFeatures
import SwiftUI

extension View {
    /// The assistant's panel over this screen. Closing it, however that is done, ends what goes on in it.
    func assistantPanel(isOpen: Binding<Bool>, model: AssistantModel) -> some View {
        sheet(isPresented: isOpen) {
            NavigationStack { AssistantPanel(model: model) { isOpen.wrappedValue = false } }
                .presentationDetents([.medium, .large])
                .onDisappear { AssistantPanel.end(model) }
        }
        // One of the app's own sheets, such as the news that the TV removed this device, comes first.
        .onChange(of: model.context.navigator.sheet) { if $1 != nil { isOpen.wrappedValue = false } }
    }
}

/// What the microphone and the assistant are doing, the question, the answer, and the way to cancel, type or
/// answer (V01 to V18). It shows only what this device measured or the TV said.
struct AssistantPanel: View {
    let model: AssistantModel
    let close: () -> Void
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    /// Says so when the request may still be carried out.
    static func end(_ model: AssistantModel) {
        if model.close() { model.context.navigator.say(VoiceWords.canceledLate) }
    }

    private func finish() {
        Self.end(model)
        close()
    }

    var body: some View {
        let words = VoiceWords.panel(model, device: ThisDevice.name)
        ActionScreen {
            VStack(alignment: .leading, spacing: 16) {
                PanelHeading(model: model, text: words.heading, isCaution: isCaution)
                if let note = words.note { Text(note).foregroundStyle(.secondary) }
                if model.step == .turn {
                    if model.state.isRecording { LevelMeter(levels: model.levels) }
                    Exchange(model: model)
                }
                if model.step == .typing { RequestField(model: model) }
                if model.canChooseDestination, !model.isActive, [.turn, .typing].contains(model.step) {
                    DestinationToggle(model: model)
                        .padding(14)
                        .background(.raised, in: .rect(cornerRadius: 18))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } actions: {
            actions
        }
        .navigationTitle("Assistant")
        .toolbarTitleDisplayMode(.inline)
        // During a request Cancel, below, is the way out.
        .toolbar { if !model.isActive { CloseButton(action: finish) } }
        .onChange(of: words.heading) {
            // Not while the microphone is on: it would hear VoiceOver.
            if !model.state.isRecording { AccessibilityNotification.Announcement(words.heading).post() }
        }
        .onChange(of: scenePhase, initial: true) {
            if scenePhase == .background { model.leaveForeground() }
            if scenePhase == .active { Task { await model.refreshMicrophone() } }
        }
    }

    private var isCaution: Bool {
        switch model.step {
        case .blocked: true
        case .permission(let isDenied): isDenied
        case .turn: model.problem != nil
        case .typing, .optIn: false
        }
    }

    @ViewBuilder private var actions: some View {
        switch model.step {
        case .blocked: WideButton("Close", action: finish)
        case .typing:
            WideButton("Send", icon: "paperplane") { model.send() }.disabled(!model.canSend)
            if model.canSpeak { WideButton("Speak instead", icon: "mic", kind: .secondary) { model.speak() } }
        case .optIn:
            WideButton("Use the microphone", icon: "mic") { Task { await model.setMicrophone(true) } }
            typeInstead
        case .permission(let isDenied):
            if isDenied {
                WideButton("Open Settings", icon: "gear") { openURL(.appSettings) }
            } else {
                WideButton("Allow the microphone", icon: "mic") { Task { await model.allowMicrophone() } }
            }
            typeInstead
        case .turn: TurnActions(model: model, finish: finish)
        }
    }

    @ViewBuilder private var typeInstead: some View {
        if model.canType { WideButton("Type instead", icon: "keyboard", kind: .secondary) { model.type() } }
    }
}

/// What is going on, and between whom.
private struct PanelHeading: View {
    let model: AssistantModel
    let text: String
    let isCaution: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Image(systemName: isCaution ? "exclamationmark.triangle" : model.state.isRecording ? "mic.fill" : "tv")
                .font(.title3)
                .foregroundStyle(isCaution ? .caution : .loom)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(text).font(.title2.bold())
                Text(source).font(.subheadline).foregroundStyle(.secondary)
                if model.isActive {
                    Text(model.destination == .tv ? "Answer on the TV" : "Answer on this phone only")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var source: String {
        let tv = model.context.tv.tv.name
        guard model.isActive || model.isAnswered else { return tv }
        return tv + (model.typed == nil ? " · This phone’s microphone" : " · Typed")
    }
}

/// The question as it was heard or typed, and the answer as text.
private struct Exchange: View {
    let model: AssistantModel

    var body: some View {
        let isFinal = model.typed != nil || model.state.transcriptIsFinal
        if let question = model.typed ?? model.state.transcript, !question.isEmpty {
            part(isFinal ? "You asked" : "Hearing", question)
        }
        if let answer = model.state.response, !answer.isEmpty {
            part("Assistant", answer, isAnswer: true)
        } else if model.isAnswered {
            part("Assistant", VoiceWords.nothingSaid, isAnswer: true)
        }
    }

    private func part(_ who: String, _ text: String, isAnswer: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(who).font(.caption.weight(.semibold)).foregroundStyle(
                isAnswer ? AnyShapeStyle(.loom) : AnyShapeStyle(.secondary))
            Text(text).font(isAnswer ? .title3.weight(.semibold) : .body)
        }
        .accessibilityElement(children: .combine)
        .onAppear { if isAnswer { AccessibilityNotification.Announcement(text).post() } }
    }
}

private struct RequestField: View {
    let model: AssistantModel
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField(
                "Your request",
                text: Binding {
                    model.draft
                } set: {
                    model.edit($0)
                }, axis: .vertical
            )
            .lineLimit(1...4)
            .submitLabel(.send)
            .focused($isFocused)
            .accessibilityLabel("Your request")
            .padding(14)
            .background(.raised, in: .rect(cornerRadius: 14))
            Text("\(model.draftLength) of \(model.textLimit) characters")
                .font(.footnote)
                .foregroundStyle(
                    model.draftLength > model.textLimit ? AnyShapeStyle(.caution) : AnyShapeStyle(.secondary))
        }
        .onAppear { isFocused = true }
    }
}

/// How loud the microphone hears you: one bar for every measurement, the newest on the right. One line without
/// motion.
struct LevelMeter: View {
    let levels: [Double]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if reduceMotion { ProgressView(value: levels.last ?? 0) } else { bars }
        }
        .frame(maxWidth: .infinity, minHeight: 48)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Microphone on")
    }

    private var bars: some View {
        HStack(spacing: 4) {
            ForEach(levels.indices, id: \.self) { index in
                Capsule().fill(.loom).frame(maxWidth: 5).frame(height: 4 + 44 * levels[index])
            }
        }
    }
}

/// The button to speak with, and what else there is to do. The button keeps its place for the whole request, so
/// a finger can hold it.
private struct TurnActions: View {
    let model: AssistantModel
    let finish: () -> Void

    var body: some View {
        if model.isLive || model.isSpeaking {
            HStack {
                RoundButton(icon: "keyboard", label: "Type instead") { model.type() }
                    .shown(model.canType && !model.isActive)
                Spacer()
                talk
                Spacer()
                RoundButton(icon: "xmark", label: "Cancel", action: finish).shown(model.isActive)
            }
        } else if model.isActive {
            WideButton("Cancel", icon: "xmark", kind: .secondary, action: finish)
        } else if model.block == nil, model.canType {
            WideButton(model.canAnswer ? "Type your answer" : "Type a request", icon: "keyboard") { model.type() }
        } else {
            WideButton("Close", action: finish)
        }
        if model.isAnswered {
            WideButton("Start a new conversation", kind: .secondary) { model.startNewConversation() }
        }
    }

    private var talk: some View {
        Image(systemName: model.isSpeaking ? "paperplane.fill" : "mic.fill")
            .font(.title)
            .foregroundStyle(.onLoom)
            .frame(width: 76, height: 76)
            .background(.loom, in: .circle)
            .opacity(canPress ? 1 : 0.4)
            .modifier(
                PressToTalk(label: label, down: model.press, up: model.release, lost: model.losePress)
            )
            .disabled(!canPress)
    }

    private var canPress: Bool { !model.isActive || model.isSpeaking }

    private var label: String {
        if model.isSpeaking { return "Send what you said" }
        if model.canAnswer { return "Tap to answer" }
        return model.state.phase == .idle || model.isActive ? "Speak" : "Ask again"
    }
}

extension View {
    /// Keeps its place while it is not shown.
    fileprivate func shown(_ isShown: Bool) -> some View {
        opacity(isShown ? 1 : 0).disabled(!isShown).accessibilityHidden(!isShown)
    }
}
