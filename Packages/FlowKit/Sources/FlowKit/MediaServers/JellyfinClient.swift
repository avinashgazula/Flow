import Foundation

/// Jellyfin and Emby share the same REST API for everything Flow uses.
public struct JellyfinClient: MediaServerClient {
    public let config: MediaServerConfig
    let http: HTTPClient
    let deviceID: String
    let deviceName: String
    let decodesAV1: Bool

    // Item lookup can be slower than opening the stream. Keep only the
    // server-local identifier, scoped to this signed-in client, never a URL.
    private actor ItemIDs {
        private var entries: [MediaKey: (id: String, expires: ContinuousClock.Instant)] = [:]
        func get(_ key: MediaKey) -> String? {
            guard let entry = entries[key], entry.expires > .now else { return nil }
            return entry.id
        }
        func store(_ id: String?, for key: MediaKey) {
            if entries.count >= 64 { entries.removeAll() }
            entries[key] = id.map { ($0, .now + .seconds(300)) }
        }
    }
    private let itemIDs = ItemIDs()
    /// An empty list that took this long is a search that gave up, not a title without files.
    var slowAnswer: TimeInterval = 5
    /// How long files that are ready to play wait for the title's details.
    var detailsGrace: TimeInterval = 2

    static let ticksPerSecond: Double = 10_000_000

    public init(config: MediaServerConfig, deviceID: String, deviceName: String = "Marquee", decodesAV1: Bool = true, http: HTTPClient = HTTPClient()) {
        self.config = config
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.decodesAV1 = decodesAV1
        self.http = http
    }

    // MARK: Auth

    /// A device's name as a header can carry it. A Mac is called "Someone’s MacBook" from the start, and with that apostrophe,
    /// an accent or an emoji in the header Jellyfin 12 took the sign-in and then refused every request after it.
    static func headerName(_ name: String) -> String {
        let plain = name.replacingOccurrences(of: "\u{2019}", with: "'").replacingOccurrences(of: "\u{2018}", with: "'")
            .folding(options: .diacriticInsensitive, locale: Locale(identifier: "en_US_POSIX"))
        let kept = plain.unicodeScalars.filter { (0x20...0x7E).contains($0.value) && $0 != "\"" && $0 != "\\" }
        let words = String(String.UnicodeScalarView(kept)).split(separator: " ").joined(separator: " ")
        return words.isEmpty ? "Marquee" : words
    }

