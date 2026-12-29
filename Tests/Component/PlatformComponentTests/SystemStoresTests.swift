import CouchloomCore
import CouchloomPlatform
import CouchloomTestSupport
import Foundation
import Testing

@Suite final class FilePairedTVStoreTests {
    private let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("couchloom-\(UUID().uuidString)", isDirectory: true)
    private var file: URL { directory.appendingPathComponent("paired-tvs.json") }

    deinit { try? FileManager.default.removeItem(at: directory) }

    private func tv(_ id: String, name: String = "Living Room TV") -> PairedTV {
        PairedTV(
            id: id, name: name, endpoint: ReceiverEndpoint(host: "192.0.2.7"), pin: TestIdentity.tvA.pin,
            deviceID: "device")
    }

    @Test func itStartsEmpty() async throws {
        #expect(try await FilePairedTVStore(directory: directory).all().isEmpty)
    }

    @Test func whatOneStoreSavesAnotherReads() async throws {
        let (app, sheet) = (FilePairedTVStore(directory: directory), FilePairedTVStore(directory: directory))
        try await app.save(tv("a"))
        try await sheet.save(tv("b"))
        var changed = tv("a", name: "Bedroom TV")
        changed.revoked = true
        try await sheet.save(changed)
        #expect(try await app.all() == [changed, tv("b")])
        try await app.remove(id: "a")
        try await app.remove(id: "unknown")
        #expect(try await sheet.all() == [tv("b")])
    }

    @Test func manyWritersLoseNothing() async throws {
        let directory = directory
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<20 {
                let tv = tv("tv-\(index)")
                group.addTask { try await FilePairedTVStore(directory: directory).save(tv) }
            }
            try await group.waitForAll()
        }
        #expect(try await FilePairedTVStore(directory: directory).all().count == 20)
    }

    @Test func theFileIsLeftOutOfBackups() async throws {
        let store = FilePairedTVStore(directory: directory)
        try await store.save(tv("a"))
        try await store.save(tv("b"))
        #expect(try file.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    }

    @Test func aDamagedFileIsSetAsideAndPairingGoesOn() async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = FilePairedTVStore(directory: directory)
        for damage in ["not json", "{\"version\":1}"] {
            try Data(damage.utf8).write(to: file)
            #expect(try await store.all().isEmpty)
            let aside = directory.appendingPathComponent("paired-tvs.damaged.json")
            #expect(try String(contentsOf: aside, encoding: .utf8) == damage)
        }
        try await store.save(tv("a"))
        #expect(try await store.all() == [tv("a")])
    }

    @Test func aFolderThatCannotBeWrittenIsAnError() async throws {
        try Data().write(to: directory)
        let store = FilePairedTVStore(directory: directory)
        await #expect(throws: (any Error).self) { try await store.save(self.tv("a")) }
    }
}

@Suite struct DefaultsSettingsStoreTests {
    @Test func aSettingIsKeptAndRemoved() async {
        let suite = "couchloom-\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let store = DefaultsSettingsStore(suiteName: suite)
        #expect(await store.data(forKey: "quickShare") == nil)
        await store.set(Data("on".utf8), forKey: "quickShare")
        #expect(await DefaultsSettingsStore(suiteName: suite).data(forKey: "quickShare") == Data("on".utf8))
        await store.set(nil, forKey: "quickShare")
        #expect(await store.data(forKey: "quickShare") == nil)
    }
}
