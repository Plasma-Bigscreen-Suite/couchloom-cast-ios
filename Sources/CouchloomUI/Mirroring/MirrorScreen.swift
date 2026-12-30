import CouchloomFeatures
import SwiftUI

/// How to mirror with AirPlay, how the TV's AirPlay stands, and stopping a session (P19). iOS does the
/// mirroring and has no way for an app to begin it.
struct MirrorScreen: View {
    @State private var model: MirrorModel

    init(context: FeatureContext) { _model = State(initialValue: MirrorModel(context)) }

    var body: some View {
        List {
            if let session = model.session { running(session) }
            Section {
                RowLabel(
                    title: MirrorWords.title(model.standing),
                    subtitle: MirrorWords.detail(model.standing, tv: model.tvName),
                    icon: isGood ? "airplayvideo" : "exclamationmark.triangle", isCaution: !isGood)
            }
            Section {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    Label {
                        Text(step)
                    } icon: {
                        Image(systemName: "\(index + 1).circle.fill").foregroundStyle(.loom)
                    }
                    .frame(minHeight: 44)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Step \(index + 1). \(step)")
                }
            } header: {
                Text("Show this \(ThisDevice.name)’s screen")
            }
            Section("Good to know") {
                InfoNote(MirrorWords.network, icon: "wifi")
                InfoNote(MirrorWords.ending, icon: "house")
                InfoNote(MirrorWords.wake, icon: "power")
            }
        }
        .navigationTitle("Mirror screen")
    }

    private var isGood: Bool { [.ready, .inUse, .starting].contains(model.standing) }

    private var steps: [String] {
        MirrorWords.steps(model.airPlayName, device: ThisDevice.name)
            + [MirrorWords.access(model.access)].compactMap(\.self)
    }

    private func running(_ session: MirrorModel.Session) -> some View {
        Section("On \(model.tvName) now") {
            RowLabel(
                title: MirrorWords.session(session),
                subtitle: session.isAirPlay ? "With AirPlay" : "With the Android app. One screen at a time.",
                icon: "rectangle.on.rectangle")
            if session.isAirPlay {
                Button("Stop mirroring", systemImage: "stop.fill", role: .destructive) {
                    Task { await model.stop(session) }
                }
                .frame(minHeight: 44)
                .disabled(model.isStopping)
            }
        }
    }
}
