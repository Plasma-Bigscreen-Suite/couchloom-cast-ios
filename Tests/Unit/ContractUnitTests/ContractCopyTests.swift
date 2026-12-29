import CouchloomContract
import CouchloomTestSupport
import CryptoKit
import Foundation
import Testing

/// The stamped copy in contract/ is exactly what tools/refresh-contract.sh wrote.
@Suite struct ContractCopyTests {
    private func stamp() throws -> [String: String] {
        var values: [String: String] = [:]
        for line in try String(contentsOf: ContractFiles.url("STAMP"), encoding: .utf8).split(separator: "\n")
        where !line.hasPrefix("#") {
            let parts = line.split(separator: "=", maxSplits: 1)
            values[String(parts[0])] = String(parts[1])
        }
        return values
    }

    @Test func theStampNamesTheContractThisAppSpeaks() throws {
        let stamp = try stamp()
        #expect(stamp["protocol"] == "1")
        #expect(stamp["assist-protocol"] == "1")
        #expect(stamp["contract"] == "Couchloom Cast contract, version 1")
        #expect(stamp["source"]?.hasPrefix("Plasma-Bigscreen-Suite/couchloom-cast ") == true)
        #expect(stamp["commit"]?.count == 40)
        let contract = try String(contentsOf: ContractFiles.url("CONTRACT.md"), encoding: .utf8)
        #expect(contract.hasPrefix("# Couchloom Cast contract, version 1\n"))
    }

    @Test func everyFileIsTheOneTheManifestLists() throws {
        let manifest = try String(contentsOf: ContractFiles.url("SHA256SUMS"), encoding: .utf8)
        var listed: [String: String] = [:]
        for line in manifest.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 1)
            listed[parts[1].trimmingCharacters(in: .whitespaces)] = String(parts[0])
        }
        var found: [String: String] = ["CONTRACT.md": try digest(ContractFiles.url("CONTRACT.md"))]
        let fixtures = ContractFiles.url("fixtures").resolvingSymlinksInPath()
        let files = FileManager.default.enumerator(at: fixtures, includingPropertiesForKeys: [.isRegularFileKey])!
        for case let file as URL in files
        where try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
            let relative = file.resolvingSymlinksInPath().path.dropFirst(fixtures.path.count + 1)
            found["fixtures/\(relative)"] = try digest(file)
        }
        #expect(found == listed)
        #expect(found.count > 90)
    }

    @Test func noFixtureClaimsAnotherProtocol() throws {
        for path in ["responses/info.json", "responses/info-assist.json", "responses/snapshot-device.json"] {
            let value = try JSONSerialization.jsonObject(with: ContractFixtures.value(path)) as? [String: Any]
            #expect(value?["protocol"] as? Int == 1, "\(path)")
        }
        let assist = try JSONSerialization.jsonObject(with: ContractFixtures.value("responses/info-assist.json"))
        let capabilities = (assist as? [String: Any])?["capabilities"] as? [String: Any]
        #expect((capabilities?["assist"] as? [String: Any])?["protocol"] as? Int == 1)
    }

    @Test func aFixtureWithoutAValueIsRefused() {
        #expect(throws: (any Error).self) { try ContractFixtures.value("voice/flows/tap.json.missing") }
        #expect(throws: CocoaError.self) { try ContractFixtures.value("share/payloads.json.none") }
    }

    private func digest(_ file: URL) throws -> String {
        SHA256.hash(data: try Data(contentsOf: file)).map { String(format: "%02x", $0) }.joined()
    }
}
