import Foundation

/// Where Marquee's metadata comes from. With a TMDB key, TMDB is the catalogue and servers add artwork and streams; without
/// one, each server's own metadata stands in for titles it holds, and what only TMDB can do (trending, discovery, release
/// calendars, people's filmographies) steps aside.
public struct MetadataSource: Equatable, Sendable {
    public var hasTMDB: Bool
    public var hasServers: Bool

    public init(hasTMDB: Bool, hasServers: Bool) {
        self.hasTMDB = hasTMDB
        self.hasServers = hasServers
    }

    /// Title pages, Home's rows and Search come from the servers.
    public var usesServerMetadata: Bool { !hasTMDB && hasServers }

    /// Explore's trending and discover, the release calendar, people's pages and recommendations exist only with TMDB.
    public var hasDiscovery: Bool { hasTMDB }

    /// Whether a shelf can fill. A server-backed or personal shelf can without TMDB; a catalogue one can't.
    public func canShow(_ source: ShelfSource) -> Bool {
        if hasTMDB { return true }
        switch source {
        case .builtIn(let builtIn):
            switch builtIn {
            case .continueWatching, .nextUp, .watchlist, .favourites, .recentlyWatched, .mediaServerRecent: return true
            default: return false
            }
        case .mediaServerLibrary: return true
        case .discover, .traktList, .mdblist: return false
        }
    }

    /// Home's rows. Without TMDB, the catalogue rows step aside and the server's Recently Added stands in for them, switched
    /// on even where the viewer's own list has it off: it is what a library with no key leads with.
    public func homeShelves(_ shelves: [ShelfConfig]) -> [ShelfConfig] {
        guard !hasTMDB else { return shelves }
        var out = shelves.filter { canShow($0.source) && ($0.enabled || $0.source == .builtIn(.mediaServerRecent)) }
        guard hasServers else { return out.filter { $0.source != .builtIn(.mediaServerRecent) } }
        if let index = out.firstIndex(where: { $0.source == .builtIn(.mediaServerRecent) }) {
            out[index].enabled = true
        } else {
            let after = out.firstIndex { $0.source == .builtIn(.watchlist) }.map { $0 + 1 } ?? out.count
            out.insert(.builtIn(.mediaServerRecent), at: min(after, out.count))
        }
        return out
    }

    /// The one line a screen that needs TMDB shows instead of an error.
    public static let addKeyHint = "Add a TMDB key in Settings → Metadata to see this."
}

/// A movie or episode the server has in progress or up next.
public struct ServerProgress: Hashable, Sendable {
    /// The movie, or the show the episode belongs to.
    public var title: MediaServerItem
    public var episode: EpisodeRef?
    public var episodeTitle: String?
    public var positionSeconds: Double
    public var durationSeconds: Double?
    public var lastPlayed: Date?
    /// Next Up: the next episode to start, rather than one partly watched.
    public var isNextUp: Bool

    public init(title: MediaServerItem, episode: EpisodeRef? = nil, episodeTitle: String? = nil, positionSeconds: Double = 0, durationSeconds: Double? = nil, lastPlayed: Date? = nil, isNextUp: Bool = false) {
        self.title = title
        self.episode = episode
        self.episodeTitle = episodeTitle
        self.positionSeconds = positionSeconds
        self.durationSeconds = durationSeconds
        self.lastPlayed = lastPlayed
        self.isNextUp = isNextUp
    }

    public var key: MediaKey? { title.ids.tmdb.map { MediaKey(type: title.type, tmdbID: $0) } }

    public var percent: Double {
        guard let durationSeconds, durationSeconds > 0 else { return 0 }
        return min(100, max(0, positionSeconds / durationSeconds * 100))
    }
}

