import CouchloomProtocol
import CouchloomTestSupport
import Foundation
import Testing

@testable import CouchloomShare

private let title = "https://www.imdb.com/title/tt0111161/"
private let caption = "Check out this title! https://www.imdb.com/title/tt0111161/?ref_=ext_shr_lnk"

private func file(_ name: String? = nil, _ kind: SharedFile.Kind = .photo, size: Int64? = nil) -> SharedFile {
    SharedFile(name: name, mime: nil, kind: kind, size: size) { _ in throw ShareUnreadable() }
}

private func evaluate(
    _ text: String? = nil, address: String? = nil, html: String? = nil, files: [SharedFile] = []
) -> Said {
    let content = SharedContent(
        texts: text.map { [$0] } ?? [], addresses: address.map { [$0] } ?? [], html: html, files: files)
    return Said(ShareIntake.evaluate(content))
}

/// An outcome that can be compared.
private enum Said: Equatable {
    case links([String])
    case files([String?])
    case choose([String], [String?])
    case refused(ShareRefusal)

    init(_ outcome: ShareOutcome) {
        self =
            switch outcome {
            case .links(let links): .links(links.map(\.url))
            case .files(let files): .files(files.map(\.name))
            case .choose(let links, let files): .choose(links.map(\.url), files.map(\.name))
            case .refused(let refusal): .refused(refusal)
            }
    }
}

/// The one classification of shares: the link, the files, or a question to the person.
@Suite struct ShareIntakeTests {
    /// What the phone does with each payload is part of the contract.
    @Test func everyPayloadOfTheContract() throws {
        let cases = try JSON(parsing: ContractFixtures.data("share/payloads.json"))["cases"].array
        #expect(cases.count > 50)
        for payload in cases {
            let texts = ["text", "subject", "title"].compactMap { payload[$0].string }
            let said = Said(ShareIntake.evaluate(SharedContent(texts: texts)))
            guard let url = payload["url"].string else {
                #expect(said == .refused(.noLink), "\(payload["id"])")
                continue
            }
            guard case .links(let links) = said else {
                Issue.record("\(payload["id"]) is not a link")
                continue
            }
            #expect(links.first == url)
            #expect(links.count == payload["links"].int)
        }
    }

    @Test func linksWithoutFiles() {
        #expect(evaluate(caption) == .links([title]))
        #expect(evaluate("Alpine Light", address: title) == .links([title]))
        #expect(evaluate("Look", html: "<p>See <a href=\"\(title)\">this title</a></p>") == .links([title]))
        #expect(
            evaluate("one https://a.example/1 two https://b.example/2")
                == .links(["https://a.example/1", "https://b.example/2"]))
        #expect(
            evaluate("On IMDb https://m.imdb.com/title/tt0111161", address: title) == .links([title]), "the same twice")
    }

    @Test func noLink() {
        #expect(evaluate("just words") == .refused(.noLink))
        #expect(evaluate(html: "<b>just words</b>") == .refused(.noLink))
        #expect(evaluate() == .refused(.empty))
        #expect(evaluate(" \n") == .refused(.empty))
    }

    @Test func aMediaLinkWinsOverItsArtwork() {
        #expect(evaluate(caption, files: [file("poster.jpg", size: 640_000)]) == .links([title]))
        #expect(evaluate(address: title, files: [file()]) == .links([title]))
    }

    @Test func whatCannotBeSentIsNoObstacleForALink() {
        #expect(evaluate("https://a.example/1", files: [file("paper.pdf", .other)]) == .links(["https://a.example/1"]))
    }

    @Test func filesStayFiles() {
        let all = [file("beach.jpg"), file("clip.mp4", .video), file("song.mp3", .audio)]
        #expect(evaluate(files: all) == .files(["beach.jpg", "clip.mp4", "song.mp3"]))
        #expect(evaluate("My song", files: [all[2]]) == .files(["song.mp3"]))
        #expect(evaluate("More on https://blog.example/trip", files: [all[0]]) == .files(["beach.jpg"]), "a caption")
        #expect(
            evaluate("https://www.youtube.com/@alpine", files: [all[0], all[0]]) == .files(["beach.jpg", "beach.jpg"]))
    }

    @Test func whatIsNotForATVIsRefused() {
        #expect(evaluate(files: [file("paper.pdf", .other)]) == .refused(.unsupported))
        #expect(evaluate(files: [file("beach.jpg"), file("paper.pdf", .other)]) == .refused(.unsupported))
        #expect(evaluate(files: [file("film.mp4", .video, size: ShareIntake.largestFile + 1)]) == .refused(.tooLarge))
        #expect(evaluate(files: [file("film.mp4", .video, size: ShareIntake.largestFile)]) == .files(["film.mp4"]))
        #expect(evaluate(files: Array(repeating: file(), count: 51)) == .refused(.tooMany))
        #expect(evaluate(files: Array(repeating: file(), count: 50)) == .files(Array(repeating: nil, count: 50)))
    }

    @Test func aMediaLinkWithAPersonsOwnFilesIsAQuestion() {
        #expect(evaluate(caption, files: [file("IMG_1234.HEIC")]) == .choose([title], ["IMG_1234.HEIC"]))
        #expect(
            evaluate(caption, files: [file("scan.jpg", size: ShareIntake.largestArtwork + 1)])
                == .choose([title], ["scan.jpg"]))
        #expect(evaluate(caption, files: [file("a.jpg"), file("b.jpg")]) == .choose([title], ["a.jpg", "b.jpg"]))
        #expect(evaluate(caption, files: [file("clip.mp4", .video)]) == .choose([title], ["clip.mp4"]))
    }

    @Test func anUnclearCaptionIsAQuestion() {
        let page = "https://cast.home.example/articles/alpine-light"
        #expect(evaluate(address: page, files: [file("hero.jpg")]) == .choose([page], ["hero.jpg"]))
        let channel = "https://www.youtube.com/@alpine"
        #expect(evaluate(channel, files: [file("me.jpg")]) == .choose([channel], ["me.jpg"]))
    }

    @Test func everyRefusalSaysWhy() {
        #expect(
            ShareRefusal.allCases.map(\.sentence) == [
                "Nothing was shared.", "There’s no web link in what you shared.",
                "Couchloom Cast can send photos, videos, music and links.",
                "That’s too many items at once. Share up to 50.", "That file is too large to send.",
                "That app shared a file Couchloom Cast isn’t allowed to read.",
            ])
    }
}
