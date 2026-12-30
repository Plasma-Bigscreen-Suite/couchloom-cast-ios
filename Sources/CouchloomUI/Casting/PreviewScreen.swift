import CouchloomFeatures
import SwiftUI

/// What will happen, before anything is sent (P08). Not built yet: it shows its title.
struct PreviewScreen: View {
    let context: FeatureContext
    let request: PreviewRequest
    var body: some View { Text("Preview").navigationTitle("Preview") }
}
