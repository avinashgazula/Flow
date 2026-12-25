import Foundation

/// Xtream Codes "player_api" client: live channels, EPG, VOD movies and series.
public struct XtreamClient: IPTVProvider {
    public let config: IPTVProviderConfig
    let http: HTTPClient

    public init(config: IPTVProviderConfig, http: HTTPClient = HTTPClient()) {
        self.config = config
        self.http = http
    }

    var base: String {
        var s = config.url.absoluteString
        while s.hasSuffix("/") { s.removeLast() }
        if s.hasSuffix("/player_api.php") { s.removeLast("/player_api.php".count) }
        return s
    }

    var username: String { config.username ?? "" }
    var password: String { config.password ?? "" }

    /// Stream addresses carry the login in their path, so a space or "#" in a password must not break the URL.
    private static let segmentAllowed: CharacterSet = {
        var set = CharacterSet.urlPathAllowed
        set.remove(charactersIn: "/")
        return set
    }()

    func segment(_ value: String) -> String { value.addingPercentEncoding(withAllowedCharacters: Self.segmentAllowed) ?? value }

    func streamURL(_ kind: String, _ id: String, _ ext: String) -> URL? {
        URL(string: "\(base)/\(kind)/\(segment(username))/\(segment(password))/\(segment(id)).\(ext)")
    }

    private func request(_ action: String?, _ extra: [String: String?] = [:]) throws -> HTTPRequest {
        var query: [String: String?] = ["username": username, "password": password]
        if let action { query["action"] = action }
        query.merge(extra) { _, b in b }
        var headers: [String: String] = [:]
        if let ua = config.userAgent { headers["User-Agent"] = ua }
        return try HTTPRequest(.get, base + "/player_api.php", query: query, headers: headers, timeout: 60)
    }

    func api(_ action: String?, _ extra: [String: String?] = [:]) async throws -> JSONValue {
        try await http.json(JSONValue.self, request(action, extra))
    }

    // Ignore unused panel metadata instead of allocating a JSON tree per channel.
    struct LiveStream: Decodable, Sendable {
        enum Key: String, CodingKey {
            case stream_id, name, num, category_id, stream_icon, epg_channel_id, tv_archive
        }
        let id, name, category, icon, epg: String?
        let number, archive: Int?

        init(from decoder: Decoder) throws {
            try Task.checkCancellation()
            let row = try? decoder.container(keyedBy: Key.self)
            func string(_ key: Key) -> String? {
                if let value = try? row?.decode(String.self, forKey: key) { return value }
                if let value = try? row?.decode(Int.self, forKey: key) { return String(value) }
                return nil
            }
            id = string(.stream_id)
            name = string(.name)
            category = string(.category_id)
            icon = string(.stream_icon)
            epg = string(.epg_channel_id)
            number = string(.num).flatMap(Int.init)
            archive = string(.tv_archive).flatMap(Int.init) ?? ((try? row?.decode(Bool.self, forKey: .tv_archive)) == true ? 1 : 0)
        }
    }

    /// Panels written in PHP send the list as an object keyed by number once a row has been filtered out of it, and `false`
    /// or an empty object when there is nothing. A refused login comes back as the account's details, with no error status.
    struct LiveStreams: Decodable, Sendable {
        struct Refusal: Decodable { let user_info: User; struct User: Decodable { let auth: JSONValue? } }
        let rows: [LiveStream]
        let isSignedOut: Bool

        init(from decoder: Decoder) throws {
            let value = try decoder.singleValueContainer()
            if (try? decoder.unkeyedContainer()) != nil {
                rows = try value.decode([LiveStream].self)
                isSignedOut = false
                return
            }
            isSignedOut = (try? value.decode(Refusal.self))?.user_info.auth?.int == 0
            let numbered = (try? value.decode([String: LiveStream].self)) ?? [:]
            try Task.checkCancellation()
            rows = numbered.sorted { (Int($0.key) ?? .max, $0.key) < (Int($1.key) ?? .max, $1.key) }.map(\.value)
        }
    }

    public struct AccountInfo: Sendable {
        public var status: String?
        public var expiresAt: Date?
        public var maxConnections: Int?
        public var activeConnections: Int?
    }

