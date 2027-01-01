import CouchloomFeatures
import CouchloomProtocol
import SwiftUI

/// The shared queue (P10): what comes next, whoever added it.
struct QueueScreen: View {
    private let context: FeatureContext
    @State private var model: QueueModel
    @State private var playback: Playback

    init(context: FeatureContext) {
        self.context = context
        _model = State(initialValue: QueueModel(context))
        _playback = State(initialValue: Playback(context))
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Shared queue").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Text("\(context.tv.tv.name) · \(PlaybackWords.count(model.contributors, "person", "people"))")
                        .foregroundStyle(.secondary)
                }
                if playback.item != nil { PlaybackCard(context: context, playback: playback) }
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 6, leading: 4, bottom: 6, trailing: 4))
            .listRowSeparator(.hidden)
            Section {
                if let notice = model.notice {
                    InfoNote(notice, icon: "exclamationmark.triangle", isCaution: true)
                        .onAppear { AccessibilityNotification.Announcement(notice).post() }
                }
                if model.rows.isEmpty {
                    Text("Nothing queued. Share something and choose Add to queue.").foregroundStyle(.secondary)
                }
                ForEach(Array(model.rows.enumerated()), id: \.element.id) { index, row in
                    QueueLine(context: context, model: model, row: row, place: index + 1)
                        .moveDisabled(!model.canMove(row))
                }
                .onMove(perform: model.move)
            } header: {
                HStack {
                    Text("Up next").font(.headline).foregroundStyle(.primary).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Text(PlaybackWords.count(model.rows.count, "item", "items"))
                }
                .textCase(nil)
            }
            Section {
                Button("Add a link", systemImage: "text.badge.plus") { context.navigator.open(.sendLink) }
                    .frame(minHeight: 44)
            }
        }
        .navigationTitle("Queue")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Who added what", systemImage: "person.2", action: model.sayWhoAdded)
            }
        }
    }
}

/// One item of the queue with what this device may do with it.
struct QueueLine: View {
    let context: FeatureContext
    let model: QueueModel
    let row: QueueRow
    /// From 1.
    let place: Int

    var body: some View {
        if let item = row.item { line(item) } else { hidden }
    }

    private var hidden: some View {
        RowLabel(title: "Private", icon: "eye.slash").accessibilityValue(position)
    }

    private var isMoving: Bool { model.movingID == row.id }
    private var position: String {
        isMoving ? "Moving, waiting for the TV" : "Position \(place) of \(model.rows.count)"
    }

    private func line(_ item: QueueItem) -> some View {
        HStack {
            ArtworkRow(
                context: context, title: item.media.title ?? "Private",
                subtitle: isMoving ? "Moving…" : PlaybackWords.line(item.player.name, item.sender.name, length(item)),
                artwork: item.media.artwork
            )
            .accessibilityElement(children: .combine)
            .accessibilityValue(position)
            .accessibilityActions { actions(item) }
            Menu {
                actions(item)
                if item.can?.isEmpty != false { Text("Added by \(item.sender.name ?? "someone else")") }
            } label: {
                Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Options for \(item.media.title ?? "Private")")
        }
        .opacity(isMoving ? 0.6 : 1)
    }

    private func length(_ item: QueueItem) -> String? {
        item.media.live ? "Live" : item.media.duration.map { TimeText.of($0) }
    }

    @ViewBuilder private func actions(_ item: QueueItem) -> some View {
        if model.canMoveUp(row) { Button("Move up", systemImage: "chevron.up") { model.moveUp(row.id) } }
        if model.canMoveDown(row) { Button("Move down", systemImage: "chevron.down") { model.moveDown(row.id) } }
        if item.may(.retry) { Button("Retry", systemImage: "arrow.clockwise") { model.retry(row.id) } }
        if item.may(.remove) {
            Button("Remove from queue", systemImage: "minus.circle", role: .destructive) { model.remove(row.id) }
        }
    }
}
