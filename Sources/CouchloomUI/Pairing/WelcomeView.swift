import SwiftUI

/// The first screen of an app with no TV paired yet (P01).
public struct WelcomeView: View {
    private let find: () -> Void
    private let scan: () -> Void
    private let help: () -> Void

    public init(find: @escaping () -> Void = {}, scan: @escaping () -> Void = {}, help: @escaping () -> Void = {}) {
        self.find = find
        self.scan = scan
        self.help = help
    }

    public var body: some View {
        ActionScreen {
            LoomMark()
                .frame(width: 112)
                .frame(maxWidth: .infinity, minHeight: 200)
                .background(.raised, in: .rect(cornerRadius: 20))
            VStack(alignment: .leading, spacing: 10) {
                Text("Cast from your phone").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                Text("Share a link, show your photos or use your phone as the TV remote.")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button("How pairing works", action: help).frame(minHeight: 44)
        } actions: {
            WideButton("Find your TV", icon: "tv", action: find)
            WideButton("Scan the TV code", icon: "qrcode.viewfinder", kind: .secondary, action: scan)
        }
    }
}
