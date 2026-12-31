import Foundation

/// Copies of shared files, each in a folder of its own so that it keeps its name.
enum FileCopy {
    /// Moves a file that would be gone soon.
    static func take(_ file: URL, to folder: URL) throws -> URL {
        let target = try place(for: file, in: folder)
        try FileManager.default.moveItem(at: file, to: target)
        return target
    }

    /// Copies a file of another app. On one volume that takes no space and no time.
    static func make(of file: URL, in folder: URL) throws -> URL {
        let isScoped = file.startAccessingSecurityScopedResource()
        defer { if isScoped { file.stopAccessingSecurityScopedResource() } }
        let target = try place(for: file, in: folder)
        try FileManager.default.copyItem(at: file, to: target)
        return target
    }

    private static func place(for file: URL, in folder: URL) throws -> URL {
        let own = folder.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
        return own.appendingPathComponent(file.lastPathComponent)
    }
}
