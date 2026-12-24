import Foundation

/// Plex: plex.tv PIN linking, server discovery, library browsing and direct/HLS playback.
public struct PlexClient: MediaServerClient {
    public let config: MediaServerConfig
    let http: HTTPClient
    let clientIdentifier: String
    let decodesAV1: Bool

    public init(config: MediaServerConfig, clientIdentifier: String, decodesAV1: Bool = true, http: HTTPClient = HTTPClient()) {
        self.config = config
        self.clientIdentifier = clientIdentifier
        self.decodesAV1 = decodesAV1
        self.http = http
    }

    static func plexHeaders(clientIdentifier: String, token: String? = nil) -> [String: String] {
        var h = [
            "X-Plex-Product": "Marquee",
            "X-Plex-Version": "1.0",
            "X-Plex-Client-Identifier": clientIdentifier,
            "X-Plex-Platform": "iOS",
            "X-Plex-Device-Name": "Marquee",
            "Accept": "application/json",
        ]
        if let token { h["X-Plex-Token"] = token }
        return h
    }

    // MARK: Linking

    public struct Pin: Hashable, Sendable {
        public var id: Int
        public var code: String
        public init(id: Int, code: String) { self.id = id; self.code = code }
    }

    /// 4-character code the user enters at plex.tv/link.
    public static func createPin(clientIdentifier: String, http: HTTPClient = HTTPClient()) async throws -> (Pin, DeviceCode) {
        struct Response: Decodable { var id: Int; var code: String; var expiresIn: Double? }
        let r = try await http.json(Response.self, HTTPRequest(.post, url: URL(string: "https://plex.tv/api/v2/pins")!, headers: plexHeaders(clientIdentifier: clientIdentifier)))
        let pin = Pin(id: r.id, code: r.code)
        return (pin, DeviceCode(deviceCode: String(r.id), userCode: r.code, verificationURL: URL(string: "https://plex.tv/link")!, expiresIn: r.expiresIn ?? 900, interval: 2))
    }

    /// Where a person enters a PIN; the code fills itself in when the page is opened with it.
    public static func linkURL(code: String) -> URL {
        var c = URLComponents(string: "https://plex.tv/link")!
        c.queryItems = [URLQueryItem(name: "pin", value: code)]
        return c.url!
    }

    public enum PinStatus: Equatable, Sendable { case waiting, linked(token: String), expired }

    /// One look at a PIN. plex.tv forgets a PIN once it runs out, so a 404 means it expired.
    public static func pinStatus(_ pin: Pin, clientIdentifier: String, http: HTTPClient = HTTPClient()) async throws -> PinStatus {
        do { return try await askPin(pin, clientIdentifier: clientIdentifier, http: http) } catch { throw ServerSignInError.classify(error, host: "plex.tv") }
    }

    private static func askPin(_ pin: Pin, clientIdentifier: String, http: HTTPClient) async throws -> PinStatus {
        struct Response: Decodable { var authToken: String?; var expiresIn: Double? }
        do {
            let r = try await http.json(Response.self, HTTPRequest(.get, url: URL(string: "https://plex.tv/api/v2/pins/\(pin.id)")!, headers: plexHeaders(clientIdentifier: clientIdentifier)))
            if let token = r.authToken, !token.isEmpty { return .linked(token: token) }
            if let left = r.expiresIn, left <= 0 { return .expired }
            return .waiting
        } catch FlowError.notFound {
            return .expired
        }
    }

    /// Waits for the PIN to be entered at plex.tv/link and returns the account's token.
    public static func pollPin(_ pin: Pin, clientIdentifier: String, expiresIn: TimeInterval = 900, interval: TimeInterval = 2, http: HTTPClient = HTTPClient()) async throws -> String {
        let deadline = Date().addingTimeInterval(expiresIn)
        var wait = CodeWait(interval: interval)
        while Date() < deadline {
            try Task.checkCancellation()
            do {
                switch try await askPin(pin, clientIdentifier: clientIdentifier, http: http) {
                case .linked(let token): return token
                case .expired: throw ServerSignInError.codeExpired(.plex)
                case .waiting: wait.answered()
                }
            } catch {
                do { try wait.failed(error) } catch { throw ServerSignInError.classify(error, host: "plex.tv") }
            }
            try await Task.sleep(nanoseconds: UInt64(wait.interval * 1_000_000_000))
        }
        throw ServerSignInError.codeExpired(.plex)
    }

