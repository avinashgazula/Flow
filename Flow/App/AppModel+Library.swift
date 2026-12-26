import SwiftUI
import FlowKit

extension AppModel {
    // MARK: Sync with the tracker

    var isTrackerSyncDue: Bool {
        guard let last = settings.sync.lastTrackerSync else { return true }
        return Date().timeIntervalSince(last) >= Double(settings.account.syncInterval.rawValue)
    }

    /// The app coming back to the front, or the connection coming back: the tracker is asked when its interval has passed, and
    /// at once when it hasn't been told something yet. What was watched on a flight waited hours for the next full look.
    func catchUpWithTracker() async {
        guard continueWatchingIsBuilt, !Connection.shared.isOffline else { return }
        let waits = await !outbox.pending.isEmpty
        guard waits || isTrackerSyncDue else { return }
        await refreshLibrary(force: true)
    }

    /// Pulls history, progress and lists from the active tracker and list destinations.
    func refreshLibrary(force: Bool) async {
        guard force || isTrackerSyncDue || !continueWatchingIsBuilt || continueWatching.isEmpty else { return }
        // A forced refresh means something changed (the tracking service, after logging in to an account): one already
        // running asked the old service, so this one runs straight after it instead of being dropped. Dropped, the
        // Library kept the old service's history and Settings named the old profile.
        guard !isSyncing else {
            if force { libraryRefreshQueued = true }
            return
        }
        isSyncing = true
        defer {
            isSyncing = false
            if libraryRefreshQueued {
                libraryRefreshQueued = false
                Task { await refreshLibrary(force: true) }
            }
        }
        lastSyncError = nil
        let tracker = self.tracker
        // Somebody else signed in while this one was being asked: its answer isn't theirs, so it is thrown away and they are asked.
        let account = trackerAccount
        var isStale: Bool {
            guard account != trackerAccount else { return false }
            libraryRefreshQueued = true
            return true
        }
        // What the service missed goes first, so the answer below already has it.
        let refusal = await sendPendingUpdates()
        guard !isStale else { return }
        // The lists are fetched now but assigned at the end, after slower lookups. A watchlist or favourite change made
        // meanwhile must not be undone by that older answer.
        let listChangesAtStart = listChanges

        async let progressResult = resultOf { try await tracker.playbackProgress() }
        async let moviesResult = resultOf { try await tracker.watchedMovies() }
        async let showsResult = resultOf { try await tracker.watchedShows() }
        async let historyResult = resultOf { try await tracker.history(limit: 100) }
        async let profileResult = resultOf { try await tracker.profile() }
        let watchlistService = listService(for: settings.account.watchlistDestination)
        let favouriteService = listService(for: settings.account.favouritesDestination)
        async let watchlistResult = resultOf { try await watchlistService.watchlist() }
        async let favouritesResult = resultOf { try await favouriteService.favourites() }

        var errors: [String] = refusal.map { [$0.localizedDescription] } ?? []
        func take<T>(_ result: Result<T, Error>) -> T? {
            switch result {
            case .success(let v): return v
            case .failure(let e): errors.append(e.localizedDescription); return nil
            }
        }

        let oldWatchedMovies = watchedMovies
        let oldShowStates = showStates
        let oldWatchlistKeys = watchlistKeys
        let oldFavouriteKeys = favouriteKeys
        let oldContinueWatching = continueWatching
        let oldHistorySeed = history.first?.key
        let hadContent = contentVersion > 0

        // A failed fetch keeps the resume points already shown instead of emptying Continue Watching while offline.
        let fetchedProgress = take(await progressResult)
        guard !isStale else { return }
        var trackerProgress = fetchedProgress ?? []
        // Trackers without resume points still get local ones (This Device keeps them for everyone).
        if settings.account.tracker != .local {
            let localProgress = (try? await local.playbackProgress()) ?? []
            let remoteIDs = Set(trackerProgress.map(\.id))
            trackerProgress += localProgress.filter { !remoteIDs.contains($0.id) && tracker.kind != .trakt }
            guard !isStale else { return }
        }
        if fetchedProgress != nil || settings.account.tracker == .local {
            progress = trackerProgress.sorted { $0.updatedAt > $1.updatedAt }
        } else if progress.isEmpty {
            // Nothing shown yet, as at launch: this device's own places stand in until the tracker answers.
            progress = ((try? await local.playbackProgress()) ?? []).sorted { $0.updatedAt > $1.updatedAt }
        }
        let fetchedMovies = take(await moviesResult)
        let fetchedShows = take(await showsResult)
        let fetchedHistory = take(await historyResult)
        // Whatever still couldn't go is laid over the service's answer, or it would look undone here.
        let waiting = await outbox.pending
        let signedIn = (try? await profileResult.get()) ?? nil
        guard !isStale else { return }
        if let movies = fetchedMovies { watchedMovies = movies }
        if let shows = fetchedShows { showStates = Dictionary(shows.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a }) }
        if let h = fetchedHistory { history = h }
        waiting.filter { $0.service == tracker.kind.rawValue }.apply(toMovies: &watchedMovies, shows: &showStates)
        refreshWatchedKeys()
        profile = signedIn
        // The row from last time was kept for somebody who isn't signed in any more.
        if let recalledUpNext, recalledUpNext.belongsToAnother(than: signedIn?.username) {
            self.recalledUpNext = nil
            continueWatching = []
        }
        if settings.account.watchlistDestination == .mediaServer {
            let keys = await mediaServerFavouriteKeys()
            guard !isStale else { return }
            if listChanges == listChangesAtStart { watchlistKeys = keys }
        } else if let w = take(await watchlistResult), !isStale, listChanges == listChangesAtStart {
            let destination = settings.account.watchlistDestination.rawValue
            watchlistKeys = waiting.filter { $0.service == destination }.apply(to: w.map(\.key), favourites: false)
        }
        if settings.account.favouritesDestination == .mediaServer {
            let keys = await mediaServerFavouriteKeys()
            guard !isStale else { return }
            if listChanges == listChangesAtStart { favouriteKeys = keys }
        } else if let f = try? await favouritesResult.get(), !isStale, listChanges == listChangesAtStart {
            let destination = settings.account.favouritesDestination.rawValue
            favouriteKeys = waiting.filter { $0.service == destination }.apply(to: f.map(\.key), favourites: true)
        }