    public func accountInfo() async throws -> AccountInfo {
        let json = try await api(nil)
        let user = json["user_info"]
        guard user?["auth"]?.int != 0 else { throw FlowError.unauthorized }
        return AccountInfo(status: user?["status"]?.string, expiresAt: user?["exp_date"]?.double.map { Date(timeIntervalSince1970: $0) },
                           maxConnections: user?["max_connections"]?.int, activeConnections: user?["active_cons"]?.int)
    }

    public func channels() async throws -> [Channel] {
        async let categoriesJSON = api("get_live_categories")
        async let streams = http.json(LiveStreams.self, request("get_live_streams"))
        var groups: [String: String] = [:]
        // Categories only name the groups: without them the channels still play, as "Uncategorised".
        for c in (try? await categoriesJSON)?.array ?? [] {
            if let id = c["category_id"]?.string, let name = c["category_name"]?.string { groups[id] = name }
        }
        let prefix = "\(base)/live/\(segment(username))/\(segment(password))/"
        let live = try await streams
        guard !live.isSignedOut else { throw FlowError.unauthorized }
        return try live.rows.compactMap { s in
            try Task.checkCancellation()
            guard let id = s.id, let url = URL(string: prefix + segment(id) + ".m3u8") else { return nil }
            return Channel(
                id: "\(config.id):\(id)",
                providerID: config.id,
                name: s.name ?? "Channel \(id)",
                number: s.number,
                group: s.category.flatMap { groups[$0] } ?? "Uncategorised",
                logoURL: s.icon.flatMap { $0.isEmpty ? nil : URL(string: $0) },
                streamURL: url,
                epgID: s.epg.flatMap { $0.isEmpty ? nil : $0 },
                userAgent: config.userAgent,
                hasCatchup: (s.archive ?? 0) > 0
            )
        }
    }

    public func epg(window: ClosedRange<Date>) async throws -> EPG {
        guard let url = config.epgURL ?? URL(string: "\(base)/xmltv.php") else { throw FlowError.invalidURL(base) }
        let query = config.epgURL == nil ? [URLQueryItem(name: "username", value: username), URLQueryItem(name: "password", value: password)] : []
        let (data, _) = try await http.data(HTTPRequest(.get, url: url, query: query, headers: ["Accept": "*/*"], timeout: 120))
        return XMLTVParser.parse(Gzip.isGzip(data) ? try Gzip.decompress(data) : data, window: window)
    }

    // MARK: VOD

    public struct VODMovie: Codable, Hashable, Sendable {
        public var streamID: String
        public var name: String
        public var tmdbID: Int?
        public var year: Int?
        public var container: String
        public var iconURL: URL?
    }

    public struct VODSeries: Codable, Hashable, Sendable {
        public var seriesID: String
        public var name: String
        public var tmdbID: Int?
        public var year: Int?
    }

    public func vodMovies() async throws -> [VODMovie] {
        (try await api("get_vod_streams").array ?? []).compactMap { v in
            guard let id = v["stream_id"]?.string, let name = v["name"]?.string else { return nil }
            let parsed = StreamParser.titleAndYear(from: name)
            return VODMovie(streamID: id, name: name, tmdbID: (v["tmdb"] ?? v["tmdb_id"])?.int, year: v["year"]?.int ?? parsed.year,
                            container: v["container_extension"]?.string ?? "mp4", iconURL: v["stream_icon"]?.string.flatMap(URL.init(string:)))
        }
    }

    public func vodSeries() async throws -> [VODSeries] {
        (try await api("get_series").array ?? []).compactMap { v in
            guard let id = v["series_id"]?.string, let name = v["name"]?.string else { return nil }
            let year = v["releaseDate"]?.string.flatMap(FlowDate.parse).map { Calendar(identifier: .gregorian).component(.year, from: $0) }
            return VODSeries(seriesID: id, name: name, tmdbID: (v["tmdb"] ?? v["tmdb_id"])?.int, year: year ?? StreamParser.titleAndYear(from: name).year)
        }
    }

    public func movieURL(_ movie: VODMovie) -> URL? {
        streamURL("movie", movie.streamID, movie.container)
    }