    static func authHeader(deviceID: String, deviceName: String, token: String?) -> String {
        var value = #"MediaBrowser Client="Marquee", Device="\#(headerName(deviceName))", DeviceId="\#(deviceID)", Version="1.0""#
        if let token { value += #", Token="\#(token)""# }
        return value
    }

    /// What says who is asking. Jellyfin 12 reads `Authorization` alone and answers 400 or 401 to the names it shared with
    /// Emby; older Jellyfin reads both. Emby keeps its own names.
    static func authHeaders(kind: MediaServerKind, deviceID: String, deviceName: String, token: String?) -> [String: String] {
        let value = authHeader(deviceID: deviceID, deviceName: deviceName, token: token)
        var headers = ["X-Emby-Authorization": value]
        if kind == .jellyfin { headers["Authorization"] = value }
        if let token { headers["X-Emby-Token"] = token }
        return headers
    }

    public struct ServerInfo: Decodable, Sendable {
        public var ServerName: String?
        public var Version: String?
        public var Id: String?
        public var ProductName: String?
    }

    public static func publicInfo(baseURL: URL, http: HTTPClient = HTTPClient()) async throws -> ServerInfo {
        try await http.json(ServerInfo.self, HTTPRequest(.get, url: baseURL.appendingPathComponent("System/Info/Public"), timeout: 10))
    }

    struct AuthResponse: Decodable { struct User: Decodable { var Id: String; var Name: String }; var User: User; var AccessToken: String }

    /// Signs in with username/password and returns a ready-to-save config.
    public static func signIn(kind: MediaServerKind, baseURL: URL, username: String, password: String, deviceID: String, deviceName: String, name: String? = nil, http: HTTPClient = HTTPClient()) async throws -> MediaServerConfig {
        struct Body: Encodable { var Username: String; var Pw: String }
        var request = HTTPRequest(.post, url: baseURL.appendingPathComponent("Users/AuthenticateByName"),
                                  headers: authHeaders(kind: kind, deviceID: deviceID, deviceName: deviceName, token: nil))
        try request.setJSONBody(Body(Username: username, Pw: password))
        let response = try await http.json(AuthResponse.self, request)
        var serverName = name
        if serverName == nil { serverName = (try? await publicInfo(baseURL: baseURL, http: http))?.ServerName }
        return config(kind: kind, name: serverName, baseURL: baseURL, response: response)
    }

    /// A signed-in server, from what Users/AuthenticateByName or Users/AuthenticateWithQuickConnect answered.
    static func config(kind: MediaServerKind, name: String?, baseURL: URL, response: AuthResponse) -> MediaServerConfig {
        MediaServerConfig(kind: kind, name: name?.nonEmptyName ?? kind.displayName, baseURL: baseURL, userID: response.User.Id,
                          accessToken: response.AccessToken, username: response.User.Name, isRemote: !ServerAddress.isLocal(baseURL))
    }

    var token: String { config.accessToken ?? "" }
    var userID: String { config.userID ?? "" }

    func url(_ path: String) -> URL { config.baseURL.appendingPathComponent(path) }

    func request(_ method: HTTPMethod = .get, _ path: String, query: [String: String?] = [:]) -> HTTPRequest {
        let items = query.compactMap { k, v in v.map { URLQueryItem(name: k, value: $0) } }.sorted { $0.name < $1.name }
        return HTTPRequest(method, url: url(path), query: items,
                           headers: Self.authHeaders(kind: config.kind, deviceID: deviceID, deviceName: deviceName, token: token))
    }

    // MARK: DTOs

    struct ItemsResponse: Decodable { var Items: [ItemDTO]; var TotalRecordCount: Int? }

    struct ItemDTO: Decodable {
        var Id: String
        var Name: String?
        var kind: String?
        var ProductionYear: Int?
        var ProviderIds: [String: String]?
        var ImageTags: [String: String]?
        var BackdropImageTags: [String]?
        var Overview: String?
        var DateCreated: String?
        var ParentIndexNumber: Int?
        var IndexNumber: Int?
        var SeriesId: String?
        var RunTimeTicks: Int64?
        var UserData: UserDataDTO?
        var MediaSources: [MediaSourceDTO]?
        var CollectionType: String?

        enum CodingKeys: String, CodingKey {
            case Id, Name, kind = "Type", ProductionYear, ProviderIds, ImageTags, BackdropImageTags, Overview, DateCreated
            case ParentIndexNumber, IndexNumber, SeriesId, RunTimeTicks, UserData, MediaSources, CollectionType
        }
    }

    struct UserDataDTO: Decodable { var PlaybackPositionTicks: Int64?; var Played: Bool?; var IsFavorite: Bool? }

    struct MediaSourceDTO: Decodable {
        var Id: String
        var Name: String?
        var Container: String?
        var Size: Int64?
        var Bitrate: Int?
        var Path: String?
        var SupportsDirectPlay: Bool?
        var SupportsDirectStream: Bool?
        var SupportsTranscoding: Bool?
        var IsRemote: Bool?
        var transport: String?
        var DirectStreamUrl: String?
        var RequiredHttpHeaders: [String: String]?
        var MediaStreams: [MediaStreamDTO]?

        enum CodingKeys: String, CodingKey {
            case Id, Name, Container, Size, Bitrate, Path, SupportsDirectPlay, SupportsDirectStream, SupportsTranscoding, IsRemote
            case transport = "Protocol", DirectStreamUrl, RequiredHttpHeaders, MediaStreams
        }
    }

    struct PlaybackInfoDTO: Decodable { var MediaSources: [MediaSourceDTO]?; var PlaySessionId: String? }

    struct MediaStreamDTO: Decodable {
        var kind: String?
        var Codec: String?
        var Height: Int?
        var Width: Int?
        var DisplayTitle: String?
        var Language: String?
        var Channels: Int?
        var VideoRange: String?
        var VideoRangeType: String?
        var IsDefault: Bool?

        enum CodingKeys: String, CodingKey {
            case kind = "Type", Codec, Height, Width, DisplayTitle, Language, Channels, VideoRange, VideoRangeType, IsDefault
        }
    }

    func serverItem(_ dto: ItemDTO) -> MediaServerItem? {
        // Some servers list raw debrid files; never offer anything that isn't a video.
        if let name = dto.Name, SourceSafety.isUnsafeFileName(name) { return nil }
        let type: MediaType
        switch dto.kind {
        case "Movie": type = .movie
        case "Series": type = .show
        default: return nil
        }
        let p = dto.ProviderIds ?? [:]
        let ids = ExternalIDs(tmdb: (p["Tmdb"] ?? p["tmdb"]).flatMap(Int.init), imdb: p["Imdb"] ?? p["imdb"], tvdb: (p["Tvdb"] ?? p["tvdb"]).flatMap(Int.init))
        // Items some servers name after their file ("Resident Evil (2026) WEBDL-1080p.mp4") get a clean title.
        var title = dto.Name ?? ""
        var year = dto.ProductionYear
        let ext = (title as NSString).pathExtension.lowercased()
        if WebDAVEntry.videoExtensions.contains(ext) {
            let parsed = StreamParser.titleAndYear(from: title)
            if !parsed.title.isEmpty { title = parsed.title.capitalized }
            year = year ?? parsed.year
        }
        return MediaServerItem(
            serverID: config.id,
            itemID: dto.Id,
            type: type,
            title: title,
            year: year,
            ids: ids,
            posterURL: dto.ImageTags?["Primary"].map { imageURL(dto.Id, kind: "Primary", tag: $0, width: 500) },
            backdropURL: dto.BackdropImageTags?.first.map { imageURL(dto.Id, kind: "Backdrop", tag: $0, width: 1280) },
            logoURL: dto.ImageTags?["Logo"].map { imageURL(dto.Id, kind: "Logo", tag: $0, width: 800) },
            overview: dto.Overview,
            addedAt: dto.DateCreated.flatMap(FlowDate.parse),
            isFavourite: dto.UserData?.IsFavorite ?? false,
            runtimeMinutes: dto.RunTimeTicks.map { Int(Double($0) / Self.ticksPerSecond / 60) }
        )
    }

    func imageURL(_ id: String, kind: String, tag: String, width: Int) -> URL {
        var c = URLComponents(url: url("Items/\(id)/Images/\(kind)"), resolvingAgainstBaseURL: false)!
        c.queryItems = [URLQueryItem(name: "maxWidth", value: String(width)), URLQueryItem(name: "tag", value: tag), URLQueryItem(name: "quality", value: "90")]
        return c.url!
    }

    static let listFields = "ProviderIds,ProductionYear,Overview,DateCreated"

    // MARK: MediaServerClient

    public func libraries() async throws -> [MediaLibrary] {
        let r = try await http.json(ItemsResponse.self, request(.get, "Users/\(userID)/Views"))
        return r.Items.compactMap { dto in
            let cover = dto.ImageTags?["Primary"].map { imageURL(dto.Id, kind: "Primary", tag: $0, width: 640) }
                ?? dto.BackdropImageTags?.first.map { imageURL(dto.Id, kind: "Backdrop", tag: $0, width: 640) }
            switch dto.CollectionType {
            case "movies": return MediaLibrary(id: dto.Id, name: dto.Name ?? "Movies", type: .movie, imageURL: cover)
            case "tvshows": return MediaLibrary(id: dto.Id, name: dto.Name ?? "Shows", type: .show, imageURL: cover)
            case nil, "mixed", "homevideos": return MediaLibrary(id: dto.Id, name: dto.Name ?? "Library", type: nil, imageURL: cover)
            default: return nil
            }
        }
    }

    /// Retry a transient failure once for these read-only queries, respecting cancellation
    /// and leaving authentication errors and rate limits alone.
    private func itemPage(_ request: HTTPRequest) async throws -> ItemsResponse {
        try Task.checkCancellation()
        do {
            return try await http.json(ItemsResponse.self, request)
        } catch let error as FlowError {
            switch error {
            case .timedOut, .http(408, _), .http(500, _), .http(502, _), .http(503, _), .http(504, _):
                try await Task.sleep(nanoseconds: 150_000_000)
                return try await http.json(ItemsResponse.self, request)
            default: throw error
            }
        }
    }

    /// Some servers answer a recursive query only within individual libraries. Look up
    /// three at a time and merge in server order, even when the last view responds first.
    func queryItems(_ query: [String: String?]) async throws -> ItemsResponse {
        let path = "Users/\(userID)/Items"
        let response = try await itemPage(request(.get, path, query: query))
        guard response.Items.isEmpty, query["ParentId"] == nil, query["Recursive"] == "true" else { return response }
        let views = try await itemPage(request(.get, "Users/\(userID)/Views")).Items
        let limit = query["Limit"].flatMap { $0.flatMap(Int.init) }
        let pages = await withTaskGroup(of: (Int, Result<ItemsResponse, Error>).self) { group in
            var pages = [Result<ItemsResponse, Error>?](repeating: nil, count: views.count)
            var next = 0
            for completed in views.indices {
                while next < min(views.count, completed + 3) {
                    let index = next
                    next += 1
                    group.addTask {
                        var scoped = query
                        scoped["ParentId"] = views[index].Id
                        do { return (index, .success(try await itemPage(request(.get, path, query: scoped)))) }
                        catch { return (index, .failure(error)) }
                    }
                }
                guard let (index, page) = await group.next(), !Task.isCancelled else { break }
                pages[index] = page
            }
            return pages.compactMap { $0 }
        }
        try Task.checkCancellation()
        var merged: [ItemDTO] = []
        var failure: Error?
        for page in pages {
            switch page {
            case .success(let result): merged += result.Items
            case .failure(let error): failure = error
            }
        }
        if merged.isEmpty, let failure { throw failure }
        if let limit { merged = Array(merged.prefix(limit)) }
        return ItemsResponse(Items: merged, TotalRecordCount: merged.count)
    }

    public func catalogue() async throws -> [MediaServerItem] {
        var all: [MediaServerItem] = []
        var start = 0
        let pageSize = 2000
        while true {
            let r = try await queryItems([
                "Recursive": "true", "IncludeItemTypes": "Movie,Series", "Fields": "ProviderIds,ProductionYear",
                "StartIndex": String(start), "Limit": String(pageSize), "EnableImages": "false",
            ])
            all += r.Items.compactMap(serverItem)
            start += r.Items.count
            if r.Items.isEmpty || r.Items.count < pageSize || start >= (r.TotalRecordCount ?? 0) { break }
        }
        return all
    }

    public func items(inLibrary id: String, limit: Int) async throws -> [MediaServerItem] {
        let r = try await http.json(ItemsResponse.self, request(.get, "Users/\(userID)/Items", query: [
            "ParentId": id, "Recursive": "true", "IncludeItemTypes": "Movie,Series", "Fields": Self.listFields,
            "SortBy": "DateCreated", "SortOrder": "Descending", "Limit": String(limit),
        ]))
        return r.Items.compactMap(serverItem)
    }

    public func recentlyAdded(limit: Int) async throws -> [MediaServerItem] {
        let r = try await queryItems([
            "Recursive": "true", "IncludeItemTypes": "Movie,Series", "Fields": Self.listFields,
            "SortBy": "DateCreated", "SortOrder": "Descending", "Limit": String(limit),
        ])
        return r.Items.compactMap(serverItem)
    }

    public func search(_ text: String) async throws -> [MediaServerItem] {
        let r = try await queryItems([
            "Recursive": "true", "IncludeItemTypes": "Movie,Series", "Fields": Self.listFields, "SearchTerm": text, "Limit": "40",
        ])
        return r.Items.compactMap(serverItem)
    }

    public func favourites() async throws -> [MediaServerItem] {
        let r = try await queryItems([
            "Recursive": "true", "IncludeItemTypes": "Movie,Series", "Fields": Self.listFields, "Filters": "IsFavorite",
        ])
        return r.Items.compactMap(serverItem)
    }

    public func setFavourite(itemID: String, _ favourite: Bool) async throws {
        try await http.send(request(favourite ? .post : .delete, "Users/\(userID)/FavoriteItems/\(itemID)"))
    }

    /// Locates the server item for a TMDb title, querying TMDB and IMDb provider IDs concurrently when both exist.
    func findItem(for item: MediaItem) async throws -> ItemDTO? {
        var baseQuery: [String: String?] = [
            "Recursive": "true", "IncludeItemTypes": item.type == .movie ? "Movie" : "Series", "Fields": "ProviderIds,ProductionYear", "Limit": "20",
        ]
        var lookups: [String] = []
        if let tmdb = item.ids.tmdb { lookups.append("tmdb.\(tmdb)") }
        if let imdb = item.ids.imdb { lookups.append("imdb.\(imdb)") }
        if !lookups.isEmpty {
            let base = baseQuery
            let hits = await withTaskGroup(of: (Int, ItemDTO?).self) { group in
                for (i, lookup) in lookups.enumerated() {
                    group.addTask {
                        var q = base
                        q["AnyProviderIdEquals"] = lookup
                        guard let byID = try? await self.queryItems(q) else { return (i, nil) }
                        // Some adapters ignore the filter. A title alone can be a
                        // different release, and numeric IDs overlap across providers.
                        let parts = lookup.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
                        let match = byID.Items.first { dto in
                            (dto.kind == nil || dto.kind == (item.type == .movie ? "Movie" : "Series")) &&
                            (dto.ProviderIds ?? [:]).contains {
                                $0.key.lowercased() == parts[0] && $0.value == parts[1]
                            }
                        }
                        return (i, match)
                    }
                }
                var out = [ItemDTO?](repeating: nil, count: lookups.count)
                for await (i, match) in group {
                    out[i] = match
                    if i == 0, match != nil { group.cancelAll(); break }
                }
                return out
            }
            if let hit = hits.compactMap({ $0 }).first { return hit }
        }
        baseQuery["SearchTerm"] = item.title
        let r = try await queryItems(baseQuery)
        let candidates = r.Items.compactMap(serverItem)
        guard let match = ServerMatching.best(candidates, for: item) else { return nil }
        return r.Items.first { $0.Id == match.itemID }
    }

    public func sources(for request: PlaybackRequest) async throws -> [StreamSource] {
        let key = request.item.key
        if let key, let cached = await itemIDs.get(key) {
            do {
                return try await resolve(request, id: cached)
            } catch FlowError.notFound {}
            await itemIDs.store(nil, for: key)
            try Task.checkCancellation()
        }
        guard let found = try await findItem(for: request.item) else { return [] }
        if let key { await itemIDs.store(found.Id, for: key) }
        return try await resolve(request, id: found.Id)
    }

    private func resolve(_ request: PlaybackRequest, id: String) async throws -> [StreamSource] {
        var targetID = id
        if let episode = request.episode {
            let eps = try await http.json(ItemsResponse.self, self.request(.get, "Shows/\(id)/Episodes", query: [
                "UserId": userID, "Season": String(episode.season), "Fields": "ProviderIds",
            ]))
            guard let ep = eps.Items.first(where: { $0.ParentIndexNumber == episode.season && $0.IndexNumber == episode.number }) else { return [] }
            targetID = ep.Id
        }
        let resolvedID = targetID
        let asked = Date()
        let fullTask = Task { try await http.json(ItemDTO.self, self.request(.get, "Users/\(userID)/Items/\(resolvedID)")) }
        let segmentsTask = Task { await mediaSegments(resolvedID) }
        defer { fullTask.cancel(); segmentsTask.cancel() }
        let answer: Result<[MediaSourceDTO], Error>
        do { answer = .success(try await playbackInfo(resolvedID)) } catch { answer = .failure(error) }
        let searched = Date().timeIntervalSince(asked)
        try Task.checkCancellation()
        var sources = (try? answer.get()) ?? []
        if case .failure(FlowError.unauthorized) = answer { throw FlowError.unauthorized }

        // With files in hand the rest is extra (where the viewer stopped, where the intro is). A server can take over a minute
        // to describe a title it has already found the files for, so the extras get a moment and no more.
        let inHand = !sources.isEmpty, grace = detailsGrace
        let limit = Task {
            guard inHand else { return }
            try await Task.sleep(for: .seconds(grace))
            fullTask.cancel(); segmentsTask.cancel()
        }
        defer { limit.cancel() }
        // Some adapters expose only PlaybackInfo. A missing item document
        // shouldn't discard playable streams, or mask an authentication error.
        let full: ItemDTO?
        do {
            full = try await withTaskCancellationHandler { try await fullTask.value } onCancel: { fullTask.cancel() }
        } catch FlowError.unauthorized { throw FlowError.unauthorized }
        catch FlowError.notFound { full = nil }
        catch {
            guard inHand else { throw error }
            full = nil
        }
        try Task.checkCancellation()
        let resume = full?.UserData?.PlaybackPositionTicks.map { Double($0) / Self.ticksPerSecond }
        if sources.isEmpty { sources = full?.MediaSources ?? [] }
        if sources.isEmpty, case .failure(let error) = answer {
            switch error {
            case FlowError.timedOut, FlowError.http(408, _), FlowError.http(500, _),
                 FlowError.http(502, _), FlowError.http(503, _), FlowError.http(504, _): break
            default: throw error
            }
        }
        if sources.isEmpty {
            // A server that looks elsewhere for its files says "none" when that search runs out of time. Asking again here
            // would only get what is left of this lookup's time, so say it timed out: the next try has all of its own.
            if searched > slowAnswer { throw FlowError.timedOut }
            try await Task.sleep(for: .milliseconds(350))
            sources = try await playbackInfo(resolvedID)
        }
        // The item document or a retry can supply the first playable files too.
        // Give optional markers the same grace period, without restarting an existing one.
        let markerLimit = inHand ? nil : Task {
            try await Task.sleep(for: .seconds(grace))
            segmentsTask.cancel()
        }
        defer { markerLimit?.cancel() }
        let segments = await withTaskCancellationHandler {
            await segmentsTask.value
        } onCancel: {
            segmentsTask.cancel()
        }
        try Task.checkCancellation()
        return sources.enumerated().compactMap { index, ms in
            let source = streamSource(itemID: resolvedID, mediaSource: ms, index: index, resume: resume, segments: segments)
            return SourceSafety.isUnsafe(source) ? nil : source
        }
    }

    func playbackInfo(_ itemID: String) async throws -> [MediaSourceDTO] {
        struct Body: Encodable { var UserId: String; var MaxStreamingBitrate = 140_000_000; var AutoOpenLiveStream = true }
        var r = request(.post, "Items/\(itemID)/PlaybackInfo", query: ["UserId": userID])
        try r.setJSONBody(Body(UserId: userID))
        // The search for files can be a long one; whoever asked decides when it has taken too long.
        r.timeout = 60
        let info = try await http.json(PlaybackInfoDTO.self, r)
        return info.MediaSources ?? []
    }

    func streamSource(itemID: String, mediaSource ms: MediaSourceDTO, index: Int, resume: Double?, segments: [SkipSegment]) -> StreamSource {
        let video = ms.MediaStreams?.first { $0.kind == "Video" }
        let audio = ms.MediaStreams?.first { $0.kind == "Audio" && ($0.IsDefault ?? false) } ?? ms.MediaStreams?.first { $0.kind == "Audio" }
        // Add-on style names arrive flattened with " | "; restore their lines.
        let name = ms.Name?.replacingOccurrences(of: " | ", with: "\n")
        var traits = StreamParser.parse(name, Self.fileName(ms))
        if let h = video?.Height {
            traits.resolution = h >= 1600 ? .uhd4k : h >= 1300 ? .uhd1440 : h >= 900 ? .hd1080 : h >= 600 ? .hd720 : .sd
        }
        if let codec = video?.Codec?.lowercased() { traits.videoCodec = codec == "hevc" || codec == "h265" ? "HEVC" : codec == "h264" ? "H264" : codec.uppercased() }
        if let range = video?.VideoRangeType ?? video?.VideoRange, range != "SDR" { traits.hdr = range.contains("DOVI") ? ["DV"] : ["HDR"] }
        if let a = audio?.Codec?.lowercased() { traits.audioCodec = ["eac3": "DD+", "ac3": "DD", "truehd": "TrueHD", "dts": "DTS", "aac": "AAC", "flac": "FLAC"][a] ?? a.uppercased() }
        if let ch = audio?.Channels { traits.audioChannels = ch >= 8 ? "7.1" : ch >= 6 ? "5.1" : "2.0" }
        traits.sizeBytes = ms.Size
        // The soundtracks say it best, in their own order. A server that only links to its files lists none, and then what the
        // name says stands.
        var spoken: [String] = []
        for stream in ms.MediaStreams ?? [] where stream.kind == "Audio" {
            guard let code = stream.Language, !["", "und", "unk", "mis", "zxx"].contains(code.lowercased()) else { continue }
            let language = LanguageName.display(code)
            if !spoken.contains(language) { spoken.append(language) }
        }
        if !spoken.isEmpty { traits.languages = spoken }
        traits.isCached = true

        let directOK = config.kind == .emby || (ms.SupportsDirectPlay ?? true)
        let container = ((ms.Container ?? "mp4").components(separatedBy: ",").first ?? "mp4").lowercased()
        let nativeContainers: Set<String> = ["mp4", "m4v", "mov", "m3u8"]
        let audioCodecs = Set((ms.MediaStreams ?? []).filter { $0.kind == "Audio" }.compactMap { $0.Codec?.lowercased() })
        let videoCodec = video?.Codec?.lowercased()
        let playableAudio: Set<String> = ["aac", "ac3", "eac3", "mp3", "flac", "alac"]
        let compatibleAudio = audio?.Codec.map { playableAudio.contains($0.lowercased()) } ?? true
        var playableVideo: Set<String> = ["h264", "hevc", "h265"]
        if decodesAV1 { playableVideo.insert("av1") }
        let compatibleVideo = videoCodec.map(playableVideo.contains) ?? true
        // Flow repackages MKV itself; the server's transcoder is only needed for codecs Apple can't decode.
        let flowCanRemux = container == "mkv" || container == "webm"
            ? compatibleVideo && (audioCodecs.isEmpty || !audioCodecs.isDisjoint(with: playableAudio))
            : false
        let url: URL
        let remoteURL = Self.remoteURL(ms)
        if let remote = remoteURL {
            // A remote file (debrid, .strm): play the origin directly.
            url = remote
        } else if ms.SupportsTranscoding == false || (directOK && ((nativeContainers.contains(container) && compatibleVideo && compatibleAudio) || flowCanRemux)) {
            url = streamURL(itemID: itemID, path: "Videos/\(itemID)/stream.\(container)", query: ["static": "true", "MediaSourceId": ms.Id])
        } else {
            // Ask the server to remux/transcode to HLS that AVPlayer can always play.
            url = streamURL(itemID: itemID, path: "Videos/\(itemID)/master.m3u8", query: [
                "MediaSourceId": ms.Id, "VideoCodec": "hevc,h264", "AudioCodec": "aac,ac3,eac3", "TranscodingContainer": "ts",
                "SegmentContainer": "mp4", "BreakOnNonKeyFrames": "false", "PlaySessionId": UUID().uuidString, "DeviceId": deviceID,
                "MaxStreamingBitrate": "140000000", "AllowVideoStreamCopy": compatibleVideo ? "true" : "false", "AllowAudioStreamCopy": "true",
            ])
        }
        let label = [name, video?.DisplayTitle, audio?.DisplayTitle].compactMap { $0 }.joined(separator: "\n")
        return StreamSource(
            id: "\(config.id)#\(itemID)#\(ms.Id)",
            category: .mediaServers,
            providerID: config.id,
            providerName: config.name,
            title: label.isEmpty ? config.name : label,
            detail: name,
            filename: Self.fileName(ms),
            location: .url(url, headers: remoteURL == nil ? [:] : (ms.RequiredHttpHeaders ?? [:])),
            traits: traits,
            serverResumeSeconds: (resume ?? 0) > 0 ? resume : nil,
            segments: segments,
            bingeGroup: "\(config.id)-\(index)"
        )
    }

    /// The origin URL of a source the server only links to.
    static func remoteURL(_ ms: MediaSourceDTO) -> URL? {
        guard ms.IsRemote == true || ms.transport == "Http" else { return nil }
        for candidate in [ms.DirectStreamUrl, ms.Path].compactMap({ $0 }) {
            if let url = URL(string: candidate), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" { return url }
        }
        return nil
    }

    func streamURL(itemID: String, path: String, query: [String: String]) -> URL {
        var c = URLComponents(url: url(path), resolvingAgainstBaseURL: false)!
        c.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }.sorted { $0.name < $1.name }
        return StreamAuth.authorize(c.url!, kind: config.kind, token: token)
    }

