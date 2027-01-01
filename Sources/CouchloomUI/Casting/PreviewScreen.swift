import CouchloomClient
import CouchloomFeatures
import CouchloomProtocol
import SwiftUI

/// What will happen, before anything is sent (P08), and then how far the TV has got with it.
struct PreviewScreen: View {
    private let context: FeatureContext
    @State private var model: PreviewModel

    init(context: FeatureContext, request: PreviewRequest) {
        self.context = context
        _model = State(initialValue: .of(request, in: context))
    }

    var body: some View {
        content
            .onAppear(perform: model.check)
            .onChange(of: model.isLost, model.showConnectionLost)
    }

    @ViewBuilder private var content: some View {
        switch model.step {
        case .checking: Waiting(text: "Checking where this will open…").navigationTitle("Preview")
        case .offline:
            PreviewProblem(text: "Couldn’t reach \(tv).", icon: "wifi.slash", tv: tv, retry: model.checkAgain)
        case .blocked(let reason):
            PreviewProblem(text: reason ?? "This link can’t be cast.", icon: "exclamationmark.triangle", tv: tv)
        case .choices(let problem): PreviewChoices(context: context, model: model, problem: problem)
        case .ready(let candidate): CandidateView(context: context, model: model, candidate: candidate)
        case .cast(let command): CastStatusView(context: context, model: model, command: command)
        }
    }

    private var tv: String { context.tv.tv.name }
}

/// It cannot be cast, and nothing was.
struct PreviewProblem: View {
    let text: String
    let icon: String
    let tv: String
    var retry: (() -> Void)?

    var body: some View {
        ActionScreen {
            Message(
                icon: icon, isCaution: true, title: text,
                text: "Nothing was sent. What’s playing on \(tv) keeps playing.")
        } actions: {
            if let retry { WideButton("Try again", icon: "arrow.clockwise", action: retry) }
        }
        .navigationTitle("Preview")
    }
}

/// The TV's problem with what it can open instead (P26): nothing happens until the person picks one.
struct PreviewChoices: View {
    let context: FeatureContext
    let model: PreviewModel
    let problem: String

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                StatusPanel(
                    title: problem, text: "Nothing was sent. Choose what to open on \(context.tv.tv.name).",
                    isCaution: true)
                Text("Choose one").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                ForEach(Array(model.candidates.enumerated()), id: \.offset) { index, candidate in
                    ChoiceCard(context: context, candidate: candidate) { model.choose(index) }
                }
            }
            .padding(20)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Preview")
    }
}

/// One of several things the TV can open: what it is and where it opens.
struct ChoiceCard: View {
    let context: FeatureContext
    let candidate: Candidate
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    ArtworkRow(
                        context: context, title: PreviewWords.label(candidate.media),
                        subtitle: PlaybackWords.line(
                            candidate.media.isSearch ? nil : candidate.media.subtitle,
                            PreviewWords.source(candidate.media, player?.name)),
                        artwork: candidate.media.artwork)
                    Image(systemName: "chevron.forward").foregroundStyle(.loom)
                }
                if let note = candidate.notes.first ?? player.map({ "Opens in \($0.name)" }) {
                    Divider()
                    InfoNote(note, icon: player?.verified == false ? "globe" : "play.tv")
                }
            }
            .padding(16)
            .background(.raised, in: .rect(cornerRadius: 18))
            .contentShape(.rect(cornerRadius: 18))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Chooses this one")
    }

    private var player: PlayerChoice? { candidate.players.first(where: \.isDefault) ?? candidate.players.first }
}
