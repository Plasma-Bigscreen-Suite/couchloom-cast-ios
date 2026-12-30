import CouchloomFeatures
import SwiftUI

/// The Remote section. Not built yet: it shows its title and keeps the assistant's place.
struct RemoteScreen: View {
    let context: FeatureContext

    var body: some View {
        VStack {
            Text("Remote")
            AssistantEntry(context: context, place: .remote)
        }
        .navigationTitle("Remote")
    }
}
