import Foundation

/// One immutable index per refresh. The UI can observe identity without comparing every channel.
public final class LiveLineup: Sendable {
    public let channels: [Channel]
    public let groups: [String]
    private let byGroup: [String: [Int]]
    private let byID: [String: Int]
    private let guideProviders: [IPTVProviderConfig]

    public init(_ input: [Channel] = [], guideProviders: [IPTVProviderConfig] = []) {
        let sorted = input.sorted { ($0.number ?? Int.max, $0.name, $0.id) < ($1.number ?? Int.max, $1.name, $1.id) }
        var byGroup = [String: [Int]](), byID = [String: Int]()
        var channels = [Channel](), groups = [String]()
        channels.reserveCapacity(sorted.count)
        for channel in sorted {
            if byGroup[channel.group] == nil { groups.append(channel.group) }
            // Some panels repeat one stream in several categories. Keep it in each, once.
            if let index = byID[channel.id] {
                if !byGroup[channel.group, default: []].contains(index) {
                    byGroup[channel.group, default: []].append(index)
                }
            } else {
                byID[channel.id] = channels.count
                byGroup[channel.group, default: []].append(channels.count)
                channels.append(channel)
            }
        }
        self.channels = channels
        self.groups = groups
        self.byID = byID
        self.byGroup = byGroup
        self.guideProviders = guideProviders
    }

    public func filtered(group: String?, favourites: Set<String>, favouritesOnly: Bool, search: String) async throws
        -> (visible: [Channel], hasFavourites: Bool) {
        let saved = favourites.compactMap { byID[$0] }.sorted()
        let list: [Channel]
        if favouritesOnly {
            list = saved.isEmpty ? channels : saved.map { channels[$0] }
        } else if let group {
            list = (byGroup[group] ?? []).map { channels[$0] }
        } else {
            list = channels
        }
        guard !search.isEmpty else { return (list, !saved.isEmpty) }
        let matches = try list.filter {
            try Task.checkCancellation()
            return $0.name.localizedCaseInsensitiveContains(search)
        }
        return (matches, !saved.isEmpty)
    }

    public static func load(_ providers: [IPTVProviderConfig], http: HTTPClient) async -> (lineup: LiveLineup, error: String?) {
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
            guard !Task.isCancelled else { return (LiveLineup(), nil) }
            return (LiveLineup(channels, guideProviders: guides), failure)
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
                if let guide { merged.merge(guide) }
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
