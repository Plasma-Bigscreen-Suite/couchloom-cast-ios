import CouchloomClient
import CouchloomFeatures
import CouchloomProtocol
import SwiftUI

/// The albums of the TV's Immich, and what of one goes on the TV. Everything is only looked at.
struct AlbumsView: View {
    let context: FeatureContext
    let model: AlbumsModel
    let close: () -> Void

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Photos")
                .toolbarTitleDisplayMode(.inline)
                .toolbar { CloseButton(action: close) }
                .navigationDestination(for: Album.self) {
                    AlbumView(context: context, model: model.album($0), close: close)
                }
        }
        .task { await model.load() }
    }

    @ViewBuilder private var content: some View {
        switch model.albums {
        case .loading: Waiting(text: "Asking \(context.tv.tv.name) for its albums…")
        case .failed(let error): AlbumsProblem(error: error)
        case .value(let albums):
            List {
                Section {
                    if albums.isEmpty { InfoNote("No albums shared with this TV.") }
                    ForEach(albums, id: \.id) { album in
                        NavigationLink(value: album) {
                            RowLabel(
                                title: album.title ?? "Photos",
                                subtitle: PlaybackWords.count(album.count, "item", "items"), icon: "photo.stack")
                        }
                    }
                } header: {
                    Text("Immich on your TV").textCase(nil)
                }
            }
        }
    }
}

struct AlbumsProblem: View {
    let error: ReceiverError

    var body: some View {
        Group {
            if error.code == .forbidden {
                InfoNote(
                    "This phone can’t see albums on this TV. Someone at the TV can allow private albums under Phone permissions.",
                    icon: "lock", isCaution: true)
            } else {
                InfoNote(
                    "Albums aren’t available right now. Check Immich in the TV’s Connections.",
                    icon: "exclamationmark.triangle", isCaution: true)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

/// The pictures of one album, to choose from.
struct AlbumView: View {
    let context: FeatureContext
    @Bindable var model: AlbumModel
    let close: () -> Void
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        content
            .navigationTitle(model.title)
            .toolbarTitleDisplayMode(.inline)
            .task { await model.load() }
    }

    @ViewBuilder private var content: some View {
        switch model.items {
        case .loading: Waiting(text: "Loading \(model.title)…")
        case .failed(let error): AlbumsProblem(error: error)
        case .value(let photos):
            ActionScreen {
                VStack(alignment: .leading, spacing: 16) {
                    header(photos)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8)], spacing: 8) {
                        ForEach(Array(photos.enumerated()), id: \.element.assetID) { index, photo in
                            PhotoTile(
                                context: context, photo: photo, place: "\(index + 1) of \(photos.count)",
                                isSelected: model.selected.contains(photo.assetID)
                            ) { model.toggle(photo) }
                        }
                    }
                    Toggle(isOn: $model.isLive) {
                        RowLabel(
                            title: "Live album",
                            subtitle: model.isWhole ? "Show new items as they arrive" : "Only for the whole album",
                            icon: "dot.radiowaves.left.and.right")
                    }
                    .disabled(!model.isWhole)
                    InfoNote(
                        "Only the items you choose appear on TV. Your originals stay in Immich.",
                        icon: "checkmark.shield")
                }
            } actions: {
                WideButton(model.action, icon: "tv") {
                    model.show()
                    close()
                }
                .disabled(!model.canShow)
                if !model.isWhole, !photos.isEmpty {
                    WideButton("Show the whole album as a slideshow", kind: .secondary) {
                        model.showWhole()
                        close()
                    }
                }
            }
        }
    }

    private func header(_ photos: [PhotoItem]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Immich · \(PlaybackWords.count(photos.count, "item", "items"))")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            // Words this large do not fit beside each other.
            let layout =
                textSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
            layout {
                Label("Display only", systemImage: "eye")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.loom)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(.loomTint, in: .capsule)
                    .accessibilityLabel("Display only. Nothing in Immich changes.")
                if !textSize.isAccessibilitySize { Spacer() }
                Button(model.isWhole ? "Select none" : "Select all", action: model.toggleAll).frame(minHeight: 44)
            }
        }
    }
}

/// One picture of an album, chosen or not.
struct PhotoTile: View {
    let context: FeatureContext
    let photo: PhotoItem
    /// Such as "3 of 12".
    let place: String
    let isSelected: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            TVArtwork(context: context, path: photo.thumb, icon: "photo")
                .aspectRatio(1, contentMode: .fit)
                .overlay(alignment: .topTrailing) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 24))
                        .foregroundStyle(isSelected ? AnyShapeStyle(.onLoom) : AnyShapeStyle(.white), .loom)
                        .shadow(radius: 2)
                        .padding(8)
                }
                .overlay(alignment: .bottomTrailing) {
                    if photo.isVideo { PictureTag(text: TimeText.of(photo.duration), icon: "play.fill").padding(6) }
                }
                .clipShape(.rect(cornerRadius: 10))
                .overlay {
                    if isSelected { RoundedRectangle(cornerRadius: 10).strokeBorder(.loom, lineWidth: 3) }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(photo.isVideo ? "Video \(TimeText.of(photo.duration))" : "Photo") \(place)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
