import SwiftUI

/// A strip over a screen: something is wrong, and a tap says what to do.
struct ProblemBanner: View {
    let text: String
    let icon: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).foregroundStyle(.caution)
                Text(text).font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.forward").font(.footnote).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .padding(.vertical, 4)
            .background(.cautionTint, in: .rect(cornerRadius: 14))
            .contentShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(text)
        .accessibilityHint("Shows what to do")
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }
}

/// A short sentence at the bottom that goes away by itself. VoiceOver reads it when it comes.
struct NoticeBanner: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.subheadline)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(.regularMaterial, in: .rect(cornerRadius: 14))
            .shadow(color: .black.opacity(0.2), radius: 8, y: 2)
            .padding(20)
            .onAppear { AccessibilityNotification.Announcement(text).post() }
    }
}
