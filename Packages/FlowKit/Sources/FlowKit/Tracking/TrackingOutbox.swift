import Foundation

/// A change the viewer made that a tracking service hasn't heard yet.
public struct PendingUpdate: Codable, Hashable, Sendable {
    public enum Change: Codable, Hashable, Sendable {
        /// `episodes` is nil for a film.
        case watched(episodes: [EpisodeRef]?)
        case unwatched(episodes: [EpisodeRef]?)
        case watchlist(Bool)
        case favourite(Bool)
        case rating(Int?)
    }

    public var item: MediaItem
    public var change: Change
    /// Who it is for: a `TrackerKind` or `ListDestination` by its raw value. One left for a service that is no longer used
    /// is never sent to another.
    public var service: String
    public var madeAt: Date

    public init(_ change: Change, of item: MediaItem, for service: String, at date: Date = Date()) {
        self.item = item
        self.change = change
        self.service = service
        madeAt = date
    }

    /// What it decides. A later change of the same thing replaces it.
    private enum Subject: Hashable { case seen([EpisodeRef]?), watchlist, favourite, rating }
    private var subject: Subject {
        switch change {
        case .watched(let episodes), .unwatched(let episodes): return .seen(episodes)
        case .watchlist: return .watchlist
        case .favourite: return .favourite
        case .rating: return .rating
        }
    }

    func isReplaced(by newer: PendingUpdate) -> Bool {
        item.key == newer.item.key && service == newer.service && subject == newer.subject
    }
}

/// Changes made while Trakt, Simkl or a list service couldn't be reached, kept on the device and sent in order once it can.
public actor TrackingOutbox {
    static let file = "tracking-outbox"
    static let limit = 500
    /// Past this the service has likely heard it another way, or isn't used any more.
    static let lifetime: TimeInterval = 60 * 86_400

    public private(set) var pending: [PendingUpdate]
    private let store: JSONFileStore?
    private var sending = false

    /// Without a store (sample data) nothing outlives the app.
    public init(store: JSONFileStore?) {
        self.store = store
        pending = store?.load([PendingUpdate].self, Self.file) ?? []
    }

    public func add(_ update: PendingUpdate) {
        pending.removeAll { $0.isReplaced(by: update) || update.madeAt.timeIntervalSince($0.madeAt) > Self.lifetime }
        pending.append(update)
        if pending.count > Self.limit { pending.removeFirst(pending.count - Self.limit) }
        save()
    }

    /// Forgets what was waiting for a service the viewer signed out of: it isn't the next account's.
    public func forget(_ service: String) {
        guard pending.contains(where: { $0.service == service }) else { return }
        pending.removeAll { $0.service == service }
        save()
    }

    /// Whether an error only means "not now": no connection, a service that is busy or down, or a sign-in to renew. Anything
    /// else is the service's answer, and asking again wouldn't change it.
    public static func waits(for error: Error) -> Bool {
        switch error {
        case FlowError.offline, FlowError.timedOut, FlowError.rateLimited, FlowError.unauthorized, FlowError.cancelled: return true
        case FlowError.http(let status, _): return status >= 500 || status == 408 || status == 429
        case is URLError, is CancellationError: return true
        default: return false
        }
    }

    /// Sends what is waiting for `services`, oldest first. It stops at the first that still can't go, and drops one the service
    /// refuses. Returns the last refusal, to show.
    @discardableResult
    public func send(for services: Set<String>, _ deliver: @Sendable (PendingUpdate) async throws -> Void) async -> Error? {
        guard !sending else { return nil }
        sending = true
        defer { sending = false }
        var refusal: Error?
        for update in pending where services.contains(update.service) {
            do {
                try await deliver(update)
            } catch {
                if Self.waits(for: error) { return refusal }
                refusal = error
            }
            // Something else may have been added, or have replaced it, while it was on its way.
            pending.removeAll { $0 == update }
            save()
        }
        return refusal
    }

    private func save() {
        if pending.isEmpty { store?.remove(Self.file) } else { store?.save(pending, Self.file) }
    }
}

extension Array where Element == PendingUpdate {
    /// Lays the changes over what a service answered, which doesn't know of them yet.
    public func apply(toMovies movies: inout Set<Int>, shows: inout [MediaKey: ShowWatchState]) {
        for update in self {
            guard let key = update.item.key else { continue }
            let watched: Bool, episodes: [EpisodeRef]?
            switch update.change {
            case .watched(let refs): (watched, episodes) = (true, refs)
            case .unwatched(let refs): (watched, episodes) = (false, refs)
            default: continue
            }
            if key.type == .movie {
                if watched { movies.insert(key.tmdbID) } else { movies.remove(key.tmdbID) }
            } else {
                var state = shows[key] ?? ShowWatchState(key: key)
                for ref in episodes ?? [] { if watched { state.watched.insert(ref) } else { state.watched.remove(ref) } }
                if watched { state.lastWatchedAt = Swift.max(state.lastWatchedAt ?? .distantPast, update.madeAt) }
                shows[key] = state
            }
        }
    }

    /// The keys of a list with the additions and removals the service hasn't heard of.
    public func apply(to keys: [MediaKey], favourites: Bool) -> [MediaKey] {
        reduce(into: keys) { keys, update in
            guard let key = update.item.key else { return }
            let on: Bool
            switch update.change {
            case .watchlist(let value) where !favourites: on = value
            case .favourite(let value) where favourites: on = value
            default: return
            }
            keys.removeAll { $0 == key }
            if on { keys.insert(key, at: 0) }
        }
    }
}
