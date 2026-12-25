import Foundation

/// What a channel's address opens.
public enum ChannelLink: String, Codable, Hashable, Sendable {
    /// A stream a player opens: HLS, DASH, a transport stream or a file.
    case stream
    /// A web page to watch on, for a browser and never for a player.
    case page
    /// The list says a player can open it but the address doesn't show what it is, so its server is asked first.
    case unsure

    private static let streams: Set<String> = ["m3u8", "m3u", "mpd", "ts", "mpegts", "m2ts", "mp4", "m4v", "mov", "mkv", "webm", "avi", "flv", "mp3", "aac", "m4a"]
    private static let pages: Set<String> = ["html", "htm", "xhtml"]

    /// Judged by the address's own path, and by whether the list says it is for a player. An address inside another's query
    /// ("watch?src=….m3u8") belongs to that page, and isn't taken out of it.
    public static func of(_ url: URL, playsNatively: Bool) -> ChannelLink {
        let ext = url.pathExtension.lowercased()
        if streams.contains(ext) { return .stream }
        if pages.contains(ext) { return .page }
        return playsNatively ? .unsure : .page
    }
}

/// A W3U list: JSON with `stations` (name, image, url, playInNatPlayer), in `groups` that can hold groups of their own. The
/// website reads it by the same rules (web/src/lib/livetv/w3u.ts, testdata/contracts/w3u.json).
public enum W3UParser {
    /// Far past any real list: these only stop a broken or hostile one.
    static let maxDepth = 8, maxStations = 50_000

    /// A W3U is JSON and an M3U never is, so the first character tells them apart whatever the address ends in.
    public static func looksLikeOne(_ data: Data) -> Bool {
        var bytes = data.prefix(64)
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes = bytes.dropFirst(3) }
        return [0x7B, 0x5B].contains(bytes.first { ![0x20, 0x09, 0x0A, 0x0D].contains($0) })
    }

    public static func parse(_ data: Data, providerID: String, defaultUserAgent: String? = nil) throws -> M3UPlaylist {
        let bytes = data.starts(with: [0xEF, 0xBB, 0xBF]) ? Data(data.dropFirst(3)) : data
        guard let root = try? JSONDecoder().decode(JSONValue.self, from: bytes) else {
            throw FlowError.unsupported("This W3U list is damaged, so its channels can't be read. Check the address, or ask whoever makes the list.")
        }
        var reader = Reader(providerID: providerID, userAgent: defaultUserAgent)
        reader.read(root, path: [], depth: 0)
        guard reader.sawList else {
            throw FlowError.unsupported("That address answered, but not with a list of channels. Check that it is the playlist's own address.")
        }
        return M3UPlaylist(channels: reader.channels, vod: reader.vod, epgURL: nil)
    }

    private struct Reader {
        let providerID: String
        let userAgent: String?
        var channels: [Channel] = [], vod: [Channel] = []
        var sawList = false
        private var ids = ChannelIDs()
        /// Where each address and name was first listed, so one that is in several groups stays one channel.
        private var places: [String: Int] = [:]
        private var count = 0

        init(providerID: String, userAgent: String?) {
            self.providerID = providerID
            self.userAgent = userAgent
        }

        mutating func read(_ node: JSONValue, path: [String], depth: Int) {
            guard depth <= maxDepth else { return }
            if let list = node.array {
                // A list with no name around it: stations, or groups, or both.
                for item in list where item.object != nil {
                    if item["stations"]?.array != nil || item["groups"]?.array != nil { group(item, path: path, depth: depth + 1) } else { station(item, path: path) }
                }
                if depth == 0, count > 0 { sawList = true }
                return
            }
            guard node.object != nil else { return }
            if let stations = node["stations"]?.array {
                sawList = true
                for item in stations { station(item, path: path) }
            }
            if let groups = node["groups"]?.array {
                sawList = true
                for item in groups { group(item, path: path, depth: depth + 1) }
            }
        }

        private mutating func group(_ node: JSONValue, path: [String], depth: Int) {
            // ";" separates the groups of one channel, so a name can't have it.
            let name = text(node["name"])?.replacingOccurrences(of: ";", with: ",")
            read(node, path: path + (name.map { [$0] } ?? []), depth: depth)
        }

        private mutating func station(_ node: JSONValue, path: [String]) {
            count += 1
            guard count <= maxStations, node.object != nil, let address = text(node["url"]), let url = URL(string: address),
                  ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host?.isEmpty == false else { return }
            let link = ChannelLink.of(url, playsNatively: isTrue(node["playInNatPlayer"]))
            let name = text(node["name"]) ?? url.host ?? "Channel"
            let group = path.isEmpty ? "Uncategorised" : path.joined(separator: " › ")
            let isVOD = link == .stream && M3UParser.isVOD(url: url, group: group)
            let key = "\(isVOD)|\(name)|\(url.absoluteString)"
            if let place = places[key] {
                if isVOD { vod[place].join(group) } else { channels[place].join(group) }
                return
            }
            places[key] = isVOD ? vod.count : channels.count
            let channel = Channel(id: ids.next(providerID: providerID, tvgID: nil, name: name), providerID: providerID, name: name, group: group,
                                  logoURL: text(node["image"]).flatMap(URL.init(string:)).flatMap { ["http", "https"].contains($0.scheme?.lowercased() ?? "") ? $0 : nil },
                                  // A page is opened as anyone would open it: without a name and password.
                                  streamURL: link == .page ? AddressSignIn(url)?.address ?? url : url,
                                  userAgent: link == .page ? nil : userAgent, link: link)
            if isVOD { vod.append(channel) } else { channels.append(channel) }
        }

        private func text(_ value: JSONValue?) -> String? {
            let trimmed = value?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? nil : trimmed
        }

        /// Lists write it as true, "true" and 1.
        private func isTrue(_ value: JSONValue?) -> Bool {
            if let flag = value?.bool { return flag }
            return ["true", "1", "yes"].contains(text(value)?.lowercased() ?? "")
        }
    }
}

private extension Channel {
    mutating func join(_ other: String) {
        if !groups.contains(other) { group += ";" + other }
    }
}
