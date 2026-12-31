#if DEBUG
    import CouchloomFeatures
    import CouchloomUI
    import SwiftUI

    /// The share sheet's screens inside the app: a UI test cannot reach the share extension's process. They get
    /// the same attachments as there, and the same rules; only the process and its limits are missing.
    struct ShareSheetStage: View {
        @State private var model: ShareSheetModel
        @State private var isClosed = false

        init(environment: AppEnvironment, shared: UITestScenario.Shared, storage: String?) {
            let temporary = FileManager.default.temporaryDirectory
            let item = NSExtensionItem()
            item.attachments = try! shared.attachments(in: temporary)
            _model = State(
                initialValue: ShareSheetModel(
                    services: .sharing(
                        pairedTVs: environment.pairedTVs, credentials: environment.credentials,
                        settings: environment.settings, resolver: environment.resolver,
                        transports: environment.transports),
                    folders: .init(
                        shared: temporary.appendingPathComponent("ui-test-\(storage ?? "none")"),
                        temporary: temporary),
                    items: [item]))
        }

        var body: some View {
            if isClosed {
                Text("The share sheet is closed")
            } else {
                ShareSheet(model: model, version: "0.1.0") { isClosed = true }
            }
        }
    }

    extension UITestScenario.Shared {
        /// As the apps of the system hand them over.
        fileprivate func attachments(in folder: URL) throws -> [NSItemProvider] {
            let files = try files.map { file in
                let url = folder.appendingPathComponent(file.name)
                try Data(count: file.bytes).write(to: url)
                return NSItemProvider(contentsOf: url)!
            }
            return addresses.map { NSItemProvider(object: URL(string: $0)! as NSURL) }
                + texts.map { NSItemProvider(object: $0 as NSString) } + files
        }
    }
#endif
