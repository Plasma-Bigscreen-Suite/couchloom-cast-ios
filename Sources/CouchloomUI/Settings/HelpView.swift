import SwiftUI

/// Phone setup & shortcuts: the Home Screen actions and how the app works.
struct HelpView: View {
    let version: String

    var body: some View {
        List {
            Section("Shortcuts") {
                InfoNote("Touch and hold the Couchloom Cast icon on the Home Screen for Remote and Send a link.")
            }
            Section {
                InfoNote(
                    "Share a link, photo or video from any app and choose Cast to TV. You see a preview whenever there is something to choose."
                )
                InfoNote(
                    "Pairing is approved on the TV. The TV’s identity is pinned, so this phone only talks to the TV you approved.",
                    icon: "checkmark.shield")
                InfoNote(
                    "Couchloom Cast needs iOS’s Local Network permission to find and talk to your TV. Nothing leaves your network.",
                    icon: "dot.radiowaves.left.and.right")
                InfoNote(
                    "If your Wi-Fi isolates devices, discovery can’t see the TV. Use Enter TV address with the address shown on the TV.",
                    icon: "exclamationmark.triangle")
            } header: {
                Text("How it works")
            } footer: {
                Text("Couchloom Cast \(version)")
            }
        }
        .navigationTitle("Phone setup & shortcuts")
    }
}