/// Turns the servers' own Continue Watching and Next Up into what Home's Up Next is built from. Titles without a TMDB id
/// have no key to be tracked by, so they are left to the server's own rows.
public enum ServerContinueWatching {
    public static func merge(_ items: [ServerProgress], into progress: [PlaybackProgress], nextUp: [(MediaKey, EpisodeRef, Date)], now: Date = Date())
        -> (progress: [PlaybackProgress], nextUp: [(MediaKey, EpisodeRef, Date)]) {
        var progress = progress
        var nextUp = nextUp
        let known = Set(progress.map(\.id))
        for item in items {
            guard let key = item.key else { continue }
            let date = item.lastPlayed ?? now
            if item.isNextUp {
                guard let episode = item.episode, !nextUp.contains(where: { $0.0 == key }) else { continue }
                nextUp.append((key, episode, date))
            } else {
                let entry = PlaybackProgress(key: key, episode: item.episode, percent: item.percent, positionSeconds: item.positionSeconds,
                                             durationSeconds: item.durationSeconds, updatedAt: date)
                if !known.contains(entry.id) { progress.append(entry) }
            }
        }
        return (progress, nextUp)
    }
}

/// Numbers for things a server names by string (people, items without a TMDB id), stable across launches.
public enum StableID {
    /// FNV-1a over the UTF-8 bytes, kept positive and inside 32 bits so it reads like an id.
    public static func number(_ string: String) -> Int {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in string.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return Int(hash % 2_000_000_000) + 1
    }
}

// MARK: - The client side

extension MediaServerClient {
    /// The server's own page for a title: overview, cast, genres, images and seasons. Nil when the server doesn't have it.
    public func detail(for item: MediaItem) async throws -> MediaDetail? { nil }
    /// One season's episodes from the server.
    public func episodes(for item: MediaItem, season: Int) async throws -> [Episode] { [] }
    /// What the viewer has in progress on the server, most recent first.
    public func inProgress(limit: Int) async throws -> [ServerProgress] { [] }
    /// The next episode of each show the viewer is watching.
    public func nextUp(limit: Int) async throws -> [ServerProgress] { [] }
}

// MARK: Jellyfin and Emby

extension JellyfinClient {
    struct PersonDTO: Decodable {
        var Name: String?
        var Id: String?
        var Role: String?
        var kind: String?
        var PrimaryImageTag: String?
        enum CodingKeys: String, CodingKey { case Name, Id, Role, kind = "Type", PrimaryImageTag }
    }

    struct DetailDTO: Decodable {
        var Id: String
        var Name: String?
        var kind: String?
        var Overview: String?
        var Taglines: [String]?
        var Genres: [String]?
        var People: [PersonDTO]?
        var Studios: [NameDTO]?
        var OfficialRating: String?
        var CommunityRating: Double?
        var RunTimeTicks: Int64?
        var PremiereDate: String?
        var ProductionYear: Int?
        var ProviderIds: [String: String]?
        var ImageTags: [String: String]?
        var BackdropImageTags: [String]?
        var ChildCount: Int?
        var IndexNumber: Int?
        var ParentIndexNumber: Int?
        var SeriesId: String?
        var SeriesName: String?
        var SeriesPrimaryImageTag: String?
        var ParentBackdropItemId: String?
        var ParentBackdropImageTags: [String]?
        var UserData: UserDataFull?
        var Status: String?
        enum CodingKeys: String, CodingKey {
            case Id, Name, kind = "Type", Overview, Taglines, Genres, People, Studios, OfficialRating, CommunityRating, RunTimeTicks
            case PremiereDate, ProductionYear, ProviderIds, ImageTags, BackdropImageTags, ChildCount, IndexNumber, ParentIndexNumber
            case SeriesId, SeriesName, SeriesPrimaryImageTag, ParentBackdropItemId, ParentBackdropImageTags, UserData, Status
        }
    }

    struct NameDTO: Decodable { var Name: String? }
    struct DetailList: Decodable { var Items: [DetailDTO] }
    struct UserDataFull: Decodable { var PlaybackPositionTicks: Int64?; var LastPlayedDate: String? }

    static let detailFields = "Overview,Genres,People,Studios,Taglines,ProviderIds,PremiereDate,ChildCount,OfficialRating,CommunityRating,RunTimeTicks"

