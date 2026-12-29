import Foundation

/// The stamped copy of the receiver's contract: `fixtures/`, `CONTRACT.md`, `STAMP` and
/// `SHA256SUMS`, as `tools/refresh-contract.sh` wrote them. For tests only.
public enum ContractFiles {
    /// The folder that holds `fixtures`, `STAMP`, `SHA256SUMS` and `CONTRACT.md`.
    public static var root: URL { Bundle.module.resourceURL ?? Bundle.module.bundleURL }

    /// A file of the copy, such as `fixtures/responses/info.json` or `STAMP`.
    public static func url(_ path: String) -> URL { root.appendingPathComponent(path) }
}
