import Foundation

/// What Simkl last said about the viewer's library, kept so that a sync only asks what changed. Simkl allows an account a few
/// hundred requests a day, and turns off an app that downloads whole libraries again and again: first `/sync/activities`
/// says when each part last changed, and then only the parts that moved are read, from that moment on.
public struct SimklLibrary: Codable, Equatable, Sendable {
    struct Film: Codable, Equatable, Sendable {
        var tmdb: Int?
        var status: String?
        var watchedAt: Date?
        var addedAt: Date?
    }

    struct Seen: Codable, Equatable, Sendable {
        var episode: EpisodeRef
        var at: Date?
    }

    struct Show: Codable, Equatable, Sendable {
        var tmdb: Int?
        var status: String?
        var watchedAt: Date?
        var addedAt: Date?
        var episodes: [Seen] = []
    }

    /// A fingerprint of the sign-in this was read with, and whose account that is. A renewed sign-in changes the first alone.
    var signIn: String
    var account: Int?
    /// `/sync/activities` as it was before the rest was read. Only its times are compared, and `all` goes back as it came.
    var activities: JSONValue
    /// By Simkl's own number, which is all its list of what is left gives.
    var films: [String: Film] = [:]
    var shows: [String: Show] = [:]
    var places: [PlaybackProgress] = []
    var profile: UserProfile?
    var favourites: [ListEntry]?

    static let settingsPart = ["settings", "all"], listsPart = ["custom_lists", "lists", "all"]

    static func time(_ path: [String], in activities: JSONValue) -> String? {
        path.reduce(activities as JSONValue?) { $0?[$1] }?.string
    }

    /// Whether a part changed between two answers. One that isn't named says nothing, so it counts as changed.
    static func moved(_ path: [String], from old: JSONValue, to new: JSONValue) -> Bool {
        guard let now = time(path, in: new) else { return true }
        return time(path, in: old) != now
    }

    /// Whether titles were added to a kind of title ("movies", "tv_shows") or changed in it. Ratings and places have times of
    /// their own, and so do removals, which reading from a moment on doesn't show.
    static func listsMoved(_ kind: String, from old: JSONValue, to new: JSONValue) -> Bool {
        guard case .object(let parts)? = new[kind] else { return true }
        return parts.keys.contains { !["all", "rated_at", "playback", "removed_from_list"].contains($0) && moved([kind, $0], from: old, to: new) }
    }

    static func number(_ media: JSONValue?) -> String? {
        (media?["ids"]?["simkl"] ?? media?["ids"]?["simkl_id"])?.int.map(String.init)
    }

    /// The titles in an answer about one kind of title. Simkl says an empty library in several ways: nothing at all, `null`, an
    /// empty list or object, or the kind with nothing in it. Anything else isn't an empty library, and taking it for one
    /// emptied what was kept and moved on as if it had been read.
    static func entries(in json: JSONValue, _ list: String) throws -> [JSONValue] {
        switch json {
        case .null: return []
        case .array(let items) where items.isEmpty: return []
        case .object(let parts):
            switch parts[list] {
            case .array(let items)?: return items
            case .null?: return []
            case nil where parts.keys.allSatisfy({ ["shows", "movies", "anime"].contains($0) }): return []
            default: break
            }
        default: break
        }
        throw FlowError.decoding("Simkl library")
    }

    static func films(in json: JSONValue) throws -> [String: Film] {
        try titles(in: json, "movies", "movie") { entry, media in
            Film(tmdb: SimklClient.tmdbID(media), status: entry["status"]?.string, watchedAt: date(entry["last_watched_at"]),
                 addedAt: date(entry["added_to_watchlist_at"]))
        }
    }

    static func shows(in json: JSONValue) throws -> [String: Show] {
        try titles(in: json, "shows", "show") { entry, media in
            let episodes = (entry["seasons"]?.array ?? []).flatMap { season -> [Seen] in
                guard let number = season["number"]?.int else { return [] }
                return (season["episodes"]?.array ?? []).compactMap { episode in
                    episode["number"]?.int.map { Seen(episode: EpisodeRef(season: number, episode: $0), at: date(episode["watched_at"])) }
                }
            }
            return Show(tmdb: SimklClient.tmdbID(media), status: entry["status"]?.string, watchedAt: date(entry["last_watched_at"]),
                        addedAt: date(entry["added_to_watchlist_at"]), episodes: episodes)
        }
    }

    private static func titles<T>(in json: JSONValue, _ list: String, _ kind: String, _ read: (JSONValue, JSONValue?) -> T) throws -> [String: T] {
        var out: [String: T] = [:]
        for entry in try entries(in: json, list) {
            let media = entry[kind]
            guard let key = number(media) ?? SimklClient.tmdbID(media).map({ "tmdb \($0)" }) else { continue }
            out[key] = read(entry, media)
        }
        return out
    }

    private static func date(_ value: JSONValue?) -> Date? { value?.string.flatMap(FlowDate.parse) }

    // MARK: What the app asks for

    var watchedFilms: Set<Int> { Set(films.values.filter { $0.status == "completed" }.compactMap(\.tmdb)) }

    var watchStates: [ShowWatchState] {
        shows.values.compactMap { show in
            show.tmdb.map {
                ShowWatchState(key: MediaKey(type: .show, tmdbID: $0), watched: Set(show.episodes.map(\.episode)), lastWatchedAt: show.watchedAt,
                               isOver: show.status.map { ["completed", "dropped", "notinteresting", "hold"].contains($0) })
            }
        }
    }

    /// Simkl has no flat history: it is put together from when each film and episode was last watched.
    func history(limit: Int) -> [HistoryEntry] {
        var entries = films.values.filter { $0.status == "completed" }.compactMap { film -> HistoryEntry? in
            guard let tmdb = film.tmdb, let date = film.watchedAt else { return nil }
            return HistoryEntry(key: MediaKey(type: .movie, tmdbID: tmdb), watchedAt: date)
        }
        for show in shows.values {
            guard let tmdb = show.tmdb else { continue }
            entries += show.episodes.compactMap { seen in
                seen.at.map { HistoryEntry(key: MediaKey(type: .show, tmdbID: tmdb), episode: seen.episode, watchedAt: $0) }
            }
        }
        return Array(entries.sorted { $0.watchedAt > $1.watchedAt }.prefix(limit))
    }

    var watchlist: [ListEntry] {
        let listed = films.values.filter { $0.status == "plantowatch" }.map { (MediaType.movie, $0.tmdb, $0.addedAt) }
            + shows.values.filter { $0.status == "plantowatch" }.map { (MediaType.show, $0.tmdb, $0.addedAt) }
        return listed.compactMap { type, tmdb, date in
            tmdb.map { ListEntry(key: MediaKey(type: type, tmdbID: $0), addedAt: date ?? .distantPast) }
        }.sorted { $0.addedAt > $1.addedAt }
    }
}
