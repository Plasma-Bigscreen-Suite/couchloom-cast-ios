import CouchloomClient
import CouchloomProtocol
import Observation

/// Something the TV is asked for once and shown when it came.
public enum Loaded<Value: Sendable>: Sendable {
    case loading
    case value(Value)
    case failed(ReceiverError)
}

/// The albums of the Immich that the TV is connected to.
@MainActor @Observable public final class AlbumsModel {
    public private(set) var albums = Loaded<[Album]>.loading
    @ObservationIgnored private let context: FeatureContext
    /// What was opened, so that a selection is still there after a look at the preview.
    @ObservationIgnored private var opened: [String: AlbumModel] = [:]

    public init(_ context: FeatureContext) { self.context = context }

    public func load() async {
        do throws(ReceiverError) {
            albums = .value(try await context.client.immichAlbums().filter { $0.id != nil })
        } catch  where error == .cancelled {
            // The screen is gone; it asks again when it is back.
        } catch {
            albums = .failed(error)
        }
    }

    public func album(_ album: Album) -> AlbumModel {
        let id = album.id ?? ""
        let model = opened[id] ?? AlbumModel(context, id: id, title: album.title ?? "Photos")
        opened[id] = model
        return model
    }
}

/// One album: what of it goes on the TV. Only looking: nothing in Immich changes.
@MainActor @Observable public final class AlbumModel {
    public let title: String
    public private(set) var items = Loaded<[PhotoItem]>.loading
    public private(set) var selected: Set<String> = []
    private var followsAlbum = false
    @ObservationIgnored private let id: String
    @ObservationIgnored private let context: FeatureContext

    init(_ context: FeatureContext, id: String, title: String) {
        self.context = context
        self.id = id
        self.title = title
    }

    public func load() async {
        if case .value = items { return }
        do throws(ReceiverError) {
            items = .value(try await context.client.immichAlbum(id: id).items)
        } catch  where error == .cancelled {
            // The screen is gone; it asks again when it is back.
        } catch {
            items = .failed(error)
        }
    }

    public var photos: [PhotoItem] { if case .value(let photos) = items { photos } else { [] } }
    private var chosen: [PhotoItem] { photos.filter { selected.contains($0.assetID) } }
    public var isWhole: Bool { !photos.isEmpty && chosen.count == photos.count }

    // MARK: Choosing

    public func toggle(_ photo: PhotoItem) {
        if selected.remove(photo.assetID) == nil { selected.insert(photo.assetID) }
        if !isWhole { followsAlbum = false }
    }

    public func toggleAll() {
        selected = isWhole ? [] : Set(photos.map(\.assetID))
        if !isWhole { followsAlbum = false }
    }

    /// New pictures of the album join the slideshow: only for the whole album.
    public var isLive: Bool {
        get { followsAlbum && isWhole }
        set { followsAlbum = newValue && isWhole }
    }

    // MARK: Showing

    /// The TV takes so many pictures one by one; a whole album has no limit.
    public var isTooMany: Bool { !isWhole && chosen.count > Wire.immichAssets }
    public var canShow: Bool { !chosen.isEmpty && !isTooMany }

    /// What the button says: "Show 3 photos on TV", or "Ask to show …" when somebody has to allow it.
    public var action: String {
        if isTooMany { return "Choose up to \(Wire.immichAssets) items" }
        guard canShow else { return "Choose photos to show" }
        let videos = chosen.count(where: \.isVideo)
        let noun = videos == 0 ? "photo" : videos == chosen.count ? "video" : "item"
        let interrupt = context.tv.snapshot?.you.permissions.interrupt ?? .ask
        let verb = PreviewModel.primary(of: [.playNow, .ask], interrupt) == .ask ? "Ask to show" : "Show"
        return "\(verb) \(chosen.count) \(noun)\(chosen.count == 1 ? "" : "s") on TV"
    }

    /// Opens the preview of exactly what is selected, in the album's order.
    public func show() {
        guard canShow else { return }
        if isWhole { return showWhole() }
        preview(.immich(albumID: nil, assetIDs: chosen.map(\.assetID), startIndex: 0))
    }

    /// Opens the preview of the whole album, whatever is selected.
    public func showWhole() { preview(.immich(albumID: id, assetIDs: [], startIndex: 0, live: isLive)) }

    private func preview(_ input: ResolveInput) { context.navigator.open(.preview(PreviewRequest(input))) }
}
