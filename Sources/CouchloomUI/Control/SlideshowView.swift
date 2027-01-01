import CouchloomFeatures
import CouchloomProtocol
import SwiftUI

/// The controls of the pictures on the TV (P14), in step with it.
struct SlideshowView: View {
    let context: FeatureContext
    @State private var model: SlideshowModel

    init(context: FeatureContext) {
        self.context = context
        _model = State(initialValue: SlideshowModel(context))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                picture
                VStack(alignment: .leading, spacing: 6) {
                    Text(model.location ?? album).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Text("Swipe to change the photo on TV").font(.subheadline).foregroundStyle(.secondary)
                }
                nearby
                buttons
                if let options = model.photos?.options {
                    Button(action: model.showOptions) {
                        Text("Slideshow · \(Int(options.duration)) seconds · \(options.transition.capitalized)")
                            .font(.subheadline)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .accessibilityHint("Slideshow options")
                }
            }
            .padding(20)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle(album)
    }

    private var album: String { model.photos?.album?.title ?? "Photos" }
    private var place: String { "\(model.index + 1) of \(model.count)" }

    private var picture: some View {
        TVArtwork(context: context, path: model.current?.thumb, icon: "photo")
            .aspectRatio(1, contentMode: .fit)
            .overlay(alignment: .bottomLeading) { PictureTag(text: place).padding(14) }
            .overlay(alignment: .bottomTrailing) {
                if let item = model.current, item.isVideo {
                    PictureTag(text: TimeText.of(item.duration), icon: "play.fill").padding(14)
                }
            }
            .clipShape(.rect(cornerRadius: 20))
            // Up and down still scrolls.
            .gesture(DragGesture(minimumDistance: 20).onEnded { model.swiped(by: $0.translation.width) })
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isImage)
            .accessibilityLabel(["Photo \(place)", model.location].compactMap { $0 }.joined(separator: ", "))
            .accessibilityAction(named: "Next photo") { model.send(.next) }
            .accessibilityAction(named: "Previous photo") { model.send(.previous) }
    }

    private var nearby: some View {
        HStack(spacing: 10) {
            ForEach(model.nearby, id: \.index) { index, item in
                Button {
                    model.send(.go(to: index))
                } label: {
                    TVArtwork(context: context, path: item.thumb, icon: "photo")
                        .aspectRatio(1, contentMode: .fit)
                        .clipShape(.rect(cornerRadius: 10))
                        .overlay {
                            if index == model.index {
                                RoundedRectangle(cornerRadius: 10).strokeBorder(.loom, lineWidth: 3)
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Show photo \(index + 1)")
                .accessibilityAddTraits(index == model.index ? .isSelected : [])
            }
        }
    }

    private var buttons: some View {
        let playing = model.photos?.playing == true
        return HStack(spacing: 40) {
            RoundButton(icon: "backward.fill", label: "Previous photo") { model.send(.previous) }
            RoundButton(
                icon: playing ? "pause.fill" : "play.fill", label: playing ? "Pause slideshow" : "Play slideshow",
                isPrimary: true, action: model.toggle)
            RoundButton(icon: "forward.fill", label: "Next photo") { model.send(.next) }
        }
        .controlsStayWhole()
        .frame(maxWidth: .infinity)
    }
}
