import Foundation

/// A web link that can be sent to the TV, without tracking parameters.
public struct SharedLink: Hashable, Sendable {
    public let url: String
    /// Lower case, without a final dot.
    public let host: String
    /// Seconds, when the link names a start (`t=1m30s`, `#t=90` …).
    public let startTime: Double?

    /// Nil unless `text` is one http(s) address with a host, no user info, and at most 2048 characters.
    /// The address is kept as it is.
    public init?(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.unicodeScalars.count <= Wire.linkLength,
            !text.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F || $0.properties.isWhitespace }),
            let parts = URLComponents(string: text), ["http", "https"].contains(parts.scheme?.lowercased()),
            parts.user == nil, parts.password == nil, (1...65_535).contains(parts.port ?? 443),
            let host = parts.host?.lowercased()
        else { return nil }
        let bare = host.hasSuffix(".") ? String(host.dropLast()) : host
        guard (1...253).contains(bare.count) else { return nil }
        url = text
        self.host = bare
        startTime = StartTime.of(url: text)
    }

    /// Every link of a shared text, in order, cleaned (`LinkCleaner`); addresses of the same thing count
    /// once, and at most 20 are returned. `spotify:track:…` becomes its page. A text without any link but
    /// with an IMDb id (`tt0111161`) names that title.
    public static func links(in text: String) -> [SharedLink] {
        let text = String(text.prefix(16_384))
        var found = address.matches(text).map { groups -> String in
            if let type = groups[1], let id = groups[2] {
                "https://open.spotify.com/\(type.lowercased())/\(id)"
            } else if let bare = groups[3] {
                "https://" + withoutPunctuation(bare)
            } else {
                withoutPunctuation(groups[0] ?? "")
            }
        }
        if found.isEmpty {
            found = title.matches(text).map { "https://www.imdb.com/title/\($0[0] ?? "")/" }
        }
        return Array(MediaLinks.distinct(found.compactMap { SharedLink(LinkCleaner.clean($0)) }).prefix(20))
    }

    /// The links of shared HTML: where its anchors point, or without any, the addresses in its text.
    public static func links(inHTML html: String) -> [SharedLink] {
        let html = String(html.prefix(65_536))
        let targets = anchor.matches(html).compactMap { $0[1] }.joined(separator: "\n")
        let anchors = links(in: targets.replacingOccurrences(of: "&amp;", with: "&"))
        guard anchors.isEmpty else { return anchors }
        let text = html.replacingOccurrences(of: "<[^>]*>", with: " ", options: .regularExpression)
        return links(in: text.replacingOccurrences(of: "&amp;", with: "&"))
    }

    private static let address = Pattern(
        #"https?://[^\s<>"'`]+"#
            + #"|(?<![A-Za-z0-9])spotify:(track|album|playlist|artist|episode|show):([A-Za-z0-9]{1,64})"#
            // An address of a well-known service written without its scheme.
            + #"|(?<![\w./@:-])((?:www\.|m\.)?(?:imdb\.com/title|youtu\.be|youtube\.com|music\.youtube\.com"#
            + #"|open\.spotify\.com|spotify\.link)/[^\s<>"'`]+)"#)
    private static let title = Pattern(#"(?<![A-Za-z0-9])tt\d{7,10}(?![A-Za-z0-9])"#)
    private static let anchor = Pattern(#"\bhref\s*=\s*["']([^"']{1,2048})["']"#)

    /// A link at the end of a sentence loses the sentence's punctuation, but not the parenthesis that
    /// closes one inside it.
    private static func withoutPunctuation(_ text: String) -> String {
        var text = text
        while let last = text.last, ".,;:!?)]}'\"»…".contains(last) {
            if last == ")", text.count(where: { $0 == "(" }) >= text.count(where: { $0 == ")" }) { break }
            text.removeLast()
        }
        return text
    }
}

/// A start time as links carry it: `734`, `734s`, `12m14s`, `1h2m3s`, `12:14`, `1:02:03`.
public enum StartTime {
    /// Seconds; nil for anything that is not a time above zero and within a week.
    public static func parse(_ text: String) -> Double? {
        let text = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard (1...16).contains(text.count) else { return nil }
        if let parts = clock.matches(text).first {
            let (hours, minutes, seconds) = (number(parts[1]), number(parts[2]), number(parts[3]))
            guard seconds < 60, parts[1] == nil || minutes < 60 else { return nil }
            return bounded(hours * 3600 + minutes * 60 + seconds)
        }
        guard let parts = units.matches(text).first else { return nil }
        return bounded(number(parts[1]) * 3600 + number(parts[2]) * 60 + number(parts[3]))
    }

    static func of(url: String) -> Double? {
        let query = URLText.parameters(URLText.query(of: url))
        let fragment = URLText.parameters(URLText.fragment(of: url))
        return [query["t"], query["start"], query["time_continue"], fragment["t"], fragment["start"]]
            .lazy.compactMap { $0.flatMap(parse) }.first
    }

    private static func number(_ text: String?) -> Double { text.flatMap(Double.init) ?? 0 }
    private static func bounded(_ seconds: Double) -> Double? { seconds > 0 && seconds <= 604_800 ? seconds : nil }

    private static let clock = Pattern(#"^(?:(\d{1,3}):)?(\d{1,2}):(\d{2})$"#)
    private static let units = Pattern(#"^(?:(\d{1,3})h)?(?:(\d{1,4})m)?(?:(\d{1,6}(?:\.\d+)?)s?)?$"#)
}

/// Removes tracking parameters from a link's query. Everything else keeps its order and encoding.
public enum LinkCleaner {
    /// As `fixtures/share/payloads.json` lists them; a final `*` is a prefix.
    public static let tracking = [
        "utm_*", "fbclid", "gclid", "dclid", "msclkid", "mc_cid", "mc_eid", "igshid", "igsh", "si", "ref_",
        "trackId", "trkid", "tctx", "_branch_match_id", "_branch_referrer",
    ]

    public static func isTracking(_ name: String) -> Bool {
        let name = name.lowercased()
        return tracking.contains {
            $0.hasSuffix("*") ? name.hasPrefix($0.dropLast().lowercased()) : name == $0.lowercased()
        }
    }

    public static func clean(_ url: String) -> String {
        guard let query = URLText.query(of: url) else { return url }
        let kept = query.split(separator: "&").filter { !isTracking(String($0.prefix { $0 != "=" })) }
        let fragment = URLText.fragment(of: url).map { "#" + $0 } ?? ""
        return URLText.page(of: url) + (kept.isEmpty ? "" : "?" + kept.joined(separator: "&")) + fragment
    }
}

/// The parts of an address as they are written, whatever is in them.
enum URLText {
    static func fragment(of url: String) -> String? {
        url.firstIndex(of: "#").map { String(url[url.index(after: $0)...]) }
    }

    static func query(of url: String) -> String? {
        let address = url.prefix { $0 != "#" }
        return address.firstIndex(of: "?").map { String(address[address.index(after: $0)...]) }
    }

    /// Without the query and the fragment.
    static func page(of url: String) -> String { String(url.prefix { $0 != "?" && $0 != "#" }) }

    /// `a=1&b=2`, decoded. The last of a repeated name counts.
    static func parameters(_ text: String?) -> [String: String] {
        var result: [String: String] = [:]
        for part in (text ?? "").split(separator: "&") {
            guard let equals = part.firstIndex(of: "="), equals != part.startIndex,
                let name = decoded(part[..<equals]), let value = decoded(part[part.index(after: equals)...])
            else { continue }
            result[name] = value
        }
        return result
    }

    private static func decoded(_ text: Substring) -> String? {
        text.replacingOccurrences(of: "+", with: " ").removingPercentEncoding
    }
}

/// A case-insensitive regular expression with its groups as strings.
struct Pattern: Sendable {
    private let expression: NSRegularExpression?

    init(_ pattern: String) {
        expression = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive)
    }

    /// Per match: the whole of it, then each group, nil for one that took no part.
    func matches(_ text: String) -> [[String?]] {
        let all = NSRange(text.startIndex..., in: text)
        return (expression?.matches(in: text, range: all) ?? []).map { match in
            (0..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text[$0]) } }
        }
    }
}
