import CouchloomFeatures
import PhotosUI
import SwiftUI

/// Photos and files: from this device, or from the albums of the TV (P13).
struct PhotosScreen: View {
    private let context: FeatureContext
    @State private var pick: PickModel
    @State private var albums: AlbumsModel
    @State private var isShowingAlbums = false

    init(context: FeatureContext) {
        self.context = context
        _pick = State(initialValue: PickModel(context))
        _albums = State(initialValue: AlbumsModel(context))
    }

    var body: some View {
        List {
            // The system's picker runs beside the app, which sees only what was picked and needs no permission.
            PhotosPicker(selection: pick.photos, maxSelectionCount: 50, matching: .any(of: [.images, .videos])) {
                RowLabel(
                    title: "From this phone", subtitle: "Photos. Only what you pick is shared.",
                    icon: "photo.on.rectangle")
            }
            .disabled(pick.isPreparing)
            Button {
                isShowingAlbums = true
            } label: {
                RowLabel(
                    title: "From Immich on the TV", subtitle: "Albums the TV can show. Nothing is uploaded.",
                    icon: "tv.and.mediabox")
            }
            PreparingLine(isShown: pick.isPreparing)
        }
        .foregroundStyle(.primary)
        .navigationTitle("Photos and files")
        .sheet(isPresented: $isShowingAlbums) {
            AlbumsView(context: context, model: albums) { isShowingAlbums = false }
        }
    }
}

/// What was picked is still being copied, or fetched from iCloud.
struct PreparingLine: View {
    let isShown: Bool

    var body: some View {
        if isShown { ProgressView("Preparing…").frame(maxWidth: .infinity, minHeight: 44) }
    }
}
