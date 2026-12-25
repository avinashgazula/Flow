import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(FoundationXML)
import FoundationXML
#endif

public struct Channel: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var providerID: String
    public var name: String
    public var number: Int?
    public var group: String
    public var logoURL: URL?
    public var streamURL: URL
    /// Id used to look up programmes in the EPG.
    public var epgID: String?
    public var userAgent: String?
    /// The page the playlist says the stream is watched from, for a server that wants to be told.
    public var referrer: String?
    public var hasCatchup: Bool
    /// The languages it is in, by English name, from the playlist's `tvg-language` or iptv-org's list (LiveLanguages).
    public var languages: [String]?
    /// Where an M3U listed it, counting from 0: favourites saved before `ChannelIDs` are found again by it.
    public var playlistIndex: Int?
    /// What `streamURL` opens, when its list can hold web pages too (W3U). nil is a stream, as in every M3U and Xtream list.
    public var link: ChannelLink?

    public init(id: String, providerID: String, name: String, number: Int? = nil, group: String, logoURL: URL? = nil, streamURL: URL, epgID: String? = nil, userAgent: String? = nil, referrer: String? = nil, hasCatchup: Bool = false,
                languages: [String]? = nil, playlistIndex: Int? = nil, link: ChannelLink? = nil) {
        self.id = id
        self.providerID = providerID
        self.name = name
        self.number = number
        self.group = group
        self.logoURL = logoURL
        self.streamURL = streamURL
        self.epgID = epgID
        self.userAgent = userAgent
        self.referrer = referrer
        self.hasCatchup = hasCatchup
        self.languages = languages
        self.playlistIndex = playlistIndex
        self.link = link
    }

    /// What a player sends along with every request for the stream, its playlists and its pieces.
    public var streamHeaders: [String: String] {
        var headers: [String: String] = [:]
        if let userAgent { headers["User-Agent"] = userAgent }
        if let referrer { headers["Referer"] = referrer }
        return headers
    }

    /// The groups it belongs to. Public playlists name several at once ("Entertainment;Movies;Music"), and the channel is in
    /// each of them, not in one group of that whole name.
    public var groups: [String] {
        guard group.contains(";") else { return [group] }
        var seen = Set<String>()
        let names = group.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && seen.insert($0).inserted }
        return names.isEmpty ? [group] : names
    }

    /// Puts it in the groups of `other` too, where the same channel was listed again.
    mutating func join(groupsOf other: Channel) {
        let known = groups, new = other.groups.filter { !known.contains($0) }
        if !new.isEmpty { group = (known + new).joined(separator: ";") }
    }
}

public struct Programme: Codable, Hashable, Sendable, Identifiable {
    public var channelID: String
    public var title: String
    public var subtitle: String?
    public var description: String?
    public var start: Date
    public var end: Date
    public var category: String?
    public var iconURL: URL?

    public init(channelID: String, title: String, subtitle: String? = nil, description: String? = nil, start: Date, end: Date, category: String? = nil, iconURL: URL? = nil) {
        self.channelID = channelID
        self.title = title
        self.subtitle = subtitle
        self.description = description
        self.start = start
        self.end = end
        self.category = category
        self.iconURL = iconURL
    }

    public var id: String { "\(channelID)@\(Int(start.timeIntervalSince1970))" }
    public func isAiring(at date: Date) -> Bool { start <= date && date < end }
    public func progress(at date: Date) -> Double {
        let total = end.timeIntervalSince(start)
        guard total > 0 else { return 0 }
        return min(1, max(0, date.timeIntervalSince(start) / total))
    }
}

/// Programmes indexed by EPG channel id, sorted by start time.
public struct EPG: Codable, Sendable {
    public var programmes: [String: [Programme]]
    public var displayNames: [String: String]
    /// The document broke off before its end, as when a download is cut short. What came before the break is still good, but
    /// it mustn't take the place of a whole guide, or be kept as one. Not saved: only whole guides are.
    public var isPartial = false

    private enum CodingKeys: String, CodingKey { case programmes, displayNames }

    public init(programmes: [String: [Programme]] = [:], displayNames: [String: String] = [:]) {
        self.programmes = programmes
        self.displayNames = displayNames
    }

