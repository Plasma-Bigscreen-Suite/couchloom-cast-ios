import CouchloomFeatures
import SwiftUI

/// Enter TV address: for when discovery does not see the TV, as on another network.
struct AddressEntryView: View {
    let model: PairingModel
    @State private var address = ""
    @FocusState private var isTyping: Bool

    init(model: PairingModel) { self.model = model }

    var body: some View {
        ActionScreen {
            Text(
                "The TV shows its address under Pair a phone. You’ll check its code next, so a wrong address can’t pair."
            )
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            EntryField(
                label: "Address", prompt: "192.168.1.20 or tv.home.arpa", text: $address,
                problem: model.addressIssue.map(PairingWords.address)
            )
            .addressKeyboard()
            .submitLabel(.go)
            .focused($isTyping)
            .onSubmit(connect)
        } actions: {
            WideButton("Connect", action: connect)
                .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .navigationTitle("Enter TV address")
        .onAppear { isTyping = true }
    }

    private func connect() { model.submit(address: address) }
}

/// A field with its name over it and what is wrong under it.
struct EntryField: View {
    let label: String
    let prompt: String
    @Binding var text: String
    var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label).font(.subheadline.weight(.semibold)).accessibilityHidden(true)
            TextField(label, text: $text, prompt: Text(prompt))
                .textFieldStyle(.plain)
                // With a prompt the field has no name of its own.
                .accessibilityLabel(label)
                .autocorrectionDisabled()
                .padding(14)
                .frame(minHeight: 52)
                .background(.raised, in: .rect(cornerRadius: 12))
                .overlay {
                    if problem != nil { RoundedRectangle(cornerRadius: 12).stroke(.caution, lineWidth: 1.5) }
                }
            if let problem { InfoNote(problem, icon: "exclamationmark.circle", isCaution: true) }
        }
    }
}
