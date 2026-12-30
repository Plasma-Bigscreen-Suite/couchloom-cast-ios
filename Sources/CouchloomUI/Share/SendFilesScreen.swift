import CouchloomFeatures
import SwiftUI

/// Sends the files one after another (P15). Not built yet: it shows its title.
struct SendFilesScreen: View {
    let context: FeatureContext
    let files: [PickedFile]
    var body: some View { Text("Send a file").navigationTitle("Send a file") }
}
