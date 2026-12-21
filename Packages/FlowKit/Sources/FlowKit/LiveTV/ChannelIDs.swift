import Foundation

/// How a playlist's channels are named in the viewer's favourites and recents. An M3U gives a channel no id of its own, and
/// its place in the list won't do for one: a single channel added at the top would move every other, and with them every
/// favourite. The website keeps the same rule (web/src/lib/livetv/channelIDs.ts, testdata/contracts/live-channel-ids.json),
/// since favourites travel between the two.
public struct ChannelIDs {
    private var seen: [String: Int] = [:]

    public init() {}

    /// The next channel's id: its guide id and its name. A playlist that lists the same pair again numbers the repeats.
    public mutating func next(providerID: String, tvgID: String?, name: String) -> String {
        let id = "\(providerID):\(tvgID ?? "")|\(name)"
        let count = (seen[id] ?? 0) + 1
        seen[id] = count
        return count == 1 ? id : "\(id)#\(count)"
    }

    /// `saved` with ids that no longer name a channel moved to the one they meant: ids from before this rule
    /// (`provider:guide id or name:place in the list`), and channels whose name has changed but not their guide id. An id
    /// nothing answers to stays as it is, since its provider may only be out of reach today.
    public static func current(_ saved: [String], in channels: [Channel]) -> [String] {
        let known = Set(channels.map(\.id))
        guard saved.contains(where: { !known.contains($0) }) else { return saved }
        let byProvider = Dictionary(grouping: channels, by: \.providerID)
        var taken = Set<String>()
        return saved.compactMap { id in
            let now = known.contains(id) ? id : (meant(by: id, byProvider: byProvider) ?? id)
            return taken.insert(now).inserted ? now : nil
        }
    }

    private static func meant(by id: String, byProvider: [String: [Channel]]) -> String? {
        for (provider, channels) in byProvider where id.hasPrefix(provider + ":") {
            let rest = id.dropFirst(provider.count + 1)
            if let bar = rest.firstIndex(of: "|") {
                let tvgID = rest[..<bar]
                guard !tvgID.isEmpty else { return nil }
                let same = channels.filter { $0.epgID.map { $0 == tvgID } ?? false }
                return same.count == 1 ? same[0].id : nil
            }
            guard let colon = rest.lastIndex(of: ":"), let place = Int(rest[rest.index(after: colon)...]) else { return nil }
            let key = rest[..<colon]
            // Several channels can share a guide id (an HD and an SD one): the nearest to where it was is the likeliest.
            return channels.filter { $0.playlistIndex != nil && ($0.epgID ?? $0.name) == key }
                .min { (abs($0.playlistIndex! - place), $0.playlistIndex!) < (abs($1.playlistIndex! - place), $1.playlistIndex!) }?.id
        }
        return nil
    }
}
