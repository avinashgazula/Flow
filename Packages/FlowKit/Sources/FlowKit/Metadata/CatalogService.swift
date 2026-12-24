import Foundation

/// High-level catalogue used by the UI: shelves, hydration of tracker keys, details and ratings,
/// with caching and the "unreleased titles" / "only my server's content" filters applied.
public actor CatalogService {
    public nonisolated let tmdb: TMDBClient
    let cache: ResponseCache
    let releaseFilter: ReleaseFilter
    var mdblist: MDBListClient?
    var trakt: TraktClient?

    public init(tmdb: TMDBClient, cache: ResponseCache, mdblist: MDBListClient? = nil, trakt: TraktClient? = nil) {
        self.tmdb = tmdb
        self.cache = cache
        self.mdblist = mdblist
        self.trakt = trakt
        let client = tmdb
        // Kept between launches: Home waits for these dates before it shows a recent film.
        releaseFilter = ReleaseFilter { id in
            try await cache.cached("releases:\(id)", maxAge: 86400) { try await client.releaseDates(movieID: id) }
        }
    }

    public func update(mdblist: MDBListClient?, trakt: TraktClient?) {
        self.mdblist = mdblist
        self.trakt = trakt
    }

    /// Filters that depend on settings and live state.
    public struct Filters: Sendable {
        public var showUnreleased: Bool
        public var onlyServerContent: Bool
        public var serverIndex: MediaServerIndex?

        public init(showUnreleased: Bool, onlyServerContent: Bool, serverIndex: MediaServerIndex?) {
            self.showUnreleased = showUnreleased
            self.onlyServerContent = onlyServerContent
            self.serverIndex = serverIndex
        }
    }

    public func apply(_ filters: Filters, to items: [MediaItem], exemptFromRelease: Bool) async -> [MediaItem] {
        var list = items
        if filters.onlyServerContent, let index = filters.serverIndex {
            var kept: [MediaItem] = []
            for item in list where await index.contains(item) { kept.append(item) }
            list = kept
        }
        if !filters.showUnreleased && !exemptFromRelease {
            list = await releaseFilter.filter(list)
        }
        return list
    }

    // MARK: Lists

    let listMaxAge: TimeInterval = 60 * 30
    let detailMaxAge: TimeInterval = 60 * 60 * 12

    /// Cache-key suffix for everything the client's settings change in a response (region picks certifications,
    /// availability and regional lists; adult content changes search), so a switch isn't answered from the old copy.
    var lang: String { "\(tmdb.language)|\(tmdb.region)\(tmdb.includeAdult ? "|adult" : "")" }

    public func trending(_ type: MediaType, page: Int = 1) async throws -> Page<MediaItem> {
        let client = tmdb
        let items = try await cache.cached("trending:\(type.rawValue):\(page):\(lang)", maxAge: listMaxAge) {
            let p = try await client.trending(type, page: page)
            return CachedPage(items: p.items, page: p.page, totalPages: p.totalPages)
        }
        return Page(items: items.items, page: items.page, totalPages: items.totalPages)
    }

    public func list(_ list: TMDBList, type: MediaType, page: Int = 1) async throws -> Page<MediaItem> {
        let client = tmdb
        let items = try await cache.cached("list:\(list.rawValue):\(type.rawValue):\(page):\(lang)", maxAge: listMaxAge) {
            let p = try await client.list(list, type: type, page: page)
            return CachedPage(items: p.items, page: p.page, totalPages: p.totalPages)
        }
        return Page(items: items.items, page: items.page, totalPages: items.totalPages)
    }

    public func discover(_ query: DiscoverQuery, page: Int = 1) async throws -> Page<MediaItem> {
        let client = tmdb
        let key = "discover:\((try? SettingsCodec.encode(query)).map { String(decoding: $0, as: UTF8.self) } ?? ""):\(page):\(lang)"
        let items = try await cache.cached(key, maxAge: listMaxAge) {
            let p = try await client.discover(query, page: page)
            return CachedPage(items: p.items, page: p.page, totalPages: p.totalPages)
        }
        return Page(items: items.items, page: items.page, totalPages: items.totalPages)
    }

    /// The featured streaming services for the viewer's region, with logos. Falls back to names alone offline.
    public func streamingServices() async -> [StreamingService] {
        let client = tmdb
        let available = (try? await cache.cached("providers:movie:\(client.region):\(lang)", maxAge: detailMaxAge * 2) {
            try await client.watchProviders(.movie)
        }) ?? []
        return StreamingServices.resolve(available: available)
    }

    struct CachedPage: Codable, Sendable { var items: [MediaItem]; var page: Int; var totalPages: Int }

    // MARK: Hydration

    public func item(_ key: MediaKey) async throws -> MediaItem {
        let client = tmdb
        return try await cache.cached("item:\(key):\(lang)", maxAge: detailMaxAge) {
            try await client.item(key.type, id: key.tmdbID)
        }
    }

    /// Resolves tracker keys to displayable items with bounded concurrency, preserving order and skipping failures.
    public func items(_ keys: [MediaKey], limit: Int = 60) async -> [MediaItem] {
        let wanted = Array(keys.prefix(limit))
        guard !wanted.isEmpty else { return [] }
        let maxConcurrency = 10
        let results = await withTaskGroup(of: (Int, MediaItem?).self) { group in
            var nextIndex = 0
            for _ in 0..<min(maxConcurrency, wanted.count) {
                let idx = nextIndex
                nextIndex += 1
                group.addTask { (idx, try? await self.item(wanted[idx])) }
            }
            var out = [MediaItem?](repeating: nil, count: wanted.count)
            for await (i, item) in group {
                out[i] = item
                if nextIndex < wanted.count {
                    let idx = nextIndex
                    nextIndex += 1
                    group.addTask { (idx, try? await self.item(wanted[idx])) }
                }
            }
            return out
        }
        return results.compactMap { $0 }
    }

    public func watchProviders(_ type: MediaType) async throws -> [WatchProvider] {
        let client = tmdb
        return try await cache.cached("providers:\(type.rawValue):\(client.region):\(lang)", maxAge: detailMaxAge * 2) {
            try await client.watchProviders(type)
        }
    }

    public func season(showID: Int, season: Int) async throws -> [Episode] {
        let client = tmdb
        return try await cache.cached("season:\(showID):\(season):\(lang)", maxAge: detailMaxAge) {
            try await client.season(showID: showID, season: season)
        }
    }

    public func externalIDs(_ type: MediaType, id: Int) async throws -> ExternalIDs {
        let client = tmdb
        return try await cache.cached("externalIDs:\(type.rawValue):\(id)", maxAge: detailMaxAge * 2) {
            try await client.externalIDs(type, id: id)
        }
    }

    public func episodeCredits(showID: Int, season: Int, episode: Int) async throws -> [CastMember] {
        let client = tmdb
        return try await cache.cached("episode-credits:\(showID):\(season):\(episode):\(lang)", maxAge: detailMaxAge) {
            try await client.episodeCredits(showID: showID, season: season, episode: episode)
        }
    }

    public func details(_ type: MediaType, id: Int) async throws -> MediaDetail {
        let client = tmdb
        let detail = try await cache.cached("detail:\(type.rawValue):\(id):\(lang)", maxAge: detailMaxAge) {
            try await client.details(type, id: id)
        }
        if let logo = detail.item.logoPath, !logo.isEmpty {
            let logoKey = "logo:\(type.rawValue):\(id):\(lang)"
            if await cache.value(logoKey, maxAge: detailMaxAge * 4, as: String.self) == nil {
                await cache.set(logo, for: logoKey)
            }
        }
        return detail
    }

    /// TMDb reviews plus Trakt's most-liked comments, fetched concurrently; either source failing leaves the other.
    public func reviews(for item: MediaItem) async -> [Review] {
        let client = tmdb
        let trakt = self.trakt
        let lang = self.lang
        let maxAge = detailMaxAge
        async let tmdbTask: [Review] = {
            guard let id = item.ids.tmdb else { return [] }
            return (try? await cache.cached("reviews:tmdb:\(item.type.rawValue):\(id):\(lang)", maxAge: maxAge) {
                try await client.reviews(type: item.type, id: id)
            }) ?? []
        }()
        async let traktTask: [Review] = {
            guard let trakt, let slug = item.ids.imdb ?? item.ids.traktSlug else { return [] }
            return (try? await cache.cached("reviews:trakt:\(item.type.rawValue):\(slug)", maxAge: maxAge) {
                try await trakt.comments(item.type, id: slug)
            }) ?? []
        }()
        let (tmdbReviews, traktReviews) = await (tmdbTask, traktTask)
        // Cleaned here too: reviews cached before cleaning existed still carry "&amp;" and Markdown.
        return Review.merged(tmdbReviews, traktReviews).map { review in
            var review = review
            review.text = ReviewText.clean(review.text)
            return review
        }
    }

    /// A film's release dates per country, cached: Upcoming dates digital and theatrical releases from them.
    public func releaseDates(movieID: Int) async -> [MovieRelease] {
        let client = tmdb
        return (try? await cache.cached("releases:\(movieID)", maxAge: detailMaxAge) { try await client.releaseDates(movieID: movieID) }) ?? []
    }

    public func person(_ id: Int) async throws -> Person {
        let client = tmdb
        return try await cache.cached("person:\(id):\(lang)", maxAge: detailMaxAge) { try await client.person(id) }
    }

    public func collection(_ id: Int) async throws -> MediaCollection {
        let client = tmdb
        return try await cache.cached("collection:\(id):\(lang)", maxAge: detailMaxAge) { try await client.collection(id) }
    }

    public func logo(for item: MediaItem) async -> String? {
        try? await findLogo(for: item)
    }

    /// The same, telling a title that has no logo (nil) from one that couldn't be asked about, which is worth asking again.
    public func findLogo(for item: MediaItem) async throws -> String? {
        if let logo = item.logoPath { return logo }
        guard let id = item.ids.tmdb else { return nil }
        let client = tmdb
        return try await cache.cached("logo:\(item.type.rawValue):\(id):\(lang)", maxAge: detailMaxAge * 4) {
            try await client.logoPath(item.type, id: id) ?? ""
        }.nilIfEmpty
    }

    /// MDBList ratings, filled in with TMDb's own score and Trakt's concurrently when available.
    public func ratings(for item: MediaItem) async -> Ratings {
        var ratings = Ratings(tmdb: item.voteAverage)
        guard let id = item.ids.tmdb else { return ratings }
        let mdblist = self.mdblist
        let trakt = self.trakt
        async let mdbTask: Ratings? = {
            guard let mdblist else { return nil }
            let key = "ratings:\(item.type.rawValue):\(id)"
            return try? await cache.cached(key, maxAge: 60 * 60 * 24) { try await mdblist.ratings(item.type, tmdbID: id) }
        }()
        async let traktTask: Int? = {
            guard let trakt, let slug = item.ids.imdb ?? item.ids.traktSlug else { return nil }
            return try? await trakt.rating(item.type, id: slug)
        }()
        let (mdbScore, traktScore) = await (mdbTask, traktTask)
        if let mdbScore { ratings = mdbScore.merged(with: ratings) }
        if ratings.trakt == nil, let traktScore { ratings.trakt = traktScore }
        return ratings
    }

    public func search(_ text: String) async throws -> [SearchResult] {
        try await tmdb.search(text).results
    }

    public func clearCache() async { await cache.clear() }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
