import Foundation

/// The languages a channel is in. A playlist may say, with `tvg-language`; iptv-org's public playlists don't, but iptv-org
/// lists every feed's languages in its API, under the guide id their playlists give each channel ("ZeeTelugu.in@SD").
/// That list is fetched only when some channel has such an id and no language of its own, and kept for a week. As the
/// website's languages.ts.
public enum LiveLanguages {
    /// Languages by iptv-org channel id ("ZeeTelugu.in") and by feed ("ZeeTelugu.in@SD"), by English name.
    public typealias Table = [String: [String]]

    public static let feedsURL = URL(string: "https://iptv-org.github.io/api/feeds.json")!
    public static let languagesURL = URL(string: "https://iptv-org.github.io/api/languages.json")!
    static let keepFor: TimeInterval = 7 * 24 * 3600
    static let cacheName = "iptv-languages"

    /// An iptv-org guide id split into channel and feed, when it is one: a channel id ending in a two-letter country,
    /// then perhaps "@" and the feed.
    static func iptvOrgID(_ epgID: String?) -> (channel: String, feed: String?)? {
        guard let epgID, !epgID.isEmpty else { return nil }
        let parts = epgID.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        let channel = parts[0]
        guard let dot = channel.lastIndex(of: "."), dot > channel.startIndex,
              channel[..<dot].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }),
              channel[channel.index(after: dot)...].count == 2,
              channel[channel.index(after: dot)...].allSatisfy({ $0.isASCII && $0.isLowercase }) else { return nil }
        if parts.count == 2 {
            guard !parts[1].isEmpty, parts[1].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
            return (channel, parts[1])
        }
        return (channel, nil)
    }

    /// A code's English name ("tel" is Telugu), when the system knows it.
    static func nameOfCode(_ code: String) -> String? {
        let lower = code.lowercased()
        guard lower != "und", let name = Locale(identifier: "en").localizedString(forLanguageCode: lower),
              name.lowercased() != lower else { return nil }
        return name
    }

    /// A language's English name from a two- or three-letter code; a name passes through, with a capital.
    public static func name(_ value: String) -> String? {
        let text = value.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, text.lowercased() != "und" else { return nil }
        if (2...3).contains(text.count), text.allSatisfy({ $0.isASCII && $0.isLetter }) { return nameOfCode(text) }
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    /// `tvg-language`, which may list several: "English;Hindi", "eng,hin".
    public static func readTvgLanguage(_ attribute: String?) -> [String]? {
        guard let attribute else { return nil }
        var seen = Set<String>()
        let list = attribute.split(whereSeparator: { ";,|".contains($0) }).compactMap { name(String($0)) }.filter { seen.insert($0).inserted }
        return list.isEmpty ? nil : list
    }

    /// iptv-org's `languages.json`: names for the codes the system doesn't know (Papiamento, Zazaki).
    public static func readNames(_ data: Data?) -> [String: String] {
        guard let data, let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [:] }
        var out = [String: String]()
        for row in rows { if let code = row["code"] as? String, let name = row["name"] as? String, !name.isEmpty { out[code] = name } }
        return out
    }

    /// The table from iptv-org's `feeds.json`, naming each code by the system, else by `fallbackNames`. "und" and codes
    /// nobody can name are left out. A channel's own entry takes its main feed's languages, or every feed's when none
    /// is marked main.
    public static func readFeeds(_ data: Data, fallbackNames: [String: String] = [:]) -> Table {
        guard let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [:] }
        var table = Table(), main = Set<String>(), named = [String: String?]()
        func nameOf(_ code: String) -> String? {
            if let known = named[code] { return known }
            let found = code == "und" ? nil : (nameOfCode(code) ?? fallbackNames[code])
            named[code] = found
            return found
        }
        for feed in rows {
            guard let channel = feed["channel"] as? String, let codes = feed["languages"] as? [String] else { continue }
            var seen = Set<String>()
            let list = codes.compactMap(nameOf).filter { seen.insert($0).inserted }
            guard !list.isEmpty else { continue }
            if let id = feed["id"] as? String { table["\(channel)@\(id)"] = list }
            if feed["is_main"] as? Bool == true {
                table[channel] = list
                main.insert(channel)
            } else if !main.contains(channel) {
                var merged = table[channel] ?? []
                for name in list where !merged.contains(name) { merged.append(name) }
                table[channel] = merged
            }
        }
        return table
    }

    /// The languages iptv-org gives a channel's guide id: its feed's, else the channel's.
    public static func lookUp(_ epgID: String?, in table: Table) -> [String]? {
        guard let id = iptvOrgID(epgID) else { return nil }
        return id.feed.flatMap { table["\(id.channel)@\($0)"] } ?? table[id.channel]
    }

    /// Whether any channel needs the table: one with an iptv-org id and no language from its playlist.
    public static func needsTable(_ channels: [Channel]) -> Bool {
        channels.contains { $0.languages == nil && iptvOrgID($0.epgID) != nil }
    }

    /// The channels, with languages from the table where their playlist gave none.
    public static func filling(_ channels: [Channel], from table: Table) -> [Channel] {
        channels.map { channel in
            guard channel.languages == nil, let found = lookUp(channel.epgID, in: table) else { return channel }
            var named = channel
            named.languages = found
            return named
        }
    }

    private struct Kept: Codable {
        var at: Date
        var table: Table
    }

    /// iptv-org's table, from the cache while it is under a week old, else downloaded. Nil when neither works: the
    /// channels then have no languages, and Live TV carries on without the menu.
    public static let deadline: TimeInterval = 10

    public static func table(http: HTTPClient, cache: JSONFileStore) async -> Table? {
        let kept = cache.load(Kept.self, cacheName)
        if let kept, Date().timeIntervalSince(kept.at) < keepFor { return kept.table }
        do {
            // It only fills in a menu, so a slow host gets ten seconds, not the minute a playlist does.
            async let names = try? http.data(HTTPRequest(.get, url: languagesURL, timeout: deadline)).0
            let (feeds, _) = try await http.data(HTTPRequest(.get, url: feedsURL, timeout: deadline))
            let table = readFeeds(feeds, fallbackNames: readNames(await names))
            guard !table.isEmpty else { return kept?.table }
            cache.save(Kept(at: Date(), table: table), cacheName)
            return table
        } catch {
            return kept?.table
        }
    }
}
