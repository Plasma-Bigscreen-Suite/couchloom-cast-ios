import CouchloomClient
import CouchloomFeatures
import CouchloomProtocol
import SwiftUI

/// After sending: how far the TV has got, from its own reports.
struct CastStatusView: View {
    let context: FeatureContext
    let model: PreviewModel
    let command: OutgoingCommand

    var body: some View {
        if model.isReadyInApp, let media = model.media {
            ReadyInAppView(context: context, media: media, player: model.playerName) {
                context.navigator.leave(for: .remote)
            } chooseAnother: {
                context.navigator.say("Choose the match on the TV, or share the link again.")
            }
        } else {
            status
        }
    }

    private var status: some View {
        let words = CastWords(
            stage: command.stage, detail: command.result?.detail, tv: context.tv.tv.name, player: model.playerName)
        return ActionScreen {
            ArtworkRow(
                context: context, title: model.media.map(PreviewWords.label) ?? "Cast",
                subtitle: context.tv.tv.name, artwork: model.media?.artwork)
            StatusPanel(
                title: words.headline, text: words.note, isCaution: words.isCaution,
                isWaiting: command.stage.isPending)
        } actions: {
            switch command.stage {
            case .awaitingApproval:
                WideButton("Add to queue instead", icon: "text.badge.plus", action: model.moveToQueue)
                WideButton("Cancel request", kind: .secondary, action: model.cancel)
            case .notReceived:
                WideButton("Try again", icon: "arrow.clockwise", action: model.sendAgain)
                done(.secondary)
            case .partial where command.result?.detail?.partial?.canShow == true:
                WideButton("Try opening it again", icon: "arrow.clockwise", kind: .secondary, action: model.showAgain)
                done(.primary)
            default: done(.primary)
            }
        }
        .navigationTitle("Cast to \(context.tv.tv.name)")
    }

    private func done(_ kind: WideButton.Kind) -> some View { WideButton("Done", kind: kind, action: model.done) }
}
