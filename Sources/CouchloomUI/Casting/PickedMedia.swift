import CouchloomFeatures
import CoreTransferable
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// A picture or a video from the photo library, copied where the app may keep it until it is sent.
struct PickedMedia: Transferable {
    let file: PickedFile

    /// In the order the app wants them: the library makes a JPEG of what a TV may not read, such as HEIC.
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .gif) { try keep($0.file) }
        FileRepresentation(importedContentType: .png) { try keep($0.file) }
        FileRepresentation(importedContentType: .jpeg) { try keep($0.file) }
        FileRepresentation(importedContentType: .movie) { try keep($0.file) }
        FileRepresentation(importedContentType: .image) { try keep($0.file) }
    }

    static func keep(_ url: URL) throws -> PickedMedia { PickedMedia(file: try PickedFiles.keep(url, mime: mime(url))) }

    static func mime(_ url: URL) -> String? { UTType(filenameExtension: url.pathExtension)?.preferredMIMEType }
}

extension PickModel {
    /// What the photo picker sets. It is empty again right away: the next time begins anew.
    var photos: Binding<[PhotosPickerItem]> {
        Binding {
            []
        } set: { items in
            Task {
                await self.take(
                    items.map { item in { try? await item.loadTransferable(type: PickedMedia.self)?.file } })
            }
        }
    }

    /// What the file picker says.
    func imported(_ result: Result<[URL], any Error>) {
        guard case .success(let urls) = result else { return unreadable() }
        Task { await take(urls.map { url in { try? PickedMedia.keep(url).file } }) }
    }
}
