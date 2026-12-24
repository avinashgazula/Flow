import Foundation

public enum ScrobbleAction: String, Sendable { case start, pause, stop }

/// A watch-tracking backend. Exactly one is active at a time (Settings → Account → Tracking With).
public protocol TrackingService: Sendable {
    var kind: TrackerKind { get }

    func profile() async throws -> UserProfile?
    /// Resume points, newest first.
    func playbackProgress() async throws -> [PlaybackProgress]
    func removePlaybackProgress(_ progress: PlaybackProgress) async throws
    /// Recent history, newest first.
    func history(limit: Int) async throws -> [HistoryEntry]
    func watchedMovies() async throws -> Set<Int>
    func watchedShows() async throws -> [ShowWatchState]
    /// Marks a movie, a whole show (`episodes == nil`) or specific episodes watched.
    func markWatched(_ item: MediaItem, episodes: [EpisodeRef]?, at date: Date) async throws
    func markUnwatched(_ item: MediaItem, episodes: [EpisodeRef]?) async throws
    func scrobble(_ action: ScrobbleAction, request: PlaybackRequest, percent: Double) async throws
}

/// A backend that keeps the viewer's own scores (1–10), or forgets one with `nil`.
public protocol RatingService: Sendable {
    func rate(_ item: MediaItem, rating: Int?) async throws
}

/// A backend that can hold a watchlist or favourites.
public protocol ListService: Sendable {
    var destination: ListDestination { get }
    func watchlist() async throws -> [ListEntry]
    func setWatchlisted(_ item: MediaItem, _ listed: Bool) async throws
    func favourites() async throws -> [ListEntry]
    func setFavourite(_ item: MediaItem, _ favourite: Bool) async throws
}

extension ListService {
    public func favourites() async throws -> [ListEntry] {
        throw FlowError.unsupported("\(destination.displayName) does not support favourites.")
    }

    public func setFavourite(_ item: MediaItem, _ favourite: Bool) async throws {
        throw FlowError.unsupported("\(destination.displayName) does not support favourites.")
    }
}

/// Builds the Continue Watching row from resume points and Next Up computation.
public enum ContinueWatchingBuilder {
    public struct Entry: Codable, Hashable, Sendable, Identifiable {
        public var key: MediaKey
        public var episode: EpisodeRef?
        public var progress: PlaybackProgress?
        public var updatedAt: Date
        public var isNextUp: Bool

        public init(key: MediaKey, episode: EpisodeRef?, progress: PlaybackProgress?, updatedAt: Date, isNextUp: Bool) {
            self.key = key
            self.episode = episode
            self.progress = progress
            self.updatedAt = updatedAt
            self.isNextUp = isNextUp
        }

        public var id: String { "\(key):\(episode?.code ?? "")" }
    }

    /// Whether a resume point has been left behind: what it is in was watched since, or the viewer has moved on past it.
    /// Services keep such places for months, and one of them held a finished show in the row. A place newer than that is a
    /// second viewing and stays.
    public static func isLeftBehind(_ place: PlaybackProgress, show: ShowWatchState?, movieWatchedAt: Date?) -> Bool {
        // Watched is told a moment before or after the last place is saved.
        func isSince(_ date: Date?) -> Bool { date.map { $0.addingTimeInterval(600) > place.updatedAt } ?? false }
        guard place.key.type == .show else { return isSince(movieWatchedAt) }
        guard let show, isSince(show.lastWatchedAt) else { return false }
        guard let episode = place.episode, show.isOver != true else { return true }
        return show.watched.contains(episode) || show.watched.contains { $0.season > 0 && $0 > episode }
    }

    /// Merges in-progress items with next-up episodes. A show appears once: its resume
    /// point wins over a next-up suggestion. Items past `finishedPercent` are dropped, and so are titles taken out of the
    /// row and not watched since (`hidden`).
    public static func build(progress: [PlaybackProgress], nextUp: [(MediaKey, EpisodeRef, Date)], finishedPercent: Double = 90, minimumPercent: Double = 1,
                             hidden: [MediaKey: Date] = [:]) -> [Entry] {
        var byShow: [MediaKey: Entry] = [:]
        for p in progress where p.percent >= minimumPercent && p.percent < finishedPercent {
            let entry = Entry(key: p.key, episode: p.episode, progress: p, updatedAt: p.updatedAt, isNextUp: false)
            if let existing = byShow[p.key], existing.updatedAt >= entry.updatedAt { continue }
            byShow[p.key] = entry
        }
        for (key, episode, date) in nextUp where byShow[key] == nil {
            byShow[key] = Entry(key: key, episode: episode, progress: nil, updatedAt: date, isNextUp: true)
        }
        return byShow.values.filter { entry in hidden[entry.key].map { entry.updatedAt > $0 } ?? true }.sorted { $0.updatedAt > $1.updatedAt }
    }
}
