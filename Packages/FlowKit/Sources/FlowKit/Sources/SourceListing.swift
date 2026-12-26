import Foundation

/// What a row of the source list shows, worked out from what is known of a file. The list is read to choose between files
/// of the same film, so a row leads with what tells them apart: the picture and sound formats, then size and speed.
public struct SourceBadge: Hashable, Sendable {
    public var text: String
    /// Dolby Vision, the one worth finding at a glance: drawn solid, where the rest are outlined.
    public var isSolid: Bool

    public init(_ text: String, isSolid: Bool = false) {
        self.text = text
        self.isSolid = isSolid
    }

    /// The best picture format and the best sound, at most one of each: "Dolby Vision" and "Atmos 7.1". A Dolby Vision file
    /// that also carries HDR10 says only the first. Ordinary sound (AAC, Dolby Digital) isn't worth a badge.
    public static func badges(for traits: StreamTraits) -> [SourceBadge] {
        var out: [SourceBadge] = []
        if let format = ["DV", "HDR10+", "HDR10", "HDR", "HLG"].first(where: traits.hdr.contains) {
            out.append(SourceBadge(Reel.hdrName(format), isSolid: format == "DV"))
        }
        if let sound = premiumSound(traits.audioCodec) {
            out.append(SourceBadge([sound, traits.audioChannels].compactMap { $0 }.joined(separator: " ")))
        }
        return out
    }

    static func premiumSound(_ codec: String?) -> String? {
        switch codec {
        case "Atmos", "TrueHD Atmos": return "Atmos"
        case "DTS-HD MA": return "DTS-HD"
        case "TrueHD", "DTS:X": return codec
        default: return nil
        }
    }
}

public enum SourceListing {
    /// "Remux", "Blu-ray", "Web": a release's kind in ordinary words. Nil when it isn't known.
    public static func kind(_ quality: ReleaseQuality) -> String? {
        switch quality {
        case .unknown: return nil
        case .remux: return "Remux"
        case .bluray: return "Blu-ray"
        case .webdl: return "Web"
        case .webrip: return "Web Rip"
        case .hdtv: return "TV"
        case .cam: return "Cam"
        case .telesync: return "Telesync"
        case .telecine: return "Telecine"
        case .screener: return "Screener"
        }
    }

    /// "54.9 GB", or "812 MB".
    public static func size(_ bytes: Int64) -> String {
        let gb = Double(bytes) / 1_073_741_824
        return gb >= 1 ? String(format: "%.1f GB", gb) : String(format: "%.0f MB", Double(bytes) / 1_048_576)
    }

    /// "53 Mbps": what a connection has to keep up to play the file, from its size and the film's length. Nil when either
    /// isn't known, and when the answer is too large to be one film or episode (the size of a whole season, say).
    public static func speed(bytes: Int64?, minutes: Int?) -> String? {
        guard let bytes, bytes > 0, let minutes, minutes > 0 else { return nil }
        let mbps = Double(bytes) * 8 / Double(minutes * 60) / 1_000_000
        guard mbps < 200 else { return nil }
        return mbps < 1 ? "Under 1 Mbps" : "\(Int(mbps.rounded())) Mbps"
    }

    /// "English, Japanese": what a file is spoken in, the viewer's own language first (its code). Three are named and the rest counted.
    public static func languages(_ all: [String], first: String? = nil) -> String? {
        var named = all.filter { $0 != "Multi" }
        guard !named.isEmpty else { return all.isEmpty ? nil : "Several languages" }
        let own = first.map { LanguageName.display(TrackSelection.primaryLanguage($0)).lowercased() }
        if let index = named.firstIndex(where: { $0.lowercased() == own }) { named.insert(named.remove(at: index), at: 0) }
        return named.prefix(3).joined(separator: ", ") + (named.count > 3 ? " +\(named.count - 3)" : "")
    }

    /// One line of the list: a file, and any others that differ from it in nothing a viewer could see.
    public struct Entry: Hashable, Sendable, Identifiable {
        public var source: StreamSource
        public var others: [StreamSource]
        public var id: String { source.id }

