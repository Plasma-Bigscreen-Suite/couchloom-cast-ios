import CouchloomTestSupport
import Foundation
import Testing

@testable import CouchloomProtocol

@Suite struct LinkTests {
    static let table = try! JSON(parsing: ContractFixtures.data("share/payloads.json"))

    private func link(_ url: String) throws -> SharedLink { try #require(SharedLink(url)) }
    private func links(_ text: String) -> [String] { SharedLink.links(in: text).map(\.url) }

    // MARK: The contract's table

    @Test func everySharedTextGivesTheContractsLink() {
        #expect(Self.table["cases"].array.count > 40)
        for entry in Self.table["cases"].array {
            let texts = [entry["text"], entry["subject"], entry["title"]].compactMap(\.string)
            let found = SharedLink.links(in: texts.joined(separator: "\n"))
            #expect(found.first?.url == entry["url"].string, "\(entry["id"])")
            #expect(found.count == entry["links"].int, "\(entry["id"])")
        }
    }

    @Test func theTrackingListIsTheContracts() {
        #expect(LinkCleaner.tracking == Self.table["tracking_parameters"].array.compactMap(\.string))
    }

    @Test func everyServiceTheTVOpensInAnAppIsKnown() throws {
        for entry in Self.table["cases"].array {
            guard let resolver = entry["resolver"].string, let url = entry["url"].string else { continue }
            let named = resolver != "web" && entry["outcome"] != "invalid_url"
            #expect(try MediaLinks.namesMedia(link(url)) == named, "\(entry["id"])")
        }
    }

    // MARK: Finding links

    @Test func aLinkInASentence() {
        let found = SharedLink.links(in: "Watch this: https://youtu.be/ALPINELIGHT?t=734.")
        #expect(found.map(\.url) == ["https://youtu.be/ALPINELIGHT?t=734"])
        #expect(found.first?.host == "youtu.be" && found.first?.startTime == 734)
        #expect(
            links("(see https://en.wikipedia.org/wiki/Film_(genre))") == ["https://en.wikipedia.org/wiki/Film_(genre)"])
        #expect(links("no links here").isEmpty && links("").isEmpty)
    }