    /// The Plex Media Server at an address, if that's what answers: its `identity` needs no token.
    static func identity(baseURL: URL, http: HTTPClient) async throws -> String {
        struct Wrapper: Decodable { struct Container: Decodable { var machineIdentifier: String? }; var MediaContainer: Container }
        let r = try await http.json(Wrapper.self, HTTPRequest(.get, url: baseURL.appendingPathComponent("identity"), headers: ["Accept": "application/json"], timeout: 10))
        guard r.MediaContainer.machineIdentifier != nil else { throw ServerSignInError.notAMediaServer }
        return "Plex Media Server"
    }

    public struct DiscoveredServer: Hashable, Sendable, Identifiable {
        public var name: String
        public var machineID: String
        public var accessToken: String
        public var connections: [Connection]
        public var id: String { machineID }
        public struct Connection: Hashable, Sendable { public var uri: URL; public var local: Bool; public var relay: Bool }

        /// Prefers a reachable local connection, then direct remote, then relay.
        public var preferredConnections: [Connection] {
            connections.sorted { a, b in
                let ra = a.local ? 0 : a.relay ? 2 : 1, rb = b.local ? 0 : b.relay ? 2 : 1
                return ra < rb
            }
        }
    }

    public static func discoverServers(userToken: String, clientIdentifier: String, http: HTTPClient = HTTPClient()) async throws -> [DiscoveredServer] {
        struct Resource: Decodable {
            var name: String; var clientIdentifier: String; var provides: String; var accessToken: String?
            var connections: [C]?
            struct C: Decodable { var uri: String; var local: Bool?; var relay: Bool? }
        }
        let resources = try await http.json([Resource].self, HTTPRequest(.get, "https://plex.tv/api/v2/resources", query: ["includeHttps": "1", "includeRelay": "1"], headers: plexHeaders(clientIdentifier: clientIdentifier, token: userToken)))
        return resources.filter { $0.provides.contains("server") }.map { r in
            DiscoveredServer(name: r.name, machineID: r.clientIdentifier, accessToken: r.accessToken ?? userToken,
                             connections: (r.connections ?? []).compactMap { c in URL(string: c.uri).map { .init(uri: $0, local: c.local ?? false, relay: c.relay ?? false) } })
        }
    }

    /// Probe in parallel. When a fallback answers first, give preferred addresses one short
    /// grace period to finish rather than waiting out a five-second timeout on a remote network.
    public static func config(for server: DiscoveredServer, clientIdentifier: String, http: HTTPClient = HTTPClient()) async throws -> MediaServerConfig {
        let connections = server.preferredConnections
        enum Probe: Sendable {
            case answer(index: Int, reachable: Bool)
            case deadline
        }
        return try await withThrowingTaskGroup(of: Probe.self) { group in
            defer { group.cancelAll() }
            for (index, connection) in connections.enumerated() {
                group.addTask {
                    let probe = HTTPRequest(.get, url: connection.uri.appendingPathComponent("identity"),
                                            headers: plexHeaders(clientIdentifier: clientIdentifier, token: server.accessToken), timeout: 5)
                    return .answer(index: index, reachable: (try? await http.data(probe)) != nil)
                }
            }
            var pending = Set(connections.indices)
            var best: Int?
            var waiting = false
            for try await result in group {
                try Task.checkCancellation()
                guard case let .answer(index, reachable) = result else { break }
                pending.remove(index)
                if reachable { best = min(index, best ?? index) }
                guard let best else { continue }
                guard pending.contains(where: { $0 < best }) else { break }
                if !waiting {
                    waiting = true
                    group.addTask {
                        try await Task.sleep(for: .milliseconds(150))
                        return .deadline
                    }
                }
            }
            guard let best else {
                throw FlowError.unsupported("Couldn't reach \(server.name) on any of its addresses.")
            }
            let connection = connections[best]
            return MediaServerConfig(kind: .plex, name: server.name, baseURL: connection.uri,
                                     accessToken: server.accessToken, isRemote: !connection.local, machineID: server.machineID)
        }
    }

    // MARK: Requests

    var token: String { config.accessToken ?? "" }

    func get(_ path: String, query: [String: String?] = [:]) async throws -> MediaContainer {
        let items = query.compactMap { k, v in v.map { URLQueryItem(name: k, value: $0) } }
        let r = HTTPRequest(.get, url: config.baseURL.appendingPathComponent(path), query: items, headers: Self.plexHeaders(clientIdentifier: clientIdentifier, token: token))
        struct Wrapper: Decodable { var MediaContainer: MediaContainer }
        return try await http.json(Wrapper.self, r).MediaContainer
    }

