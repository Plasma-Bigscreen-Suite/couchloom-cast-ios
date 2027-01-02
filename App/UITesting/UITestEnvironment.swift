#if DEBUG
    import CouchloomCore
    import CouchloomFeatures
    import CouchloomPlatform
    import CouchloomTransport
    import SwiftUI

    extension AppEnvironment {
        /// The app as a UI test wants it: real connections, everything else scripted.
        static func uiTest(_ scenario: UITestScenario) -> AppEnvironment {
            var environment = AppEnvironment(
                pairedTVs: MemoryPairedTVStore(scenario.paired),
                credentials: MemoryCredentialStore(scenario.tokens),
                settings: MemorySettingsStore(scenario.settings),
                discovery: ScriptedDiscovery(state: scenario.discovered),
                resolver: SystemHostResolver(),
                transports: URLSessionTransportFactory(),
                microphone: SilentMicrophone(
                    isAllowed: scenario.microphoneAllowed, wasAsked: scenario.microphoneAsked),
                scanner: .scripted(scenario.scannedCode, isAllowed: scenario.cameraAllowed),
                haptics: Haptics { _ in }
            )
            if let name = scenario.storage {
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ui-test-\(name)")
                environment.pairedTVs = FilePairedTVStore(directory: folder)
                environment.credentials = KeychainCredentialStore(service: "ui-test-\(name)", accessGroup: nil)
                environment.settings = DefaultsSettingsStore(suiteName: "ui-test-\(name)")
            }
            return environment
        }
    }

    extension UITestScenario {
        var settings: [String: Data] {
            microphoneTurnedOn ? [SettingKey.assistantMicrophone: Data("true".utf8)] : [:]
        }

        var discovered: DiscoveryState {
            if localNetworkDenied { return .denied }
            return .searching(
                announced.map {
                    DiscoveredTV(
                        id: $0.id, name: $0.name, endpoint: ReceiverEndpoint(host: $0.host, port: $0.port),
                        pinPrefix: $0.pinPrefix, protocolVersion: 1)
                })
        }
    }

    actor MemoryPairedTVStore: PairedTVStore {
        private var tvs: [PairedTV]

        init(_ tvs: [PairedTV]) { self.tvs = tvs }

        func all() -> [PairedTV] { tvs }

        func save(_ tv: PairedTV) {
            let index = tvs.firstIndex { $0.id == tv.id } ?? tvs.endIndex
            tvs.replaceSubrange(index..<min(index + 1, tvs.endIndex), with: [tv])
        }

        func remove(id: String) { tvs.removeAll { $0.id == id } }
    }

    actor MemoryCredentialStore: CredentialStore {
        private var tokens: [String: String]

        init(_ tokens: [String: String]) { self.tokens = tokens }

        func token(forTV id: String) -> String? { tokens[id] }
        func setToken(_ token: String, forTV id: String) { tokens[id] = token }
        func removeToken(forTV id: String) { tokens[id] = nil }
    }

    actor MemorySettingsStore: SettingsStore {
        private var values: [String: Data]

        init(_ values: [String: Data]) { self.values = values }

        func data(forKey key: String) -> Data? { values[key] }
        func set(_ data: Data?, forKey key: String) { values[key] = data }
    }

    /// One state, for as long as somebody looks.
    struct ScriptedDiscovery: TVDiscovery {
        var state: DiscoveryState

        func browse() -> AsyncStream<DiscoveryState> {
            let (stream, continuation) = AsyncStream.makeStream(of: DiscoveryState.self)
            continuation.yield(state)
            return stream
        }
    }

    /// Hears silence in real time, 20 ms at a time.
    actor SilentMicrophone: MicrophoneCapture {
        private let isAllowed: Bool
        private var wasAsked: Bool
        private var speaking: Task<Void, Never>?

        init(isAllowed: Bool, wasAsked: Bool) {
            self.isAllowed = isAllowed
            self.wasAsked = wasAsked
        }

        func authorization() -> MicrophoneAuthorization {
            guard wasAsked else { return .undetermined }
            return isAllowed ? .granted : .denied
        }

        func requestAuthorization() -> Bool {
            wasAsked = true
            return isAllowed
        }

        func start() throws -> AsyncThrowingStream<Data, any Error> {
            guard authorization() == .granted else { throw MicrophoneError.notAuthorized }
            stop()
            let (stream, output) = AsyncThrowingStream.makeStream(of: Data.self, throwing: (any Error).self)
            speaking = Task {
                while !Task.isCancelled {
                    output.yield(Data(count: VoiceAudioFormat.frameBytes))
                    try? await Task.sleep(for: .milliseconds(20))
                }
                output.finish()
            }
            return stream
        }

        func stop() {
            speaking?.cancel()
            speaking = nil
        }
    }

    extension QRCodeReader {
        /// "Reads" the code half a second after it is shown, or nothing; without permission it says so instead.
        /// Not at once, which no camera does: the screen is still sliding in then, and iOS 27 loses the title
        /// of a screen that is pushed meanwhile.
        static func scripted(_ code: String?, isAllowed: Bool) -> QRCodeReader {
            QRCodeReader { onCode, onProblem in
                AnyView(
                    Color.black.task {
                        if !isAllowed { return onProblem(.denied) }
                        try? await Task.sleep(for: .milliseconds(500))
                        if let code, !Task.isCancelled { onCode(code) }
                    })
            }
        }
    }
#endif