    /// The programmes for a channel's EPG id, tolerating a lowercased id in the guide.
    public func programmes(for epgID: String?) -> [Programme]? {
        guard let epgID else { return nil }
        return programmes[epgID] ?? programmes[epgID.lowercased()]
    }

    public func nowAndNext(for epgID: String?, at date: Date = Date()) -> (now: Programme?, next: Programme?) {
        guard let list = programmes(for: epgID), !list.isEmpty else { return (nil, nil) }
        // `list` is sorted by `start`: find the first programme starting strictly after `date`.
        let split = lowerBound(in: list, target: date, strictlyAfter: true)
        var firstActive = split
        var i = split - 1
        while i >= 0 {
            if list[i].end > date {
                firstActive = i
            } else if date.timeIntervalSince(list[i].start) > 86_400 {
                break
            }
            i -= 1
        }
        guard firstActive < list.count, list[firstActive].end > date else { return (nil, nil) }
        let current = list[firstActive].isAiring(at: date) ? list[firstActive] : nil
        let nextIndex = current == nil ? firstActive : firstActive + 1
        return (current, nextIndex < list.count ? list[nextIndex] : nil)
    }

    public func schedule(for epgID: String?, from: Date, hours: Double) -> [Programme] {
        guard let list = programmes(for: epgID), !list.isEmpty else { return [] }
        let to = from.addingTimeInterval(hours * 3600)
        let split = lowerBound(in: list, target: from, strictlyAfter: false)
        var startIndex = split
        var i = split - 1
        while i >= 0 {
            if list[i].end > from {
                startIndex = i
            } else if from.timeIntervalSince(list[i].start) > 86_400 {
                break
            }
            i -= 1
        }
        var out: [Programme] = []
        // Sorted by start, so nothing after `to` can overlap the window.
        for programme in list[startIndex...] {
            if programme.start >= to { break }
            if programme.end > from { out.append(programme) }
        }
        return out
    }

