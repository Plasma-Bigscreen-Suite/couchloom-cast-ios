import CouchloomFeatures
import CouchloomProtocol
import SwiftUI

/// One thing that can be sent: what it is, where it opens, and the buttons this device may use.
struct CandidateView: View {
    let context: FeatureContext
    @Bindable var model: PreviewModel
    let candidate: Candidate
    @State private var isChoosingPlayer = false

    init(context: FeatureContext, model: PreviewModel, candidate: Candidate) {
        self.context = context
        self.model = model
        self.candidate = candidate
    }

    private var media: Media { candidate.media }
    private var tv: String { context.tv.tv.name }

    var body: some View {
        ActionScreen {
            VStack(alignment: .leading, spacing: 20) {
                // A search rarely has a picture; without one its other matches fit on the screen.
                if !media.isSearch || media.artwork != nil { picture }
                words
                settings
                if let player = model.player, let problem = PreviewWords.problem(player) {
                    InfoNote(problem, icon: "exclamationmark.triangle", isCaution: true)
                }
                ForEach(candidate.notes, id: \.self) { InfoNote($0) }
                if !model.others.isEmpty { others }
            }
        } actions: {
            actions
        }
        .navigationTitle("Preview")
        .sheet(isPresented: $isChoosingPlayer) {
            OpenWithView(context: context, model: model, media: media, players: candidate.players)
        }
    }

    private var picture: some View {
        TVArtwork(context: context, path: media.artwork)
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay(alignment: .bottomTrailing) {
                if media.live {
                    PictureTag(text: "Live").padding(12)
                } else if let duration = media.duration {
                    PictureTag(text: TimeText.of(duration)).padding(12)
                }
            }
            .clipShape(.rect(cornerRadius: 20))
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(PreviewWords.label(media)).font(.title.bold()).accessibilityAddTraits(.isHeader)
            Text(PreviewWords.line(media, model.player?.name)).foregroundStyle(.secondary)
            if let count = model.openMatches {
                Text("\(count) possible matches; the TV will ask which one.")
                    .font(.subheadline)
                    .foregroundStyle(.caution)
            }
        }
    }

    // MARK: Where and how

    private var settings: some View {
        VStack(spacing: 0) {
            Button {
                context.navigator.sheet = .chooseTV
            } label: {
                line("Cast to", tv, "tv", opens: true)
            }
            Divider()
            if candidate.players.count > 1 {
                Button {
                    isChoosingPlayer = true
                } label: {
                    line("Open with", player, "play.tv", opens: true)
                }
            } else {
                line("Open with", player, "play.tv", opens: false)
            }
            if let start = candidate.startTime, !media.live {
                Divider()
                Toggle(isOn: $model.usesStartTime) {
                    RowLabel(
                        title: "Start at \(TimeText.of(start))",
                        subtitle: candidate.startTimeSource == "link" ? "Time included in the link" : "Saved progress",
                        icon: "clock.arrow.circlepath")
                }
                .padding(.vertical, 10)
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .background(.raised, in: .rect(cornerRadius: 18))
    }

    private var player: String { model.player?.name ?? "No compatible player" }

    private func line(_ name: String, _ value: String, _ icon: String, opens: Bool) -> some View {
        HStack {
            Label {
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).font(.subheadline).foregroundStyle(.secondary)
                    Text(value).font(.headline)
                }
            } icon: {
                Image(systemName: icon).foregroundStyle(.loom)
            }
            Spacer()
            if opens { Image(systemName: "chevron.forward").foregroundStyle(.secondary) }
        }
        .multilineTextAlignment(.leading)
        .frame(minHeight: 60)
        .padding(.vertical, 4)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(value)
    }

    @ViewBuilder private var others: some View {
        Text("Or choose another").font(.title3.bold()).accessibilityAddTraits(.isHeader)
        ForEach(model.others, id: \.index) { index, other in
            ChoiceCard(context: context, candidate: other) { model.choose(index) }
        }
    }

    // MARK: Sending it

    @ViewBuilder private var actions: some View {
        if let primary = model.primary {
            if media.isSearch, primary == .playNow {
                WideButton("Open search", icon: "magnifyingglass") { model.send(primary) }
            } else {
                WideButton(primary == .playNow ? "Play now" : "Ask on TV", icon: "play.fill") { model.send(primary) }
            }
        }
        if model.canQueue {
            WideButton(
                "Add to queue", icon: "text.badge.plus", kind: model.primary == nil ? .primary : .secondary
            ) { model.send(.queue) }
        }
        if model.primary == nil, !model.canQueue {
            // Without an app there is nothing to allow.
            InfoNote(
                candidate.players.isEmpty
                    ? "No installed app on \(tv) can open this. Nothing was sent."
                    : "This phone can’t send to \(tv). Someone at the TV can change that under Phone permissions.",
                isCaution: true)
        }
    }
}

/// Which app opens it (P23): this time, or from now on.
struct OpenWithView: View {
    let context: FeatureContext
    let model: PreviewModel
    let media: Media
    let players: [PlayerChoice]
    @Environment(\.dismiss) private var dismiss
    @State private var selected: PlayerChoice?
    @State private var remembers: Bool

    init(context: FeatureContext, model: PreviewModel, media: Media, players: [PlayerChoice]) {
        self.context = context
        self.model = model
        self.media = media
        self.players = players
        _selected = State(initialValue: model.player)
        _remembers = State(initialValue: model.remembersPlayer)
    }

    var body: some View {
        NavigationStack {
            ActionScreen {
                VStack(alignment: .leading, spacing: 20) {
                    ArtworkRow(
                        context: context, title: PreviewWords.label(media),
                        subtitle: PlaybackWords.line(media.source, context.tv.tv.name), artwork: media.artwork)
                    Text("Available on this TV").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                    ForEach(players, id: \.id, content: row)
                    Toggle(isOn: $remembers) {
                        RowLabel(
                            title: "Always use this app",
                            subtitle: model.canRemember
                                ? "For \(PreviewWords.kind(media)) on \(context.tv.tv.name)"
                                : "Someone at the TV can allow this phone to set defaults",
                            icon: "pin")
                    }
                    .disabled(!model.canRemember)
                    InfoNote("Only compatible apps installed on this TV are shown.")
                }
            } actions: {
                WideButton("Use \(selected?.name ?? "this app")", icon: "checkmark") {
                    if let selected { model.use(selected, remember: remembers) }
                    dismiss()
                }
                .disabled(selected == nil)
            }
            .navigationTitle("Open with")
            .toolbarTitleDisplayMode(.inline)
            .toolbar { CloseButton { dismiss() } }
        }
    }

    private func row(_ player: PlayerChoice) -> some View {
        let isSelected = player.id == selected?.id
        return Button {
            selected = player
        } label: {
            HStack {
                RowLabel(
                    title: player.name, subtitle: PreviewWords.about(player),
                    icon: player.verified ? "play.tv" : "globe", isCaution: !player.isUsable)
                Spacer()
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle").foregroundStyle(.loom)
            }
            .padding(16)
            .background(isSelected ? .loomTint : .raised, in: .rect(cornerRadius: 18))
            .contentShape(.rect(cornerRadius: 18))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}
