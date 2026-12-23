import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Trakt API v2: sign-in (PKCE, or a device code on Apple TV), sync, scrobbling, lists, catalogue and ratings.
public actor TraktClient: TrackingService, ListService {
    public nonisolated let kind: TrackerKind = .trakt
    public nonisolated let destination: ListDestination = .trakt

    public nonisolated let clientID: String
    /// Nil for apps Trakt registered after it dropped client secrets. Sent only when there is one.
    private let clientSecret: String?
    private var token: OAuthToken?
    /// Refresh tokens are single use, so overlapping requests must share one refresh rather than race to spend it.
    private var refreshTask: Task<OAuthToken, Error>?
    private let http: HTTPClient
    private let onTokenChange: @Sendable (OAuthToken?) -> Void
    /// Asked just before a refresh with the token about to be spent. Flow Sync answers with a newer token another
    /// device already got (a refresh token works once), and the refresh is skipped.
    private let tokenBeforeRefresh: (@Sendable (OAuthToken) async -> OAuthToken?)?
    private let base = "https://api.trakt.tv"

    public init(clientID: String, clientSecret: String? = nil, token: OAuthToken?, http: HTTPClient = HTTPClient(), onTokenChange: @escaping @Sendable (OAuthToken?) -> Void = { _ in }, tokenBeforeRefresh: (@Sendable (OAuthToken) async -> OAuthToken?)? = nil) {
        self.tokenBeforeRefresh = tokenBeforeRefresh
        self.clientID = clientID
        self.clientSecret = TraktOAuth.normalized(secret: clientSecret)
        self.token = token
        self.http = http
        self.onTokenChange = onTokenChange
    }

    public var isSignedIn: Bool { token != nil }

    // MARK: Requests

    private func headers(authenticated: Bool) async throws -> [String: String] {
        guard !clientID.isEmpty else { throw FlowError.missingCredential("Trakt client ID") }
        var h = ["trakt-api-version": "2", "trakt-api-key": clientID, "Content-Type": "application/json"]
        if authenticated {
            guard var current = token else { throw FlowError.unauthorized }
            if current.isExpired, current.refreshToken != nil {
                current = try await refresh(current)
            }
            h["Authorization"] = "Bearer \(current.accessToken)"
        }
        return h
    }

    private func request(_ method: HTTPMethod = .get, _ path: String, query: [String: String?] = [:], auth: Bool = true) async throws -> HTTPRequest {
        try HTTPRequest(method, base + path, query: query, headers: try await headers(authenticated: auth))
    }

    private func get<T: Decodable & Sendable>(_ type: T.Type, _ path: String, query: [String: String?] = [:], auth: Bool = true) async throws -> T {
        try await http.json(T.self, request(.get, path, query: query, auth: auth))
    }

    private func post<B: Encodable>(_ path: String, body: B) async throws {
        var r = try await request(.post, path)
        try r.setJSONBody(body)
        try await http.send(r)
    }

    // MARK: Sign-in

    /// The page to open for PKCE sign-in. Keep the `PKCE` and `state` for `signIn(callback:...)`.
    public nonisolated func authorizeURL(pkce: PKCE, state: String) -> URL {
        TraktOAuth.authorizeURL(clientID: clientID, pkce: pkce, state: state)
    }

    /// Finishes PKCE sign-in: checks the callback's `state`, then trades the code for tokens. The verifier
    /// is what proves this app made the request, so no client secret is needed.
    public func signIn(callback: URL, expectedState: String, pkce: PKCE) async throws -> OAuthToken {
        guard !clientID.isEmpty else { throw FlowError.missingCredential("Trakt client ID") }
        let code = try TraktOAuth.authorizationCode(from: callback, expectedState: expectedState)
        var r = try HTTPRequest(.post, base + "/oauth/token", headers: ["Content-Type": "application/json"])
        // The verifier is the proof here. A secret left over from an older Trakt app would make a
        // PKCE-only app answer invalid_client, so none is sent.
        try r.setJSONBody(TraktOAuth.CodeExchangeBody(code: code, client_id: clientID, client_secret: nil, code_verifier: pkce.verifier))
        let t: OAuthToken
        do {
            let (data, _) = try await http.data(r)
            t = try Self.decodeToken(data, redirectURI: TraktOAuth.redirectURI)
        } catch FlowError.unauthorized, FlowError.http(status: 400, _) {
            // Nearly always a Redirect URI that doesn't match what the Trakt app lists.
            throw FlowError.unsupported("Trakt didn't accept the sign-in. Check the Client ID, and that the app's Redirect URI in Trakt is exactly \(TraktOAuth.redirectURI).")
        }
        token = t
        onTokenChange(t)
        return t
    }

    // MARK: Device sign-in (Apple TV, which has no web sign-in sheet)

    public func startDeviceAuth() async throws -> DeviceCode {
        struct Body: Encodable, Sendable { var client_id: String }
        struct Response: Decodable, Sendable { var device_code: String; var user_code: String; var verification_url: String; var expires_in: Double; var interval: Double }
        var r = try HTTPRequest(.post, base + "/oauth/device/code", headers: ["Content-Type": "application/json"])
        try r.setJSONBody(Body(client_id: clientID))
        let response: Response
        do {
            response = try await http.json(Response.self, r)
        } catch FlowError.unauthorized {
            // Nobody is signed in yet: a refusal here is about the app, not a session. Without a client secret
            // it is the code sign-in itself that Trakt turns away; with one, the client ID is the likelier fault.
            if clientSecret == nil { throw FlowError.unsupported(TraktOAuth.deviceSignInRefused) }
            throw FlowError.unsupported("Trakt didn't accept this app's client ID. Check the Trakt Client ID in Settings → Account → API Keys.")
        }
        return DeviceCode(deviceCode: response.device_code, userCode: response.user_code, verificationURL: URL(string: response.verification_url) ?? URL(string: "https://trakt.tv/activate")!, expiresIn: response.expires_in, interval: response.interval)
    }

    /// Polls until the user approves the code. Throws `FlowError.timedOut` when the code expires.
    public func pollDeviceToken(_ code: DeviceCode) async throws -> OAuthToken {
        let deadline = Date().addingTimeInterval(code.expiresIn)
        var interval = max(code.interval, 1)
        var wait = CodeWait(interval: interval)
        while Date() < deadline {
            try Task.checkCancellation()
            var r = try HTTPRequest(.post, base + "/oauth/device/token", headers: ["Content-Type": "application/json"])
            try r.setJSONBody(TraktOAuth.DeviceTokenBody(code: code.deviceCode, client_id: clientID, client_secret: clientSecret))
            let answer: (Data, HTTPURLResponse)
            do {
                answer = try await http.data(r, acceptStatus: 200..<600)
                wait.answered()
            } catch {
                try wait.failed(error)
                try await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                continue
            }
            let (data, response) = answer
            switch response.statusCode {
            case 200:
                let t = try Self.decodeToken(data)
                token = t
                onTokenChange(t)
                return t
            case 400: break // pending
            case 429: interval += 1
            // Trakt turns the code step away when the app has no client secret to prove itself with.
            case 401, 403: throw FlowError.unsupported(TraktOAuth.deviceSignInRefused)
            case 404, 409, 410, 418: throw FlowError.unauthorized
            default: throw FlowError.http(status: response.statusCode, body: nil)
            }
            try await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
        }
        throw FlowError.timedOut
    }

    private func refresh(_ current: OAuthToken) async throws -> OAuthToken {
        if let refreshTask { return try await refreshTask.value }
        let task = Task { try await self.performRefresh(current) }
        refreshTask = task
        defer { refreshTask = nil }
        return try await task.value
    }

    /// No client secret is needed when the app has none: the refresh token itself is the proof.
    private func performRefresh(_ current: OAuthToken) async throws -> OAuthToken {
        if let newer = await tokenBeforeRefresh?(current), newer != current, !newer.isExpired {
            token = newer
            onTokenChange(newer)
            return newer
        }
        let redirect = TraktOAuth.refreshRedirectURI(for: current, hasSecret: clientSecret != nil)
        var r = try HTTPRequest(.post, base + "/oauth/token", headers: ["Content-Type": "application/json"])
        try r.setJSONBody(TraktOAuth.RefreshBody(refresh_token: current.refreshToken ?? "", client_id: clientID, client_secret: clientSecret, redirect_uri: redirect))
        let (data, _) = try await http.data(r)
        let t = try Self.decodeToken(data, redirectURI: redirect)
        token = t
        onTokenChange(t)
        return t
    }

    static func decodeToken(_ data: Data, redirectURI: String? = nil) throws -> OAuthToken {
        struct Response: Decodable { var access_token: String; var refresh_token: String?; var expires_in: Double?; var created_at: Double? }
        let r = try JSONDecoder().decode(Response.self, from: data)
        let created = r.created_at.map { Date(timeIntervalSince1970: $0) } ?? Date()
        return OAuthToken(accessToken: r.access_token, refreshToken: r.refresh_token, expiresAt: r.expires_in.map { created.addingTimeInterval($0) }, redirectURI: redirectURI)
    }

    public func signOut() async {
        if let token {
            if var r = try? HTTPRequest(.post, base + "/oauth/revoke", headers: ["Content-Type": "application/json"]) {
                try? r.setJSONBody(TraktOAuth.RevokeBody(token: token.accessToken, client_id: clientID, client_secret: clientSecret))
                _ = try? await http.data(r)
            }
        }
        token = nil
        onTokenChange(nil)
    }

    // MARK: DTOs

    struct IDs: Codable, Hashable, Sendable {
        var trakt: Int?
        var slug: String?
        var imdb: String?
        var tmdb: Int?
        var tvdb: Int?

        var external: ExternalIDs { ExternalIDs(tmdb: tmdb, imdb: imdb, tvdb: tvdb, trakt: trakt, traktSlug: slug) }

        init(_ ids: ExternalIDs) {
            trakt = ids.trakt
            imdb = ids.imdb
            tmdb = ids.tmdb
            tvdb = ids.tvdb
        }
    }

    struct Media: Codable, Sendable { var title: String?; var year: Int?; var ids: IDs }
    struct EpisodeDTO: Codable, Sendable {
        var season: Int
        var number: Int
        var title: String?
        var overview: String?
        var first_aired: Date?
        var runtime: Int?
        var ids: IDs?
    }

    struct PlaybackDTO: Decodable, Sendable {
        var id: Int
        var progress: Double
        var paused_at: Date?
        var type: String
        var movie: Media?
        var show: Media?
        var episode: EpisodeDTO?
    }

    struct HistoryDTO: Decodable, Sendable {
        var id: Int
        var watched_at: Date
        var type: String
        var movie: Media?
        var show: Media?
        var episode: EpisodeDTO?
    }

    struct ListedDTO: Decodable, Sendable {
        var listed_at: Date?
        var type: String
        var movie: Media?
        var show: Media?
    }

    static func key(type: String, movie: Media?, show: Media?) -> MediaKey? {
        if type == "movie", let tmdb = movie?.ids.tmdb { return MediaKey(type: .movie, tmdbID: tmdb) }
        if let tmdb = show?.ids.tmdb { return MediaKey(type: .show, tmdbID: tmdb) }
        return nil
    }

    // MARK: TrackingService

    public func profile() async throws -> UserProfile? {
        struct Settings: Decodable, Sendable {
            struct User: Decodable, Sendable {
                var username: String
                var name: String?
                var images: Images?
                struct Images: Decodable, Sendable { struct Avatar: Decodable, Sendable { var full: String? }; var avatar: Avatar? }
            }
            var user: User
        }
        let s = try await get(Settings.self, "/users/settings")
        return UserProfile(username: s.user.username, displayName: s.user.name, avatarURL: s.user.images?.avatar?.full.flatMap(URL.init(string:)))
    }

    public func playbackProgress() async throws -> [PlaybackProgress] {
        let items = try await get([PlaybackDTO].self, "/sync/playback", query: ["limit": "100"])
        return items.compactMap { dto in
            guard let key = Self.key(type: dto.type, movie: dto.movie, show: dto.show) else { return nil }
            let episode = dto.episode.map { EpisodeRef(season: $0.season, episode: $0.number) }
            return PlaybackProgress(key: key, episode: episode, percent: dto.progress, updatedAt: dto.paused_at ?? Date(), remoteID: String(dto.id))
        }.sorted { $0.updatedAt > $1.updatedAt }
    }

    public func removePlaybackProgress(_ progress: PlaybackProgress) async throws {
        guard let id = progress.remoteID else { return }
        try await http.send(request(.delete, "/sync/playback/\(id)"))
    }

    public func history(limit: Int) async throws -> [HistoryEntry] {
        let items = try await get([HistoryDTO].self, "/sync/history", query: ["limit": String(limit)])
        return items.compactMap { dto in
            guard let key = Self.key(type: dto.type, movie: dto.movie, show: dto.show) else { return nil }
            return HistoryEntry(key: key, episode: dto.episode.map { EpisodeRef(season: $0.season, episode: $0.number) }, watchedAt: dto.watched_at, remoteID: String(dto.id))
        }
    }

    public func watchedMovies() async throws -> Set<Int> {
        struct DTO: Decodable { var movie: Media }
        return Set(try await get([DTO].self, "/sync/watched/movies").compactMap(\.movie.ids.tmdb))
    }

    public func watchedShows() async throws -> [ShowWatchState] {
        struct DTO: Decodable {
            var last_watched_at: Date?
            var show: Media
            var seasons: [S]?
            struct S: Decodable { var number: Int; var episodes: [E]; struct E: Decodable { var number: Int } }
        }
        async let dropped = droppedShows()
        let items = try await get([DTO].self, "/sync/watched/shows")
        let droppedAt = await dropped
        return items.compactMap { dto in
            guard let tmdb = dto.show.ids.tmdb else { return nil }
            let watched = Set((dto.seasons ?? []).flatMap { s in s.episodes.map { EpisodeRef(season: s.number, episode: $0.number) } })
            return ShowWatchState(key: MediaKey(type: .show, tmdbID: tmdb), watched: watched, lastWatchedAt: dto.last_watched_at,
                                  isOver: droppedAt[tmdb].map { $0 >= (dto.last_watched_at ?? .distantPast) } == true ? true : nil)
        }
    }

    /// When each show was dropped, or hidden from Trakt's own progress page. Without an answer none was: a list that can't be
    /// had must not hold up what has been watched.
    private func droppedShows() async -> [Int: Date] {
        struct DTO: Decodable { var hidden_at: Date?; var show: Media? }
        var out: [Int: Date] = [:]
        for section in ["dropped", "progress_watched"] {
            for entry in (try? await get([DTO].self, "/users/hidden/\(section)", query: ["type": "show", "limit": "1000"])) ?? [] {
                guard let id = entry.show?.ids.tmdb else { continue }
                out[id] = max(out[id] ?? .distantPast, entry.hidden_at ?? .distantFuture)
            }
        }
        return out
    }

    struct SyncBody: Encodable {
        struct MovieEntry: Encodable { var ids: IDs; var watched_at: Date? }
        struct ShowEntry: Encodable {
            var ids: IDs
            var seasons: [SeasonEntry]?
            var watched_at: Date?
        }
        struct SeasonEntry: Encodable { var number: Int; var episodes: [EpisodeEntry] }
        struct EpisodeEntry: Encodable { var number: Int; var watched_at: Date? }
        var movies: [MovieEntry] = []
        var shows: [ShowEntry] = []
    }

    static func syncBody(_ item: MediaItem, episodes: [EpisodeRef]?, at date: Date?) -> SyncBody {
        var body = SyncBody()
        let ids = IDs(item.ids)
        if item.type == .movie {
            body.movies = [.init(ids: ids, watched_at: date)]
        } else if let episodes {
            let seasons = Dictionary(grouping: episodes, by: \.season).sorted { $0.key < $1.key }.map { season, refs in
                SyncBody.SeasonEntry(number: season, episodes: refs.sorted().map { .init(number: $0.episode, watched_at: date) })
            }
            body.shows = [.init(ids: ids, seasons: seasons)]
        } else {
            body.shows = [.init(ids: ids, seasons: nil, watched_at: date)]
        }
        return body
    }

    public func markWatched(_ item: MediaItem, episodes: [EpisodeRef]?, at date: Date) async throws {
        try await post("/sync/history", body: Self.syncBody(item, episodes: episodes, at: date))
    }

    public func markUnwatched(_ item: MediaItem, episodes: [EpisodeRef]?) async throws {
        try await post("/sync/history/remove", body: Self.syncBody(item, episodes: episodes, at: nil))
    }

    public func scrobble(_ action: ScrobbleAction, request: PlaybackRequest, percent: Double) async throws {
        struct MovieBody: Encodable { var movie: Media; var progress: Double }
        struct EpisodeBody: Encodable { var show: Media; var episode: Ep; var progress: Double; struct Ep: Encodable { var season: Int; var number: Int } }
        let media = Media(title: request.item.title, year: request.item.year, ids: IDs(request.item.ids))
        let progress = min(100, max(0, percent))
        if let episode = request.episode {
            try await post("/scrobble/\(action.rawValue)", body: EpisodeBody(show: media, episode: .init(season: episode.season, number: episode.number), progress: progress))
        } else {
            try await post("/scrobble/\(action.rawValue)", body: MovieBody(movie: media, progress: progress))
        }
    }

    // MARK: ListService

    private func listEntries(_ path: String) async throws -> [ListEntry] {
        let items = try await get([ListedDTO].self, path)
        return items.compactMap { dto in
            Self.key(type: dto.type, movie: dto.movie, show: dto.show).map { ListEntry(key: $0, addedAt: dto.listed_at ?? Date()) }
        }.sorted { $0.addedAt > $1.addedAt }
    }

    private func listBody(_ item: MediaItem) -> SyncBody {
        var body = SyncBody()
        if item.type == .movie { body.movies = [.init(ids: IDs(item.ids))] } else { body.shows = [.init(ids: IDs(item.ids))] }
        return body
    }

    public func watchlist() async throws -> [ListEntry] { try await listEntries("/sync/watchlist") }

    public func setWatchlisted(_ item: MediaItem, _ listed: Bool) async throws {
        try await post(listed ? "/sync/watchlist" : "/sync/watchlist/remove", body: listBody(item))
    }

    public func favourites() async throws -> [ListEntry] { try await listEntries("/sync/favorites") }

    public func setFavourite(_ item: MediaItem, _ favourite: Bool) async throws {
        try await post(favourite ? "/sync/favorites" : "/sync/favorites/remove", body: listBody(item))
    }

    // MARK: Catalogue

    /// Items from a public or personal list as TMDb keys.
    public func listItems(user: String, slug: String) async throws -> [MediaKey] {
        let items = try await get([ListedDTO].self, "/users/\(user)/lists/\(slug)/items", auth: token != nil)
        return items.compactMap { Self.key(type: $0.type, movie: $0.movie, show: $0.show) }
    }

    public struct ListSummary: Decodable, Hashable, Sendable {
        public var name: String
        public var ids: Ids
        public var item_count: Int?
        public struct Ids: Decodable, Hashable, Sendable { public var slug: String }
    }

    public func myLists() async throws -> [ListSummary] {
        try await get([ListSummary].self, "/users/me/lists")
    }

    public func anticipated(_ type: MediaType) async throws -> [MediaKey] {
        struct DTO: Decodable { var movie: Media?; var show: Media? }
        let items = try await get([DTO].self, "/\(type.traktPath)/anticipated", query: ["limit": "40"], auth: false)
        return items.compactMap { ($0.movie ?? $0.show)?.ids.tmdb.map { MediaKey(type: type, tmdbID: $0) } }
    }

    public func recommendations(_ type: MediaType) async throws -> [MediaKey] {
        let items = try await get([Media].self, "/recommendations/\(type.traktPath)", query: ["limit": "40", "ignore_collected": "true"])
        return items.compactMap { $0.ids.tmdb.map { MediaKey(type: type, tmdbID: $0) } }
    }

    /// Community rating as a percentage.
    public func rating(_ type: MediaType, id: String) async throws -> Int? {
        struct DTO: Decodable { var rating: Double? }
        return try await get(DTO.self, "/\(type.traktPath)/\(id)/ratings", auth: false).rating.map { Int(($0 * 10).rounded()) }
    }

    /// The most-liked comments, which are mostly reviews. Public, so no sign-in needed.
    public func comments(_ type: MediaType, id: String) async throws -> [Review] {
        struct DTO: Decodable {
            struct User: Decodable { var username: String? }
            struct Stats: Decodable { var rating: Double? }
            var id: Int
            var comment: String
            var spoiler: Bool?
            var created_at: String?
            var user: User?
            var user_stats: Stats?
            var user_rating: Double?
        }
        let comments = try await get([DTO].self, "/\(type.traktPath)/\(id)/comments/likes", query: ["limit": "10"], auth: false)
        return comments.compactMap { c in
            let text = ReviewText.clean(c.comment)
            guard !text.isEmpty else { return nil }
            return Review(id: "trakt:\(c.id)", source: .trakt, author: c.user?.username ?? "Anonymous", text: text,
                          rating: (c.user_stats?.rating ?? c.user_rating).map { Int($0.rounded()) }, date: c.created_at.flatMap(FlowDate.parse), spoiler: c.spoiler ?? false)
        }
    }

    public func episodes(showID: String, showTMDB: Int) async throws -> [Episode] {
        struct SeasonDTO: Decodable { var number: Int; var episodes: [EpisodeDTO]? }
        let seasons = try await get([SeasonDTO].self, "/shows/\(showID)/seasons", query: ["extended": "episodes,full"], auth: false)
        return seasons.flatMap { s in
            (s.episodes ?? []).map {
                Episode(showTMDB: showTMDB, season: $0.season, number: $0.number, title: $0.title ?? "Episode \($0.number)", overview: $0.overview, airDate: $0.first_aired, runtimeMinutes: $0.runtime, ids: $0.ids?.external ?? ExternalIDs())
            }
        }
    }
}

extension TraktClient: RatingService {
    public func rate(_ item: MediaItem, rating: Int?) async throws {
        struct Entry: Encodable { var ids: IDs; var rating: Int? }
        struct Body: Encodable { var movies: [Entry]?; var shows: [Entry]? }
        let entry = Entry(ids: IDs(item.ids), rating: rating.map { min(10, max(1, $0)) })
        let body = item.type == .movie ? Body(movies: [entry]) : Body(shows: [entry])
        try await post(rating == nil ? "/sync/ratings/remove" : "/sync/ratings", body: body)
    }
}
