import CouchloomFeatures
import SwiftUI

/// The first screen of a section.
struct TabRoot: View {
    let tab: AppTab
    let model: AppModel
    let context: FeatureContext

    var body: some View {
        switch tab {
        case .home: HomeScreen(context: context)
        case .remote: RemoteScreen(context: context)
        case .queue: QueueScreen(context: context)
        case .more: MoreView(model: model, context: context)
        }
    }
}

/// The screen of a destination. The features' own screens are in their folders and take a `FeatureContext`
/// and what the destination carries.
struct DestinationView: View {
    let destination: AppDestination
    let model: AppModel
    let context: FeatureContext
    let parts: AppParts

    var body: some View {
        switch destination {
        case .yourTVs: YourTVsView(model: model)
        case .help: HelpView(version: parts.version)
        case .sendLink: SendLinkScreen(context: context)
        case .preview(let request): PreviewScreen(context: context, request: request)
        case .photos: PhotosScreen(context: context)
        case .history: HistoryScreen(context: context)
        case .sendFiles(let files): SendFilesScreen(context: context, files: files)
        case .shareTV: ShareTVScreen(context: context)
        case .mirror: MirrorScreen(context: context)
        }
    }
}
