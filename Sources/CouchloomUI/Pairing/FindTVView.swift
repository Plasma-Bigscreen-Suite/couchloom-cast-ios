import CouchloomFeatures
import SwiftUI

/// Find a TV (P02): the ones nearby, and the other ways to connect.
struct FindTVView: View {
    let model: PairingModel
    let pairedIDs: Set<String>
    @Environment(\.openURL) private var openURL

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Choose your TV").font(.title.bold()).accessibilityAddTraits(.isHeader)
                    Text("Keep your phone and TV on the same Wi-Fi network.").foregroundStyle(.secondary)
                }
                .listRowBackground(Color.clear)
            }
            Section {
                nearby
            } header: {
                HStack {
                    Text("Nearby")
                    Spacer()
                    if model.nearby.state == .searching { ProgressView().accessibilityLabel("Searching") }
                }
            } footer: {
                if model.mustChooseTV {
                    Text("Choose your TV above first, then type its code.").foregroundStyle(.caution)
                }
            }
            Section("Other ways to connect") {
                way("Scan the TV code", "qrcode.viewfinder") { model.open(.scan) }
                way("Enter pairing code", "number") { model.enterCode() }
                way("Enter TV address", "network") { model.open(.address) }
            }
            Section {
                InfoNote("On your TV, open Couchloom Cast and select Pair a phone.")
                    .listRowBackground(Color.clear)
            }
        }
        .navigationTitle("Find a TV")
    }

    @ViewBuilder private var nearby: some View {
        switch model.nearby.state {
        case .denied:
            InfoNote(TVWords.localNetwork, icon: "wifi.slash", isCaution: true)
            Button("Open Settings") { openURL(.appSettings) }.frame(minHeight: 44)
        case .off:
            InfoNote(
                "Nearby discovery is off in More. Use the code or address below, or turn it on.", icon: "wifi.slash",
                isCaution: true)
            Button("Allow nearby discovery") { Task { await model.nearby.setEnabled(true) } }.frame(minHeight: 44)
        case .failed:
            InfoNote(
                "This phone couldn’t search the network. Guest Wi-Fi often hides other devices; use the TV’s address instead.",
                icon: "wifi.slash", isCaution: true)
            searchAgain
        case .nothingFound:
            Text("No TVs found. Try the code or address below.").foregroundStyle(.secondary)
            searchAgain
        case .idle, .searching:
            if model.nearby.tvs.isEmpty {
                Text("Looking for TVs on this network…").foregroundStyle(.secondary)
                InfoNote(
                    "iOS asks once whether Couchloom Cast may find devices on your local network. Allow it: that is how it finds and talks to your TV."
                )
            }
            ForEach(model.nearby.tvs) { tv in
                way(tv.name, "tv", subtitle: pairedIDs.contains(tv.id) ? "Paired" : "Ready to pair") { model.pick(tv) }
            }
        }
    }

    private var searchAgain: some View {
        Button("Search again", systemImage: "arrow.clockwise") { model.nearby.restart() }.frame(minHeight: 44)
    }

    private func way(
        _ title: String, _ icon: String, subtitle: String? = nil, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            RowLabel(title: title, subtitle: subtitle, icon: icon)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
