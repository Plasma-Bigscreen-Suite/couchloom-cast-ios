import CouchloomFeatures
import SwiftUI

/// What the screens need from the app besides its model.
public struct AppParts {
    public var scanner: ScannerMaker
    /// Such as "0.1.0".
    public var version: String

    public init(scanner: @escaping ScannerMaker, version: String) {
        self.scanner = scanner
        self.version = version
    }
}

/// The whole app: Welcome without a TV, else its four sections, and the sheets and notices over them.
public struct RootView: View {
    @Bindable private var navigator: Navigator
    private let model: AppModel
    private let parts: AppParts

    public init(model: AppModel, parts: AppParts) {
        self.model = model
        self.parts = parts
        navigator = model.navigator
    }

    public var body: some View {
        content
            .tint(.accentColor)
            .sheet(item: $navigator.sheet) { SheetView(sheet: $0, model: model, parts: parts) }
            .overlay(alignment: .bottom) {
                if let notice = navigator.notice {
                    NoticeBanner(text: notice.text)
                        .id(notice.id)
                        .task {
                            try? await Task.sleep(for: .seconds(4))
                            navigator.dismiss(notice)
                        }
                }
            }
    }

    @ViewBuilder private var content: some View {
        if let context = model.context {
            // Another connection makes every screen again (`FeatureContext`).
            MainView(model: model, context: context, parts: parts).id(ObjectIdentifier(context.tv))
        } else if model.phase == .loading {
            LoomMark().frame(width: 96)
        } else {
            WelcomeRoot(navigator: navigator, version: parts.version)
        }
    }
}

private struct WelcomeRoot: View {
    let navigator: Navigator
    let version: String
    @State private var isHelping = false

    init(navigator: Navigator, version: String) {
        self.navigator = navigator
        self.version = version
    }

    var body: some View {
        NavigationStack {
            WelcomeView(
                find: { navigator.sheet = .connect(.find) }, scan: { navigator.sheet = .connect(.scan) },
                help: { isHelping = true }
            )
            .navigationTitle("Couchloom Cast")
            .toolbarTitleDisplayMode(.inline)
            .navigationDestination(isPresented: $isHelping) { HelpView(version: version) }
        }
    }
}

/// One of the sheets over the app.
struct SheetView: View {
    let sheet: AppSheet
    let model: AppModel
    let parts: AppParts

    var body: some View {
        switch sheet {
        case .connect(let start): ConnectSheet(app: model, start: start, scanner: parts.scanner)
        case .chooseTV: NavigationStack { ChooseTVView(model: model).toolbarTitleDisplayMode(.inline) }
        case .trust: NavigationStack { TrustView(model: model).toolbarTitleDisplayMode(.inline) }
        case .connectionLost(let cast):
            NavigationStack { ConnectionLostView(model: model, cast: cast).toolbarTitleDisplayMode(.inline) }
        }
    }
}