    struct MediaContainer: Decodable {
        var Metadata: [Metadata]?
        var Directory: [Directory]?
        var Hub: [Hub]?
        var SearchResult: [SearchResult]?
        var size: Int?
        var totalSize: Int?
    }

    /// `library/search` wraps each title it found.
    struct SearchResult: Decodable { var Metadata: Metadata? }
    struct Hub: Decodable { var type: String?; var Metadata: [Metadata]? }
    struct Directory: Decodable { var key: String; var title: String; var type: String; var art: String?; var thumb: String? }

    struct Metadata: Decodable {
        var ratingKey: String
        var key: String?
        var title: String?
        var type: String?
        var year: Int?
        var summary: String?
        var thumb: String?
        var art: String?
        var index: Int?
        var parentIndex: Int?
        var viewOffset: Double?
        var duration: Double?
        var addedAt: Double?
        var Guid: [G]?
        var Media: [MediaDTO]?
        var Marker: [MarkerDTO]?
        struct G: Decodable { var id: String }
    }

    struct MediaDTO: Decodable {
        var id: Int?
        var videoResolution: String?
        var videoCodec: String?
        var audioCodec: String?
        var audioChannels: Int?
        var container: String?
        var Part: [PartDTO]?
    }

    struct PartDTO: Decodable { var key: String; var size: Int64?; var file: String?; var container: String? }
    struct MarkerDTO: Decodable { var type: String; var startTimeOffset: Double; var endTimeOffset: Double }

    func ids(_ m: Metadata) -> ExternalIDs {
        var ids = ExternalIDs()
        for g in m.Guid ?? [] {
            if g.id.hasPrefix("tmdb://") { ids.tmdb = Int(g.id.dropFirst(7)) }
            else if g.id.hasPrefix("imdb://") { ids.imdb = String(g.id.dropFirst(7)) }
            else if g.id.hasPrefix("tvdb://") { ids.tvdb = Int(g.id.dropFirst(7)) }
        }
        return ids
    }

    func imageURL(_ path: String?, width: Int, height: Int) -> URL? {
        guard let path else { return nil }
        var c = URLComponents(url: config.baseURL.appendingPathComponent("photo/:/transcode"), resolvingAgainstBaseURL: false)!
        c.queryItems = [URLQueryItem(name: "width", value: String(width)), URLQueryItem(name: "height", value: String(height)),
                        URLQueryItem(name: "minSize", value: "1"), URLQueryItem(name: "url", value: path), URLQueryItem(name: "X-Plex-Token", value: token)]
        return c.url
    }

    func serverItem(_ m: Metadata) -> MediaServerItem? {
        let type: MediaType
        switch m.type {
        case "movie": type = .movie
        case "show": type = .show
        default: return nil
        }
        return MediaServerItem(serverID: config.id, itemID: m.ratingKey, type: type, title: m.title ?? "", year: m.year, ids: ids(m),
                               posterURL: imageURL(m.thumb, width: 500, height: 750), backdropURL: imageURL(m.art, width: 1280, height: 720),
                               overview: m.summary, addedAt: m.addedAt.map { Date(timeIntervalSince1970: $0) },
                               runtimeMinutes: m.duration.map { Int($0 / 60_000) })
    }

    // MARK: MediaServerClient

    public func libraries() async throws -> [MediaLibrary] {
        let c = try await get("library/sections")
        return (c.Directory ?? []).compactMap { d in
            switch d.type {
            case "movie": return MediaLibrary(id: d.key, name: d.title, type: .movie, imageURL: imageURL(d.art ?? d.thumb, width: 640, height: 360))
            case "show": return MediaLibrary(id: d.key, name: d.title, type: .show, imageURL: imageURL(d.art ?? d.thumb, width: 640, height: 360))
            default: return nil
            }
        }
    }

    public func catalogue() async throws -> [MediaServerItem] {
        let libs = try await libraries()
        return try await withThrowingTaskGroup(of: (Int, [MediaServerItem]).self) { group in
            for (index, library) in libs.enumerated() {
                group.addTask {
                    let c = try await self.get("library/sections/\(library.id)/all", query: ["includeGuids": "1"])
                    return (index, (c.Metadata ?? []).compactMap(self.serverItem))
                }
            }
            // Library order comes from Plex, independent of which request finished first.
            var chunks = Array(repeating: [MediaServerItem](), count: libs.count)
            for try await (index, items) in group { chunks[index] = items }
            return chunks.flatMap { $0 }
        }
    }

