import CouchloomProtocol
import CouchloomTestSupport
import Foundation
import Testing

@testable import CouchloomFeatures
@testable import CouchloomUI

@Suite struct ScrubbingTests {
    @Test func theFingerCountsUntilTheTVFollows() {
        var slider = Scrubbing()
        #expect(slider.hold(true) == nil)
        slider.drag(to: 0.7)
        slider.follow()
        #expect(slider.value == 0.7, "the TV’s value came while the finger was still there")
        #expect(slider.hold(false) == 0.7)
        #expect(slider.value == 0.7)
        slider.follow()
        #expect(slider.value == nil)
    }

    @Test func aTouchWithoutAMoveSendsNothing() {
        var slider = Scrubbing()
        _ = slider.hold(true)
        #expect(slider.hold(false) == nil)
    }
}

@Suite struct PrimaryActionTests {
    @MainActor @Test func theButtonIsWhatThisDeviceMayDo() {
        let all: [CastAction] = [.playNow, .ask, .queue]
        #expect(PreviewModel.primary(of: all, .playNow) == .playNow)
        #expect(PreviewModel.primary(of: [.ask], .playNow) == .ask)
        #expect(PreviewModel.primary(of: all, .ask) == .ask)
        #expect(PreviewModel.primary(of: [.playNow, .queue], .ask) == nil)
        #expect(PreviewModel.primary(of: all, .queueOnly) == nil)
        #expect(PreviewModel.primary(of: all, .block) == nil)
    }
}

@Suite struct NavigatorLeaveTests {
    @MainActor @Test func leavingClosesWhatIsOpenAndShowsTheFirstScreen() {
        let navigator = Navigator()
        navigator.open(.sendLink)
        navigator.setPath([.history], of: .queue)
        navigator.leave(for: .queue)
        #expect(navigator.tab == .queue)
        #expect(navigator.paths[.home]?.isEmpty == true)
        #expect(navigator.paths[.queue]?.isEmpty == true)
        navigator.open(.sendLink)
        navigator.leave(for: .queue)
        #expect(navigator.tab == .queue)
        #expect(navigator.paths[.queue]?.isEmpty == true)
    }
}

/// The files a person picked; one after the other, for they share one folder.
@Suite(.serialized) struct PickedFilesTests {
    private func original(_ name: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(name)
        try Data("holiday".utf8).write(to: file)
        return file
    }

    @Test func aPickedFileIsCopiedWithItsNameAndKind() throws {
        let file = try original("Holiday.mp4")
        let one = try PickedMedia.keep(file).file
        let two = try PickedFiles.keep(file, mime: nil)
        #expect(one.name == "Holiday.mp4")
        #expect(one.mime == "video/mp4")
        #expect(two.mime == "application/octet-stream")
        #expect(one.url != two.url)
        try FileManager.default.removeItem(at: file)
        #expect(try Data(contentsOf: one.url) == Data("holiday".utf8))
        #expect(throws: (any Error).self) { try PickedMedia.keep(file) }
        #expect(PickedMedia.mime(URL(fileURLWithPath: "/a/photo.jpg")) == "image/jpeg")
    }

    @Test func copiesAreRemovedAfterADay() throws {
        let copy = try PickedFiles.keep(try original("Old.mp4"), mime: nil)
        PickedFiles.removeOld()
        #expect(FileManager.default.fileExists(atPath: copy.url.path))
        PickedFiles.removeOld(now: Date() + 90_000)
        #expect(!FileManager.default.fileExists(atPath: copy.url.path))
        try FileManager.default.removeItem(at: PickedFiles.folder)
        PickedFiles.removeOld()
    }
}