    /// Jellyfin 10.10+ media segments (intro, outro, recap, preview, commercial).
    func mediaSegments(_ itemID: String) async -> [SkipSegment] {
        struct Response: Decodable { var Items: [Seg]; struct Seg: Decodable { var kind: String; var StartTicks: Int64; var EndTicks: Int64; enum CodingKeys: String, CodingKey { case kind = "Type", StartTicks, EndTicks } } }
        guard config.kind == .jellyfin, let r = try? await http.json(Response.self, request(.get, "MediaSegments/\(itemID)")) else { return [] }
        return r.Items.compactMap { seg in
            let kind: SkipSegmentKind?
            switch seg.kind {
            case "Intro": kind = .intro
            case "Outro": kind = .credits
            case "Recap": kind = .recap
            case "Preview": kind = .preview
            case "Commercial": kind = .commercial
            default: kind = nil
            }
            return kind.map { SkipSegment(kind: $0, start: Double(seg.StartTicks) / Self.ticksPerSecond, end: Double(seg.EndTicks) / Self.ticksPerSecond) }
        }
    }

    public func report(_ report: PlaybackReport) async {
        let parts = report.source.id.components(separatedBy: "#")
        guard parts.count == 3 else { return }
        struct Body: Encodable { var ItemId: String; var MediaSourceId: String; var PositionTicks: Int64; var PlaySessionId: String; var IsPaused: Bool; var CanSeek = true }
        let path: String
        switch report.state {
        case .started: path = "Sessions/Playing"
        case .progress, .paused: path = "Sessions/Playing/Progress"
        case .stopped: path = "Sessions/Playing/Stopped"
        }
        var r = request(.post, path)
        try? r.setJSONBody(Body(ItemId: parts[1], MediaSourceId: parts[2], PositionTicks: Int64(report.positionSeconds * Self.ticksPerSecond), PlaySessionId: report.sessionID, IsPaused: report.state == .paused))
        _ = try? await http.data(r)
    }