    public func episodeURL(seriesID: String, episode: EpisodeRef) async throws -> (URL, String)? {
        let info = try await api("get_series_info", ["series_id": seriesID])
        // Keyed by season number, or a plain array when the seasons happen to be numbered from zero.
        let seasons = info["episodes"]?.object.map { Array($0.values) } ?? info["episodes"]?.array
        guard let seasons else { return nil }
        for list in seasons {
            for e in list.array ?? [] {
                let season = e["season"]?.int ?? 0
                let number = e["episode_num"]?.int ?? 0
                if season == episode.season && number == episode.episode, let id = e["id"]?.string {
                    let ext = e["container_extension"]?.string ?? "mp4"
                    return streamURL("series", id, ext).map { ($0, e["title"]?.string ?? "") }
                }
            }
        }
        return nil
    }
}

/// Exposes IPTV VOD catalogues (Xtream movies/series, M3U VOD entries) as playback sources.
public actor IPTVVODProvider: SourceProvider {
    public nonisolated let providerID: String
    public nonisolated let providerName: String
    public nonisolated let category: SourceCategory = .iptv

    private let xtream: XtreamClient?
    private let m3u: M3UProvider?
    private var movies: [XtreamClient.VODMovie]?
    private var series: [XtreamClient.VODSeries]?
    private var m3uVOD: [Channel]?

    public init(config: IPTVProviderConfig, http: HTTPClient = HTTPClient()) {
        providerID = config.id
        providerName = config.name
        xtream = config.kind == .xtream ? XtreamClient(config: config, http: http) : nil
        m3u = config.kind == .m3u ? M3UProvider(config: config, http: http) : nil
    }

    static func matches(name: String, year: Int?, tmdb: Int?, item: MediaItem) -> Bool {
        if let tmdb, let wanted = item.ids.tmdb { return tmdb == wanted }
        let parsed = StreamParser.titleAndYear(from: name)
        // Provider names often carry prefixes like "EN - " or "|UK| ".
        let cleaned = StreamParser.normalizeTitle(parsed.title.replacingOccurrences(of: #"^[a-z]{2,3} "#, with: "", options: .regularExpression))
        let wanted = StreamParser.normalizeTitle(item.title)
        guard cleaned == wanted || parsed.title == wanted else { return false }
        guard let y = year ?? parsed.year, let itemYear = item.year else { return true }
        return abs(y - itemYear) <= 1
    }

    public func sources(for request: PlaybackRequest) async throws -> [StreamSource] {
        let item = request.item
        var out: [StreamSource] = []
        if let xtream {
            if let episode = request.episode {
                if series == nil { series = try await xtream.vodSeries() }
                for s in (series ?? []).filter({ Self.matches(name: $0.name, year: $0.year, tmdb: $0.tmdbID, item: item) }).prefix(3) {
                    if let (url, title) = try await xtream.episodeURL(seriesID: s.seriesID, episode: episode.ref) {
                        out.append(source(id: "\(s.seriesID)-\(episode.code)", text: "\(s.name)\n\(title)", url: url))
                    }
                }
            } else {
                if movies == nil { movies = try await xtream.vodMovies() }
                for m in (movies ?? []).filter({ Self.matches(name: $0.name, year: $0.year, tmdb: $0.tmdbID, item: item) }).prefix(5) {
                    if let url = xtream.movieURL(m) { out.append(source(id: m.streamID, text: m.name, url: url)) }
                }
            }
        } else if let m3u {
            if m3uVOD == nil { m3uVOD = try await m3u.vodEntries() }
            let candidates = (m3uVOD ?? []).filter { entry in
                if let episode = request.episode {
                    return StreamParser.episodeRef(in: entry.name) == episode.ref && Self.matches(name: entry.name.replacingOccurrences(of: #"(?i)s\d+\s?e\d+.*"#, with: "", options: .regularExpression), year: nil, tmdb: nil, item: item)
                }
                return Self.matches(name: entry.name, year: nil, tmdb: nil, item: item)
            }
            out = candidates.prefix(5).map { source(id: $0.id, text: $0.name, url: $0.streamURL) }
        }
        return out
    }

    private func source(id: String, text: String, url: URL) -> StreamSource {
        var traits = StreamParser.parse(text, url.lastPathComponent)
        traits.isCached = true
        return StreamSource(id: "\(providerID)#\(id)", category: .iptv, providerID: providerID, providerName: providerName,
                            title: text, detail: nil, filename: text, location: .url(url, headers: AddressSignIn(url).map { ["Authorization": $0.basicHeader] } ?? [:]), traits: traits)
    }
}
