import SwiftUI
import FlowKit

/// Where a title's details come from: TMDB when there's a key, otherwise the servers that hold it. Screens ask here rather
/// than of the catalogue, so a library with no key still has title pages, seasons, Up Next and search.
extension AppModel {
    /// A title's page. TMDB when there's a key; without one, the first server that has the title.
    func titleDetail(for item: MediaItem) async throws -> MediaDetail? {
        if let catalog, let id = item.ids.tmdb { return try await catalog.details(item.type, id: id) }
        return await serverDetail(for: item)
    }

    func serverDetail(for item: MediaItem) async -> MediaDetail? {
        for server in mediaServers {
            if let detail = try? await server.detail(for: item) {
                if let key = detail.item.key { serverMediaItems[key] = detail.item }
                return detail
            }
        }
        return nil
    }

    /// One season's episodes, from TMDB or the server.
    func seasonEpisodes(of show: MediaItem, season: Int) async -> [Episode] {
        if let catalog, let id = show.ids.tmdb { return (try? await catalog.season(showID: id, season: season)) ?? [] }
        for server in mediaServers {
            if let episodes = try? await server.episodes(for: show, season: season), !episodes.isEmpty { return episodes }
        }
        return []
    }

    /// Every season's episodes for a title page: the configured episode source with TMDB, the server without it.
    func allEpisodes(of detail: MediaDetail) async throws -> [Int: [Episode]] {
        if let provider = episodeProvider { return try await provider.episodes(for: detail.item, seasons: detail.seasons) }
        return await withTaskGroup(of: (Int, [Episode]).self) { group in
            for season in detail.seasons {
                let seasonNumber = season.number
                let show = detail.item
                group.addTask {
                    (seasonNumber, await self.seasonEpisodes(of: show, season: seasonNumber))
                }
            }
            var out: [Int: [Episode]] = [:]
            for await (seasonNumber, episodes) in group {
                out[seasonNumber] = episodes
            }
            return out
        }
    }

    /// A title by its key, for links, widgets and the Top Shelf.
    func lookupItem(_ key: MediaKey) async -> MediaItem? {
        if let catalog, let item = try? await catalog.item(key) { return item }
        // Without TMDB, or when it can't be reached: what the library or a server already described.
        if let known = serverMediaItems[key] ?? localLibrary.items[key.description] { return known }
        if let found = await serverIndex.items(for: key).first { return found.mediaItem }
        // A link can arrive as the app opens, before the servers' titles have been read. Saying it can't be opened then
        // would be wrong a second later.
        await wait(upTo: 15) { self.serverIndexing != nil }
        await serverIndexing?.value
        return await serverIndex.items(for: key).first.map(\.mediaItem)
    }

    /// What `hydrate` gives for keys without TMDB: what a server or the library already described, then the server index.
    func serverHydrate(_ keys: [MediaKey]) async -> [MediaItem] {
        var out: [MediaItem] = []
        for key in keys {
            if let item = serverMediaItems[key] ?? localLibrary.items[key.description] {
                out.append(item)
            } else if let found = await serverIndex.items(for: key).first {
                let item = found.mediaItem
                serverMediaItems[key] = item
                out.append(item)
            }
        }
        return out
    }

    /// Search without TMDB: each server's own search, titles only.
    func serverSearch(_ text: String) async -> [SearchResult] {
        let servers = mediaServers
        let found = await withTaskGroup(of: [MediaServerItem].self) { group in
            for server in servers { group.addTask { (try? await server.search(text)) ?? [] } }
            var all: [MediaServerItem] = []
            for await chunk in group { all += chunk }
            return all
        }
        return await displayItems(for: found).map { SearchResult.media($0) }
    }

    /// The servers' own Continue Watching and Next Up, for a library with no TMDB key to work Next Up out from. Their titles
    /// are kept so Up Next can show them without a lookup. Not `complete` when a server couldn't say: that isn't the same as
    /// having nothing in progress, and it is worth asking again.
    func serverProgress() async -> (items: [ServerProgress], complete: Bool) {
        guard !settings.mediaServers.trackOnlyWithTracker else { return ([], true) }
        let servers = mediaServers
        #if DEBUG
        // Whoever else is trying the public demo server shares its one account: where they stopped isn't the tests' place.
        let sharesPlaces = Self.usesTestServer
        #else
        let sharesPlaces = false
        #endif
        let (items, complete) = await withTaskGroup(of: [ServerProgress]?.self) { group in
            for server in servers {
                if !sharesPlaces { group.addTask { try? await server.inProgress(limit: 20) } }
                group.addTask { try? await server.nextUp(limit: 20) }
            }
            var all: [ServerProgress] = [], complete = true
            for await chunk in group { if let chunk { all += chunk } else { complete = false } }
            return (all, complete)
        }
        for item in items {
            guard let key = item.key, serverMediaItems[key] == nil else { continue }
            serverMediaItems[key] = item.title.mediaItem
        }
        return (items, complete)
    }
}
