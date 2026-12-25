import Foundation

/// One immutable index per refresh. The UI can observe identity without comparing every channel.
public final class LiveLineup: Sendable {
    public let channels: [Channel]
    public let groups: [String]
    /// Every language the channels are in, by name: a hundred or more in a public playlist.
    public let languages: [String]
    private let byGroup: [String: [Int]]
    private let byLanguage: [String: [Int]]
    private let groupsByLanguage: [String: [String]]
    private let byID: [String: Int]
    private let guideProviders: [IPTVProviderConfig]

    public init(_ input: [Channel] = [], guideProviders: [IPTVProviderConfig] = []) {
        let sorted = input.sorted { ($0.number ?? Int.max, $0.name, $0.id) < ($1.number ?? Int.max, $1.name, $1.id) }
        var byGroup = [String: [Int]](), byID = [String: Int]()
        var channels = [Channel](), groups = [String]()
        channels.reserveCapacity(sorted.count)
        for channel in sorted {
            // Some panels repeat one stream in several categories. Keep it in each, once.
            let repeated = byID[channel.id]
            let index = repeated ?? channels.count
            if repeated == nil {
                byID[channel.id] = index
                channels.append(channel)
            } else {
                // Kept with the channel, or filling in its languages, which builds this anew from `channels`, would lose them.
                channels[index].join(groupsOf: channel)
            }
            for group in channel.groups {
                if byGroup[group] == nil { groups.append(group) }
                if repeated == nil || !byGroup[group, default: []].contains(index) { byGroup[group, default: []].append(index) }
            }
        }
        var byLanguage = [String: [Int]]()
        for (index, channel) in channels.enumerated() {
            for language in Set(channel.languages ?? []) { byLanguage[language, default: []].append(index) }
        }
        self.channels = channels
        self.groups = groups
        self.languages = byLanguage.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        self.byLanguage = byLanguage
        // Worked out once: the group chips ask for it on every redraw.
        self.groupsByLanguage = byLanguage.mapValues { indices in
            let wanted = Set(indices.flatMap { channels[$0].groups })
            return groups.filter(wanted.contains)
        }
        self.byID = byID
        self.byGroup = byGroup
        self.guideProviders = guideProviders
    }

    /// A few languages to offer above the full list, which can run past a hundred and is a long walk with a remote: those
    /// of the given channels (favourites, then recently watched), then the device's own, that some channel is in.
    public func suggestedLanguages(channelIDs: [String], preferred: [String], limit: Int = 4) -> [String] {
        let fromChannels = channelIDs.compactMap { byID[$0] }.flatMap { channels[$0].languages ?? [] }
        var seen = Set<String>()
        return (fromChannels + preferred)
            .filter { byLanguage[$0] != nil && seen.insert($0).inserted }
            .prefix(limit)
            .map { $0 }
    }

    /// The groups that have a channel in `language`, in the lineup's order; every group without one.
    public func groups(in language: String?) -> [String] {
        language.flatMap { groupsByLanguage[$0] } ?? groups
    }

    /// How many channels each group has, in `language` when one is chosen.
    public func groupCounts(in language: String?) -> [String: Int] {
        guard let language, let indices = byLanguage[language] else { return byGroup.mapValues(\.count) }
        let wanted = Set(indices)
        return byGroup.compactMapValues { group in
            let count = group.reduce(0) { $0 + (wanted.contains($1) ? 1 : 0) }
            return count == 0 ? nil : count
        }
    }

    public func channelCount(in language: String) -> Int { byLanguage[language]?.count ?? 0 }

    /// The groups kept beside the picker, one press away: all of a short playlist's, otherwise the last few chosen. A provider
    /// can have hundreds, and a row of that many can't be read or walked with a remote.
    public static func shortcuts(groups: [String], recent: [String], limit: Int = 8) -> [String] {
        guard groups.count > limit else { return groups }
        let known = Set(groups)
        return Array(recent.filter(known.contains).prefix(limit / 2))
    }

    /// `recent` with `group` at its start, once.
    public static func remembering(_ group: String, in recent: [String], limit: Int = 12) -> [String] {
        Array(([group] + recent.filter { $0 != group }).prefix(limit))
    }

    /// The channels either side of `id`, for the player's own list: a menu can't hold ten thousand, and the first few
    /// hundred leave out the one that is on. The whole list when it is short, its start when `id` isn't in it.
    public static func nearby<C: RandomAccessCollection>(_ channels: C, to id: String, limit: Int = 200) -> C.SubSequence where C.Element == Channel {
        guard channels.count > limit else { return channels[...] }
        let position = channels.firstIndex { $0.id == id }.map { channels.distance(from: channels.startIndex, to: $0) } ?? 0
        let start = min(max(0, position - limit / 2), channels.count - limit)
        let lower = channels.index(channels.startIndex, offsetBy: start)
        return channels[lower..<channels.index(lower, offsetBy: limit)]
    }