    static func ids(_ p: [String: String]?) -> ExternalIDs {
        let p = p ?? [:]
        return ExternalIDs(tmdb: (p["Tmdb"] ?? p["tmdb"]).flatMap(Int.init), imdb: p["Imdb"] ?? p["imdb"], tvdb: (p["Tvdb"] ?? p["tvdb"]).flatMap(Int.init))
    }

    /// The server's item as Marquee's title page: what TMDB would have given, from the server's own fields.
    func mediaDetail(_ dto: DetailDTO, seasons: [DetailDTO]) -> MediaDetail? {
        let type: MediaType
        switch dto.kind {
        case "Movie": type = .movie
        case "Series": type = .show
        default: return nil
        }
        let ids = Self.ids(dto.ProviderIds)
        let item = MediaItem(
            type: type, ids: ids, title: dto.Name ?? "", overview: dto.Overview,
            posterPath: dto.ImageTags?["Primary"].map { imageURL(dto.Id, kind: "Primary", tag: $0, width: 500).absoluteString },
            backdropPath: dto.BackdropImageTags?.first.map { imageURL(dto.Id, kind: "Backdrop", tag: $0, width: 1280).absoluteString },
            logoPath: dto.ImageTags?["Logo"].map { imageURL(dto.Id, kind: "Logo", tag: $0, width: 800).absoluteString },
            releaseDate: dto.PremiereDate.flatMap(FlowDate.parse) ?? dto.ProductionYear.flatMap { FlowDate.parse("\($0)-07-01") },
            runtimeMinutes: dto.RunTimeTicks.map { Int(Double($0) / Self.ticksPerSecond / 60) },
            genres: (dto.Genres ?? []).map { Genre(id: StableID.number("genre:\($0)"), name: $0) },
            voteAverage: dto.CommunityRating,
            certification: dto.OfficialRating,
            status: dto.Status
        )
        var cast: [CastMember] = []
        var crew: [CastMember] = []
        for (index, person) in (dto.People ?? []).enumerated() {
            guard let name = person.Name?.nonEmptyName else { continue }
            let picture = person.PrimaryImageTag.flatMap { tag in person.Id.map { imageURL($0, kind: "Primary", tag: tag, width: 300).absoluteString } }
            let member = CastMember(id: StableID.number("person:\(person.Id ?? name)"), name: name,
                                    role: person.kind == "Actor" || person.kind == "GuestStar" ? (person.Role ?? "") : (person.kind ?? person.Role ?? ""),
                                    profilePath: picture, order: index)
            if person.kind == "Actor" { cast.append(member) } else if person.kind == "Director" || person.kind == "Writer" { crew.append(member) }
        }
        let seasonList = seasons.compactMap { s -> Season? in
            guard let number = s.IndexNumber else { return nil }
            return Season(number: number, name: s.Name ?? "Season \(number)", overview: s.Overview,
                          posterPath: s.ImageTags?["Primary"].map { imageURL(s.Id, kind: "Primary", tag: $0, width: 400).absoluteString },
                          episodeCount: s.ChildCount ?? 0, airDate: s.PremiereDate.flatMap(FlowDate.parse))
        }
        return MediaDetail(item: item, tagline: dto.Taglines?.first, cast: cast, crew: crew, seasons: seasonList,
                           networks: type == .show ? (dto.Studios ?? []).compactMap(\.Name) : [],
                           numberOfSeasons: type == .show ? seasonList.filter { $0.number > 0 }.count : nil,
                           productionCompanies: type == .movie ? (dto.Studios ?? []).compactMap(\.Name) : nil)
    }

    func episode(_ dto: DetailDTO, show: MediaItem) -> Episode? {
        guard let number = dto.IndexNumber, let season = dto.ParentIndexNumber else { return nil }
        return Episode(showTMDB: show.ids.tmdb ?? 0, season: season, number: number, title: dto.Name ?? "Episode \(number)", overview: dto.Overview,
                       stillPath: dto.ImageTags?["Primary"].map { imageURL(dto.Id, kind: "Primary", tag: $0, width: 640).absoluteString },
                       airDate: dto.PremiereDate.flatMap(FlowDate.parse), runtimeMinutes: dto.RunTimeTicks.map { Int(Double($0) / Self.ticksPerSecond / 60) },
                       voteAverage: dto.CommunityRating, ids: Self.ids(dto.ProviderIds))
    }

