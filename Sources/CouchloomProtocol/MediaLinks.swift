import Foundation

/// The services whose links the TV opens in an app. It is only used to tell a link that names something
/// to play from any other address, and to see that two addresses name the same thing: what a link opens
/// is always the TV's decision.
public enum MediaLinks {
    /// A link of a known service. `item` is nil for a profile, a search or the front page.
    public struct Match: Hashable, Sendable {
        public let service: String
        public let item: String?
    }

    /// The known service a link belongs to; nil for any other address.
    public static func match(_ link: SharedLink) -> Match? {
        let host = bare(link.host)
        guard let service = services.first(where: { $0.hosts.contains(host) }) else { return nil }
        let path = URLText.page(of: link.url).split(separator: "/").dropFirst(2).map(String.init)
        return Match(service: service.name, item: service.item(path, URLText.parameters(URLText.query(of: link.url))))
    }

    /// The link names one thing on a known service: a film, a song, a video.
    public static func namesMedia(_ link: SharedLink) -> Bool { match(link)?.item != nil }

    /// Links that name the same thing once, in order: the mobile and the desktop address, `youtu.be` and
    /// `watch?v=`, http and https, with and without a final slash. One with a start time is preferred.
    public static func distinct(_ links: [SharedLink]) -> [SharedLink] {
        var order: [String] = []
        var chosen: [String: SharedLink] = [:]
        for link in links {
            let name = identity(link)
            guard let known = chosen[name] else {
                order.append(name)
                chosen[name] = link
                continue
            }
            if known.startTime == nil, link.startTime != nil { chosen[name] = link }
        }
        return order.compactMap { chosen[$0] }
    }

    private static func identity(_ link: SharedLink) -> String {
        if let match = match(link), let item = match.item { return "\(match.service) \(item)" }
        let rest = link.url.drop { $0 != ":" }.dropFirst(3).drop { !"/?#".contains($0) }
        return bare(link.host) + (rest.hasSuffix("/") ? rest.dropLast() : rest)
    }

    private static func bare(_ host: String) -> String {
        var host = Substring(host)
        for prefix in ["www.", "m."] where host.hasPrefix(prefix) { host = host.dropFirst(prefix.count) }
        return String(host)
    }

    private typealias Item = @Sendable ([String], [String: String]) -> String?

    private struct Service: Sendable {
        let name: String
        let hosts: Set<String>
        let item: Item

        init(_ name: String, _ hosts: Set<String>, _ item: @escaping Item) {
            self.name = name
            self.hosts = hosts
            self.item = item
        }
    }

    /// The first of `kinds` in the path with the part after it: `movie/603-the-matrix`.
    private static func after(_ path: [String], _ kinds: Set<String>) -> String? {
        guard let index = path.firstIndex(where: kinds.contains), index + 1 < path.count else { return nil }
        return "\(path[index])/\(path[index + 1])"
    }

    /// Any address below the front page, of a service that has one page per thing.
    private static func page(_ path: [String]) -> String? { path.isEmpty ? nil : path.joined(separator: "/") }
    private static func short(_ path: [String]) -> String? { page(path).map { "short/" + $0 } }

    private static func youtube(_ path: [String], _ query: [String: String]) -> String? {
        switch path.first {
        case "watch": query["v"]
        case "shorts", "live", "embed", "v", "e": path.count > 1 ? path[1] : nil
        case "playlist": query["list"].map { "list/" + $0 }
        default: nil
        }
    }

    private static func imdb(_ path: [String]) -> String? {
        // A picture of a title's gallery is that picture, not the title.
        guard !path.contains(where: { $0.hasPrefix("mediaviewer") }), let title = after(path, ["title"])?.dropFirst(6),
            title.hasPrefix("tt"), (5...10).contains(title.dropFirst(2).count), isNumber(title.dropFirst(2))
        else { return nil }
        return String(title)
    }

    private static func isNumber(_ text: some StringProtocol) -> Bool { text.allSatisfy { $0.isASCII && $0.isNumber } }

    private static let music: Set<String> = ["track", "album", "playlist", "artist", "song", "episode", "show"]
    private static let deep: Item = { path, _ in path.count >= 2 ? page(path) : nil }

    private static let services = [
        Service("IMDb", ["imdb.com"]) { path, _ in imdb(path) },
        Service("IMDb", ["imdb.to"]) { path, _ in short(path) },
        Service("TMDB", ["themoviedb.org"]) { path, _ in after(path, ["movie", "tv"]) },
        Service("Trakt", ["trakt.tv", "app.trakt.tv"]) { path, _ in
            path.count >= 2 && ["movies", "shows"].contains(path[0]) ? page(path) : nil
        },
        Service("Letterboxd", ["letterboxd.com"]) { path, _ in after(path, ["film"]) },
        Service("Letterboxd", ["boxd.it"]) { path, _ in page(path) },
        Service("Netflix", ["netflix.com"]) { path, _ in
            after(path, ["title", "watch"]).map { String($0.drop { $0 != "/" }.dropFirst()) }
        },
        Service("Disney+", ["disneyplus.com"], deep),
        Service("Prime Video", ["primevideo.com"], deep),
        Service("Prime Video", ["amazon.com", "amazon.co.uk", "amazon.de", "amazon.ca", "amazon.fr"]) { path, _ in
            path.count >= 3 && path.starts(with: ["gp", "video"]) ? page(path) : nil
        },
        Service("Apple TV", ["tv.apple.com"], deep),
        Service("Max", ["max.com", "play.max.com", "hbomax.com", "play.hbomax.com"], deep),
        Service("Hulu", ["hulu.com"], deep),
        Service("JustWatch", ["justwatch.com"], deep),
        Service("Rotten Tomatoes", ["rottentomatoes.com"], deep),
        Service("YouTube Music", ["music.youtube.com"]) { path, query in
            ["browse", "channel"].contains(path.first) ? deep(path, query) : youtube(path, query)
        },
        Service("YouTube", ["youtube.com", "youtube-nocookie.com"], youtube),
        Service("YouTube", ["youtu.be"]) { path, _ in path.first },
        Service("Spotify", ["open.spotify.com"]) { path, _ in after(path, music) },
        Service("Spotify", ["spotify.link", "spotify.app.link"]) { path, _ in short(path) },
        Service("Apple Music", ["music.apple.com"]) { path, query in
            query["i"].map { "song/" + $0 } ?? (after(path, music) == nil ? nil : page(path))
        },
        Service("TIDAL", ["tidal.com", "listen.tidal.com"]) { path, _ in after(path, music) },
        Service("Deezer", ["deezer.com"]) { path, _ in after(path, music) },
        Service("Deezer", ["link.deezer.com", "deezer.page.link", "dzr.page.link"]) { path, _ in short(path) },
        Service("Apple Podcasts", ["podcasts.apple.com"]) { path, query in
            after(path, ["podcast"]) == nil ? nil : path.joined(separator: "/") + "?" + (query["i"] ?? "")
        },
        Service("Pocket Casts", ["pca.st", "pocketcasts.com", "play.pocketcasts.com"]) { path, _ in page(path) },
        Service("Overcast", ["overcast.fm"]) { path, _ in page(path) },
        Service("Twitch", ["twitch.tv", "clips.twitch.tv"]) { path, _ in page(path) },
        Service("Vimeo", ["vimeo.com", "player.vimeo.com"]) { path, _ in path.first(where: isNumber) },
    ]
}