    /// The channels to show. A language narrows everything, favourites included; one no channel is in is ignored.
    public func filtered(group: String?, favourites: Set<String>, favouritesOnly: Bool, search: String, language: String? = nil) async throws
        -> (visible: [Channel], hasFavourites: Bool) {
        let inLanguage = language.flatMap { byLanguage[$0] }.map(Set.init)
        let keep: (Int) -> Bool = { inLanguage?.contains($0) ?? true }
        let saved = favourites.compactMap { byID[$0] }.filter(keep).sorted()
        let list: [Channel]
        if favouritesOnly {
            list = saved.isEmpty ? (inLanguage.map { $0.sorted().map { channels[$0] } } ?? channels) : saved.map { channels[$0] }
        } else if let group {
            list = (byGroup[group] ?? []).filter(keep).map { channels[$0] }
        } else {
            list = inLanguage.map { $0.sorted().map { channels[$0] } } ?? channels
        }
        guard !search.isEmpty else { return (list, !saved.isEmpty) }
        let matches = try list.filter {
            try Task.checkCancellation()
            return $0.name.localizedCaseInsensitiveContains(search)
        }
        return (matches, !saved.isEmpty)
    }

    /// Every provider's channels, as their playlists give them. Languages from iptv-org come after, from `withLanguages`,
    /// so the first channels never wait on a download that only fills in a menu.
    public static func load(_ providers: [IPTVProviderConfig], http: HTTPClient) async -> (lineup: LiveLineup, error: String?) {
        let loaded = await loadChannels(providers, http: http)
        return (LiveLineup(loaded.channels, guideProviders: loaded.guides), loaded.error)
    }

    /// This lineup with languages from iptv-org's list filled in, or nil when no channel needs it, the list can't be
    /// had, or the task was cancelled. Rebuilding the indexes of a large lineup is real work: call it off the main actor.
    public func withLanguages(http: HTTPClient, cache: JSONFileStore) async -> LiveLineup? {
        guard LiveLanguages.needsTable(channels), !Task.isCancelled,
              let table = await LiveLanguages.table(http: http, cache: cache), !Task.isCancelled else { return nil }
        let filled = LiveLanguages.filling(channels, from: table)
        guard !Task.isCancelled, filled != channels else { return nil }
        return LiveLineup(filled, guideProviders: guideProviders)
    }

    private static func loadChannels(_ providers: [IPTVProviderConfig], http: HTTPClient) async -> (channels: [Channel], guides: [IPTVProviderConfig], error: String?) {
        await withTaskGroup(of: Result<([Channel], IPTVProviderConfig?), Error>.self) { group in
            for provider in providers {
                group.addTask {
                    do {
                        if provider.kind == .xtream {
                            let channels = try await XtreamClient(config: provider, http: http).channels()
                            return .success((channels, provider))
                        }
                        let playlist = try await M3UProvider(config: provider, http: http).playlist()
                        var resolved = provider
                        resolved.epgURL = provider.epgURL ?? playlist.epgURL
                        return .success((playlist.channels, resolved.epgURL == nil ? nil : resolved))
                    } catch { return .failure(error) }
                }
            }
            var channels = [Channel](), guides = [IPTVProviderConfig]()
            var failure: String?
            for await result in group {
                switch result {
                case let .success((rows, provider)):
                    channels += rows
                    if let provider { guides.append(provider) }
                case let .failure(error): failure = failure ?? error.localizedDescription
                }
            }
            guard !Task.isCancelled else { return ([], [], nil) }
            return (channels, guides, failure)
        }
    }

    public func guide(window: ClosedRange<Date>, http: HTTPClient) async -> (EPG, complete: Bool) {
        await withTaskGroup(of: EPG?.self) { group in
            for provider in guideProviders {
                group.addTask {
                    let client: IPTVProvider = provider.kind == .xtream
                        ? XtreamClient(config: provider, http: http)
                        : M3UProvider(config: provider, http: http)
                    return try? await client.epg(window: window)
                }
            }
            var merged = EPG(), complete = true
            for await guide in group {
                if Task.isCancelled { return (EPG(), false) }
                if let guide {
                    merged.merge(guide)
                    if guide.isPartial { complete = false }
                }
                else { complete = false }
            }
            return (merged, complete)
        }
    }
}

/// Keep both columns of the nested tvOS guide bounded, even for five-digit lineups.
public struct LiveGuidePage: Sendable {
    public let range: Range<Int>
    public let index: Int
    public let last: Int

    public init(count: Int, index: Int, paged: Bool) {
        let size = paged ? 48 : max(1, count)
        last = max(0, count - 1) / size
        self.index = min(max(0, index), last)
        let start = self.index * size
        range = start..<min(count, start + size)
    }
}
