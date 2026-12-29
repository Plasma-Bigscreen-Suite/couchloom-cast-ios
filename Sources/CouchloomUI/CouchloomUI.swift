import SwiftUI

/// Namespace of the CouchloomUI module (docs/ARCHITECTURE.md says what belongs in it).
public enum CouchloomUI {}

/// The first screen of an app with no TV paired yet (P01 of the Android app, in its words).
public struct WelcomeView: View {
    public init() {}

    public var body: some View {
        VStack(spacing: 16) {
            Text("Cast from your phone")
                .font(.largeTitle.bold())
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Text("Share a link, show your photos or use your phone as the TV remote.")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: 520)
    }
}