    static func fileName(_ ms: MediaSourceDTO) -> String? { fileName(path: ms.Path, name: ms.Name) }

    /// The file's name. An add-on link (a server of .strm files) has an opaque path, so its name comes from the link's
    /// `name` parameter, or from the add-on's own description, which gives it on a line of its own after 📄. Without one
    /// the source list fell back to the server's name, under a heading that already says it.
    static func fileName(path: String?, name: String?) -> String? {
        if let path {
            let last = (URL(string: path)?.lastPathComponent ?? (path as NSString).lastPathComponent).removingPercentEncoding ?? path
            if last.contains("."), !StreamParser.isLinkCode(last) { return last }
            if let named = URLComponents(string: path)?.queryItems?.first(where: { $0.name == "name" })?.value?
                .replacingOccurrences(of: "+", with: " ").trimmingCharacters(in: .whitespaces), named.contains(".") {
                return named
            }
        }
        let lines = (name ?? "").replacingOccurrences(of: " | ", with: "\n").components(separatedBy: "\n")
        for line in lines where line.hasPrefix("📄") {
            let file = line.dropFirst().trimmingCharacters(in: .whitespaces)
            if !file.isEmpty { return file }
        }
        return nil
    }

    static func languageName(_ code: String) -> String {
        Locale(identifier: "en").localizedString(forLanguageCode: code) ?? code
    }
}