    public func items(inLibrary id: String, limit: Int) async throws -> [MediaServerItem] {
        let c = try await get("library/sections/\(id)/all", query: ["includeGuids": "1", "sort": "addedAt:desc", "X-Plex-Container-Start": "0", "X-Plex-Container-Size": String(limit)])
        return (c.Metadata ?? []).compactMap(serverItem)
    }

    public func recentlyAdded(limit: Int) async throws -> [MediaServerItem] {
        let c = try await get("library/recentlyAdded", query: ["includeGuids": "1", "X-Plex-Container-Start": "0", "X-Plex-Container-Size": String(limit * 2)])
        // Episodes/seasons come back too; keep movies and shows.
        return Array((c.Metadata ?? []).compactMap(serverItem).prefix(limit))
    }

    public func search(_ text: String) async throws -> [MediaServerItem] {
        let c = try await get("hubs/search", query: ["query": text, "limit": "30", "includeGuids": "1"])
        return await withGuids((c.Hub ?? []).flatMap { $0.Metadata ?? [] }.filter { $0.type == "movie" || $0.type == "show" }).compactMap(serverItem)
    }

    public func favourites() async throws -> [MediaServerItem] { [] }

    public func setFavourite(itemID: String, _ favourite: Bool) async throws {
        throw FlowError.unsupported("Plex doesn't support favourites. Choose another destination in Settings → Account.")
    }

    /// What the server has that could be `item`. Plex files a title under an id of its own and doesn't answer for TMDB's
    /// (servers with the old agents did), so it is searched for by name and told apart by the ids each result carries.
    func candidates(for item: MediaItem) async throws -> [Metadata] {
        let kind = item.type == .movie ? "movie" : "show"
        if let tmdb = item.ids.tmdb,
           let known = try? await get("library/all", query: ["guid": "tmdb://\(tmdb)", "type": item.type == .movie ? "1" : "2", "includeGuids": "1"]).Metadata, !known.isEmpty {
            return known
        }
        var names = [item.title]
        if let original = item.originalTitle, !original.isEmpty, original != item.title { names.append(original) }
        for name in names {
            let c = try await get("library/search", query: ["query": name, "searchTypes": item.type == .movie ? "movies" : "tv", "includeGuids": "1", "limit": "20"])
            let found = ((c.SearchResult ?? []).compactMap(\.Metadata) + (c.Metadata ?? [])).filter { $0.type == kind }
            if !found.isEmpty { return await withGuids(found) }
        }
        return []
    }

    /// `found` with the TMDB, IMDb and TVDB ids that Plex's searches leave out, asked for in one go. Without an answer they
    /// stay as they are and are told apart by name and year.
    private func withGuids(_ found: [Metadata]) async -> [Metadata] {
        let bare = found.filter { ($0.Guid ?? []).isEmpty }.prefix(20).map(\.ratingKey)
        guard !bare.isEmpty, let full = try? await get("library/metadata/\(bare.joined(separator: ","))", query: ["includeGuids": "1"]).Metadata else { return found }
        let guids = Dictionary(full.map { ($0.ratingKey, $0.Guid) }, uniquingKeysWith: { first, _ in first })
        return found.map { entry in
            guard (entry.Guid ?? []).isEmpty, let known = guids[entry.ratingKey] else { return entry }
            var entry = entry
            entry.Guid = known
            return entry
        }
    }

