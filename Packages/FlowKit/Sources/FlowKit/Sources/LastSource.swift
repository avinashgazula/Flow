import Foundation

/// The source a title was last played from, remembered so the picker offers it first next time.
/// It describes the release, never its link: settings sync over iCloud and travel in Share Setup,
/// and a debrid or server URL is nobody else's business. For a show it's the release the last
/// episode came from, so the next episode is found in the same one.
public struct LastSource: Codable, Hashable, Sendable {
    public var providerID: String
    public var filename: String?
    public var bingeGroup: String?
    public var releaseGroup: String?
    public var resolution: VideoResolution
    public var quality: ReleaseQuality
    public var hdr: [String]
    public var date: Date

    public init(_ source: StreamSource, date: Date = Date()) {
        providerID = source.providerID
        filename = source.filename
        bingeGroup = source.bingeGroup
        releaseGroup = source.traits.releaseGroup
        resolution = source.traits.resolution
        quality = source.traits.quality
        hdr = source.traits.hdr
        self.date = date
    }

    /// From a description that came over a Marquee Account, which carries the release and never its link.
    public init(providerID: String, filename: String? = nil, bingeGroup: String? = nil, releaseGroup: String? = nil,
                resolution: VideoResolution = .unknown, quality: ReleaseQuality = .unknown, hdr: [String] = [], date: Date) {
        self.providerID = providerID
        self.filename = filename
        self.bingeGroup = bingeGroup
        self.releaseGroup = releaseGroup
        self.resolution = resolution
        self.quality = quality
        self.hdr = hdr
        self.date = date
    }

    /// The playable source in `list` that is this one again: the same file, else (another episode)
    /// the same add-on binge group, else the same release from the same provider. Nil when nothing
    /// is close enough, so the provider's own order stands.
    public func match(in list: [StreamSource]) -> StreamSource? {
        let candidates = list.filter { $0.isPlayable && $0.providerID == providerID }
        if let filename, let same = candidates.first(where: { $0.filename == filename }) { return same }
        if let bingeGroup, let same = candidates.first(where: { $0.bingeGroup == bingeGroup }) { return same }
        guard let releaseGroup else { return nil }
        return candidates.first {
            $0.traits.releaseGroup?.caseInsensitiveCompare(releaseGroup) == .orderedSame
                && $0.traits.resolution == resolution && $0.traits.quality == quality && Self.ranges($0.traits.hdr) == Self.ranges(hdr)
        }
    }

    /// The very file, not only the same release: safe to prepare, or to start, without seeing what else is offered.
    public func isSameFile(as source: StreamSource) -> Bool {
        guard let filename, !filename.isEmpty else { return false }
        return source.isPlayable && source.providerID == providerID && source.filename == filename
    }

    /// A release stored before HDR10 had its own badge says "HDR": the two name the same picture.
    private static func ranges(_ hdr: [String]) -> [String] { hdr.map { $0 == "HDR10" ? "HDR" : $0 } }

    /// Keeps the most recent `limit` titles, so the list never grows without end.
    public static func pruned(_ all: [String: LastSource], limit: Int = 300) -> [String: LastSource] {
        guard all.count > limit else { return all }
        return Dictionary(uniqueKeysWithValues: all.sorted { $0.value.date > $1.value.date }.prefix(limit).map { ($0.key, $0.value) })
    }
}
