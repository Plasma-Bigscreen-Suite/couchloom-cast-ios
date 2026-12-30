import CouchloomFeatures
import CouchloomProtocol
import SwiftUI
import UniformTypeIdentifiers

/// The Home section (P05): what is on the TV, sending something to it, and what was sent lately.
struct HomeScreen: View {
    private let context: FeatureContext
    @State private var playback: Playback
    @State private var history: HistoryModel
    @State private var pick: PickModel
    @State private var isPickingFiles = false
    @Environment(\.horizontalSizeClass) private var width

    init(context: FeatureContext) {
        self.context = context
        _playback = State(initialValue: Playback(context))
        _history = State(initialValue: HistoryModel(context))
        _pick = State(initialValue: PickModel(context))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(spacing: 20) {
                    CurrentTV(context: context)
                    if playback.item == nil { nothing } else { PlaybackCard(context: context, playback: playback) }
                }
                SendTiles(context: context, isPreparing: pick.isPreparing) { isPickingFiles = true }
                recent
            }
            .padding(20)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Home")
        .fileImporter(
            isPresented: $isPickingFiles, allowedContentTypes: [.movie, .audio, .image],
            allowsMultipleSelection: true, onCompletion: pick.imported
        )
        .task(id: history.occasion) { await history.load() }
    }

    private var nothing: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(playback.isPrivate ? "Private" : "Nothing on the TV yet").font(.headline)
            Text(
                playback.isPrivate
                    ? "Someone is using the TV in a private session."
                    : "Share a link from any app, or pick photos or a file below."
            )
            .foregroundStyle(.secondary)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.raised, in: .rect(cornerRadius: 18))
        .accessibilityElement(children: .combine)
    }

    private var recent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Recent casts").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("View all") { context.navigator.open(.history) }.frame(minWidth: 44, minHeight: 44)
            }
            let rows = history.recent(width == .regular ? 3 : 1)
            if rows.isEmpty {
                Text("Casts appear here when history is on for this TV.").font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(rows, id: \.historyID) { row in
                HStack {
                    ArtworkRow(
                        context: context, title: HistoryWords.title(row),
                        subtitle: PlaybackWords.line(row.player, HistoryWords.shortDay(row.at)), artwork: row.artwork
                    )
                    .accessibilityElement(children: .combine)
                    ReplayButton(title: HistoryWords.title(row)) { history.replay(row.historyID) }
                }
            }
        }
    }
}

/// "Send to TV": what this device can give.
struct SendTiles: View {
    let context: FeatureContext
    let isPreparing: Bool
    let pickFiles: () -> Void
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Send to TV").font(.title3.bold()).accessibilityAddTraits(.isHeader)
            // Words this large do not fit beside each other.
            let layout =
                textSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
            layout {
                tile("Link", "link") { context.navigator.open(.sendLink) }
                tile("Photos", "photo.on.rectangle") { context.navigator.open(.photos) }
                tile("File", "doc", action: pickFiles).disabled(isPreparing)
                AssistantEntry(context: context, place: .home)
            }
            if isPreparing { ProgressView("Preparing…") }
        }
    }

    private func tile(_ label: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon).font(.title2).foregroundStyle(.loom)
                Text(label).font(.headline)
            }
            .frame(maxWidth: .infinity, minHeight: 88)
            .background(.raised, in: .rect(cornerRadius: 18))
            .contentShape(.rect(cornerRadius: 18))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityHint("Send to the TV")
    }
}