    private func lowerBound(in list: [Programme], target: Date, strictlyAfter: Bool) -> Int {
        var lo = 0
        var hi = list.count
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            let before = strictlyAfter ? (list[mid].start <= target) : (list[mid].start < target)
            if before { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    /// This guide with `older` filling what it lacks: whole channels, and the times it lists nothing for. Where both have
    /// something, this one is right, as programmes get moved and renamed. Anything over by `start` is left out.
    public func filled(from older: EPG, since start: Date) -> EPG {
        var out = self
        for (channel, list) in older.programmes {
            let current = list.filter { $0.end > start }
            guard !current.isEmpty else { continue }
            guard let fresh = programmes[channel]?.sorted(by: { $0.start < $1.start }), !fresh.isEmpty else {
                out.programmes[channel] = current
                continue
            }
            // Both run in order, so one pass finds what fits between.
            var next = 0
            let missing = current.sorted { $0.start < $1.start }.filter { old in
                while next < fresh.count, fresh[next].end <= old.start { next += 1 }
                return next == fresh.count || fresh[next].start >= old.end
            }
            if !missing.isEmpty { out.programmes[channel] = (fresh + missing).sorted { $0.start < $1.start } }
        }
        out.displayNames.merge(older.displayNames) { new, _ in new }
        return out
    }

    public mutating func merge(_ other: EPG) {
        for (k, v) in other.programmes {
            var seen = Set<TimeInterval>()
            // Two providers often carry the same channel; a start time already listed is the same programme.
            programmes[k] = ((programmes[k] ?? []) + v).sorted { $0.start < $1.start }.filter { seen.insert($0.start.timeIntervalSince1970).inserted }
        }
        displayNames.merge(other.displayNames) { a, _ in a }
        isPartial = isPartial || other.isPartial
    }
}

// MARK: - M3U

public struct M3UPlaylist: Sendable {
    public var channels: [Channel]
    /// Entries that look like movies/series (VOD) rather than live channels.
    public var vod: [Channel]
    public var epgURL: URL?
}

public enum M3UParser {
    private static let trimSet = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\u{FEFF}"))
    /// What a channel can be sent over. An address of any other kind (a file, a script) isn't one.
    private static let schemes: Set<String> = ["http", "https", "rtmp", "rtmps", "rtmpt", "rtmpe", "rtsp", "rtsps", "rtp", "udp", "srt", "mms", "mmsh", "mmst"]

    /// The address a line names, read against the playlist's own when it isn't a whole one.
    private static func address(_ line: String, base: URL?) -> URL? {
        guard let url = URL(string: line, relativeTo: base)?.absoluteURL, let scheme = url.scheme?.lowercased(), schemes.contains(scheme),
              url.host?.isEmpty == false || scheme == "udp" || scheme == "rtp" else { return nil }
        return url
    }

    /// A header's value as a playlist gives it, when it can be sent as it is: one line, and not a page of text.
    private static func headerValue(_ text: String?) -> String? {
        guard let value = text?.trimmingCharacters(in: CharacterSet(charactersIn: "\"' \t")), !value.isEmpty, value.utf8.count <= 1024,
              !value.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else { return nil }
        return value
    }

    /// The page to say a stream is watched from. Never with a name and password: the server it is told to isn't the page's.
    private static func referrerValue(_ text: String?) -> String? {
        guard let value = headerValue(text), var parts = URLComponents(string: value), ["http", "https"].contains(parts.scheme?.lowercased() ?? ""),
              parts.host?.isEmpty == false else { return nil }
        guard parts.user != nil || parts.password != nil || parts.fragment != nil else { return value }
        parts.user = nil
        parts.password = nil
        parts.fragment = nil
        return parts.string
    }

    /// `base` is where the playlist itself came from, for the addresses in it that are written relative to it.
    public static func parse(_ text: String, providerID: String, defaultUserAgent: String? = nil, base: URL? = nil) -> M3UPlaylist {
        var channels: [Channel] = []
        var vod: [Channel] = []
        var epgURL: URL?
        var pending: (attrs: [String: String], name: String)?
        var userAgent: String?, referrer: String?
        var groupOverride: String?
        var ids = ChannelIDs()

        text.enumerateLines { raw, stop in
            if Task.isCancelled { stop = true; return }
            // A byte-order mark in front of "#EXTM3U" would make the first line look like a stream address.
            let line = raw.trimmingCharacters(in: trimSet)
            if line.isEmpty { return }
            if line.hasPrefix("#EXTM3U") {
                let attrs = info(line).attributes
                epgURL = (attrs["x-tvg-url"] ?? attrs["url-tvg"])?.components(separatedBy: ",").first
                    .flatMap { address($0.trimmingCharacters(in: .whitespaces), base: base) }.flatMap { ["http", "https"].contains($0.scheme?.lowercased() ?? "") ? $0 : nil }
            } else if line.hasPrefix("#EXTINF") {
                let (attrs, rawTitle) = info(line)
                let title = rawTitle.trimmingCharacters(in: .whitespaces)
                let name = title.isEmpty ? (attrs["tvg-name"].flatMap { $0.isEmpty ? nil : $0 } ?? "Channel") : title
                pending = (attrs, name)
            } else if line.hasPrefix("#EXTVLCOPT:http-user-agent=") {
                userAgent = headerValue(String(line.dropFirst("#EXTVLCOPT:http-user-agent=".count)))
            } else if line.hasPrefix("#EXTVLCOPT:http-referrer=") || line.hasPrefix("#EXTVLCOPT:http-referer=") {
                referrer = referrerValue(line.split(separator: "=", maxSplits: 1).last.map(String.init))
            } else if line.hasPrefix("#EXTGRP:") {
                groupOverride = String(line.dropFirst("#EXTGRP:".count))
            } else if !line.hasPrefix("#") {
                // Whatever was said above it was about this one, and mustn't be taken for the next one's.
                defer { pending = nil; userAgent = nil; referrer = nil; groupOverride = nil }
                guard let url = address(line, base: base) else { return }
                let attrs = pending?.attrs ?? [:]
                let name = pending?.name ?? url.lastPathComponent
                // iptv-org names a channel with no category "Undefined": the same thing as no group at all.
                let group = attrs["group-title"].flatMap { $0.isEmpty || $0.lowercased() == "undefined" ? nil : $0 } ?? groupOverride ?? "Uncategorised"
                let tvgID = attrs["tvg-id"].flatMap { $0.isEmpty ? nil : $0 }
                let channel = Channel(
                    id: ids.next(providerID: providerID, tvgID: tvgID, name: name),
                    providerID: providerID,
                    name: name,
                    number: attrs["tvg-chno"].flatMap(Int.init),
                    group: group,
                    logoURL: attrs["tvg-logo"].flatMap(URL.init(string:)),
                    streamURL: url,
                    epgID: tvgID,
                    userAgent: userAgent ?? headerValue(attrs["http-user-agent"] ?? attrs["user-agent"]) ?? defaultUserAgent,
                    referrer: referrer ?? referrerValue(attrs["http-referrer"] ?? attrs["http-referer"] ?? attrs["referrer"] ?? attrs["referer"]),
                    hasCatchup: attrs["catchup"] != nil || attrs["tvg-rec"] != nil,
                    languages: LiveLanguages.readTvgLanguage(attrs["tvg-language"]),
                    playlistIndex: channels.count + vod.count
                )
                if isVOD(url: url, group: group) { vod.append(channel) } else { channels.append(channel) }
            }
        }
        return M3UPlaylist(channels: channels, vod: vod, epgURL: epgURL)
    }

    static func isVOD(url: URL, group: String) -> Bool {
        let path = url.path.lowercased()
        if path.contains("/movie/") || path.contains("/series/") { return true }
        let ext = url.pathExtension.lowercased()
        if ["mkv", "mp4", "avi", "m4v"].contains(ext) { return true }
        // Group names alone are unreliable ("Movies" is often a live channel group); only an explicit VOD tag counts.
        let g = group.lowercased()
        return g.contains("vod")
    }

    /// Attribute delimiters are ASCII. Scan once without regex matches or walking each
    /// grapheme twice. Quotes only open after '=', so commas in quoted values survive.
    private static func info(_ line: String) -> (attributes: [String: String], title: String) {
        var line = line
        return line.withUTF8 { bytes in
            var attributes = [String: String]()
            var i = 0
            while i < bytes.count {
                if bytes[i] == 44 { return (attributes, String(decoding: bytes[(i + 1)...], as: UTF8.self)) }
                let start = i
                while i < bytes.count {
                    let c = bytes[i]
                    guard (65...90).contains(c) || (97...122).contains(c) || (48...57).contains(c) || c == 45 || c == 95 else { break }
                    i += 1
                }
                guard i > start, i < bytes.count, bytes[i] == 61 else {
                    if i == start { i += 1 }
                    continue
                }
                let key = String(decoding: bytes[start..<i], as: UTF8.self).lowercased()
                i += 1
                let quote: UInt8? = i < bytes.count && (bytes[i] == 34 || bytes[i] == 39) ? bytes[i] : nil
                if quote != nil { i += 1 }
                let value = i
                if let quote {
                    while i < bytes.count, bytes[i] != quote { i += 1 }
                } else {
                    while i < bytes.count, bytes[i] > 32, bytes[i] != 44 { i += 1 }
                }
                attributes[key] = String(decoding: bytes[value..<i], as: UTF8.self)
                if quote != nil && i < bytes.count { i += 1 }
            }
            return (attributes, "")
        }
    }
}

// MARK: - XMLTV

public final class XMLTVParser: NSObject, XMLParserDelegate {
    private struct ActiveProgramme {
        var channel: String
        var start: Date
        var end: Date
        var title: String?
        var subtitle: String?
        var desc: String?
        var category: String?
        var icon: String?
    }

    private var epg = EPG()
    private var openElements = 0
    private var active: ActiveProgramme?
    private var channelID: String?
    private var collectText = false
    private var text = ""
    private let window: ClosedRange<Date>?

    init(window: ClosedRange<Date>?) { self.window = window }

    /// Parses an XMLTV document, keeping programmes within `window` when given.
    public static func parse(_ data: Data, window: ClosedRange<Date>? = nil) -> EPG {
        let delegate = XMLTVParser(window: window)
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        let parsed = parser.parse()
        // On Linux the parser is content with a file that stops partway, so whether everything opened was closed counts too.
        delegate.epg.isPartial = !parsed || delegate.openElements > 0
        guard !Task.isCancelled else { return EPG() }
        for key in delegate.epg.programmes.keys { delegate.epg.programmes[key]?.sort { $0.start < $1.start } }
        return delegate.epg
    }

    public func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        openElements += 1
        text = ""
        switch elementName {
        case "channel":
            channelID = attributeDict["id"]
            collectText = false
        case "display-name":
            collectText = channelID != nil
        case "programme":
            if Task.isCancelled { parser.abortParsing(); return }
            collectText = false
            guard let ch = attributeDict["channel"], !ch.isEmpty,
                  let startRaw = attributeDict["start"], let stopRaw = attributeDict["stop"],
                  let start = Self.date(startRaw), let end = Self.date(stopRaw) else {
                active = nil
                return
            }
            if let window, !(end >= window.lowerBound && start <= window.upperBound) {
                active = nil
                return
            }
            active = ActiveProgramme(channel: ch, start: start, end: end)
        case "icon":
            collectText = false
            if active != nil, let src = attributeDict["src"] { active?.icon = src }
        case "title", "desc", "category", "sub-title":
            collectText = active != nil
        default:
            collectText = false
        }
    }

    public func parser(_ parser: XMLParser, foundCharacters string: String) {
        if collectText { text += string }
    }

    public func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        openElements -= 1
        defer {
            text = ""
            collectText = false
        }
        switch elementName {
        case "display-name":
            if let channelID, epg.displayNames[channelID] == nil {
                epg.displayNames[channelID] = text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        case "channel":
            channelID = nil
        case "title":
            if active?.title == nil { active?.title = text.trimmingCharacters(in: .whitespacesAndNewlines) }
        case "desc":
            if active?.desc == nil { active?.desc = text.trimmingCharacters(in: .whitespacesAndNewlines) }
        case "category":
            if active?.category == nil { active?.category = text.trimmingCharacters(in: .whitespacesAndNewlines) }
        case "sub-title":
            if active?.subtitle == nil { active?.subtitle = text.trimmingCharacters(in: .whitespacesAndNewlines) }
        case "programme":
            if let p = active {
                epg.programmes[p.channel, default: []].append(Programme(
                    channelID: p.channel,
                    title: p.title ?? "Untitled",
                    subtitle: p.subtitle,
                    description: p.desc,
                    start: p.start,
                    end: p.end,
                    category: p.category,
                    iconURL: p.icon.flatMap(URL.init(string:))
                ))
            }
            active = nil
        default: break
        }
    }

    /// "20240501193000 +0100" → Date using integer civil-days math (no Calendar allocation per programme).
    static func date(_ raw: String) -> Date? {
        let bytes = Array(raw.utf8)
        var i = 0
        while i < bytes.count && (bytes[i] == 0x20 || bytes[i] == 0x09) { i += 1 }
        let digitStart = i
        while i < bytes.count && bytes[i] >= 0x30 && bytes[i] <= 0x39 { i += 1 }
        let digitCount = i - digitStart
        guard digitCount >= 12 else { return nil }

        func digits(_ offset: Int, _ length: Int) -> Int? {
            guard offset + length <= digitCount else { return nil }
            var acc = 0
            for k in 0..<length { acc = acc * 10 + Int(bytes[digitStart + offset + k] - 0x30) }
            return acc
        }

        guard let rawYear = digits(0, 4),
              let month = digits(4, 2), (1...12).contains(month),
              let day = digits(6, 2), (1...31).contains(day),
              let hour = digits(8, 2), (0...23).contains(hour),
              let minute = digits(10, 2), (0...59).contains(minute) else { return nil }
        let second = digits(12, 2).flatMap { (0...60).contains($0) ? $0 : nil } ?? 0

        var offsetSeconds = 0
        while i < bytes.count && (bytes[i] == 0x20 || bytes[i] == 0x09) { i += 1 }
        if i < bytes.count && (bytes[i] == 0x2B || bytes[i] == 0x2D) {
            let sign = bytes[i] == 0x2D ? -1 : 1
            i += 1
            var tzDigits: [Int] = []
            tzDigits.reserveCapacity(4)
            while i < bytes.count && tzDigits.count < 4 {
                let b = bytes[i]
                if b >= 0x30 && b <= 0x39 { tzDigits.append(Int(b - 0x30)) }
                i += 1
            }
            if tzDigits.count >= 2 {
                let tzHour = tzDigits[0] * 10 + tzDigits[1]
                let tzMin = tzDigits.count >= 4 ? tzDigits[2] * 10 + tzDigits[3] : 0
                offsetSeconds = (tzHour * 3600 + tzMin * 60) * sign
            }
        }

        let y = month <= 2 ? rawYear - 1 : rawYear
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        let days = era * 146097 + doe - 719468
        let unixSeconds = days * 86_400 + hour * 3600 + minute * 60 + second - offsetSeconds
        return Date(timeIntervalSince1970: TimeInterval(unixSeconds))
    }
}

// MARK: - Provider abstraction

/// Live channels and EPG from one IPTV provider.
public protocol IPTVProvider: Sendable {
    var config: IPTVProviderConfig { get }
    func channels() async throws -> [Channel]
    func epg(window: ClosedRange<Date>) async throws -> EPG
}

public struct M3UProvider: IPTVProvider {
    public let config: IPTVProviderConfig
    let http: HTTPClient

