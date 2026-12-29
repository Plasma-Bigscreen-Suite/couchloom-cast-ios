// swift-tools-version: 6.0
import Foundation
import PackageDescription

// The library targets are fixed here. Test targets are not listed: every folder under
// Tests/Unit, Tests/Component and Tests/Integration is one test target named after the folder,
// so a new test target needs no edit of this file (docs/ARCHITECTURE.md, "Tests").

let libraries: [(name: String, dependencies: [String])] = [
    ("CouchloomCore", []),
    ("CouchloomTransport", ["CouchloomCore"]),
    ("CouchloomProtocol", ["CouchloomCore"]),
    ("CouchloomClient", ["CouchloomCore", "CouchloomProtocol"]),
    ("CouchloomVoice", ["CouchloomCore", "CouchloomProtocol"]),
    ("CouchloomShare", ["CouchloomCore", "CouchloomProtocol", "CouchloomClient"]),
    ("CouchloomPlatform", ["CouchloomCore"]),
    (
        "CouchloomFeatures",
        ["CouchloomCore", "CouchloomProtocol", "CouchloomClient", "CouchloomVoice", "CouchloomShare"]
    ),
    ("CouchloomUI", ["CouchloomCore", "CouchloomProtocol", "CouchloomFeatures"]),
]

let testSupport = ["CouchloomTestSupport", "CouchloomContract"]

/// The level suffix every test target of a folder must carry, so `swift test --filter` and the
/// CI levels select by name.
let levels = ["Unit": "UnitTests", "Component": "ComponentTests", "Integration": "IntegrationTests"]

func testTargets() -> [Target] {
    let root = URL(fileURLWithPath: Context.packageDirectory).appendingPathComponent("Tests")
    var targets: [Target] = []
    for (folder, suffix) in levels.sorted(by: { $0.key < $1.key }) {
        let directory = root.appendingPathComponent(folder)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        for name in names.sorted() where !name.hasPrefix(".") {
            precondition(name.hasSuffix(suffix), "Tests/\(folder)/\(name): the name must end in \(suffix)")
            targets.append(
                .testTarget(
                    name: name,
                    dependencies: (libraries.map(\.name) + testSupport).map { .byName(name: $0) },
                    path: "Tests/\(folder)/\(name)"
                )
            )
        }
    }
    return targets
}

let package = Package(
    name: "CouchloomCast",
    platforms: [.iOS(.v17), .macOS(.v15)],
    products: (libraries.map(\.name) + testSupport).map { .library(name: $0, targets: [$0]) },
    targets: libraries.map { library in
        .target(name: library.name, dependencies: library.dependencies.map { .byName(name: $0) })
    } + [
        // The stamped copy of the receiver's contract (tools/refresh-contract.sh). Only tests use it.
        .target(
            name: "CouchloomContract",
            path: "contract",
            sources: ["ContractFiles.swift"],
            resources: [
                .copy("fixtures"), .copy("STAMP"), .copy("SHA256SUMS"), .copy("CONTRACT.md"),
            ]
        ),
        // Test doubles shared by the test targets and the app-hosted tests: a TLS server on
        // loopback, the test identities and the fixture reader. Never linked into the app.
        .target(
            name: "CouchloomTestSupport",
            dependencies: ["CouchloomCore", "CouchloomContract"],
            path: "Tests/CouchloomTestSupport",
            resources: [.copy("Resources/identities")]
        ),
    ] + testTargets(),
    swiftLanguageModes: [.v6]
)
