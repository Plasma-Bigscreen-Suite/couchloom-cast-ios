import CouchloomFeatures
import SwiftUI

/// The TV has another identity than the paired one, or it removed this device (P12, Trust).
struct TrustView: View {
    let model: AppModel

    var body: some View {
        let tv = model.roster.current
        let name = tv?.name ?? "This TV"
        let removed = tv?.revoked == true
        ActionScreen {
            Message(
                icon: "exclamationmark.triangle", isCaution: true, text: TVWords.trust(name, removed: removed))
        } actions: {
            WideButton("Pair again") { model.navigator.sheet = .connect(.find) }
            WideButton("Forget \(name)", kind: .secondary) {
                model.navigator.sheet = nil
                Task { if let tv { await model.forget(tv.id) } }
            }
        }
        .navigationTitle(TVWords.trustTitle(removed: removed))
        .toolbar { CloseButton { model.navigator.sheet = nil } }
    }
}