    public init(config: IPTVProviderConfig, http: HTTPClient = HTTPClient()) {
        self.config = config
        self.http = http
    }

    func playlist() async throws -> M3UPlaylist {
        var headers: [String: String] = ["Accept": "*/*"]
        if let ua = config.userAgent { headers["User-Agent"] = ua }
        let data: Data, response: HTTPURLResponse
        do {
            (data, response) = try await http.data(HTTPRequest(.get, url: signed(config.url), headers: headers, timeout: 60))
        } catch FlowError.unauthorized {
            throw FlowError.unsupported(login == nil
                ? "\(config.name) didn't let Marquee in. If the playlist has a username and password, add them in Settings → Live TV."
                : "\(config.name) refused the username or password. Check them in Settings → Live TV.")
        }
        // Where it was in the end: an address in it can be written relative to there. Without a sign-in, which `signed` adds back
        // where it belongs.
        let origin = response.url ?? config.url
        var playlist = W3UParser.looksLikeOne(data)
            ? try W3UParser.parse(data, providerID: config.id, defaultUserAgent: config.userAgent)
            : M3UParser.parse(String(decoding: data, as: UTF8.self), providerID: config.id, defaultUserAgent: config.userAgent, base: AddressSignIn(origin)?.address ?? origin)
        guard login != nil else { return playlist }
        // A page is never told it, not even one on the same server.
        for i in playlist.channels.indices where playlist.channels[i].link != .page { playlist.channels[i].streamURL = signed(playlist.channels[i].streamURL) }
        for i in playlist.vod.indices { playlist.vod[i].streamURL = signed(playlist.vod[i].streamURL) }
        return playlist
    }

