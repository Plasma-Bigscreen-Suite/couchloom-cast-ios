import CouchloomClient
import CouchloomCore
import CouchloomProtocol
import CouchloomShare
import CouchloomTestSupport
import CouchloomTransport
import Foundation
import Testing

@testable import CouchloomFeatures

struct Broken: Error {}

/// What the app and its share extension keep together, in memory.
actor Storage: PairedTVStore, CredentialStore, SettingsStore {
    private(set) var tvs: [PairedTV]
    private var settings: [String: Data] = [:]
    private var isLocked = false
    private var hasTokens: Bool

    init(_ tvs: [PairedTV], hasTokens: Bool) {
        self.tvs = tvs
        self.hasTokens = hasTokens
    }

    /// Nothing can be read, as before the phone is unlocked for the first time.
    func lock() { isLocked = true }

    func all() throws -> [PairedTV] {
        if isLocked { throw Broken() }
        return tvs
    }

    func save(_ tv: PairedTV) {
        tvs.removeAll { $0.id == tv.id }
        tvs.append(tv)
    }

    func remove(id: String) { tvs.removeAll { $0.id == id } }

    func token(forTV id: String) throws -> String? {
        guard hasTokens else { throw Broken() }
        return FakeReceiver.token
    }

    func setToken(_ token: String, forTV id: String) {}
    func removeToken(forTV id: String) {}

    func data(forKey key: String) -> Data? { settings[key] }
    func set(_ data: Data?, forKey key: String) { settings[key] = data }
}

/// Every name leads to this machine; one that starts with "gone" leads nowhere.
struct Names: HostResolver {
    func addresses(for host: String) async throws -> [String] {
        if host.hasPrefix("gone") { throw Broken() }
        return ["127.0.0.1"]
    }
}

/// The time a test makes pass for what waits on the app's side.
final class Clock: @unchecked Sendable {
    private let lock = NSLock()
    private var ahead: TimeInterval = 0

    func pass(_ time: TimeInterval) { lock.withLock { ahead += time } }
    var now: Date { lock.withLock { Date().addingTimeInterval(ahead) } }
}

/// A phone with paired TVs: its app and its share sheet, without their screens.
@MainActor final class Phone {
    let storage: Storage
    let services: AppServices
    let clock = Clock()
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("share-\(UUID().uuidString)")

    /// Every wait is twenty times shorter than in the app; but a TV gets as much time to answer as there, unless
    /// it is one that never does.
    init(_ tvs: PairedTV..., hasTokens: Bool = true, isPatient: Bool = true) {
        let limits = isPatient ? [QuickShareModel.patience, QuickShareModel.delay] : []
        storage = Storage(tvs, hasTokens: hasTokens)
        services = .sharing(
            pairedTVs: storage, credentials: storage, settings: storage, resolver: Names(),
            transports: URLSessionTransportFactory(),
            timing: ClientTiming(
                sleep: { try await Task.sleep(for: limits.contains($0) ? $0 : $0 / 20) }, now: { [clock] in clock.now })
        )
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    var sending: URL { folder.appendingPathComponent("temporary/Shares") }
    var waiting: URL { folder.appendingPathComponent("shared/Waiting shares") }
    var folders: ShareSheetModel.Folders {
        .init(
            shared: folder.appendingPathComponent("shared"), temporary: folder.appendingPathComponent("temporary"),
            now: clock.now)
    }

    /// Shares something and waits until the sheet knows what to do with it.
    func share(_ content: SharedContent) async -> ShareSheetModel {
        let sheet = ShareSheetModel(services: services, folders: folders) { content }
        await sheet.start()
        return sheet
    }

    func share(_ link: String) async -> ShareSheetModel { await share(SharedContent(addresses: [link])) }

    /// The app, started and connected.
    func app() async throws -> AppModel {
        let app = AppModel(services: services)
        await app.start()
        if app.phase == .ready { try await eventually("connected") { app.context?.tv.status == .connected } }
        return app
    }

    /// A file of another app.
    func file(_ name: String, _ bytes: Int = 200_000, mime: String = "video/mp4") throws -> URL {
        let theirs = folder.appendingPathComponent("theirs")
        try FileManager.default.createDirectory(at: theirs, withIntermediateDirectories: true)
        let url = theirs.appendingPathComponent(name)
        try Data((0..<bytes).map { UInt8(truncatingIfNeeded: $0 / 7) }).write(to: url)
        return url
    }

    /// The same, as it is shared.
    func shared(_ name: String, _ bytes: Int = 200_000, kind: SharedFile.Kind = .video) throws -> SharedFile {
        let url = try file(name, bytes)
        return SharedFile(name: name, mime: kind == .photo ? "image/jpeg" : "video/mp4", kind: kind) { folder in
            let own = folder.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
            let copy = own.appendingPathComponent(name)
            try FileManager.default.copyItem(at: url, to: copy)
            return copy
        }
    }

    /// Every file under a folder.
    func files(in folder: URL) -> [String] {
        FileManager.default.enumerator(atPath: folder.path)?.compactMap { $0 as? String }
            .filter { !$0.hasSuffix("/") && $0.contains(".") }.map { ($0 as NSString).lastPathComponent }.sorted() ?? []
    }
}

/// Waits until something holds, for at most twenty seconds.
@MainActor func eventually(
    _ what: String = "", sourceLocation: SourceLocation = #_sourceLocation, _ holds: () async -> Bool
) async throws {
    let end = ContinuousClock.now + .seconds(20)
    while await !holds() {
        try #require(ContinuousClock.now < end, "it did not come: \(what)", sourceLocation: sourceLocation)
        try await Task.sleep(for: .milliseconds(5))
    }
}

extension ShareSheetModel {
    var quick: QuickShareModel? { if case .quick(let model) = stage { model } else { nil } }
    var files: SendFilesModel? { if case .files(let model) = stage { model } else { nil } }
    var refusal: String? { if case .refused(let sentence) = stage { sentence } else { nil } }
    var waiting: Waiting? { if case .waiting(let why) = stage { why } else { nil } }
    var link: String? { if case .link(let url) = stage { url } else { nil } }

    /// The previews that are open.
    var previews: [ResolveInput] { app.navigator.previews }

    /// Waits until the sheet says this over a quick share.
    @discardableResult
    func says(_ heading: String, sourceLocation: SourceLocation = #_sourceLocation) async throws -> QuickShareModel {
        try await eventually(heading, sourceLocation: sourceLocation) { self.quick?.words.heading == heading }
        return try #require(quick)
    }
}

extension Navigator {
    var previews: [ResolveInput] {
        (paths[tab] ?? []).compactMap { if case .preview(let request) = $0 { request.input } else { nil } }
    }
}

extension PairedTV {
    /// A paired TV that is never there.
    static func away(_ id: String = "away") -> PairedTV {
        PairedTV(
            id: id, name: "Bedroom TV", endpoint: ReceiverEndpoint(host: "gone.local"), pin: TestIdentity.tvB.pin,
            deviceID: "device")
    }

    func with(_ change: (inout PairedTV) -> Void) -> PairedTV {
        var tv = self
        change(&tv)
        return tv
    }
}
