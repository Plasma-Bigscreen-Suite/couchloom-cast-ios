import CouchloomFeatures
import CouchloomProtocol
import ImageIO
import SwiftUI

/// A picture of the TV, cut to the size it is given. Decoration: the words beside it say what it is.
struct TVArtwork: View {
    let context: FeatureContext
    /// Where the TV keeps it; nil when there is none.
    let path: String?
    var icon = "play.rectangle"
    @State private var picture: CGImage?

    init(context: FeatureContext, path: String?, icon: String = "play.rectangle") {
        self.context = context
        self.path = path
        self.icon = icon
    }

    /// Asked for again once the TV is there.
    private var occasion: [String?] { [path, context.tv.status == .connected ? "connected" : nil] }

    var body: some View {
        Rectangle()
            .fill(.raised)
            .overlay {
                if let picture {
                    Image(decorative: picture, scale: 1).resizable().scaledToFill()
                } else {
                    Image(systemName: icon).font(.title2).foregroundStyle(.secondary)
                }
            }
            .clipped()
            .contentShape(.rect)
            .accessibilityHidden(true)
            .task(id: occasion) { picture = await TVPictures.picture(path, context) }
    }
}

/// The pictures that were shown lately, each fetched and decoded once.
@MainActor enum TVPictures {
    private static let cache: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.countLimit = 200
        return cache
    }()

    static func picture(_ path: String?, _ context: FeatureContext) async -> CGImage? {
        guard let path else { return nil }
        let key = "\(context.tv.tv.id) \(path)" as NSString
        if let known = cache.object(forKey: key) { return known }
        guard let data = try? await context.client.artwork(path: path), let picture = await decode(data) else {
            return nil
        }
        cache.setObject(picture, forKey: key)
        return picture
    }

    /// Away from the main thread, and no larger than a screen needs.
    private nonisolated static func decode(_ data: Data) async -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1200,
        ]
        return CGImageSourceCreateWithData(data as CFData, nil)
            .flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, options as CFDictionary) }
    }
}

/// A line of a list with a picture of the TV: what it is and what there is to say about it.
struct ArtworkRow: View {
    let context: FeatureContext
    let title: String
    var subtitle: String?
    var artwork: String?
    var icon = "play.rectangle"
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        HStack(spacing: 14) {
            // The largest text needs the width.
            if !textSize.isAccessibilitySize {
                TVArtwork(context: context, path: artwork, icon: icon)
                    .frame(width: 56, height: 56)
                    .clipShape(.rect(cornerRadius: 12))
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline).lineLimit(textSize.isAccessibilitySize ? nil : 2)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 56)
        .contentShape(.rect)
    }
}

/// A few words on a picture, such as its length.
struct PictureTag: View {
    let text: String
    var icon: String?

    var body: some View {
        HStack(spacing: 5) {
            if let icon { Image(systemName: icon) }
            Text(text)
        }
        // On a small picture it gets smaller instead of breaking a time in two.
        .lineLimit(1)
        .minimumScaleFactor(0.4)
        .font(.footnote.weight(.semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.black.opacity(0.7), in: .capsule)
    }
}
