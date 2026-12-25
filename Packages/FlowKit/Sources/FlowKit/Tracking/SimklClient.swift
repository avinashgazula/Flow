import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Simkl API: sign-in (a PIN, or the OAuth 2.0 device flow for newer Simkl apps), all-items sync, watchlist ("plantowatch") and scrobbling.
public actor SimklClient: TrackingService, ListService {
    public nonisolated let kind: TrackerKind = .simkl
    public nonisolated let destination: ListDestination = .simkl

    private let clientID: String
    private var token: OAuthToken?
    private let http: HTTPClient
    private let onTokenChange: @Sendable (OAuthToken?) -> Void
    /// How long to wait between looks while a sign-in is pending. A parameter so tests needn't wait.
    private let pause: @Sendable (TimeInterval) async throws -> Void
    /// An OAuth 2.0 app's refresh token may be single use, so overlapping requests share one refresh.
    private var refreshTask: Task<OAuthToken, Error>?
    private let base = "https://api.simkl.com"
    private let version: String

    /// The library as it was last read, and where it is kept between launches.
    private var library: SimklLibrary?
    private let recall: @Sendable () -> SimklLibrary?
    private let remember: @Sendable (SimklLibrary?) -> Void
    private var hasRecalled = false
    /// The parts of one refresh all ask at once, and share one reading. Changes sent from here end what it is good for.
    private var reading: Task<SimklLibrary, Error>?
    private var readAt: Date?
    private var changes = 0
    /// When the day's allowance runs out Simkl says how long until the next. Until then nothing is asked: it would be refused.
    private var limitedUntil: Date?
    /// When a free account was last told favourites aren't for it: no need to hear that again with every sync.
    private var favouritesRefusedAt: Date?

    public init(clientID: String, token: OAuthToken?, http: HTTPClient = HTTPClient(), onTokenChange: @escaping @Sendable (OAuthToken?) -> Void = { _ in },
                pause: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) },
                version: String = "1.0", recall: @escaping @Sendable () -> SimklLibrary? = { nil }, remember: @escaping @Sendable (SimklLibrary?) -> Void = { _ in }) {
        self.clientID = clientID
        self.token = token
        self.http = http
        self.onTokenChange = onTokenChange
        self.pause = pause
        self.version = version
        self.recall = recall
        self.remember = remember
    }

    private func request(_ method: HTTPMethod = .get, _ path: String, query: [String: String?] = [:], auth: Bool = true) async throws -> HTTPRequest {
        guard !clientID.isEmpty else { throw FlowError.missingCredential("Simkl client ID") }
        var headers = ["simkl-api-key": clientID, "Content-Type": "application/json"]
        if auth {
            guard var current = token else { throw FlowError.unauthorized }
            // Only a token from an OAuth 2.0 app has an expiry; an older app's never does, so it is never refreshed.
            if current.isExpired, current.refreshToken != nil {
                current = try await refresh(current)
            }
            headers["Authorization"] = "Bearer \(current.accessToken)"
        }
        var q = query
        q["client_id"] = clientID
        // Simkl asks every app to say which one it is.
        q["app-name"] = "marquee"
        q["app-version"] = version
        return try HTTPRequest(method, base + path, query: q, headers: headers)
    }

    private func get(_ path: String, query: [String: String?] = [:], auth: Bool = true) async throws -> JSONValue {
        let request = try await request(.get, path, query: query, auth: auth)
        let (data, _) = try await limited { try await self.http.data(request) }
        if data.isEmpty || String(data: data, encoding: .utf8) == "null" { return .null }
        return try JSONDecoder().decode(JSONValue.self, from: data)
    }

    private func post<B: Encodable>(_ path: String, body: B) async throws {
        var r = try await request(.post, path)
        try r.setJSONBody(body)
        let request = r
        changed()
        defer { changed() }
        _ = try await limited { try await self.http.data(request) }
    }

    /// Something was sent: what was read before, or is being read now, may not have it.
    private func changed() {
        changes += 1
        readAt = nil
    }

    private func limited<T: Sendable>(_ ask: @Sendable () async throws -> T) async throws -> T {
        if let left = limitedUntil?.timeIntervalSinceNow, left > 0 { throw FlowError.rateLimited(retryAfter: left) }
        do {
            return try await ask()
        } catch FlowError.rateLimited(let wait) {
            // Too many in one second is over in a second, and says so with no wait or a short one.
            if let wait, wait > 5 { limitedUntil = Date().addingTimeInterval(min(wait, 86_400)) }
            throw FlowError.rateLimited(retryAfter: wait)
        }
    }

    // MARK: The library

    /// The library as Simkl has it now.
    private func current() async throws -> SimklLibrary {
        if let reading { return try await reading.value }
        if let library, let readAt, Date().timeIntervalSince(readAt) < 10 { return library }
        let task = Task { try await self.readLibrary() }
        reading = task
        defer { reading = nil }
        return try await task.value
    }

    private func readLibrary() async throws -> SimklLibrary {
        guard let access = token?.accessToken else { throw FlowError.unauthorized }
        let changesBefore = changes
        if !hasRecalled { hasRecalled = true; library = recall() }
        // Read before anything else: a change made while the rest is on its way is then newer than this, and found next time.
        let activities = try await get("/sync/activities")
        let signIn = Self.fingerprint(token?.accessToken ?? access)
        var known = library
        // Another sign-in may be another person's, or the same one renewed.
        if let kept = known, kept.signIn != signIn {
            let account = try await get("/users/settings")["account"]?["id"]?.int
            if account != nil, account == kept.account { known?.signIn = signIn } else { known = nil }
        }
        let next: SimklLibrary
        if let known, let since = SimklLibrary.time(["all"], in: known.activities) {
            next = try await update(known, since: since, to: activities)
        } else {
            next = try await readWhole(activities, signIn: signIn)
        }
        // Only once everything arrived: a part that failed is asked for again from the same moment.
        if next != library { library = next; remember(next) }
        if changes == changesBefore { readAt = Date() }
        return next
    }

    private func readWhole(_ activities: JSONValue, signIn: String) async throws -> SimklLibrary {
        var library = SimklLibrary(signIn: signIn, activities: activities)
        // One after the other, as Simkl asks for whole libraries.
        for page in try await pull("shows", statuses: ["watching", "plantowatch", "hold", "completed", "dropped"], query: Self.withEpisodes) {
            library.shows.merge(try SimklLibrary.shows(in: page)) { $1 }
        }
        for page in try await pull("movies", statuses: ["plantowatch", "completed", "dropped"]) {
            library.films.merge(try SimklLibrary.films(in: page)) { $1 }
        }
        library.places = try Self.places(in: try await get("/sync/playback"))
        return library
    }

    private func update(_ known: SimklLibrary, since: String, to activities: JSONValue) async throws -> SimklLibrary {
        var library = known
        let before = known.activities
        // An account that had activity has a time for it. Without one there is no telling what changed, or from when to ask next time.
        guard SimklLibrary.time(["all"], in: activities) != nil else { throw FlowError.decoding("Simkl activities") }
        guard SimklLibrary.moved(["all"], from: before, to: activities) else { return library }
        if SimklLibrary.listsMoved("tv_shows", from: before, to: activities) {
            let json = try await get("/sync/all-items/shows", query: Self.withEpisodes.merging(["date_from": since]) { $1 })
            library.shows.merge(try SimklLibrary.shows(in: json)) { $1 }
        }
        if SimklLibrary.listsMoved("movies", from: before, to: activities) {
            library.films.merge(try SimklLibrary.films(in: try await get("/sync/all-items/movies", query: ["date_from": since]))) { $1 }
        }
        // What was taken off the lists isn't in that answer. The numbers of what is left are, in one of their own.
        if SimklLibrary.moved(["tv_shows", "removed_from_list"], from: before, to: activities) {
            let left = try await numbersLeft("shows", "show")
            library.shows = library.shows.filter { left.contains($0.key) }
        }
        if SimklLibrary.moved(["movies", "removed_from_list"], from: before, to: activities) {
            let left = try await numbersLeft("movies", "movie")
            library.films = library.films.filter { left.contains($0.key) }
        }
        if ["tv_shows", "anime", "movies"].contains(where: { SimklLibrary.moved([$0, "playback"], from: before, to: activities) }) {
            library.places = try Self.places(in: try await get("/sync/playback"))
        }
        if SimklLibrary.moved(SimklLibrary.settingsPart, from: before, to: activities) { library.profile = nil }
        if SimklLibrary.moved(SimklLibrary.listsPart, from: before, to: activities) { library.favourites = nil }
        library.activities = activities
        return library
    }

    private static let withEpisodes: [String: String?] = ["extended": "full", "episode_watched_at": "yes"]

    /// A whole kind of title, or one list of it at a time when Simkl finds it too much for one answer.
    private func pull(_ kind: String, statuses: [String], query: [String: String?] = [:]) async throws -> [JSONValue] {
        do {
            return [try await get("/sync/all-items/\(kind)", query: query)]
        } catch FlowError.http(let status, let body) where status == 400 && body?.contains("max_items") == true {
            var pages: [JSONValue] = []
            for list in statuses { pages.append(try await get("/sync/all-items/\(kind)/\(list)", query: query)) }
            return pages
        }
    }

    private func numbersLeft(_ kind: String, _ title: String) async throws -> Set<String> {
        let entries = try SimklLibrary.entries(in: try await get("/sync/all-items/\(kind)", query: ["extended": "simkl_ids_only"]), kind)
        let numbers = Set(entries.compactMap { SimklLibrary.number($0[title] ?? $0) })
        // An answer that can't be read isn't an empty library.
        guard numbers.count == entries.count else { throw FlowError.decoding("Simkl library") }
        return numbers
    }

    private static func fingerprint(_ token: String) -> String { PKCE.sha256(Data(token.utf8)).prefix(12).base64EncodedString() }

    /// Keeps something read on its own with the library it belongs to.
    private func keep(_ change: (inout SimklLibrary) -> Void) {
        guard var next = library else { return }
        change(&next)
        if next != library { library = next; remember(next) }
    }

    private func readSettings() async throws -> (profile: UserProfile?, account: Int?) {
        let json = try await get("/users/settings")
        let account = json["account"]?["id"]?.int
        let profile = json["user"]?["name"]?.string.map {
            UserProfile(username: $0, displayName: $0, avatarURL: json["user"]?["avatar"]?.string.flatMap(URL.init(string:)))
        }
        keep { $0.profile = profile; $0.account = account ?? $0.account }
        return (profile, account)
    }

    // MARK: Sign-in

    /// Starts a sign-in. Tries the PIN flow first; a Simkl app registered as OAuth 2.0 is turned away from it
    /// with a 400, and then the device flow gives the code instead. The code remembers which one it came from
    /// (see `usesDeviceFlow`), so `pollDeviceToken` polls the matching endpoint.
    public func startDeviceAuth() async throws -> DeviceCode {
        let json: JSONValue
        do {
            json = try await get("/oauth/pin", auth: false)
        } catch FlowError.http(let status, let body) where status == 400 && SimklOAuth.wantsDeviceFlow(body) {
            return try await startOAuth2Device()
        }
        guard let code = json["user_code"]?.string else { throw FlowError.decoding("Simkl PIN") }
        return DeviceCode(
            deviceCode: code,
            userCode: code,
            verificationURL: json["verification_url"]?.string.flatMap(URL.init(string:)) ?? URL(string: "https://simkl.com/pin")!,
            expiresIn: json["expires_in"]?.double ?? 900,
            interval: json["interval"]?.double ?? 5
        )
    }

    /// A PIN's device code is the PIN itself, while the device flow's is a long code of its own, so the two
    /// can be told apart without adding a field to the `DeviceCode` Trakt shares.
    public nonisolated static func usesDeviceFlow(_ code: DeviceCode) -> Bool {
        code.deviceCode != code.userCode
    }

    private func startOAuth2Device() async throws -> DeviceCode {
        var r = try await request(.post, "/oauth2/device", auth: false)
        // Without a scope Simkl grants reading only, and every watch, rating and list change sent back is refused.
        try r.setJSONBody(["client_id": clientID, "scope": "media:read media:write"])
        let data: Data
        do {
            (data, _) = try await http.data(r)
        } catch FlowError.unauthorized, FlowError.notFound {
            throw FlowError.unsupported(SimklOAuth.clientIDRefused)
        } catch FlowError.http(let status, _) where status < 500 {
            // Nobody is signed in yet, so a refusal here is about the app.
            throw FlowError.unsupported(SimklOAuth.clientIDRefused)
        }
        guard let json = try? JSONDecoder().decode(JSONValue.self, from: data),
              let device = json["device_code"]?.string, let user = json["user_code"]?.string else { throw FlowError.decoding("Simkl device code") }
        // The address with the code in it when Simkl gives one, so the page opens with it filled in.
        let url = [json["verification_uri_complete"]?.string, json["verification_uri"]?.string].compactMap { $0 }.compactMap(URL.init(string:)).first { $0.scheme == "https" }
        return DeviceCode(deviceCode: device, userCode: user, verificationURL: url ?? URL(string: "https://simkl.com/pin")!, expiresIn: json["expires_in"]?.double ?? 900, interval: max(json["interval"]?.double ?? 5, 1))
    }

    public func pollDeviceToken(_ code: DeviceCode) async throws -> OAuthToken {
        if Self.usesDeviceFlow(code) { return try await pollOAuth2(code) }
        let deadline = Date().addingTimeInterval(code.expiresIn)
        var wait = CodeWait(interval: max(code.interval, 1))
        while Date() < deadline {
            try Task.checkCancellation()
            let json: JSONValue
            do {
                json = try await get("/oauth/pin/\(code.userCode)", auth: false)
                wait.answered()
            } catch {
                try wait.failed(error)
                try await pause(wait.interval)
                continue
            }
            if json["result"]?.string == "OK", let access = json["access_token"]?.string {
                let t = OAuthToken(accessToken: access)
                token = t
                onTokenChange(t)
                return t
            }
            try await pause(wait.interval)
        }
        throw FlowError.timedOut
    }

    /// RFC 8628: ask until approved, wait longer when told to slow down, stop when the code is dead or refused.
    private func pollOAuth2(_ code: DeviceCode) async throws -> OAuthToken {
        let deadline = Date().addingTimeInterval(code.expiresIn)
        var interval = max(code.interval, 1)
        var wait = CodeWait(interval: interval)
        while Date() < deadline {
            try Task.checkCancellation()
            var r = try await request(.post, "/oauth2/token", auth: false)
            try r.setJSONBody(["client_id": clientID, "device_code": code.deviceCode, "grant_type": SimklOAuth.deviceGrant])
            let answer: (Data, HTTPURLResponse)
            do {
                answer = try await http.data(r, acceptStatus: 200..<600)
                wait.answered()
            } catch {
                try wait.failed(error)
                try await pause(interval)
                continue
            }
            let (data, response) = answer
            if (200..<300).contains(response.statusCode) {
                guard let t = SimklOAuth.token(from: data) else { throw FlowError.decoding("Simkl token") }
                token = t
                onTokenChange(t)
                return t
            }
            switch SimklOAuth.errorCode(data) {
            case "authorization_pending": break
            case "slow_down": interval += 5
            case "expired_token": throw FlowError.unsupported(SimklOAuth.codeExpired)
            case "access_denied": throw FlowError.unsupported(SimklOAuth.codeDeclined)
            default:
                switch response.statusCode {
                case 429: interval += 5
                case 500...: break // Simkl is having a moment; the code is good for a while yet.
                case 401, 403: throw FlowError.unauthorized
                default: throw FlowError.http(status: response.statusCode, body: nil)
                }
            }
            try await pause(interval)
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

    /// Simkl turning the refresh token down (400 or 401) means the sign-in has ended, which is what `unauthorized` says.
    private func performRefresh(_ current: OAuthToken) async throws -> OAuthToken {
        var r = try await request(.post, "/oauth2/token", auth: false)
        try r.setJSONBody(["client_id": clientID, "grant_type": "refresh_token", "refresh_token": current.refreshToken ?? ""])
        let data: Data
        do {
            (data, _) = try await http.data(r)
        } catch FlowError.http(let status, _) where status == 400 {
            throw FlowError.unauthorized
        }
        guard var t = SimklOAuth.token(from: data) else { throw FlowError.decoding("Simkl token") }
        // A refresh answer that sends no new refresh token leaves the old one good.
        if t.refreshToken == nil { t.refreshToken = current.refreshToken }
        token = t
        onTokenChange(t)
        return t
    }

    public func signOut() {
        token = nil
        library = nil
        hasRecalled = true
        readAt = nil
        remember(nil)
        onTokenChange(nil)
    }

    // MARK: Parsing helpers

    static func tmdbID(_ media: JSONValue?) -> Int? {
        media?["ids"]?["tmdb"]?.int
    }

    static func ids(_ item: MediaItem) -> [String: JSONValue] {
        var ids: [String: JSONValue] = [:]
        if let tmdb = item.ids.tmdb { ids["tmdb"] = .number(Double(tmdb)) }
        if let imdb = item.ids.imdb { ids["imdb"] = .string(imdb) }
        if let tvdb = item.ids.tvdb { ids["tvdb"] = .number(Double(tvdb)) }
        if let simkl = item.ids.simkl { ids["simkl"] = .number(Double(simkl)) }
        return ids
    }

    static func entry(_ item: MediaItem, extra: [String: JSONValue] = [:]) -> JSONValue {
        var object: [String: JSONValue] = ["ids": .object(ids(item)), "title": .string(item.title)]
        if let year = item.year { object["year"] = .number(Double(year)) }
        for (k, v) in extra { object[k] = v }
        return .object(object)
    }

    static func body(_ item: MediaItem, extra: [String: JSONValue] = [:]) -> JSONValue {
        .object([item.type == .movie ? "movies" : "shows": .array([entry(item, extra: extra)])])
    }

    // MARK: TrackingService

    public func profile() async throws -> UserProfile? {
        if let known = try await current().profile { return known }
        return try await readSettings().profile
    }

    public func playbackProgress() async throws -> [PlaybackProgress] { try await current().places }

    private static func places(in json: JSONValue) throws -> [PlaybackProgress] {
        let entries: [JSONValue]
        switch json {
        case .array(let items) where items.allSatisfy({ $0.object != nil }): entries = items
        case .null: entries = []
        case .object(let parts) where parts.isEmpty: entries = []
        default: throw FlowError.decoding("Simkl resume points")
        }
        return entries.compactMap { entry in
            let isMovie = entry["type"]?.string == "movie"
            guard let tmdb = Self.tmdbID(isMovie ? entry["movie"] : entry["show"]) else { return nil }
            let episode = entry["episode"].flatMap { e -> EpisodeRef? in
                guard let s = e["season"]?.int, let n = (e["number"] ?? e["episode"])?.int else { return nil }
                return EpisodeRef(season: s, episode: n)
            }
            return PlaybackProgress(key: MediaKey(type: isMovie ? .movie : .show, tmdbID: tmdb), episode: episode, percent: entry["progress"]?.double ?? 0,
                                    updatedAt: entry["paused_at"]?.string.flatMap(FlowDate.parse) ?? Date(), remoteID: entry["id"]?.string)
        }.sorted { $0.updatedAt > $1.updatedAt }
    }

    public func removePlaybackProgress(_ progress: PlaybackProgress) async throws {
        guard let id = progress.remoteID else { return }
        let request = try await request(.delete, "/sync/playback/\(id)")
        changed()
        defer { changed() }
        _ = try await limited { try await self.http.data(request) }
    }

    public func history(limit: Int) async throws -> [HistoryEntry] { try await current().history(limit: limit) }

    public func watchedMovies() async throws -> Set<Int> { try await current().watchedFilms }

    public func watchedShows() async throws -> [ShowWatchState] { try await current().watchStates }

    static func episodesExtra(_ episodes: [EpisodeRef]?, at date: Date?) -> [String: JSONValue] {
        var extra: [String: JSONValue] = [:]
        if let date { extra["watched_at"] = .string(FlowDate.iso8601String(date)) }
        if let episodes {
            extra["seasons"] = .array(Dictionary(grouping: episodes, by: \.season).sorted { $0.key < $1.key }.map { season, refs in
                .object(["number": .number(Double(season)), "episodes": .array(refs.sorted().map { .object(["number": .number(Double($0.episode))]) })])
            })
        }
        return extra
    }

    public func markWatched(_ item: MediaItem, episodes: [EpisodeRef]?, at date: Date) async throws {
        try await post("/sync/history", body: Self.body(item, extra: Self.episodesExtra(episodes, at: date)))
    }

    public func markUnwatched(_ item: MediaItem, episodes: [EpisodeRef]?) async throws {
        try await post("/sync/history/remove", body: Self.body(item, extra: Self.episodesExtra(episodes, at: nil)))
    }

    public func scrobble(_ action: ScrobbleAction, request: PlaybackRequest, percent: Double) async throws {
        var body: [String: JSONValue] = ["progress": .number(min(100, max(0, percent)))]
        if let episode = request.episode {
            body["show"] = Self.entry(request.item)
            body["episode"] = .object(["season": .number(Double(episode.season)), "number": .number(Double(episode.number))])
        } else {
            body["movie"] = Self.entry(request.item)
        }
        try await post("/scrobble/\(action.rawValue)", body: JSONValue.object(body))
    }

    // MARK: ListService

    public func watchlist() async throws -> [ListEntry] { try await current().watchlist }

    public func setWatchlisted(_ item: MediaItem, _ listed: Bool) async throws {
        if listed {
            try await post("/sync/add-to-list", body: Self.body(item, extra: ["to": .string("plantowatch")]))
        } else {
            try await post("/sync/history/remove", body: Self.body(item))
        }
    }

    // Simkl's favourites (the heart on its site) are lists of its own making, one for each kind of title. The API for them is a
    // beta from 2026, for PRO and VIP accounts alone.

    static let favouritesNeedPro = "Simkl keeps favourites for PRO and VIP accounts. Choose another place in Settings → Account."

    public func favourites() async throws -> [ListEntry] {
        let known = try await current()
        if let favourites = known.favourites { return favourites }
        if let refused = favouritesRefusedAt, Date().timeIntervalSince(refused) < 3600 { throw FlowError.unsupported(Self.favouritesNeedPro) }
        var account = known.account
        if account == nil { account = try await readSettings().account }
        guard let user = account else { throw FlowError.decoding("Simkl account") }
        let lists = try await get("/lists/user/\(user)", query: ["limit": "500"])["lists"]?.array ?? []
        var entries: [ListEntry] = []
        for list in lists where list["type"]?.string == "favorite" {
            guard let id = list["id"]?.int else { continue }
            let answer = try await get("/lists/\(id)", query: ["limit": "500"])
            // A free account is answered 200 with an invitation to upgrade instead of the titles.
            guard let items = answer["items"]?.array else {
                favouritesRefusedAt = Date()
                throw FlowError.unsupported(Self.favouritesNeedPro)
            }
            let updated = list["updated_at"]?.string.flatMap(FlowDate.parse) ?? .distantPast
            let films = list["media_type"]?.string == "movies"
            for item in items {
                guard let tmdb = item["ids"]?["tmdb"]?.int else { continue }
                let film = films || item["anime_type"]?.string == "movie"
                entries.append(ListEntry(key: MediaKey(type: film ? .movie : .show, tmdbID: tmdb), addedAt: updated))
            }
        }
        let found = entries
        keep { $0.favourites = found }
        return found
    }

    public func setFavourite(_ item: MediaItem, _ favourite: Bool) async throws {
        var r = try await request(.post, favourite ? "/lists/favorites" : "/lists/favorites/remove")
        try r.setJSONBody(Self.body(item))
        // A 403 is read here: elsewhere it means the sign-in is over, and here usually that the account is a free one.
        let request = r
        changed()
        defer { changed() }
        let (data, response) = try await limited { try await self.http.data(request, acceptStatus: 200..<404) }
        guard response.statusCode >= 400 else { return }
        switch SimklOAuth.errorCode(data) {
        case "premium_only": throw FlowError.unsupported(Self.favouritesNeedPro)
        case "insufficient_scope": throw FlowError.unsupported("Sign in to Simkl again in Settings → Account, so Marquee may save favourites there.")
        default: throw response.statusCode == 401 || response.statusCode == 403 ? FlowError.unauthorized : FlowError.http(status: response.statusCode, body: nil)
        }
    }
}

extension SimklClient: RatingService {
    public func rate(_ item: MediaItem, rating: Int?) async throws {
        let extra: [String: JSONValue] = rating.map { ["rating": .number(Double(min(10, max(1, $0))))] } ?? [:]
        try await post(rating == nil ? "/sync/ratings/remove" : "/sync/ratings", body: Self.body(item, extra: extra))
    }
}

/// Reading Simkl's OAuth 2.0 answers. Kept apart from the client so the shapes can be tested on their own.
enum SimklOAuth {
    static let deviceGrant = "urn:ietf:params:oauth:grant-type:device_code"
    static let clientIDRefused = "Simkl didn't accept this app's client ID. Check the Simkl Client ID in Settings → Account → API Keys."
    static let codeExpired = "That code expired before it was approved. Start the sign-in again."
    static let codeDeclined = "The sign-in was declined on Simkl. Start again if you want to sign in."

    /// An OAuth 2.0 app is answered a 400 at /oauth/pin that says to use /oauth2/device.
    static func wantsDeviceFlow(_ body: String?) -> Bool {
        guard let body else { return false }
        if let json = try? JSONDecoder().decode(JSONValue.self, from: Data(body.utf8)) {
            return json["error"]?.string == "unauthorized_client" || json["message"]?.string?.contains("/oauth2/device") == true
        }
        return body.contains("/oauth2/device")
    }

    /// The `error` of a failed token call ("authorization_pending", "slow_down", ...).
    static func errorCode(_ data: Data) -> String? {
        (try? JSONDecoder().decode(JSONValue.self, from: data))?["error"]?.string
    }

    /// A token answer, read defensively: only `access_token` is certain, `expires_in` may be a number or text.
    static func token(from data: Data, now: Date = Date()) -> OAuthToken? {
        guard let json = try? JSONDecoder().decode(JSONValue.self, from: data),
              let access = json["access_token"]?.string, !access.isEmpty else { return nil }
        let seconds = json["expires_in"]?.double ?? json["expires_in"]?.string.flatMap(Double.init)
        return OAuthToken(accessToken: access,
                          refreshToken: json["refresh_token"]?.string.flatMap { $0.isEmpty ? nil : $0 },
                          expiresAt: seconds.flatMap { $0 > 0 ? now.addingTimeInterval($0) : nil })
    }
}
