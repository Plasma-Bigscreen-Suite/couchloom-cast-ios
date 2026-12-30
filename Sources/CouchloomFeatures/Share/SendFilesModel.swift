import CouchloomClient
import CouchloomProtocol
import Foundation
import Observation

/// Sends files to the TV, one after another: each is looked at in the preview before the next one goes.
/// A transfer ends with this model.
@MainActor @Observable public final class SendFilesModel {
    public enum Stage: Sendable, Equatable {
        case preparing
        /// How much of it the TV has, 0 to 1.
        case sending(Double)
        /// The TV has all of it and looks at it.
        case checking
        /// It can be cast.
        case ready
        case failed(String)
        case canceled
    }

    public let context: FeatureContext
    public private(set) var stage = Stage.preparing
    /// Which file it is about, from 0.
    public private(set) var index = 0
    public private(set) var size: Int64?

    @ObservationIgnored private let offers: [FileOffer]
    @ObservationIgnored private var sending: Task<Void, Never>?
    /// Where the current file is, once it was opened.
    @ObservationIgnored private var file: URL?
    @ObservationIgnored private var transferID: String?

    public init(_ context: FeatureContext, offers: [FileOffer]) {
        self.context = context
        self.offers = offers
        size = offers.first?.size
    }

    deinit { sending?.cancel() }

    public var count: Int { offers.count }
    public var hasNext: Bool { index + 1 < count }
    public var isRunning: Bool {
        switch stage {
        case .preparing, .sending, .checking: true
        case .ready, .failed, .canceled: false
        }
    }

    public var name: String { offer?.name ?? "Shared file" }
    /// "Video  ·  1.2 GB".
    public var about: String { SendFilesWords.about(offer?.mime, size: size) }

    /// Nil only when there is no file at all.
    private var offer: FileOffer? { offers.indices.contains(index) ? offers[index] : nil }

    /// Begins with the first file. Once; the screen may appear again.
    public func start() { if sending == nil { send() } }

    /// Sends the file that did not arrive once more.
    public func again() { if !isRunning, stage != .ready { send() } }

    public func next() {
        guard hasNext, !isRunning else { return }
        index += 1
        size = offer?.size
        file = nil
        send()
    }

    /// Ends the transfer and returns when the TV has been told to forget what it got.
    public func cancel() async {
        guard isRunning else { return }
        sending?.cancel()
        await sending?.value
    }

    /// Opens the preview of the file the TV has.
    public func review() {
        if let transferID { context.navigator.open(.preview(PreviewRequest(.transfer(id: transferID)))) }
    }

    // MARK: One file

    private func send() {
        guard let offer else { return stage = .canceled }
        stage = .preparing
        transferID = nil
        // It must not keep the model, whose end ends it.
        sending = Task { [weak self, file, client = context.client, timing = context.timing] in
            var sent = 0.0
            do throws(SendFailure) {
                let url = try await Self.open(offer, file)
                self?.opened(url)
                let (steps, reporter) = AsyncStream.makeStream(
                    of: (Int64, Int64).self, bufferingPolicy: .bufferingNewest(1))
                let watching = Task {
                    var last = 0.0
                    for await (bytes, size) in steps {
                        last = Double(bytes) / Double(size)
                        self?.moved(to: last, of: size)
                    }
                    return last
                }
                let upload = TransferUpload(
                    client: client, source: FileUploadSource(url: url), name: offer.fullName(at: url),
                    mime: offer.mime, timing: timing)
                let result: Result<Transfer, UploadError>
                do throws(UploadError) {
                    result = .success(try await upload.run { reporter.yield(($0, $1)) })
                } catch {
                    result = .failure(error)
                }
                reporter.finish()
                sent = await watching.value
                switch result {
                case .success(let transfer): self?.arrived(transfer, offer.isCopy ? url : nil)
                case .failure(let error): throw .upload(error)
                }
            } catch {
                self?.stage = Task.isCancelled ? .canceled : .failed(SendFilesWords.failure(error, sent: sent))
            }
        }
    }

    private nonisolated static func open(_ offer: FileOffer, _ known: URL?) async throws(SendFailure) -> URL {
        if let known { return known }
        do { return try await offer.open() } catch { throw .unreadable }
    }

    private func opened(_ url: URL) {
        file = url
        stage = .sending(0)
    }

    private func moved(to share: Double, of size: Int64) {
        self.size = size
        stage = share < 1 ? .sending(share) : .checking
    }

    private func arrived(_ transfer: Transfer, _ copy: URL?) {
        if let copy { try? FileManager.default.removeItem(at: copy.deletingLastPathComponent()) }
        transferID = transfer.transferID
        stage = .ready
        context.feedback(.confirm)
        review()
    }
}

/// Why a file did not get to the TV.
enum SendFailure: Error {
    /// The sharing app did not hand it over.
    case unreadable
    case upload(UploadError)
}
