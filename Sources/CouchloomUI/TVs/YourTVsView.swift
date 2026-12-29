import CouchloomFeatures
import SwiftUI

/// The paired TVs, the current one's options, and forgetting it (P12).
struct YourTVsView: View {
    let model: AppModel
    @State private var isForgetting = false

    init(model: AppModel) { self.model = model }

    var body: some View {
        List {
            Section("Paired TVs") {
                ForEach(model.rows) { row in
                    TVRowButton(row: row) { Task { await model.select(row.id) } }
                }
            }
            if let current = model.rows.first(where: \.isCurrent) { options(current) }
            Section {
                Button("Pair another TV", systemImage: "plus") { model.navigator.sheet = .connect(.find) }
                    .frame(minHeight: 44)
            }
        }
        .navigationTitle("Your TVs")
        .onAppear { model.nearby.start(.list) }
        .onDisappear { model.nearby.stop(.list) }
    }

    private func options(_ tv: TVRow) -> some View {
        Section(tv.name) {
            if tv.isProblem {
                Button("Pair again", systemImage: "arrow.triangle.2.circlepath") {
                    model.navigator.sheet = .connect(.find)
                }
                .frame(minHeight: 44)
            }
            LabeledContent {
            } label: {
                RowLabel(
                    title: "Wake TV when casting",
                    subtitle: mayWake ? "Switch to this HDMI input" : "Allowed from the TV under Phone permissions",
                    icon: "power")
            }
            Toggle(
                isOn: Binding {
                    tv.isPreferred
                } set: { _ in
                    Task { await model.prefer(tv.id) }
                }
            ) {
                RowLabel(title: "Preferred TV", subtitle: "Use for shortcuts", icon: "star")
            }
            // One TV is always the preferred one: another takes over when it is chosen.
            .disabled(tv.isPreferred)
            Button("Forget this TV", role: .destructive) { isForgetting = true }
                .frame(minHeight: 44)
                .confirmationDialog("Forget \(tv.name)?", isPresented: $isForgetting, titleVisibility: .visible) {
                    Button("Forget this TV", role: .destructive) { Task { await model.forget(tv.id) } }
                } message: {
                    Text("To use it again, you pair again and someone at the TV approves.")
                }
        }
    }

    private var mayWake: Bool { model.context?.tv.snapshot?.you.permissions.wake == true }
}

/// A TV to choose in a list.
struct TVRowButton: View {
    let row: TVRow
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                RowLabel(title: row.name, subtitle: TVWords.line(row), icon: "tv", isCaution: row.isProblem)
                Spacer()
                if row.isCurrent { Image(systemName: "checkmark").foregroundStyle(.loom).accessibilityHidden(true) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(row.isCurrent ? [.isButton, .isSelected] : .isButton)
    }
}

/// Choose a TV: the same list as a sheet.
struct ChooseTVView: View {
    let model: AppModel

    var body: some View {
        List {
            Section {
                ForEach(model.rows) { row in
                    TVRowButton(row: row) {
                        model.navigator.sheet = nil
                        Task { await model.select(row.id) }
                    }
                }
            }
            Section {
                Button("Pair another TV", systemImage: "plus") { model.navigator.sheet = .connect(.find) }
                    .frame(minHeight: 44)
            }
        }
        .navigationTitle("Choose a TV")
        .toolbar { CloseButton { model.navigator.sheet = nil } }
    }
}
