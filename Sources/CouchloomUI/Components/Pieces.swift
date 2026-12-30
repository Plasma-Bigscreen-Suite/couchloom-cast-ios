import SwiftUI

/// The big picture over a screen that says one thing. Decoration: the text under it says it.
struct HeroIcon: View {
    let icon: String
    let isCaution: Bool

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: 42))
            .foregroundStyle(isCaution ? .caution : .loom)
            .frame(width: 104, height: 104)
            .background(isCaution ? .cautionTint : .loomTint, in: .circle)
            .accessibilityHidden(true)
    }
}

/// A sentence with a small picture beside it.
struct InfoNote: View {
    let text: String
    var icon = "info.circle"
    var isCaution = false

    init(_ text: String, icon: String = "info.circle", isCaution: Bool = false) {
        self.text = text
        self.icon = icon
        self.isCaution = isCaution
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(isCaution ? .caution : .loom)
                .accessibilityHidden(true)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(isCaution ? .primary : .secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A line of a list: a picture, a title and what there is to say about it.
struct RowLabel: View {
    let title: String
    var subtitle: String?
    let icon: String
    var isCaution = false

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                if let subtitle {
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                }
            }
        } icon: {
            Image(systemName: icon).foregroundStyle(isCaution ? .caution : .loom)
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }
}

/// The Couchloom mark: two threads through each other.
struct LoomMark: View {
    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 48, y: size.height / 42)
            let line = StrokeStyle(lineWidth: 5.7, lineCap: .round, lineJoin: .round)
            context.stroke(Self.first, with: .style(.loom), style: line)
            context.stroke(Self.second, with: .style(.lavender), style: line)
        }
        .aspectRatio(48 / 42, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private static let first = Path { path in
        path.move(to: CGPoint(x: 40, y: 13))
        path.addQuadCurve(to: CGPoint(x: 31, y: 7), control: CGPoint(x: 37, y: 7))
        path.addCurve(to: CGPoint(x: 10, y: 25), control1: CGPoint(x: 20, y: 7), control2: CGPoint(x: 19, y: 25))
        path.addCurve(to: CGPoint(x: 3, y: 18), control1: CGPoint(x: 5, y: 25), control2: CGPoint(x: 3, y: 22))
        path.addCurve(to: CGPoint(x: 15, y: 7), control1: CGPoint(x: 3, y: 12), control2: CGPoint(x: 8, y: 7))
    }

    private static let second = Path { path in
        path.move(to: CGPoint(x: 8, y: 29))
        path.addQuadCurve(to: CGPoint(x: 17, y: 35), control: CGPoint(x: 11, y: 35))
        path.addCurve(to: CGPoint(x: 38, y: 17), control1: CGPoint(x: 28, y: 35), control2: CGPoint(x: 29, y: 17))
        path.addCurve(to: CGPoint(x: 45, y: 24), control1: CGPoint(x: 43, y: 17), control2: CGPoint(x: 45, y: 20))
        path.addCurve(to: CGPoint(x: 33, y: 35), control1: CGPoint(x: 45, y: 30), control2: CGPoint(x: 40, y: 35))
    }
}
