import CouchloomFeatures
import SwiftUI

/// The Home section. Not built yet: it shows its title and keeps the assistant's place.
struct HomeScreen: View {
    let context: FeatureContext

    var body: some View {
        VStack {
            Text("Home")
            AssistantEntry(context: context, place: .home)
        }
        .navigationTitle("Home")
    }
}
