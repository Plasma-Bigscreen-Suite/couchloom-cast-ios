import CouchloomCore
import Foundation

/// The paired TVs as one JSON file in the app group's container, so the share extension sees them
/// too. No secret is in it (`KeychainCredentialStore`) and it is left out of backups: a restored
/// device has none of the credentials that belong to it.
///
/// Every call reads the file again, because the extension may have changed it, and a change is made
/// under file coordination, so the app and the extension do not overwrite each other's.
public actor FilePairedTVStore: PairedTVStore {
    private struct Contents: Codable {
        var version = 1
        var tvs: [PairedTV]
    }

    private let file: URL

    public init(directory: URL) {
        file = directory.appendingPathComponent("paired-tvs.json")
    }

    public func all() throws -> [PairedTV] {
        try read(file)
    }

    public func save(_ tv: PairedTV) throws {
        try change { tvs in
            if let index = tvs.firstIndex(where: { $0.id == tv.id }) {
                tvs[index] = tv
            } else {
                tvs.append(tv)
            }
        }
    }

    public func remove(id: String) throws {
        try change { tvs in tvs.removeAll { $0.id == id } }
    }

    private func read(_ file: URL) throws -> [PairedTV] {
        let data: Data
        do {
            data = try Data(contentsOf: file)
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }
        do {
            return try JSONDecoder().decode(Contents.self, from: data).tvs
        } catch {
            // Not a list of this app any more. Keeping it in place would stop every later pairing,
            // so it is set aside and the list starts again.
            let aside = file.deletingPathExtension().appendingPathExtension("damaged.json")
            _ = try? FileManager.default.removeItem(at: aside)
            try FileManager.default.moveItem(at: file, to: aside)
            return []
        }
    }

    private func change(_ body: (inout [PairedTV]) -> Void) throws {
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Stays a failure when the coordinator gives up without calling back.
        var outcome = Result<Void, any Error>.failure(CocoaError(.fileWriteUnknown))
        NSFileCoordinator().coordinate(writingItemAt: file, options: [], error: nil) { url in
            outcome = Result {
                var tvs = try read(url)
                body(&tvs)
                try write(tvs, to: url)
            }
        }
        try outcome.get()
    }

    private func write(_ tvs: [PairedTV], to file: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(Contents(tvs: tvs))
            .write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        // Replacing the file dropped the mark, so it is set after every write.
        var url = file
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }
}