    @Test func manyLinks() {
        #expect(
            links("a https://a.example/1 b https://b.example/2 and again https://a.example/1")
                == ["https://a.example/1", "https://b.example/2"])
        #expect(links((1...30).map { "https://a.example/\($0)" }.joined(separator: " ")).count == 20)
    }

    @Test func addressesWithoutASchemeAndBareIDs() {
        let title = ["https://www.imdb.com/title/tt0111161/"]
        #expect(links("A film (www.imdb.com/title/tt0111161/).") == title)
        #expect(links("watch youtu.be/ALPINELIGHT!") == ["https://youtu.be/ALPINELIGHT"])
        #expect(links("imdb:///title/tt0111161?ref=app") == title)
        #expect(links("Alpine Light tt0111161") == title)
        #expect(links("https://a.example/tt0111161") == ["https://a.example/tt0111161"])
        #expect(links("watt0111161 tt12 me@youtu.be/x a.example/x").isEmpty)
    }

    @Test func spotifyAddresses() {
        #expect(
            links("Play spotify:album:1A2GTWGtFfWp7KSQTwWOyo then SPOTIFY:PLAYLIST:37i9dQ") == [
                "https://open.spotify.com/album/1A2GTWGtFfWp7KSQTwWOyo", "https://open.spotify.com/playlist/37i9dQ",
            ])
        #expect(links("xspotify:track:abc spotify:user:abc spotify:track:").isEmpty)
    }

    @Test func htmlGivesItsAnchorsThenItsText() {
        func html(_ text: String) -> [String] { SharedLink.links(inHTML: text).map(\.url) }
        #expect(
            html(#"<img src="https://a.example/l.png"><a class=x HREF = 'https://a.example/v?a=1&amp;b=2'>Watch</a>"#)
                == ["https://a.example/v?a=1&b=2"])
        #expect(html("<p>https://a.example/w</p>") == ["https://a.example/w"])
        #expect(html(" ").isEmpty)
    }

    @Test(arguments: [
        "javascript:alert(1)", "file:///x.mp4", "https://user:pass@example.com/x", "https://user@example.com/x",
        "https://", "https://a b.example/", "https://a.example/\u{7}", "https://a.example:99999/", "",
        "https://example.com/" + String(repeating: "a", count: 2048),
        "https://" + String(repeating: "a", count: 254) + "/",
    ])
    func whatCannotBeSent(_ text: String) { #expect(SharedLink(text) == nil) }

    @Test func anAddressIsKeptAsItIs() throws {
        let link = try link(" HTTPS://WWW.Example.com.:8443/Zürich?q=ä#t=1:30 ")
        #expect(link.url == "HTTPS://WWW.Example.com.:8443/Zürich?q=ä#t=1:30")
        #expect(link.host == "www.example.com" && link.startTime == 90)
    }

    // MARK: Start times

    @Test(arguments: [
        ("734", 734.0), ("734s", 734), ("12m14s", 734), ("12M14S", 734), ("1h2m3s", 3723), ("12:14", 734),
        ("1:02:03", 3723), ("1.5", 1.5), (" 90 ", 90), ("2h", 7200),
    ])
    func times(_ text: String, _ seconds: Double) { #expect(StartTime.parse(text) == seconds) }

    @Test(arguments: [
        "abc", "-5", "0", "", "12:75", "1:60:00", "9999999999", "12m14x", "s", "999h", "javascript:alert(1)",
    ])
    func whatIsNoTime(_ text: String) { #expect(StartTime.parse(text) == nil) }

    @Test(arguments: [
        ("https://youtu.be/a?t=734", 734.0), ("https://www.youtube.com/embed/a?start=734", 734),
        ("https://a.example/v?time_continue=5", 5), ("https://a.example/v.mp4#t=12:14", 734),
        ("https://a.example/v?t=10#t=20", 10), ("https://a.example/v?t=x&start=3", 3),
        ("https://a.example/v#start=4", 4), ("https://a.example/v?t=1%3A30", 90),
    ])
    func timesOfLinks(_ url: String, _ seconds: Double) { #expect(SharedLink(url)?.startTime == seconds) }

    @Test func parametersAreReadWithCare() {
        #expect(URLText.parameters("a=1&=2&b&c=x+y&d=%zz&a=3") == ["a": "3", "c": "x y"])
        #expect(URLText.parameters(nil).isEmpty)
        #expect(Pattern("(").matches("(").isEmpty, "a pattern that cannot be read finds nothing")
    }

    // MARK: Cleaning

    @Test(arguments: [
        ("https://a.example/v", "https://a.example/v"),
        ("https://a.example/v?utm_source=x&UTM_MEDIUM=y", "https://a.example/v"),
        ("https://a.example/v?q=a%20b&&fbclid=1&t=1", "https://a.example/v?q=a%20b&t=1"),
        ("https://a.example/v?si=1&t=1#t=10", "https://a.example/v?t=1#t=10"),
        ("https://a.example/v?si=1#x", "https://a.example/v#x"),
        ("https://a.example/#a?si=1", "https://a.example/#a?si=1"),
    ])
    func cleaning(_ url: String, _ clean: String) { #expect(LinkCleaner.clean(url) == clean) }

    @Test func whatTracks() {
        #expect(LinkCleaner.isTracking("utm_campaign") && LinkCleaner.isTracking("TRACKID"))
        #expect(!LinkCleaner.isTracking("utm") && !LinkCleaner.isTracking("ref"))
    }

    // MARK: Services

    @Test(arguments: [
        "https://www.imdb.com/", "https://www.imdb.com/name/nm0000151/", "https://www.imdb.com/title/",
        "https://www.imdb.com/title/tt0111161/mediaviewer/rm1/", "https://www.imdb.com/title/ttx/",
        "https://www.themoviedb.org/movie", "https://trakt.tv/users/alex", "https://www.netflix.com/browse",
        "https://www.hulu.com/welcome", "https://www.amazon.com/dp/B0ALPINE01", "https://www.youtube.com/@alpine",
        "https://www.youtube.com/watch", "https://www.youtube.com/shorts", "https://www.youtube.com/playlist",
        "https://youtu.be/", "https://music.youtube.com/browse", "https://open.spotify.com/", "https://spotify.link/",
        "https://link.deezer.com/", "https://music.apple.com/us/browse", "https://podcasts.apple.com/us/charts",
        "https://vimeo.com/features",
    ])
    func pagesThatNameNothing(_ url: String) throws {
        let match = try #require(MediaLinks.match(link(url)))
        #expect(match.item == nil)
    }

    @Test(arguments: [
        "https://www.youtube.com/shorts/ALPINELIGHT", "https://www.youtube.com/playlist?list=PL1234567890",
        "https://music.youtube.com/browse/MPREb_1", "https://music.youtube.com/playlist?list=OL1",
        "https://music.apple.com/us/album/violet-hour/1440000000", "https://music.apple.com/us/album/v/1?i=2",
        "https://tidal.com/browse/track/1", "https://www.deezer.com/en/track/1", "https://link.deezer.com/s/1",
        "https://podcasts.apple.com/us/podcast/x/id15", "https://overcast.fm/+x", "https://www.twitch.tv/alpine",
        "https://pca.st/episode/1", "https://player.vimeo.com/video/76979871", "https://m.imdb.com/title/tt0111161/",
        "https://imdb.to/3Cr0ss", "https://spotify.link/abc",
    ])
    func pagesThatNameSomething(_ url: String) throws { #expect(try MediaLinks.namesMedia(link(url))) }

    @Test func anotherSiteIsNoService() throws {
        #expect(try MediaLinks.match(link("https://imdb.com.example.org/title/tt0111161/")) == nil)
    }

    @Test func theSameThingOnce() {
        func distinct(_ urls: String...) -> [String] {
            MediaLinks.distinct(urls.compactMap(SharedLink.init)).map(\.url)
        }
        #expect(distinct("https://a.example/v", "http://www.a.example/v/") == ["https://a.example/v"])
        #expect(distinct("https://a.example", "https://a.example/") == ["https://a.example"])
        #expect(distinct("https://a.example/v?a=1", "https://a.example/v?a=2").count == 2)
        #expect(
            distinct(
                "https://youtu.be/A", "https://b.example/1", "https://m.youtube.com/watch?v=A&t=9",
                "https://youtu.be/A?t=3")
                == ["https://m.youtube.com/watch?v=A&t=9", "https://b.example/1"], "one that says where to start")
        #expect(distinct("https://youtu.be/A", "https://music.youtube.com/watch?v=A").count == 2)
        #expect(
            distinct(
                "https://podcasts.apple.com/us/podcast/x/id15?i=1", "https://podcasts.apple.com/us/podcast/x/id15?i=2"
            )
            .count == 2)
    }
}
