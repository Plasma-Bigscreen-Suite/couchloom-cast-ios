#if DEBUG
    import CouchloomCore
    import Foundation

    /// What a UI test asks the app to start with, as JSON in one variable of the launch environment.
    /// Compiled into the app (debug builds only) and into the UI tests.
    ///
    /// With a scenario the app never touches what a person has stored, the network's Bonjour, the
    /// camera or the microphone. It does make real connections, to the addresses given here.
    struct UITestScenario: Codable, Equatable, Sendable {
        static let variable = "COUCHLOOM_UI_TEST"

        struct Announced: Codable, Equatable, Sendable {
            var id: String
            var name: String
            var host = "127.0.0.1"
            var port: Int
            /// TXT `fp`.
            var pinPrefix: String?
        }

        /// What another app shares.
        struct Shared: Codable, Equatable, Sendable {
            /// Web addresses that are shared as such.
            var addresses: [String] = []
            var texts: [String] = []
            var files: [File] = []

            /// A file of this many bytes; its name says what it is.
            struct File: Codable, Equatable, Sendable {
                var name: String
                var bytes = 100_000
            }
        }

        /// Nil keeps everything in memory. A name keeps it in files and a Keychain service of that
        /// name instead, so that it is still there when the test starts the app again.
        var storage: String?
        /// Paired already, with their credentials by `tv_id`. In memory only.
        var paired: [PairedTV] = []
        var tokens: [String: String] = [:]
        /// What discovery finds.
        var announced: [Announced] = []
        /// The person declined the local network prompt.
        var localNetworkDenied = false
        /// What the QR scanner reads as soon as it is shown.
        var scannedCode: String?
        /// False: the person declined the camera, and `scannedCode` is never read.
        var cameraAllowed = true
        /// False: the person declined the microphone. When allowed it hears silence.
        var microphoneAllowed = true
        /// False: iOS has not asked about the microphone yet; `microphoneAllowed` is what the person answers.
        var microphoneAsked = true
        /// The person turned the assistant's microphone on in the app before. In memory only.
        var microphoneTurnedOn = false
        /// Show a page that asks the first announced TV for its `/info` instead of the app's screens.
        var showsProbe = false
        /// Show the share sheet with this in it instead of the app's screens.
        var shared: Shared?
    }

    extension UITestScenario {
        /// Nil when this is not a UI test. A scenario that does not decode is a mistake in the test,
        /// so the app stops instead of starting with a person's data.
        init?(environment: [String: String]) {
            guard let text = environment[Self.variable] else { return nil }
            self = try! JSONDecoder().decode(Self.self, from: Data(text.utf8))
        }

        var environment: [String: String] {
            [Self.variable: String(decoding: try! JSONEncoder().encode(self), as: UTF8.self)]
        }
    }
#endif