        // Without the shows, as when the app opens with no connection, the row kept from last time knows more than what could be
        // put together now.
        guard !isStale else { return }
        let keepsRow = fetchedShows == nil && showsRecalledUpNext
        if keepsRow {
            continueWatchingIsBuilt = true
            PlaybackStartup.note("up next kept, the shows couldn't be read")
        }
        let foundNextUp = keepsRow ? false : await rebuildContinueWatching(keepingRecalled: true)
        guard !isStale else { return }
        if errors.isEmpty { settings.sync.lastTrackerSync = Date() } else { lastSyncError = errors.first }
        if errors.isEmpty, foundNextUp { libraryRetries = 0 } else { retryLibrary() }
        let libraryChanged = !hadContent
            || watchedMovies != oldWatchedMovies
            || showStates != oldShowStates
            || watchlistKeys != oldWatchlistKeys
            || favouriteKeys != oldFavouriteKeys
            || continueWatching != oldContinueWatching
            || history.first?.key != oldHistorySeed
        if libraryChanged { contentVersion += 1 }
        scheduleSpotlightRefresh()
        scheduleSnapshotPublish()
        learnLatestEpisodes()
    }

    /// A tracker that couldn't be reached as the app opened (the network still waking, a busy service) left Up Next empty until
    /// the next sync was due. It is asked again a few times, further apart each time, and then left for that sync.
    private func retryLibrary() {
        guard let wait = LibraryRetry.delay(after: libraryRetries) else { libraryRetries = 0; return }
        libraryRetries += 1
        libraryRetryTask?.cancel()
        libraryRetryTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(wait)) } catch { return }
            await self?.refreshLibrary(force: true)
        }
    }

    func refreshWatchedKeys() {
        watchedKeys = WatchedTitles.keys(history: history, movies: watchedMovies, shows: showStates)
    }

    /// Remembers a rejected update so Settings → Account can show it; the next successful update or sync clears it.
    func recordSyncFailure(_ error: Error) {
        guard tracker.kind != .local else { return }
        if case FlowError.http(let status, _) = error {
            lastSyncError = "\(tracker.kind.displayName) rejected the last update to your account. (HTTP \(status))"
        } else {
            lastSyncError = error.localizedDescription
        }
    }

    /// Continue Watching = resume points + Next Up for recently watched shows. False when a show's next episode couldn't be
    /// looked up, so the show is missing from the row.
    /// `keepingRecalled`: the row remembered from last time stays until everything that belongs in it could be looked up, or a
    /// show would leave it and come back a few seconds later. Not after a change of the viewer's own, which has to show.
    @discardableResult
    func rebuildContinueWatching(keepingRecalled: Bool = false) async -> Bool {
        let account = trackerAccount
        var foundAll = true
        // Whether the servers' titles have been read, to look the viewer's shows up in. `readServerIndex` comes back here once
        // they are, so waiting for them is no reason to ask everything again.
        var serversRead = true
        let rewatches = await local.library.rewatches
        rewatchesByKey = Dictionary(rewatches.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        var nextUp: [(MediaKey, EpisodeRef, Date)] = []
        let hidden = await local.library.hiddenFromUpNext
        let recentShows = showStates.values
            .filter { ($0.lastWatchedAt ?? .distantPast) > max(Date().addingTimeInterval(-60 * 86400), hidden[$0.key] ?? .distantPast) }
            .sorted { ($0.lastWatchedAt ?? .distantPast) > ($1.lastWatchedAt ?? .distantPast) }
            .prefix(15)
        var airedCounts: [MediaKey: Int] = [:]
        if let catalog {
            await withTaskGroup(of: (MediaKey, Int, EpisodeRef?, Date)?.self) { group in
                for state in recentShows {
                    let rewatch = rewatches.first { $0.key == state.key }
                    group.addTask {
                        guard let detail = try? await catalog.details(.show, id: state.key.tmdbID) else { return nil }
                        let aired = Self.airedEpisodes(detail)
                        let effective = rewatch.map { ShowWatchState(key: state.key, watched: $0.watched, lastWatchedAt: $0.startedAt) } ?? state
                        // Watched, says the service, without saying which episodes: its first one is no guess at the next.
                        let next = rewatch == nil && state.regularWatchedCount == 0 ? nil : effective.nextUp(aired: aired)
                        return (state.key, aired.count, next, state.lastWatchedAt ?? Date())
                    }
                }
                for await result in group {
                    guard let (key, count, next, date) = result else { foundAll = false; continue }
                    airedCounts[key] = count
                    if let next { nextUp.append((key, next, date)) }
                }
            }
        }
        // Rewatches with no tracker history yet still deserve a Next Up.
        let unmatchedRewatches = rewatches.filter { rewatch in !nextUp.contains(where: { $0.0 == rewatch.key }) }
        if let catalog, !unmatchedRewatches.isEmpty {
            await withTaskGroup(of: (MediaKey, Int, EpisodeRef?, Date)?.self) { group in
                for rewatch in unmatchedRewatches {
                    group.addTask {
                        guard let detail = try? await catalog.details(.show, id: rewatch.key.tmdbID) else { return nil }
                        let aired = Self.airedEpisodes(detail)
                        let next = ShowWatchState(key: rewatch.key, watched: rewatch.watched).nextUp(aired: aired)
                        return (rewatch.key, aired.count, next, rewatch.startedAt)
                    }
                }
                for await result in group {
                    guard let (key, count, next, date) = result else { continue }
                    airedCounts[key] = count
                    if let next { nextUp.append((key, next, date)) }
                }
            }
        }
        // Aired counts learned here feed the "3/10" poster capsule and "6 Remaining" pill without opening each show.
        for (key, count) in airedCounts where count > 0 { completedShowThresholds[key] = count }
        let filmsWatched = Dictionary(history.filter { $0.key.type == .movie }.map { ($0.key, $0.watchedAt) }, uniquingKeysWith: max)
        var progress = self.progress.filter { !ContinueWatchingBuilder.isLeftBehind($0, show: showStates[$0.key], movieWatchedAt: filmsWatched[$0.key]) }
        if catalog == nil, !mediaServers.isEmpty {
            // No TMDB to work Next Up out from: the servers say what's in progress and what comes next.
            let (offered, complete) = await serverProgress()
            let (moved, lookedUp) = await movedOn(offered)
            if !complete || !lookedUp { foundAll = false }
            (progress, nextUp) = ServerContinueWatching.merge(moved, into: progress, nextUp: nextUp)
            // A server only offers what it saw being watched. Shows followed elsewhere, or marked watched here, are looked up on it.
            let offeredKeys = Set(offered.compactMap(\.key))
            let others = recentShows.filter { show in
                show.isOver != true && show.regularWatchedCount > 0 && !offeredKeys.contains(show.key) && !nextUp.contains { $0.0 == show.key }
            }
            serversRead = await serverIndex.lastRefresh != nil
            if serversRead, !others.isEmpty {
                let (found, complete) = await nextOnServers(others)
                nextUp += found
                if !complete { foundAll = false }
            }
            progress.removeAll { ContinueWatchingBuilder.isLeftBehind($0, show: showStates[$0.key], movieWatchedAt: filmsWatched[$0.key]) }
        }
        // Put together for somebody who has signed out since: not theirs to show, nor to remember.
        guard account == trackerAccount else { return false }
        if (foundAll && serversRead) || !keepingRecalled || !showsRecalledUpNext {
            continueWatching = ContinueWatchingBuilder.build(progress: progress, nextUp: nextUp, finishedPercent: settings.playback.watchedThresholdPercent,
                                                             hidden: hidden)
            recalledUpNext = nil
        }
        if !continueWatchingIsBuilt { continueWatchingIsBuilt = true }
        hadUpNext = !continueWatching.isEmpty
        if foundAll, serversRead { rememberUpNext() }
        PlaybackStartup.note("up next built")
        return foundAll
    }

    private var showsRecalledUpNext: Bool { !continueWatching.isEmpty && recalledUpNext != nil }

    /// Another service, or somebody else signed in to the same one. What was remembered and what is still being fetched were
    /// the last one's.
    func trackerAccountChanged() {
        trackerAccount += 1
        if recalledUpNext != nil {
            recalledUpNext = nil
            continueWatching = []
        }
        forgetUpNext()
    }

    func forgetUpNext() {
        let store = self.store
        Self.persistence.async { store.remove("upnext") }
    }

    private func rememberUpNext() {
        let row = UpNextMemory(service: tracker.kind.rawValue, account: profile?.username, entries: continueWatching)
        let store = self.store
        Self.persistence.async { store.save(row, "upnext") }
    }

    /// Up Next as it was when the app last closed, until the service has answered.
    func recallUpNext() async {
        guard continueWatching.isEmpty, !continueWatchingIsBuilt, let kept = store.load(UpNextMemory.self, "upnext") else { return }
        let account = trackerAccount
        let library = await local.library
        guard account == trackerAccount else { return }
        let row = kept.row(service: tracker.kind.rawValue, places: library.progress, hidden: library.hiddenFromUpNext)
        guard continueWatching.isEmpty, !continueWatchingIsBuilt, !row.isEmpty else { return }
        if progress.isEmpty { progress = row.compactMap(\.progress) }
        continueWatching = row
        recalledUpNext = kept
        PlaybackStartup.note("up next recalled, \(row.count) titles")
    }

    /// The next episode of shows the servers hold but don't offer. Not `complete` when a server that has one didn't answer.
    private func nextOnServers(_ shows: [ShowWatchState]) async -> (found: [(MediaKey, EpisodeRef, Date)], complete: Bool) {
        var wanted: [(ShowWatchState, MediaServerItem, any MediaServerClient)] = []
        for show in shows {
            guard let held = await serverIndex.items(for: show.key).first,
                  let server = mediaServers.first(where: { $0.providerID == held.serverID }) else { continue }
            wanted.append((show, held, server))
        }
        let details = await withTaskGroup(of: (MediaKey, MediaDetail?).self) { group in
            for (show, held, server) in wanted { group.addTask { (show.key, try? await server.detail(for: held.mediaItem)) } }
            var out: [MediaKey: MediaDetail] = [:]
            for await (key, detail) in group { out[key] = detail }
            return out
        }
        var found: [(MediaKey, EpisodeRef, Date)] = []
        for (show, held, _) in wanted {
            guard let detail = details[show.key], let next = show.nextUp(aired: Self.airedEpisodes(detail)) else { continue }
            if serverMediaItems[show.key] == nil { serverMediaItems[show.key] = held.mediaItem }
            found.append((show.key, next, show.lastWatchedAt ?? Date()))
        }
        return (found, details.count == wanted.count)
    }

    /// What the servers offer next, with the episode after the last one seen where the viewer is further along than the server
    /// knows, and without the shows that are finished. Not `complete` when a show couldn't be looked up.
    private func movedOn(_ items: [ServerProgress]) async -> (items: [ServerProgress], complete: Bool) {
        var out: [ServerProgress] = [], complete = true
        for var item in items {
            guard let key = item.key, rewatchesByKey[key] == nil, let state = showStates[key], ServerContinueWatching.isSeen(item, show: state) else {
                out.append(item)
                continue
            }
            guard let server = mediaServers.first(where: { $0.providerID == item.title.serverID }) else { continue }
            guard let detail = try? await server.detail(for: item.title.mediaItem) else { complete = false; continue }
            guard let next = state.nextUp(aired: Self.airedEpisodes(detail)) else { continue }
            item.episode = next
            item.episodeTitle = nil
            item.lastPlayed = state.lastWatchedAt ?? item.lastPlayed
            out.append(item)
        }
        return (out, complete)
    }

    /// Looks up the shows in the library (the ones the calendar follows) for an episode that just aired, and how many have,
    /// so their posters can say so without each show being opened. Quietly, a few at a time, after the library itself:
    /// TMDB's answers are cached, and the posters change once, when all of them are in.
    private func learnLatestEpisodes() {
        latestEpisodesTask?.cancel()
        guard let catalog else { latestEpisodes = [:]; return }
        let keys = Array(followedShowKeys.prefix(40))
        latestEpisodesTask = Task(priority: .utility) { [weak self] in
            var latest: [MediaKey: Episode] = [:]
            var aired: [MediaKey: Int] = [:]
            // Background: nothing on screen waits for these, so TMDB answers them after what the viewer opened.
            await RequestPriority.background { await withTaskGroup(of: (MediaKey, MediaDetail?).self) { group in
                var waiting = keys.makeIterator()
                func addNext() {
                    guard let key = waiting.next() else { return }
                    group.addTask { (key, try? await catalog.details(.show, id: key.tmdbID)) }
                }
                for _ in 0..<4 { addNext() }
                for await (key, detail) in group {
                    if let detail {
                        if let last = detail.lastEpisode, last.isNew(watched: []) { latest[key] = last }
                        aired[key] = Self.airedEpisodes(detail).count
                    }
                    addNext()
                }
            } }
            guard let self, !Task.isCancelled else { return }
            if latest != self.latestEpisodes { self.latestEpisodes = latest }
            let counts = self.completedShowThresholds.merging(aired.filter { $0.value > 0 }) { $1 }
            if counts != self.completedShowThresholds { self.completedShowThresholds = counts }
        }
    }

    /// Every aired regular episode, from season episode counts bounded by the last aired episode.
    nonisolated static func airedEpisodes(_ detail: MediaDetail) -> [EpisodeRef] {
        let last = detail.lastEpisode?.ref
        var refs: [EpisodeRef] = []
        for season in detail.seasons where season.number > 0 {
            for n in 1...max(season.episodeCount, 1) where season.episodeCount > 0 {
                let ref = EpisodeRef(season: season.number, episode: n)
                if let last, ref > last { break }
                refs.append(ref)
            }
        }
        return refs
    }

    private func mediaServerFavouriteKeys() async -> [MediaKey] {
        var keys: [MediaKey] = []
        for server in mediaServers {
            for item in (try? await server.favourites()) ?? [] {
                if let tmdb = item.ids.tmdb { keys.append(MediaKey(type: item.type, tmdbID: tmdb)) }
            }
        }
        return keys
    }

    // MARK: Queries

    func isWatchlisted(_ item: MediaItem) -> Bool { item.key.map(watchlistSet.contains) ?? false }
    func isFavourite(_ item: MediaItem) -> Bool { item.key.map(favouriteSet.contains) ?? false }
    func isOnServer(_ item: MediaItem) -> Bool { serverHoldings.contains(item) }

    func isWatched(_ item: MediaItem) -> Bool {
        guard let key = item.key else { return false }
        if item.type == .movie { return watchedMovies.contains(key.tmdbID) }
        return showStates[key] != nil && showStates[key]?.watched.isEmpty == false && isShowCompleted(key)
    }

    /// A show counts as watched (poster check) once its watched set covers the aired episode count we know of.
    private func isShowCompleted(_ key: MediaKey) -> Bool {
        guard let state = showStates[key] else { return false }
        return state.regularWatchedCount >= (completedShowThresholds[key] ?? Int.max)
    }

    /// Whether a show in the library has an episode from the last two weeks that hasn't been watched.
    func hasNewEpisode(_ item: MediaItem) -> Bool {
        guard item.type == .show, let key = item.key, let latest = latestEpisodes[key] else { return false }
        return latest.isNew(watched: showStates[key]?.watched ?? [])
    }

    /// Watched and aired regular episodes of a show, once both are known: the aired count is learned
    /// from detail pages and Continue Watching, so shows you haven't opened or followed have none.
    func episodeProgress(for item: MediaItem) -> (watched: Int, aired: Int)? {
        guard item.type == .show, let key = item.key, let aired = completedShowThresholds[key], aired > 0 else { return nil }
        if let rewatch = rewatchesByKey[key] {
            var regularCount = 0
            for episode in rewatch.watched where episode.season > 0 { regularCount += 1 }
            return (min(aired, regularCount), aired)
        }
        guard let state = showStates[key] else { return nil }
        return (min(aired, state.regularWatchedCount), aired)
    }

    func isEpisodeWatched(_ show: MediaItem, _ ref: EpisodeRef) -> Bool {
        guard let key = show.key else { return false }
        return showStates[key]?.watched.contains(ref) ?? false
    }

    func progress(for item: MediaItem, episode: EpisodeRef? = nil) -> PlaybackProgress? {
        guard let key = item.key else { return nil }
        return progress.first { $0.key == key && (episode == nil || $0.episode == episode) }
    }

    // MARK: Mutations

    func toggleWatchlist(_ item: MediaItem) async {
        guard let key = item.key else { return }
        let listed = !watchlistKeys.contains(key)
        listChanges += 1
        if listed { watchlistKeys.insert(key, at: 0) } else { watchlistKeys.removeAll { $0 == key } }
        Platform.haptic()
        do {
            if settings.account.watchlistDestination == .mediaServer {
                try await setServerFavourite(item, listed)
            } else {
                try await listService(for: settings.account.watchlistDestination).setWatchlisted(item, listed)
            }
            showToast(listed ? "Added to Watchlist" : "Removed from Watchlist")
            lastSyncError = nil
            contentVersion += 1
        } catch {
            if await keepForLater(.watchlist(listed), of: item, for: settings.account.watchlistDestination, after: error) {
                contentVersion += 1
                return
            }
            if listed { watchlistKeys.removeAll { $0 == key } } else { watchlistKeys.insert(key, at: 0) }
            showToast(error.localizedDescription)
            recordSyncFailure(error)
        }
    }

    func toggleFavourite(_ item: MediaItem) async {
        guard let key = item.key else { return }
        let favourite = !favouriteKeys.contains(key)
        listChanges += 1
        if favourite { favouriteKeys.insert(key, at: 0) } else { favouriteKeys.removeAll { $0 == key } }
        Platform.haptic()
        do {
            if settings.account.favouritesDestination == .mediaServer {
                try await setServerFavourite(item, favourite)
            } else {
                try await listService(for: settings.account.favouritesDestination).setFavourite(item, favourite)
            }
            // Said as the Watchlist's is: this one is in a menu, which has closed by now and shows nothing.
            showToast(favourite ? "Added to Favourites" : "Removed from Favourites")
            lastSyncError = nil
            contentVersion += 1
        } catch {
            if await keepForLater(.favourite(favourite), of: item, for: settings.account.favouritesDestination, after: error) {
                contentVersion += 1
                return
            }
            if favourite { favouriteKeys.removeAll { $0 == key } } else { favouriteKeys.insert(key, at: 0) }
            showToast(error.localizedDescription)
            recordSyncFailure(error)
        }
    }

    private func setServerFavourite(_ item: MediaItem, _ value: Bool) async throws {
        let matches = await serverIndex.matches(for: item)
        guard let match = matches.first, let server = mediaServers.first(where: { $0.config.id == match.serverID }) else {
            throw FlowError.unsupported("This title isn't on your media server.")
        }
        try await server.setFavourite(itemID: match.itemID, value)
    }

    /// Marks a movie, specific episodes, or (episodes == nil) every aired episode of a show.
    func setWatched(_ item: MediaItem, episodes: [EpisodeRef]?, watched: Bool) async {
        guard let key = item.key else { return }
        var refs = episodes
        if item.type == .show, refs == nil, let catalog, let detail = try? await catalog.details(.show, id: key.tmdbID) {
            refs = Self.airedEpisodes(detail)
            completedShowThresholds[key] = refs?.count
        }
        // Optimistic update.
        if item.type == .movie {
            if watched { watchedMovies.insert(key.tmdbID) } else { watchedMovies.remove(key.tmdbID) }
        } else {
            var state = showStates[key] ?? ShowWatchState(key: key)
            // Watching on, or taking a mark back, is not being done with it.
            state.isOver = nil
            for ref in refs ?? [] { if watched { state.watched.insert(ref) } else { state.watched.remove(ref) } }
            state.lastWatchedAt = Date()
            showStates[key] = state
        }
        refreshWatchedKeys()
        Platform.haptic()
        let changed = item.type == .show ? refs : nil
        do {
            do {
                if watched {
                    try await tracker.markWatched(item, episodes: changed, at: Date())
                } else {
                    try await tracker.markUnwatched(item, episodes: changed)
                }
            } catch {
                // A service that can't be reached hears of it later; here it counts at once.
                guard await keepForLater(watched ? .watched(episodes: changed) : .unwatched(episodes: changed), of: item,
                                         service: tracker.kind.rawValue, name: tracker.kind.displayName, after: error) else { throw error }
            }
            if tracker.kind != .local {
                // Mirror into the local history so offline views stay accurate.
                if watched {
                    try? await local.markWatched(item, episodes: refs, at: Date())
                } else {
                    try? await local.markUnwatched(item, episodes: item.type == .show ? refs : nil)
                }
            }
            progress.removeAll { $0.key == key && (refs == nil || $0.episode.map { refs!.contains($0) } ?? true) }
            await rebuildContinueWatching()
            lastSyncError = nil
            contentVersion += 1
        } catch {
            showToast(error.localizedDescription)
            await refreshLibrary(force: true)
            recordSyncFailure(error)
        }
    }

    func removeFromContinueWatching(_ entry: ContinueWatchingBuilder.Entry) async {
        // It goes at once and stays gone: a service that can't be reached, or that offers the next episode instead, mustn't
        // bring it back.
        continueWatching.removeAll { $0.key == entry.key }
        progress.removeAll { $0.key == entry.key }
        await local.hideFromUpNext(entry.key)
        if let p = entry.progress { try? await tracker.removePlaybackProgress(p) }
    }

    // MARK: Rewatch & shuffle

    func startRewatch(_ show: MediaItem) async {
        guard let key = show.key else { return }
        await local.startRewatch(key)
        await rebuildContinueWatching()
        showToast("Rewatch started — Up Next restarts from S1 E1")
    }

    func endRewatch(_ show: MediaItem) async {
        guard let key = show.key else { return }
        await local.endRewatch(key)
        await rebuildContinueWatching()
    }

    func isRewatching(_ show: MediaItem) async -> Bool {
        guard let key = show.key else { return false }
        return await local.rewatch(for: key) != nil
    }

    /// Picks a random episode not yet played in this shuffle cycle.
    func shuffleEpisode(for show: MediaItem) async -> Episode? {
        guard let key = show.key, let catalog, let detail = try? await catalog.details(.show, id: key.tmdbID) else { return nil }
        guard let ref = await local.nextShuffle(for: key, from: Self.airedEpisodes(detail)) else { return nil }
        let episodes = (try? await catalog.season(showID: key.tmdbID, season: ref.season)) ?? []
        return episodes.first { $0.number == ref.episode } ?? Episode(showTMDB: key.tmdbID, season: ref.season, number: ref.episode, title: "Episode \(ref.episode)")
    }

    // MARK: Data & Storage

    /// Forgets what was fetched from the tracker and fetches it again.
    func clearTrackerCache() async {
        progress = []
        history = []
        watchedMovies = []
        showStates = [:]
        watchedKeys = []
        watchlistKeys = []
        favouriteKeys = []
        continueWatching = []
        settings.sync.lastTrackerSync = nil
        await refreshLibrary(force: true)
        showToast("Trakt cache cleared")
    }

    func clearRewatches() async {
        await local.clearRewatches()
        await rebuildContinueWatching()
        contentVersion += 1
        showToast("Rewatches cleared")
    }

    func clearShuffleHistory() async {
        await local.clearShuffleHistory()
        showToast("Shuffle history cleared")
    }

    /// Clears this device's resume positions; the tracker's own are re-fetched.
    func resetPlaybackProgress() async {
        await local.clearProgress()
        await refreshLibrary(force: true)
        showToast("Playback progress reset")
    }

    /// Deletes the iCloud copy and uploads this device's in its place.
    func resetCloudCopy() {
        cloud.clear()
        do {
            try cloud.push(settings: settings, library: localLibrary, includeLibrary: true)
            cloudWriteFailed = false
            settings.sync.lastCloudSync = Date()
            showToast("iCloud copy reset")
        } catch {
            cloudWriteFailed = true
            showToast("iCloud reset failed: \(error.localizedDescription)")
        }
    }

    /// Everything the on-device tracker holds, and the same in the iCloud copy.
    func deleteAllTrackingData() async {
        let old = localLibrary
        await local.replace(LocalLibrary())
        try? cloud.clearTracking()
        await refreshLibrary(force: true)
        let parts = [(old.history.count, "watched"), (old.watchlist.count, "watchlist"), (old.favourites.count, "favourites"),
                     (old.progress.count, "resume positions"), (old.rewatches.count, "rewatches")]
            .filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }
        showToast(parts.isEmpty ? "Tracking data deleted" : "Tracking data deleted: " + parts.joined(separator: ", "))
    }

    /// Folds a tracking export or website backup into the on-device library. Nothing here is removed.
    func restoreTrackingData(_ parsed: LibraryBackup.Parsed) async {
        await local.restore(parsed.library)
        await refreshLibrary(force: true)
        showToast("Imported \(parsed.counts.summary)")
    }

    /// Image, metadata and remux header caches. Tracking data and downloads are untouched.
    func clearAllCaches() async {
        let before = JSONFileStore.caches("FlowResponses").sizeInBytes + JSONFileStore.caches("FlowMatroskaHeaders").sizeInBytes + Int64(URLCache.shared.currentDiskUsage)
        URLCache.shared.removeAllCachedResponses()
        await catalog?.clearCache()
        await cache.clear()
        await MatroskaHeaderCache.shared.clear()
        forgetPlayedFiles()
        await ImagePipeline.shared.clearMemoryCache()
        await WebDAVClient.clearDirectoryCache()
        showToast(before > 0 ? "Cache cleared: \(ByteCountFormatter.string(fromByteCount: before, countStyle: .file)) freed" : "Cache cleared")
    }

    /// The on-device library as a JSON file in the temp directory, ready for a ShareLink.
    func exportTrackingData() -> URL? {
        guard let data = try? TrackingExport(library: localLibrary).json() else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Marquee Tracking Data.json")
        do { try data.write(to: url, options: .atomic) } catch { return nil }
        return url
    }

    // MARK: Media server index

    func refreshServerIndex() async {
        let task = Task { await self.readServerIndex() }
        serverIndexing = task
        await task.value
    }

    private func readServerIndex() async {
        let servers = mediaServers
        guard !servers.isEmpty else {
            await serverIndex.replace(with: [])
            serverHoldings = ServerHoldings()
            return
        }
        let (items, silent) = await withTaskGroup(of: (String, [MediaServerItem]?).self) { group in
            for server in servers { group.addTask { (server.providerID, try? await server.catalogue()) } }
            var all: [MediaServerItem] = [], silent: Set<String> = []
            for await (id, titles) in group {
                if let titles { all += titles } else { silent.insert(id) }
            }
            return (all, silent)
        }
        await serverIndex.replace(with: items, silent: silent)
        // Up Next may have been put together before there was anything to look its shows up in.
        if catalog == nil, continueWatchingIsBuilt { await rebuildContinueWatching(keepingRecalled: true) }
        let held = await serverIndex.held
        guard held != serverHoldings else { return }
        serverHoldings = held
        contentVersion += 1
    }

    // MARK: Ratings

    /// The viewer's own score for a title, 1–10.
    func rating(for item: MediaItem) -> Int? {
        item.key.flatMap { localLibrary.ratings[$0.description]?.value }
    }

    /// Scores a title (nil clears it): kept on the device, and sent to Trakt or Simkl when one is the tracker.
    func rate(_ item: MediaItem, _ value: Int?) async {
        await local.setRating(value, for: item)
        guard let service = tracker as? RatingService else { return }
        do {
            try await service.rate(item, rating: value)
        } catch {
            guard await !keepForLater(.rating(value), of: item, service: tracker.kind.rawValue, name: tracker.kind.displayName, after: error) else { return }
            showToast("Couldn't send the rating to \(settings.account.tracker.displayName).")
        }
    }

    // MARK: Changes a service hasn't heard yet

    /// Keeps a change to send later when the service couldn't be reached, and says so. False when it was refused, which
    /// asking again wouldn't change, or when nothing is there to tell (this device and media servers).
    private func keepForLater(_ change: PendingUpdate.Change, of item: MediaItem, service: String, name: String, after error: Error) async -> Bool {
        guard TrackingOutbox.waits(for: error), service != ListDestination.local.rawValue, service != ListDestination.mediaServer.rawValue else { return false }
        await outbox.add(PendingUpdate(change, of: item, for: service))
        showToast("Saved. \(name) will be updated when it can be reached.")
        retryLibrary()
        return true
    }

    private func keepForLater(_ change: PendingUpdate.Change, of item: MediaItem, for destination: ListDestination, after error: Error) async -> Bool {
        await keepForLater(change, of: item, service: destination.rawValue, name: destination.displayName, after: error)
    }

    /// Tells the services in use what they missed, in order. Returns what one of them refused.
    private func sendPendingUpdates() async -> Error? {
        let tracker = self.tracker
        let lists = [settings.account.watchlistDestination, settings.account.favouritesDestination]
        let services = Dictionary(lists.map { ($0.rawValue, listService(for: $0)) }, uniquingKeysWith: { a, _ in a })
        return await outbox.send(for: Set(services.keys).union([tracker.kind.rawValue])) { update in
            switch update.change {
            case .watched(let episodes) where update.service == tracker.kind.rawValue:
                try await tracker.markWatched(update.item, episodes: episodes, at: update.madeAt)
            case .unwatched(let episodes) where update.service == tracker.kind.rawValue:
                try await tracker.markUnwatched(update.item, episodes: episodes)
            case .rating(let value) where update.service == tracker.kind.rawValue:
                try await (tracker as? RatingService)?.rate(update.item, rating: value)
            case .watchlist(let listed): try await services[update.service]?.setWatchlisted(update.item, listed)
            case .favourite(let value): try await services[update.service]?.setFavourite(update.item, value)
            default: break
            }
        }
    }
}