    public func detail(for item: MediaItem) async throws -> MediaDetail? {
        guard let found = try await findItem(for: item) else { return nil }
        let full = try await http.json(DetailDTO.self, request(.get, "Users/\(userID)/Items/\(found.Id)", query: ["Fields": Self.detailFields]))
        var seasons: [DetailDTO] = []
        if full.kind == "Series" {
            seasons = (try? await http.json(DetailList.self, request(.get, "Shows/\(found.Id)/Seasons", query: ["UserId": userID, "Fields": "Overview,ChildCount,PremiereDate"])).Items) ?? []
        }
        return mediaDetail(full, seasons: seasons)
    }

    public func episodes(for item: MediaItem, season: Int) async throws -> [Episode] {
        guard let found = try await findItem(for: item) else { return [] }
        let r = try await http.json(DetailList.self, request(.get, "Shows/\(found.Id)/Episodes", query: [
            "UserId": userID, "Season": String(season), "Fields": "Overview,PremiereDate,ProviderIds",
        ]))
        return r.Items.compactMap { episode($0, show: item) }.filter { $0.season == season }
    }

    /// Episodes in a list arrive without their show's ids; one request fetches every show they belong to.
    func progress(_ items: [DetailDTO], nextUp: Bool) async throws -> [ServerProgress] {
        let showIDs = Array(Set(items.compactMap { $0.kind == "Episode" ? $0.SeriesId : nil }))
        var shows: [String: MediaServerItem] = [:]
        if !showIDs.isEmpty {
            let r = try await http.json(ItemsResponse.self, request(.get, "Users/\(userID)/Items", query: [
                "Ids": showIDs.joined(separator: ","), "Fields": Self.listFields,
            ]))
            for dto in r.Items { if let item = serverItem(dto) { shows[dto.Id] = item } }
        }
        return items.compactMap { dto in
            let position = Double(dto.UserData?.PlaybackPositionTicks ?? 0) / Self.ticksPerSecond
            let duration = dto.RunTimeTicks.map { Double($0) / Self.ticksPerSecond }
            if dto.kind == "Episode" {
                guard let showID = dto.SeriesId, let show = shows[showID], let s = dto.ParentIndexNumber, let e = dto.IndexNumber else { return nil }
                return ServerProgress(title: show, episode: EpisodeRef(season: s, episode: e), episodeTitle: dto.Name, positionSeconds: position,
                                      durationSeconds: duration, lastPlayed: dto.UserData?.LastPlayedDate.flatMap(FlowDate.parse), isNextUp: nextUp)
            }
            let listDTO = ItemDTO(Id: dto.Id, Name: dto.Name, kind: dto.kind, ProductionYear: dto.ProductionYear, ProviderIds: dto.ProviderIds,
                                  ImageTags: dto.ImageTags, BackdropImageTags: dto.BackdropImageTags, Overview: dto.Overview)
            guard let movie = serverItem(listDTO) else { return nil }
            return ServerProgress(title: movie, positionSeconds: position, durationSeconds: duration,
                                  lastPlayed: dto.UserData?.LastPlayedDate.flatMap(FlowDate.parse), isNextUp: nextUp)
        }
    }

    public func inProgress(limit: Int) async throws -> [ServerProgress] {
        let r = try await http.json(DetailList.self, request(.get, "Users/\(userID)/Items/Resume", query: [
            "Limit": String(limit), "MediaTypes": "Video", "Fields": "ProviderIds,ProductionYear,Overview", "IncludeItemTypes": "Movie,Episode",
        ]))
        return try await progress(r.Items, nextUp: false)
    }

