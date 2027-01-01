import Foundation
import Observation

/// Files on their way from a picker to the screen that sends them.
@MainActor @Observable public final class PickModel {
    /// They are being copied, or fetched from iCloud.
    public private(set) var isPreparing = false
    @ObservationIgnored private let context: FeatureContext

    public init(_ context: FeatureContext) { self.context = context }

    /// `files` gives each picked file, or nil for one that cannot be read. The others are sent.
    public func take(_ files: [@Sendable () async -> PickedFile?]) async {
        guard !files.isEmpty, !isPreparing else { return }
        isPreparing = true
        PickedFiles.removeOld()
        var picked: [PickedFile] = []
        for file in files { if let file = await file() { picked.append(file) } }
        isPreparing = false
        if picked.count < files.count { unreadable() }
        if !picked.isEmpty { context.navigator.open(.sendFiles(picked)) }
    }

    public func unreadable() { context.navigator.say("The file is no longer available on this phone.") }
}