    public func sources(for request: PlaybackRequest) async throws -> [StreamSource] {
        let items = try await candidates(for: request.item).compactMap(serverItem)
        guard let match = ServerMatching.best(items, for: request.item) else { return [] }
        var ratingKey = match.itemID
        if let episode = request.episode {
            let leaves = try await get("library/metadata/\(ratingKey)/allLeaves")
            guard let ep = leaves.Metadata?.first(where: { $0.parentIndex == episode.season && $0.index == episode.number }) else { return [] }
            ratingKey = ep.ratingKey
        }
        guard let full = try await get("library/metadata/\(ratingKey)", query: ["includeMarkers": "1"]).Metadata?.first else { return [] }
        let segments: [SkipSegment] = (full.Marker ?? []).compactMap { m in
            let kind: SkipSegmentKind? = m.type == "intro" ? .intro : m.type == "credits" ? .credits : nil
            return kind.map { SkipSegment(kind: $0, start: m.startTimeOffset / 1000, end: m.endTimeOffset / 1000) }
        }
        return (full.Media ?? []).enumerated().compactMap { index, media in
            guard let part = media.Part?.first else { return nil }
            let filename = part.file.map { ($0 as NSString).lastPathComponent }
            var traits = StreamParser.parse(filename ?? "")
            if let r = media.videoResolution?.lowercased() {
                traits.resolution = r == "4k" ? .uhd4k : r == "1080" ? .hd1080 : r == "720" ? .hd720 : (Int(r) ?? 0) > 0 ? .sd : traits.resolution
            }
            if let v = media.videoCodec?.lowercased() { traits.videoCodec = v == "hevc" ? "HEVC" : v == "h264" ? "H264" : v.uppercased() }
            if let a = media.audioCodec?.lowercased() { traits.audioCodec = ["eac3": "DD+", "ac3": "DD", "truehd": "TrueHD", "dca": "DTS", "aac": "AAC"][a] ?? a.uppercased() }
            if let ch = media.audioChannels { traits.audioChannels = ch >= 8 ? "7.1" : ch >= 6 ? "5.1" : "2.0" }
            traits.sizeBytes = part.size
            traits.isCached = true
            let container = (part.container ?? media.container ?? "").lowercased()
            var playableVideo: Set<String> = ["h264", "hevc", "h265"]
            if decodesAV1 { playableVideo.insert("av1") }
            let compatibleVideo = media.videoCodec.map { playableVideo.contains($0.lowercased()) } ?? true
            let playableAudio: Set<String> = ["aac", "ac3", "eac3", "mp3", "flac", "alac"]
            let compatibleAudio = media.audioCodec.map { playableAudio.contains($0.lowercased()) } ?? true
            let url: URL
            if compatibleVideo, compatibleAudio, ["mp4", "mov", "m4v"].contains(container) {
                // Part keys start with a slash, which appendingPathComponent turns into "//" on Apple platforms.
                url = StreamAuth.authorize(config.baseURL.appendingPathComponent(String(part.key.drop { $0 == "/" })), kind: .plex, token: token)
            } else {
                var c = URLComponents(url: config.baseURL.appendingPathComponent("video/:/transcode/universal/start.m3u8"), resolvingAgainstBaseURL: false)!
                c.queryItems = [
                    URLQueryItem(name: "path", value: "/library/metadata/\(ratingKey)"), URLQueryItem(name: "mediaIndex", value: String(index)),
                    URLQueryItem(name: "partIndex", value: "0"), URLQueryItem(name: "protocol", value: "hls"),
                    URLQueryItem(name: "directPlay", value: "0"), URLQueryItem(name: "directStream", value: compatibleVideo ? "1" : "0"), URLQueryItem(name: "directStreamAudio", value: compatibleAudio ? "1" : "0"),
                    URLQueryItem(name: "fastSeek", value: "1"), URLQueryItem(name: "session", value: UUID().uuidString),
                    URLQueryItem(name: "X-Plex-Client-Identifier", value: clientIdentifier), URLQueryItem(name: "X-Plex-Platform", value: "iOS"),
                    URLQueryItem(name: "X-Plex-Product", value: "Marquee"),
                ]
                url = StreamAuth.authorize(c.url!, kind: .plex, token: token)
            }
            return StreamSource(
                id: "\(config.id)#\(ratingKey)#\(media.id ?? index)",
                category: .mediaServers,
                providerID: config.id,
                providerName: config.name,
                title: [filename, traits.badges.joined(separator: " · ")].compactMap { $0 }.joined(separator: "\n"),
                detail: filename,
                filename: filename,
                location: .url(url, headers: [:]),
                traits: traits,
                serverResumeSeconds: full.viewOffset.map { $0 / 1000 },
                segments: segments
            )
        }
    }

    public func report(_ report: PlaybackReport) async {
        let parts = report.source.id.components(separatedBy: "#")
        guard parts.count >= 2 else { return }
        let state: String
        switch report.state {
        case .started, .progress: state = "playing"
        case .paused: state = "paused"
        case .stopped: state = "stopped"
        }
        var query: [String: String?] = [
            "ratingKey": parts[1], "key": "/library/metadata/\(parts[1])", "state": state,
            "time": String(Int(report.positionSeconds * 1000)),
        ]
        if let d = report.durationSeconds { query["duration"] = String(Int(d * 1000)) }
        _ = try? await get(":/timeline", query: query)
    }
}
