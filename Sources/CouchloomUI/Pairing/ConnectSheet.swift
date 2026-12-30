import CouchloomFeatures
import SwiftUI

/// The sheet for connecting to a TV: Find a TV, and over it the address, the scanner and the pairing.
struct ConnectSheet: View {
    @State private var model: PairingModel
    private let app: AppModel
    private let scanner: ScannerMaker

    init(app: AppModel, start: ConnectStart, scanner: @escaping ScannerMaker) {
        self.app = app
        self.scanner = scanner
        _model = State(initialValue: app.pairing(start))
    }

    var body: some View {
        NavigationStack(path: $model.path) {
            FindTVView(model: model, pairedIDs: Set(app.roster.tvs.map(\.id)))
                .toolbar { CloseButton { app.navigator.sheet = nil } }
                .navigationDestination(for: PairingModel.Page.self) { page in
                    switch page {
                    case .address: AddressEntryView(model: model)
                    case .scan: ScanView(model: model, scanner: scanner)
                    case .pairing: PairingView(model: model)
                    }
                }
                .toolbarTitleDisplayMode(.inline)
        }
        // A swipe must not end a pairing that waits at the TV.
        .interactiveDismissDisabled(model.path.last == .pairing)
        .onAppear { model.appear() }
        .onDisappear { model.disappear() }
    }
}
