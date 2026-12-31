import CouchloomFeatures
import CouchloomProtocol
import SwiftUI

/// Paste or type a link; what the TV would do with it comes next.
struct SendLinkScreen: View {
    private let context: FeatureContext
    @State private var model: SendLinkModel
    @FocusState private var isTyping: Bool

    init(context: FeatureContext) {
        self.context = context
        _model = State(initialValue: SendLinkModel(context))
    }

    var body: some View {
        ActionScreen {
            VStack(alignment: .leading, spacing: 20) {
                CurrentTV(context: context)
                Text("Paste a video, song, movie or public stream. You’ll see where it will open before you cast.")
                    .foregroundStyle(.secondary)
                field
                InfoNote("Previewing never starts playback. Private pages may need a sign-in on the TV.")
            }
        } actions: {
            WideButton("Preview on phone", icon: "arrow.forward", action: preview).disabled(model.isEmpty)
            // The system's button: iOS asks nobody and the app sees the clipboard only after the tap.
            PasteButton(payloadType: PastedText.self, onPaste: model.paste).buttonBorderShape(.capsule)
        }
        .navigationTitle("Send a link")
        .sheet(item: $model.choices) { ChooseLinkView(choice: $0, pick: model.open) { model.choices = nil } }
    }

    /// The keyboard goes first: it would come back with the screen and lie over the buttons.
    private func preview() {
        isTyping = false
        model.preview()
    }

    private var field: some View {
        HStack {
            TextField("Link", text: $model.text, prompt: Text("https://"))
                // With a prompt the field has no name of its own.
                .accessibilityLabel("Link")
                .addressKeyboard()
                .autocorrectionDisabled()
                .submitLabel(.go)
                .focused($isTyping)
                .onSubmit(preview)
                .frame(minHeight: 44)
            if !model.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { model.text = "" }
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 44, minHeight: 44)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .background(.raised, in: .rect(cornerRadius: 14))
    }
}

/// What the clipboard has: a link, or a text with one in it.
struct PastedText: Transferable {
    let text: String

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation { (url: URL) in PastedText(text: url.absoluteString) }
        ProxyRepresentation { (text: String) in PastedText(text: text) }
    }
}

extension SendLinkModel {
    func paste(_ all: [PastedText]) {
        if all.isEmpty { return }
        text = String(all.map(\.text).joined(separator: "\n"))
        preview()
    }
}

/// Several links in one text: the person picks one.
struct ChooseLinkView: View {
    let choice: LinkChoice
    let pick: (SharedLink) -> Void
    let close: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(choice.links, id: \.self) { link in
                        Button {
                            pick(link)
                        } label: {
                            RowLabel(title: link.url, icon: "link")
                        }
                    }
                } header: {
                    Text("The shared text has \(choice.links.count) links.").textCase(nil)
                }
            }
            .navigationTitle("Choose a link")
            .toolbarTitleDisplayMode(.inline)
            .toolbar { CloseButton(action: close) }
        }
    }
}