    public func nextUp(limit: Int) async throws -> [ServerProgress] {
        let r = try await http.json(DetailList.self, request(.get, "Shows/NextUp", query: [
            "UserId": userID, "Limit": String(limit), "Fields": "ProviderIds,Overview",
        ]))
        return try await progress(r.Items, nextUp: true)
    }
}

// MARK: Plex

extension PlexClient {
    struct TagDTO: Decodable { var tag: String?; var role: String?; var thumb: String?; var id: Int? }

    struct PlexDetailContainer: Decodable { var MediaContainer: Container; struct Container: Decodable { var Metadata: [PlexDetail]? } }

    struct PlexDetail: Decodable {
        var ratingKey: String
        var type: String?
        var title: String?
        var summary: String?
        var tagline: String?
        var year: Int?
        var thumb: String?
        var art: String?
        var contentRating: String?
        var audienceRating: Double?
        var rating: Double?
        var duration: Double?
        var originallyAvailableAt: String?
        var studio: String?
        var index: Int?
        var parentIndex: Int?
        var leafCount: Int?
        var viewOffset: Double?
        var lastViewedAt: Double?
        var grandparentRatingKey: String?
        var Genre: [TagDTO]?
        var Role: [TagDTO]?
        var Director: [TagDTO]?
        var Guid: [Metadata.G]?
    }

    func getDetail(_ path: String, query: [String: String?] = [:]) async throws -> [PlexDetail] {
        let items = query.compactMap { k, v in v.map { URLQueryItem(name: k, value: $0) } }
        let r = HTTPRequest(.get, url: config.baseURL.appendingPathComponent(path), query: items, headers: Self.plexHeaders(clientIdentifier: clientIdentifier, token: token))
        return try await http.json(PlexDetailContainer.self, r).MediaContainer.Metadata ?? []
    }

    func ids(_ guids: [Metadata.G]?) -> ExternalIDs {
        ids(Metadata(ratingKey: "", Guid: guids))
    }

    func mediaDetail(_ m: PlexDetail, seasons: [PlexDetail]) -> MediaDetail? {
        let type: MediaType
        switch m.type {
        case "movie": type = .movie
        case "show": type = .show
        default: return nil
        }
        let item = MediaItem(
            type: type, ids: ids(m.Guid), title: m.title ?? "", overview: m.summary,
            posterPath: imageURL(m.thumb, width: 500, height: 750)?.absoluteString,
            backdropPath: imageURL(m.art, width: 1280, height: 720)?.absoluteString,
            releaseDate: m.originallyAvailableAt.flatMap(FlowDate.parse) ?? m.year.flatMap { FlowDate.parse("\($0)-07-01") },
            runtimeMinutes: m.duration.map { Int($0 / 60_000) },
            genres: (m.Genre ?? []).compactMap { $0.tag }.map { Genre(id: StableID.number("genre:\($0)"), name: $0) },
            voteAverage: m.audienceRating ?? m.rating,
            certification: m.contentRating
        )
        let cast = (m.Role ?? []).enumerated().compactMap { index, r -> CastMember? in
            guard let name = r.tag?.nonEmptyName else { return nil }
            return CastMember(id: r.id ?? StableID.number("person:\(name)"), name: name, role: r.role ?? "", profilePath: r.thumb, order: index)
        }
        let crew = (m.Director ?? []).compactMap { d -> CastMember? in
            guard let name = d.tag?.nonEmptyName else { return nil }
            return CastMember(id: d.id ?? StableID.number("person:\(name)"), name: name, role: "Director", profilePath: d.thumb)
        }
        let seasonList = seasons.compactMap { s -> Season? in
            guard let number = s.index else { return nil }
            return Season(number: number, name: s.title ?? "Season \(number)", overview: s.summary,
                          posterPath: imageURL(s.thumb, width: 400, height: 600)?.absoluteString, episodeCount: s.leafCount ?? 0)
        }
        return MediaDetail(item: item, tagline: m.tagline, cast: cast, crew: crew, seasons: seasonList,
                           networks: type == .show ? [m.studio].compactMap { $0 } : [],
                           numberOfSeasons: type == .show ? seasonList.filter { $0.number > 0 }.count : nil,
                           productionCompanies: type == .movie ? [m.studio].compactMap { $0 } : nil)
    }

