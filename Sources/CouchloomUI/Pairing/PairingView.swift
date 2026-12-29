import CouchloomFeatures
import SwiftUI

/// The pairing itself, one screen for each step (P04).
struct PairingView: View {
    let model: PairingModel

    var body: some View {
        content
            .navigationBarBackButtonHidden()
            .toolbar { CloseButton { model.close() } }
    }

    @ViewBuilder private var content: some View {
        switch model.step {
        case .contacting(let name):
            Waiting(text: "Contacting \(name ?? "the TV")…").navigationTitle("Pair a phone")
        case .verify(let name, let identity, let address, let matches):
            VerifyView(
                name: name, identity: identity, address: address, matchesDiscovery: matches,
                confirm: { model.confirmIdentity() }, cancel: { model.close() })
        case .enterCode(let name, let problem):
            CodeEntryView(name: name, problem: problem, isBusy: false) { model.submit(code: $0) }
        case .checkingCode(let name):
            CodeEntryView(name: name, problem: nil, isBusy: true) { model.submit(code: $0) }
        case .waiting(let name, let code, let end):
            WaitingForTVView(
                device: model.deviceName, name: name, code: code, end: end, now: model.timing.now,
                cancel: { model.close() })
        case .approved:
            Waiting(text: "Approved. Connecting…").navigationTitle("Pair a phone")
        case .failed(let problem, let name):
            PairingProblemView(model: model, problem: problem, name: name)
        }
    }
}

/// First contact by discovery or address: which TV answered, before its code is typed.
struct VerifyView: View {
    let name: String
    let identity: String
    let address: String
    let matchesDiscovery: Bool
    let confirm: () -> Void
    let cancel: () -> Void

    var body: some View {
        ActionScreen {
            Message(icon: "checkmark.shield", title: name, text: address)
            VStack(alignment: .leading, spacing: 8) {
                Text("TV identity").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                Text(PairingWords.identity(identity))
                    .font(.title3.monospaced().bold())
                    .speechSpellsOutCharacters()
                Text(PairingWords.verify(matchesDiscovery: matchesDiscovery))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(.raised, in: .rect(cornerRadius: 18))
        } actions: {
            WideButton("Continue", action: confirm)
            WideButton("Cancel", kind: .secondary, action: cancel)
        }
        .navigationTitle("Is this your TV?")
    }
}

/// The code on the TV's screen, always for the TV that was just checked.
struct CodeEntryView: View {
    let name: String
    let problem: PairingModel.CodeIssue?
    let isBusy: Bool
    let submit: (String) -> Void
    @State private var code = ""
    @FocusState private var isTyping: Bool

    init(name: String, problem: PairingModel.CodeIssue?, isBusy: Bool, submit: @escaping (String) -> Void) {
        self.name = name
        self.problem = problem
        self.isBusy = isBusy
        self.submit = submit
    }

    var body: some View {
        ActionScreen {
            Text("On \(name), open Pair a phone and type the code you see.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            EntryField(
                label: "Pairing code", prompt: "7KQ4-MXD2", text: $code, problem: problem.map(PairingWords.code)
            )
            .font(.title2.monospaced())
            .codeKeyboard()
            .submitLabel(.done)
            .focused($isTyping)
            .onSubmit { if isComplete { submit(code) } }
        } actions: {
            WideButton(isBusy ? "Checking…" : "Pair with \(name)") { submit(code) }
                .disabled(isBusy || !isComplete)
        }
        .navigationTitle("Enter pairing code")
        .onAppear { isTyping = true }
    }

    private var isComplete: Bool { code.filter { $0.isLetter || $0.isNumber }.count == 8 }
}

/// Somebody at the TV has to allow it: the same code on both screens, and how long it is good for.
struct WaitingForTVView: View {
    let device: String
    let name: String
    let code: String
    let end: Date
    let now: @Sendable () -> Date
    let cancel: () -> Void

    var body: some View {
        ActionScreen {
            Message(
                icon: "tv.and.mediabox", title: "Check your TV",
                text: "Approve \(device) on \(name). Make sure both screens show this code.")
            Text(code)
                .font(.largeTitle.monospaced().bold())
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 96)
                .background(.raised, in: .rect(cornerRadius: 18))
                .speechSpellsOutCharacters()
                .accessibilityLabel("Pairing code \(code)")
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                let left = PairingWords.remaining(until: end, now: now())
                Label(left.map { "Expires in \($0)" } ?? "This code has expired", systemImage: "clock")
                    .foregroundStyle(left == nil ? .caution : .loom)
            }
        } actions: {
            WideButton("Cancel pairing", kind: .secondary, action: cancel)
        }
        .navigationTitle("Pair a phone")
    }
}

/// The pairing came to nothing.
struct PairingProblemView: View {
    let model: PairingModel
    let problem: PairingProblem
    let name: String?
    @Environment(\.openURL) private var openURL

    var body: some View {
        ActionScreen {
            Message(
                icon: "exclamationmark.circle", isCaution: true,
                text: PairingWords.problem(problem, name: name, hasWaitingShare: model.hasWaitingShare))
        } actions: {
            switch problem {
            case .identityMismatch: WideButton("Scan again") { model.scanAgain() }
            case .localNetworkDenied: WideButton("Open Settings") { openURL(.appSettings) }
            default: WideButton("Try again") { model.tryAgain() }
            }
            WideButton("Close", kind: .secondary) { model.close() }
        }
        .navigationTitle(PairingWords.title(problem))
    }
}
