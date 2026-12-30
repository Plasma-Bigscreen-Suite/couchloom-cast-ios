import CouchloomCore
import CouchloomProtocol
import CouchloomShare
import Foundation
import Observation

/// "Cast to TV" in the share sheet, from what another app shared to the TV that got it.
///
/// It runs in a process of its own that has little memory and ends with the sheet, so the TV's screens stand
/// on an `AppModel` of its own, which is given the paired TVs and never pairs one.
@MainActor @Observable public final class ShareSheetModel {
    public enum Stage {
        case reading
        /// Nothing can be sent, and why.
        case refused(String)
        /// It has a link and files, and only the person knows which is meant.
        case choose(ShareChoice)
        case chooseLink([String])
        case chooseTV
        /// It is kept for the app, which has to pair first.
        case waiting(Waiting)
        case quick(QuickShareModel)
        case files(SendFilesModel)
        /// A link that is in the preview, or was.
        case link(String)
    }

    public enum Waiting: Sendable, Equatable {
        case noTV
        case untrusted(name: String, removed: Bool)
    }

    private enum Subject {
        case link(SharedLink, wasChosen: Bool)
        case files([SharedFile])
    }

    public let app: AppModel
    public private(set) var stage = Stage.reading

    @ObservationIgnored private let services: AppServices
    @ObservationIgnored private let folders: Folders
    @ObservationIgnored private let read: @Sendable () async -> SharedContent
    @ObservationIgnored private var links: [SharedLink] = []
    @ObservationIgnored private var files: [SharedFile] = []
    @ObservationIgnored private var subject: Subject?
    /// The connection `stage` is about.
    @ObservationIgnored private var tv: TVConnection?
    @ObservationIgnored private var keeping: Task<Void, Never>?

    /// Where files are copied to.
    public struct Folders: Sendable {
        /// For those on their way to the TV; removed with the sheet.
        var sending: URL
        /// For those that wait for the app.
        var waiting: URL

        /// `shared` is a folder the app can read, `temporary` need not be one. Copies of a sheet that was killed
        /// go once they are a day old.
        public init(shared: URL, temporary: URL, now: Date = Date()) {
            waiting = shared.appendingPathComponent("Waiting shares")
            let all = temporary.appendingPathComponent("Shares")
            sending = all.appendingPathComponent(UUID().uuidString)
            let files = FileManager.default
            for old in (try? files.contentsOfDirectory(at: all, includingPropertiesForKeys: [.creationDateKey])) ?? [] {
                let made = (try? old.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
                if now.timeIntervalSince(made) > ShareInbox.longest { try? files.removeItem(at: old) }
            }
        }
    }

    /// `items` are what the share sheet handed over.
    public convenience init(services: AppServices, folders: Folders, items: [NSExtensionItem]) {
        let shared = SharedItems(items)
        self.init(services: services, folders: folders) { await shared.content() }
    }

    /// `read` says what was shared.
    init(services: AppServices, folders: Folders, read: @escaping @Sendable () async -> SharedContent) {
        self.services = services
        self.folders = folders
        self.read = read
        app = AppModel(services: services)
    }

    // MARK: What is shared

    public func start() async {
        guard case .reading = stage else { return }
        switch ShareIntake.evaluate(await read()) {
        case .refused(let refusal): stage = .refused(refusal.sentence)
        case .files(let files): await go(.files(files))
        case .links(let links): await offer(links)
        case .choose(let links, let files):
            (self.links, self.files) = (links, files)
            stage = .choose(ShareChoice(files: files.map(\.kind)))
        }
    }

    public func chooseLinks() async { await offer(links) }
    public func chooseFiles() async { await go(.files(files)) }

    public func choose(link url: String) async {
        if let link = links.first(where: { $0.url == url }) { await go(.link(link, wasChosen: true)) }
    }

    private func offer(_ links: [SharedLink]) async {
        self.links = links
        if links.count == 1 { return await go(.link(links[0], wasChosen: false)) }
        stage = .chooseLink(links.map(\.url))
    }

    // MARK: Which TV

    private func go(_ subject: Subject) async {
        self.subject = subject
        do { app.roster.tvs = try await services.pairedTVs.all() } catch {
            stage = .refused("Your TVs can’t be read right now. Unlock this phone, then share again.")
            return
        }
        switch QuickShare.target(app.roster.tvs, defaultID: await services.settings.value(forKey: SettingKey.shareTV)) {
        case .tv(let tv), .needsPairing(let tv): await choose(tv: tv.id)
        case .choose: stage = .chooseTV
        case .noTV: keep(.noTV)
        }
    }

