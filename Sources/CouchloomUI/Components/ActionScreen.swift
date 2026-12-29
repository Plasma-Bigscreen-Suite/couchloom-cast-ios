import SwiftUI

/// A screen that says something and offers one or two actions: the text scrolls, the actions stay in reach
/// of the thumb. With the largest text sizes they scroll along, or they would leave no room for the text.
struct ActionScreen<Content: View, Actions: View>: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @ViewBuilder let content: Content
    @ViewBuilder let actions: Actions

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                content
                if textSize.isAccessibilitySize { buttons }
            }
            .padding(20)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom) {
            if !textSize.isAccessibilitySize {
                buttons
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .frame(maxWidth: 560)
                    .frame(maxWidth: .infinity)
                    .background(.bar)
            }
        }
    }

    private var buttons: some View { VStack(spacing: 12) { actions } }
}

/// The content most `ActionScreen`s have: a picture, a headline and a sentence, centred.
struct Message: View {
    let icon: String
    var isCaution = false
    var title: String?
    let text: String

    var body: some View {
        VStack(spacing: 16) {
            HeroIcon(icon: icon, isCaution: isCaution)
            if let title {
                Text(title).font(.title.bold()).accessibilityAddTraits(.isHeader)
            }
            Text(text).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .padding(.top, 24)
    }
}

/// Something is on its way.
struct Waiting: View {
    let text: String

    var body: some View {
        VStack(spacing: 20) {
            ProgressView().controlSize(.large)
            Text(text).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}
