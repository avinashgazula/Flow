import Foundation

/// The chips above the source list, as the website's picker: show one resolution or one provider for this look at the
/// list. Not a setting; it starts at All each time the picker opens, and never changes what auto-play or the player's
/// fallbacks use. Pure, so the choices and the counts are tested.
public enum SourceQuickFilter: Hashable, Sendable {
    case all
    case cached
    case resolution(VideoResolution)
    case dolbyVision
    /// Files up to this many gigabytes.
    case under(Int)
    case provider(String)

    public struct ProviderChip: Hashable, Sendable, Identifiable {
        public var id: String
        public var name: String
    }

    /// True when the source starts immediately without waiting on uncached torrents (direct server, IPTV, WebDAV, or cached debrid).
    public static func isInstant(_ source: StreamSource) -> Bool {
        source.isPlayable && (source.category != .addons || source.traits.isCached == true)
    }

    /// The resolutions on offer, highest first. Sources that don't say theirs have no chip.
    public static func resolutions(in sources: [StreamSource]) -> [VideoResolution] {
        Set(sources.map(\.traits.resolution)).filter { $0 != .unknown }.sorted(by: >)
    }

    /// Whether some have Dolby Vision and some don't.
    public static func hasDolbyVisionChoice(in sources: [StreamSource]) -> Bool {
        sources.contains { $0.traits.hdr.contains("DV") } && sources.contains { !$0.traits.hdr.contains("DV") }
    }

    /// A size that leaves out the large files, for a slow connection or mobile data: a round number no more than a third of
    /// the largest. Nil when nothing would be left, or nothing left out.
    public static func smallerSize(in sources: [StreamSource]) -> Int? {
        let sizes = sources.compactMap(\.traits.sizeBytes).map { Double($0) / 1_073_741_824 }
        guard let largest = sizes.max(), let limit = [40, 25, 15, 10, 5, 2].first(where: { Double($0) <= largest / 3 }) else { return nil }
        return sizes.contains { $0 <= Double(limit) } ? limit : nil
    }

    /// The providers that answered with something, in the order their sources are listed. Two providers can share
    /// a name, so the chip is the provider's ID.
    public static func providers(in sources: [StreamSource]) -> [ProviderChip] {
        var seen = Set<String>()
        return sources.compactMap { source in
            seen.insert(source.providerID).inserted ? ProviderChip(id: source.providerID, name: source.providerName) : nil
        }
    }

    /// True when both instant-playing and uncached/non-instant sources are present.
    public static func hasCachedChoice(in sources: [StreamSource]) -> Bool {
        sources.contains(where: isInstant) && sources.contains(where: { !isInstant($0) })
    }

    /// Chips only help when there is something to choose between.
    public static func hasChoices(in sources: [StreamSource]) -> Bool {
        resolutions(in: sources).count > 1 || hasDolbyVisionChoice(in: sources) || smallerSize(in: sources) != nil || providers(in: sources).count > 1 || hasCachedChoice(in: sources)
    }

    public func apply(to sources: [StreamSource]) -> [StreamSource] {
        switch self {
        case .all: return sources
        case .cached: return sources.filter(Self.isInstant)
        case .resolution(let resolution): return sources.filter { $0.traits.resolution == resolution }
        case .dolbyVision: return sources.filter { $0.traits.hdr.contains("DV") }
        case .under(let gigabytes): return sources.filter { $0.traits.sizeBytes.map { Double($0) / 1_073_741_824 <= Double(gigabytes) } ?? false }
        case .provider(let id): return sources.filter { $0.providerID == id }
        }
    }

    /// How many of what the providers found the picker's settings left out (resolution cap, filters, result cap).
    public static func hiddenCount(found: [StreamSource], shown: [StreamSource]) -> Int {
        max(0, found.count - shown.count)
    }
}