        public init(source: StreamSource, others: [StreamSource] = []) {
            self.source = source
            self.others = others
        }
    }

    /// A stretch of the list under one heading.
    public struct Group: Hashable, Sendable {
        public var resolution: VideoResolution
        public var entries: [Entry]
    }

    /// One provider's files by resolution. The order it gave them in is kept inside each group, and the groups follow the
    /// first of each, so the file that would play is still the first in the list.
    public static func groups(_ sources: [StreamSource]) -> [Group] {
        var groups: [Group] = []
        for source in sources {
            let index = groups.firstIndex { $0.resolution == source.traits.resolution } ?? {
                groups.append(Group(resolution: source.traits.resolution, entries: []))
                return groups.count - 1
            }()
            if let twin = groups[index].entries.firstIndex(where: { isTwin($0.source, source) }) {
                groups[index].entries[twin].others.append(source)
            } else {
                groups[index].entries.append(Entry(source: source, others: []))
            }
        }
        return groups
    }

    /// The same film from two places: the same kind, formats and languages, and sizes that read the same. Files whose size
    /// isn't known are never taken for twins, nor is one that plays for one that doesn't.
    static func isTwin(_ a: StreamSource, _ b: StreamSource) -> Bool {
        guard let first = a.traits.sizeBytes, let second = b.traits.sizeBytes, size(first) == size(second) else { return false }
        return a.isPlayable && b.isPlayable && a.providerID == b.providerID && a.traits.resolution == b.traits.resolution
            && a.traits.quality == b.traits.quality && a.traits.isCached == b.traits.isCached && a.traits.languages == b.traits.languages
            && a.traits.videoCodec == b.traits.videoCodec && SourceBadge.badges(for: a.traits) == SourceBadge.badges(for: b.traits)
    }
}

extension SourceRanker {
    /// Auto-Play set to Highest Quality: the best picture and sound this device can play, whoever offers it. What the
    /// viewer hears comes first (their language), then what starts at once, then resolution, HDR, the kind of release, the
    /// sound and at last the size.
    public static func highestQuality(_ ranked: [StreamSource], prefersHDR: Bool = true, decodesAV1: Bool = true, decodesLosslessAudio: Bool = true,
                                      preferredAudioLanguage: String? = nil) -> StreamSource? {
        let target = TrackSelection.wantedLanguage(preferredAudioLanguage, original: nil).map { LanguageName.display(TrackSelection.primaryLanguage($0)).lowercased() }
        func score(_ s: StreamSource) -> [Int64] {
            let t = s.traits
            let speaks = target.map { wanted in t.languages.isEmpty || t.languages.contains { $0 == "Multi" || $0.lowercased() == wanted } } ?? true
            let plays = (decodesAV1 || !isAV1(s)) && (decodesLosslessAudio || !needsAudioDecoder(s))
            let hdr = t.hdr.contains("DV") ? 3 : t.hdr.contains("HDR10+") ? 2 : t.hdr.isEmpty ? 0 : 1
            let kind = ReleaseQuality.allCases.firstIndex(of: t.quality) ?? 0
            let sound: Int64 = switch t.audioCodec {
            case "TrueHD Atmos": 4
            case "Atmos", "DTS:X": 3
            case "TrueHD", "DTS-HD MA", "FLAC": 2
            case "DD+", "DTS": 1
            default: 0
            }
            return [t.quality.isCinemaCapture ? 0 : 1, plays ? 1 : 0, speaks ? 1 : 0, t.isCached == false ? 0 : 1, Int64(t.resolution.rawValue),
                    Int64(prefersHDR ? hdr : -min(hdr, 1)), Int64(kind), sound, t.sizeBytes ?? 0]
        }
        var best: (source: StreamSource, score: [Int64])?
        // The first of equals stays, so the list's own order settles a tie.
        for source in ranked where source.isPlayable {
            let its = score(source)
            if let current = best, !current.score.lexicographicallyPrecedes(its) { continue }
            best = (source, its)
        }
        return best?.source
    }
}