    /// The playlist's username and password, from their fields or from an address that has them written in.
    private var login: (user: String, password: String)? {
        let user = config.username ?? "", password = config.password ?? ""
        if !user.isEmpty || !password.isEmpty { return (user, password) }
        return AddressSignIn(config.url).map { ($0.user, $0.password) }
    }

    /// The address with the playlist's sign-in, when it is on the playlist's own server: a guide or a channel somewhere else is
    /// never told it, nor is anything asked for in the clear when the playlist itself came over https.
    func signed(_ url: URL) -> URL {
        guard let login, let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host?.lowercased(), host == config.url.host?.lowercased(),
              scheme == "https" || config.url.scheme?.lowercased() == "http",
              url == config.url || AddressSignIn(url) == nil else { return url }
        return AddressSignIn.adding(user: login.user, password: login.password, to: url)
    }

    public func channels() async throws -> [Channel] { try await playlist().channels }

    public func vodEntries() async throws -> [Channel] { try await playlist().vod }

    public func epg(window: ClosedRange<Date>) async throws -> EPG {
        var url = config.epgURL
        if url == nil { url = try await playlist().epgURL }
        guard let url else { return EPG() }
        let (data, _) = try await http.data(HTTPRequest(.get, url: signed(url), headers: ["Accept": "*/*"], timeout: 90))
        return XMLTVParser.parse(Gzip.isGzip(data) ? (try Gzip.decompress(data)) : data, window: window)
    }
}
