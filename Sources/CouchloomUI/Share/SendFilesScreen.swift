import CouchloomFeatures
import SwiftUI

/// Sends the files one after another (P15). A transfer ends when the screen is left for good.
struct SendFilesScreen: View {
    @State private var model: SendFilesModel

    init(context: FeatureContext, files: [PickedFile]) {
        _model = State(initialValue: SendFilesModel(context, offers: files.map { FileOffer($0) }))
    }

    var body: some View { SendFilesView(model: model).onAppear { model.start() } }
}

/// The same in the app and in the share sheet, where `done` closes the sheet.
struct SendFilesView: View {
    let model: SendFilesModel
    var done: (() -> Void)?

    var body: some View {
        let tv = model.context.tv
        ActionScreen {
            TVSelector(name: tv.tv.name, status: TVWords.status(tv.status), isConnected: tv.status == .connected) {
                model.context.navigator.sheet = .chooseTV
            }
            Message(icon: icon, isCaution: isCaution, title: model.name, text: model.about)
            progress
            if model.count > 1 {
                Text("\(model.index + 1) of \(model.count) shared items").font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            InfoNote("The TV keeps a temporary copy for playback. Nothing is saved to Immich.")
        } actions: {
            actions
        }
        .navigationTitle("Send a file")
        .onChange(of: SendFilesWords.label(model.stage)) { _, label in
            AccessibilityNotification.Announcement(label).post()
        }
    }

    @ViewBuilder private var progress: some View {
        let label = SendFilesWords.label(model.stage)
        switch model.stage {
        case .sending(let share):
            ProgressView(value: share) {
                Text(label)
            } currentValueLabel: {
                Text(SendFilesWords.percent(share)).monospacedDigit()
            }
        case .preparing, .checking: ProgressView { Text(label) }
        case .ready, .canceled: Text(label).font(.headline)
        case .failed(let why):
            VStack(spacing: 6) {
                Text(label).font(.headline)
                Text(why)
            }
            .multilineTextAlignment(.center)
        }
    }

    @ViewBuilder private var actions: some View {
        switch model.stage {
        case .preparing, .sending, .checking:
            WideButton("Cancel transfer", kind: .secondary) { Task { await model.cancel() } }
        case .failed, .canceled:
            WideButton("Try again", icon: "arrow.clockwise") { model.again() }
            next(kind: .secondary)
            WideButton("Close", kind: .secondary, action: leave)
        case .ready:
            next(kind: .primary)
            WideButton("Review on phone", kind: model.hasNext ? .secondary : .primary) { model.review() }
            WideButton("Done", kind: .secondary, action: leave)
        }
    }

    @ViewBuilder private func next(kind: WideButton.Kind) -> some View {
        if model.hasNext {
            WideButton("Send the next of \(model.count) shared items", kind: kind) { model.next() }
        }
    }

    private func leave() { if let done { done() } else { model.context.navigator.back() } }

    private var isCaution: Bool { if case .failed = model.stage { true } else { false } }

    private var icon: String {
        switch model.stage {
        case .preparing, .sending, .checking: "arrow.up.doc"
        case .ready: "checkmark"
        case .failed: "exclamationmark.triangle"
        case .canceled: "xmark"
        }
    }
}