    public func choose(tv id: String) async {
        await app.select(id)
        await follow()
    }

    /// Another TV was chosen on one of the screens, or this one must not be talked to any more. For after
    /// `app.context` or `app.navigator.sheet` changed.
    public func follow() async {
        guard let context = app.context, subject != nil, keeping == nil else { return }
        if app.navigator.sheet == .trust {
            app.navigator.reset()
            return keep(.untrusted(name: context.tv.tv.name, removed: context.tv.tv.revoked))
        }
        guard context.tv !== tv else { return }
        let isFirst = tv == nil
        tv = context.tv
        await begin(context, isFirst: isFirst)
    }

    private func begin(_ context: FeatureContext, isFirst: Bool) async {
        switch subject {
        case .files(let files)?:
            let model = SendFilesModel(
                context, offers: files.map { FileOffer($0, folder: folders.sending) })
            stage = .files(model)
            model.start()
        case .link(let link, let wasChosen)?:
            // On another TV the preview that is open is made again by itself.
            guard isFirst else { return }
            let isQuick = await services.settings.value(forKey: SettingKey.quickShare) ?? true
            guard isQuick, !wasChosen else { return preview(link) }
            let model = QuickShareModel(context, link: link) { [weak self] in self?.preview(link) }
            stage = .quick(model)
            model.start()
        case nil: break
        }
    }

    private func preview(_ link: SharedLink) {
        stage = .link(link.url)
        openPreview()
    }

    /// Opens the preview of the link again.
    public func openPreview() {
        if case .link(let url) = stage { app.navigator.open(.preview(PreviewRequest(.url(url)))) }
    }

    // MARK: Without a TV

    /// Keeps the share for the app and says so.
    private func keep(_ why: Waiting) {
        guard let subject else { return }
        stop()
        stage = .reading
        keeping = Task {
            var folder = folders.waiting.appendingPathComponent(UUID().uuidString)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try folder.setResourceValues(values)
                let share = try await waiting(subject, in: folder)
                try Task.checkCancellation()
                await ShareInbox(settings: services.settings).put(share, in: folder, now: services.timing.now())
                stage = .waiting(why)
            } catch {
                try? FileManager.default.removeItem(at: folder)
                stage = .refused(ShareRefusal.unreadable.sentence)
            }
        }
    }

    private func waiting(_ subject: Subject, in folder: URL) async throws -> ShareInbox.Share {
        switch subject {
        case .link(let link, _): return .link(link.url)
        case .files(let files):
            var kept: [ShareInbox.File] = []
            for file in files {
                let url = try await file.copy(folder)
                let name = FileOffer(file, folder: folder).fullName(at: url)
                kept.append(ShareInbox.File(url: url, name: name, mime: file.mime ?? ""))
            }
            return .files(kept)
        }
    }

    // MARK: The end

    private func stop() {
        if case .quick(let model) = stage { model.stop() }
        if case .files(let model) = stage { Task { await model.cancel() } }
    }

    /// The sheet goes: a transfer ends, and the TV forgets the part it got, if it can be told in a moment.
    public func close() async {
        keeping?.cancel()
        if case .files(let model) = stage {
            let cancelling = Task { await model.cancel() }
            let (ends, end) = AsyncStream.makeStream(of: Void.self)
            Task {
                await cancelling.value
                end.finish()
            }
            Task { [timing = services.timing] in
                try? await timing.sleep(.seconds(2))
                end.finish()
            }
            for await _ in ends {}
        } else {
            stop()
        }
        app.setActive(false)
        try? FileManager.default.removeItem(at: folders.sending)
    }
}

/// The question whether the link or the files are meant.
public struct ShareChoice: Sendable, Equatable {
    /// "This share has a link and a file."
    public var text: String
    /// "Send the picture".
    public var files: String

    init(files kinds: [SharedFile.Kind]) {
        let names: [SharedFile.Kind: String] = [.photo: "picture", .video: "video"]
        let one = (Set(kinds).count == 1 ? names[kinds[0]] : nil) ?? "file"
        text = "This share has a link and \(kinds.count == 1 ? "a file" : "files")."
        files = kinds.count == 1 ? "Send the \(one)" : "Send the \(kinds.count) \(one)s"
    }
}
