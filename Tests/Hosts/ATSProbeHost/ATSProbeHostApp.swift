import SwiftUI

/// An app with no App Transport Security keys at all. CI runs the transport proofs inside it too,
/// to learn which of the real app's ATS keys the connection to a TV needs (docs/TRANSPORT.md).
@main
struct ATSProbeHostApp: App {
    var body: some Scene {
        WindowGroup { Text("ATS probe host") }
    }
}
