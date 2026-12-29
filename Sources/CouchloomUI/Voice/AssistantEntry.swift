import CouchloomFeatures
import SwiftUI

/// The way to the TV's assistant on another feature's screen; nothing when the TV has none. Not built yet.
struct AssistantEntry: View {
    enum Place {
        /// A tile among those of "Send to TV".
        case home
        /// The microphone button of the remote.
        case remote
    }

    let context: FeatureContext
    let place: Place

    var body: some View { EmptyView() }
}

/// The assistant's section in More; nothing when the TV has none. Not built yet.
struct AssistantSettings: View {
    let context: FeatureContext

    var body: some View { EmptyView() }
}
