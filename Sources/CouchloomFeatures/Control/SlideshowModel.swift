import CouchloomClient
import CouchloomProtocol
import Observation

/// The slideshow on the TV: which picture, and going through them.
@MainActor @Observable public final class SlideshowModel {
    @ObservationIgnored private let context: FeatureContext

    public init(_ context: FeatureContext) { self.context = context }

    public var photos: Photos? { context.tv.snapshot?.photos?.value }

    /// Within the pictures, whatever the TV says.
    public var index: Int { min(max(photos?.index ?? 0, 0), max(count - 1, 0)) }
    public var count: Int { photos?.items.count ?? 0 }
    public var current: PhotoItem? { photos?.items.dropFirst(index).first }

    /// Where the picture was taken: only for a device that may see the albums.
    public var location: String? {
        context.tv.snapshot?.you.permissions.privateAlbums == true ? current?.location : nil
    }

    /// Up to five around the current one, with their place in the album.
    public var nearby: [(index: Int, item: PhotoItem)] {
        let start = min(max(index - 2, 0), max(count - 5, 0))
        return (photos?.items ?? []).enumerated().dropFirst(start).prefix(5).map { ($0.offset, $0.element) }
    }

    public func send(_ control: PhotosControl) {
        context.feedback(.press)
        Task {
            await context.request { client throws(ReceiverError) in _ = try await client.controlPhotos(control) }
        }
    }

    public func toggle() { send(photos?.playing == true ? .pause : .play) }

    /// A swipe over the picture, in points: to the left is the next one.
    public func swiped(by distance: Double) {
        if abs(distance) > 60 { send(distance < 0 ? .next : .previous) }
    }

    public func showOptions() { context.navigator.say("Slideshow options are on the TV for now.") }
}
