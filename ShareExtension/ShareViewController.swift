import CouchloomFeatures
import CouchloomPlatform
import CouchloomTransport
import CouchloomUI
import SwiftUI
import UIKit

/// "Cast to TV" in the share sheet: puts `ShareSheet` into the extension's window and gives it what the app
/// and the extension share. Everything it does is in the package, where it is tested.
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        // Closing ends a transfer properly; a swipe would only end the process.
        isModalInPresentation = true

        let bundle = Bundle.main
        let group = bundle.object(forInfoDictionaryKey: "CouchloomAppGroup") as! String
        let keychainGroup = bundle.object(forInfoDictionaryKey: "CouchloomKeychainGroup") as! String
        let shared = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)!
        let model = ShareSheetModel(
            services: .sharing(
                pairedTVs: FilePairedTVStore(directory: shared),
                // The same names as in the app's AppIdentifiers.
                credentials: KeychainCredentialStore(
                    service: "io.github.plasmabigscreensuite.couchloomcast", accessGroup: keychainGroup),
                settings: DefaultsSettingsStore(suiteName: group), resolver: SystemHostResolver(),
                transports: URLSessionTransportFactory()),
            folders: .init(shared: shared, temporary: FileManager.default.temporaryDirectory),
            items: extensionContext?.inputItems as? [NSExtensionItem] ?? [])
        let sheet = UIHostingController(
            rootView: ShareSheet(
                model: model, version: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as! String
            ) { [weak self] in self?.extensionContext?.completeRequest(returningItems: nil) })

        addChild(sheet)
        sheet.view.frame = view.bounds
        sheet.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(sheet.view)
        sheet.didMove(toParent: self)
    }
}
