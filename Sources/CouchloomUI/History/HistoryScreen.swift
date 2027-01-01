import CouchloomFeatures
import CouchloomProtocol
import SwiftUI

/// What this device has cast (P11), by day. Casting something again goes through the preview.
struct HistoryScreen: View {
    private let context: FeatureContext
    @State private var model: HistoryModel
    @State private var chosen: HistoryRow?
    @State private var isClearing = false

    init(context: FeatureContext) {
        self.context = context
        _model = State(initialValue: HistoryModel(context))
    }

    private var tv: String { context.tv.tv.name }

    var body: some View {
        List {
            Section {
                Toggle(
                    isOn: Binding {
                        model.isPrivate
                    } set: {
                        model.setPrivate($0)
                    }
                ) {
                    RowLabel(
                        title: "Private session", subtitle: "New casts won’t appear in history.", icon: "eye.slash")
                }
            }
            if let note {
                InfoNote(note)
            } else if !model.isLoaded {
                ProgressView().frame(maxWidth: .infinity)
            }
            ForEach(HistoryDay.days(of: model.rows)) { day in
                Section(HistoryWords.day(day.day)) {
                    ForEach(day.rows, id: \.historyID, content: line)
                }
            }
            Section {
                InfoNote("Tap a title for options. Replay opens a preview before sending it to the TV.")
            }
        }
        .navigationTitle("Cast history")
        .toolbar {
            if !model.rows.isEmpty {
                ToolbarItem(placement: .primaryAction) { Button("Clear all") { isClearing = true } }
            }
        }
        .task(id: model.occasion) { await model.load() }
        .alert("Clear cast history?", isPresented: $isClearing) {
            Button("Clear all", role: .destructive, action: model.clear)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes every item in your history on \(tv). It can’t be undone.")
        }
        .alert(
            chosen.map(HistoryWords.title) ?? "Cast",
            isPresented: Binding {
                chosen != nil
            } set: {
                if !$0 { chosen = nil }
            }, presenting: chosen
        ) { row in
            Button("Replay") { model.replay(row.historyID) }
            Button("Remove", role: .destructive) { model.remove(row.historyID) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Replay opens a preview first. Remove deletes it from history on \(tv).")
        }
    }

    private var note: String? {
        if let problem = model.problem { return problem }
        if !model.isOn { return "History is off on this TV. Someone at the TV can turn it on in TV preferences." }
        return model.isLoaded && model.rows.isEmpty ? "Nothing yet. Things you cast appear here." : nil
    }

    private func line(_ row: HistoryRow) -> some View {
        HStack {
            Button {
                chosen = row
            } label: {
                ArtworkRow(
                    context: context, title: HistoryWords.title(row),
                    subtitle: PlaybackWords.line(row.player, HistoryWords.time(row.at)), artwork: row.artwork)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows options")
            ReplayButton(title: HistoryWords.title(row)) { model.replay(row.historyID) }
        }
    }
}

/// Opens the preview for casting something again.
struct ReplayButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.counterclockwise").frame(width: 44, height: 44).contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Replay \(title)")
    }
}

/// Titles, days and times of casts.
enum HistoryWords {
    static func title(_ row: HistoryRow) -> String { row.title ?? "Cast" }

    static func day(_ date: Date) -> String {
        near(date) ?? date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }

    static func shortDay(_ date: Date) -> String {
        near(date) ?? date.formatted(.dateTime.month(.abbreviated).day())
    }

    static func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    private static func near(_ date: Date) -> String? {
        if Calendar.current.isDateInToday(date) { return "Today" }
        return Calendar.current.isDateInYesterday(date) ? "Yesterday" : nil
    }
}