    /// The library item for a title: by TMDB id when known, else by name.
    func ratingKey(for item: MediaItem) async throws -> String? {
        let type = item.type == .movie ? "1" : "2"
        var candidates: [Metadata] = []
        if let tmdb = item.ids.tmdb {
            candidates = (try? await get("library/all", query: ["guid": "tmdb://\(tmdb)", "type": type, "includeGuids": "1"]))?.Metadata ?? []
        }
        if candidates.isEmpty {
            let c = try await get("library/search", query: ["query": item.title, "searchTypes": item.type == .movie ? "movies" : "tv", "includeGuids": "1"])
            candidates = (c.Metadata ?? []).filter { $0.type == (item.type == .movie ? "movie" : "show") }
        }
        return ServerMatching.best(candidates.compactMap(serverItem), for: item)?.itemID
    }

    public func detail(for item: MediaItem) async throws -> MediaDetail? {
        guard let key = try await ratingKey(for: item), let full = try await getDetail("library/metadata/\(key)", query: ["includeGuids": "1"]).first else { return nil }
        let seasons = full.type == "show" ? ((try? await getDetail("library/metadata/\(key)/children")) ?? []) : []
        return mediaDetail(full, seasons: seasons)
    }

    public func episodes(for item: MediaItem, season: Int) async throws -> [Episode] {
        guard let key = try await ratingKey(for: item) else { return [] }
        return try await getDetail("library/metadata/\(key)/allLeaves").compactMap { e -> Episode? in
            guard let number = e.index, let s = e.parentIndex, s == season else { return nil }
            return Episode(showTMDB: item.ids.tmdb ?? 0, season: s, number: number, title: e.title ?? "Episode \(number)", overview: e.summary,
                           stillPath: imageURL(e.thumb, width: 640, height: 360)?.absoluteString,
                           airDate: e.originallyAvailableAt.flatMap(FlowDate.parse), runtimeMinutes: e.duration.map { Int($0 / 60_000) })
        }
    }

    /// Plex's On Deck holds both: episodes partly watched, and the next one of a show in progress.
    func onDeck(limit: Int) async throws -> [ServerProgress] {
        let deck = try await getDetail("library/onDeck", query: ["X-Plex-Container-Start": "0", "X-Plex-Container-Size": String(limit)])
        var shows: [String: MediaServerItem] = [:]
        for key in Set(deck.compactMap(\.grandparentRatingKey)) {
            if let show = try? await get("library/metadata/\(key)", query: ["includeGuids": "1"]).Metadata?.first.flatMap(serverItem) { shows[key] = show }
        }
        return deck.compactMap { m in
            let last = m.lastViewedAt.map { Date(timeIntervalSince1970: $0) }
            if m.type == "episode" {
                guard let showKey = m.grandparentRatingKey, let show = shows[showKey], let s = m.parentIndex, let e = m.index else { return nil }
                return ServerProgress(title: show, episode: EpisodeRef(season: s, episode: e), episodeTitle: m.title, positionSeconds: (m.viewOffset ?? 0) / 1000,
                                      durationSeconds: m.duration.map { $0 / 1000 }, lastPlayed: last, isNextUp: (m.viewOffset ?? 0) <= 0)
            }
            guard let movie = serverItem(Metadata(ratingKey: m.ratingKey, title: m.title, type: m.type, year: m.year, summary: m.summary, thumb: m.thumb, art: m.art, Guid: m.Guid)) else { return nil }
            return ServerProgress(title: movie, positionSeconds: (m.viewOffset ?? 0) / 1000, durationSeconds: m.duration.map { $0 / 1000 }, lastPlayed: last)
        }
    }

    public func inProgress(limit: Int) async throws -> [ServerProgress] { try await onDeck(limit: limit * 2).filter { !$0.isNextUp } }
    public func nextUp(limit: Int) async throws -> [ServerProgress] { try await onDeck(limit: limit * 2).filter(\.isNextUp) }
}
