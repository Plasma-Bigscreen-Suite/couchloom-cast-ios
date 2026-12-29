import CouchloomContract
import Foundation

/// Reads the stamped fixtures of the contract (`contract/fixtures`).
public enum ContractFixtures {
    /// The bytes of a fixture, such as `responses/info.json`.
    public static func data(_ path: String) throws -> Data {
        try Data(contentsOf: ContractFiles.url("fixtures/\(path)"))
    }

    /// The `value` of a `{"_comment","_schema","value"}` fixture, as JSON bytes.
    public static func value(_ path: String) throws -> Data {
        let object = try JSONSerialization.jsonObject(with: data(path))
        guard let fixture = object as? [String: Any], let value = fixture["value"] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
    }
}
