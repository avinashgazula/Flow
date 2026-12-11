import Foundation

/// Extracts quality traits from free-form stream text (add-on titles, filenames, server media info).
public enum StreamParser {
    private static func compile(_ pattern: String, caseInsensitive: Bool = false) -> NSRegularExpression {
        // Every pattern here is a static literal; failing compilation is a programmer error.
        try! NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : [])
    }

    private enum Regex {
        static let audioChannels = compile(#"(?<!\d)([257]\.[01])(?!\d)"#)
        static let seeders = compile(#"(?:👤|seeders?:?|seeds?:?)\s*(\d+)"#)
        static let bitDepth10 = compile(#"\b10[ -]?bit\b"#)
        static let releaseGroup = compile(#"-([a-z0-9]{2,12})(?:\.(?:mkv|mp4|avi|m4v|ts))?\s*$"#)
        static let size = compile(#"(\d+(?:[.,]\d+)?)\s*(tb|tib|gb|gib|mb|mib)\b"#)

        static let res4k = compile(#"\b(2160p|4k|uhd)\b"#)
        static let res1440 = compile(#"\b1440p\b"#)
        static let res1080 = compile(#"\b(1080p|1080i|fhd)\b"#)
        static let res720 = compile(#"\b720p\b"#)
        static let resSD = compile(#"\b(480p|576p|360p|sd|dvdrip)\b"#)

        static let qRemux = compile(#"\bremux\b"#)
        static let qBluray = compile(#"\b(blu-?ray|bdrip|brrip|bdremux|bd25|bd50)\b"#)
        static let qWebDL = compile(#"\b(web-?dl|webdl|web dl|amzn|nf|dsnp|atvp|hmax)\b"#)
        static let qWebRip = compile(#"\b(web-?rip|webrip)\b"#)
        static let qWeb = compile(#"\bweb\b"#)
        static let qHDTV = compile(#"\b(hdtv|pdtv|dsr)\b"#)
        static let qCAM = compile(#"\b(hd-?cam|cam-?rip|cam)\b"#)
        static let qTS = compile(#"\b(hd-?ts|telesync|ts|pdvd)\b"#)
        static let qTC = compile(#"\b(hd-?tc|telecine|tc)\b"#)
        static let qSCR = compile(#"\b(dvd-?scr|screener|scr)\b"#)

        static let codecHEVC = compile(#"\b(x265|h\.?265|hevc)\b"#)
        static let codecH264 = compile(#"\b(x264|h\.?264|avc)\b"#)
        static let codecAV1 = compile(#"\bav1\b"#)
        static let codecVP9 = compile(#"\bvp9\b"#)
        static let codecXviD = compile(#"\b(xvid|divx)\b"#)

        static let hdrDV = compile(#"\b(dolby ?vision|dovi|dv)\b"#)
        static let hdr10Plus = compile(#"\bhdr10\+|hdr10plus"#)
        static let hdr10 = compile(#"\bhdr10\b"#)
        static let hdr = compile(#"\bhdr\b"#)
        static let hlg = compile(#"\bhlg\b"#)

        static let atmos = compile(#"\batmos\b"#)
        static let trueHD = compile(#"\btruehd\b"#)
        static let dtsHDMA = compile(#"\bdts-?hd(\.| )?ma\b"#)
        static let dtsX = compile(#"\bdts-?x\b"#)
        static let dts = compile(#"\bdts\b"#)
        static let ddPlus = compile(#"(\bddp|\bdd\+|\be-?ac-?3\b|\beac3\b|\bdolby digital plus)"#)
        static let dd = compile(#"(\bdd(?![+p])(?=\d|\b)|\b(?<!e-?)ac-?3\b|\bdolby digital(?! plus))"#)
        static let aac = compile(#"\baac\b"#)
        static let flac = compile(#"\bflac\b"#)
        static let opus = compile(#"\bopus\b"#)
        static let mp3 = compile(#"\bmp3\b"#)

        static let cachedMarker = compile(#"\[(rd|ad|pm|tb|dl|ed|oc|pkp|tr|eb)\+\]"#)
        static let cachedWord = compile(#"\b(instant|cached)\b"#)
        static let uncachedMarker = compile(#"\[(rd|ad|pm|tb|dl|ed|oc|pkp|tr|eb)( download|⏳)?\]"#)
        static let uncachedWord = compile(#"\buncached\b"#)

        static let epPatterns = [
            compile(#"s(\d{1,2})[ ._-]?e(\d{1,3})"#),
            compile(#"\b(\d{1,2})x(\d{2,3})\b"#),
            compile(#"season[ ._-]?(\d{1,2})[ ._-]*episode[ ._-]?(\d{1,3})"#),
        ]
        static let yearInTitle = compile(#"(?:^|[\s(\[])((?:19|20)\d{2})(?=[\s)\]]|$)"#)
        static let epOrResCutoff = compile(#"\b(s\d{1,2}e\d{1,3}|\d{3,4}p|season \d+)\b"#, caseInsensitive: true)
    }

    private struct LanguageMatcher {
        let name: String
        let literals: [String]
        let regex: NSRegularExpression?
    }

    private static let languageMatchers: [LanguageMatcher] = [
        LanguageMatcher(name: "English", literals: ["english", "🇬🇧", "🇺🇸"], regex: compile(#"\beng\b"#)),
        LanguageMatcher(name: "Hindi", literals: ["hindi", "🇮🇳"], regex: compile(#"\bhin\b"#)),
        LanguageMatcher(name: "Tamil", literals: ["tamil"], regex: compile(#"\btam\b"#)),
        LanguageMatcher(name: "Telugu", literals: ["telugu"], regex: compile(#"\btel\b"#)),
        LanguageMatcher(name: "Malayalam", literals: ["malayalam"], regex: compile(#"\bmal\b"#)),
        LanguageMatcher(name: "Kannada", literals: ["kannada"], regex: compile(#"\bkan\b"#)),
        LanguageMatcher(name: "Bengali", literals: ["bengali"], regex: compile(#"\bben\b"#)),
        LanguageMatcher(name: "Spanish", literals: ["spanish", "español", "castellano", "latino", "🇪🇸", "🇲🇽"], regex: compile(#"\bspa\b"#)),
        LanguageMatcher(name: "French", literals: ["french", "français", "🇫🇷"], regex: compile(#"\b(?:vff|vf|fre)\b"#)),
        LanguageMatcher(name: "German", literals: ["german", "deutsch", "🇩🇪"], regex: compile(#"\bger\b"#)),
        LanguageMatcher(name: "Italian", literals: ["italian", "italiano", "🇮🇹"], regex: compile(#"\bita\b"#)),
        LanguageMatcher(name: "Portuguese", literals: ["portuguese", "português", "🇧🇷", "🇵🇹"], regex: compile(#"\bpor\b"#)),
        LanguageMatcher(name: "Russian", literals: ["russian", "🇷🇺"], regex: compile(#"\brus\b"#)),
        LanguageMatcher(name: "Japanese", literals: ["japanese", "🇯🇵"], regex: compile(#"\bjpn\b"#)),
        LanguageMatcher(name: "Korean", literals: ["korean", "🇰🇷"], regex: compile(#"\bkor\b"#)),
        LanguageMatcher(name: "Chinese", literals: ["chinese", "mandarin", "cantonese", "🇨🇳"], regex: compile(#"\bchi\b"#)),
        LanguageMatcher(name: "Arabic", literals: ["arabic", "🇸🇦"], regex: compile(#"\bara\b"#)),
        LanguageMatcher(name: "Turkish", literals: ["turkish", "🇹🇷"], regex: compile(#"\btur\b"#)),
        LanguageMatcher(name: "Polish", literals: ["polish", "🇵🇱"], regex: compile(#"\bpol\b"#)),
        LanguageMatcher(name: "Dutch", literals: ["dutch", "🇳🇱"], regex: compile(#"\bdut\b"#)),
        LanguageMatcher(name: "Multi", literals: ["dual audio"], regex: compile(#"\b(?:multi|dual)\b"#)),
    ]

    public static func parse(_ texts: String?...) -> StreamTraits {
        parse(texts.compactMap { $0 }.joined(separator: "\n"))
    }

    public static func parse(_ text: String) -> StreamTraits {
        var t = StreamTraits()
        let lower = text.lowercased()
        let fullRange = NSRange(location: 0, length: lower.utf16.count)
        t.resolution = resolution(lower, range: fullRange)
        t.quality = quality(lower, range: fullRange)
        t.videoCodec = videoCodec(lower, range: fullRange)
        t.hdr = hdr(lower, range: fullRange)
        t.audioCodec = audioCodec(lower, range: fullRange)
        t.audioChannels = firstMatch(Regex.audioChannels, in: lower, range: fullRange)
        t.sizeBytes = size(lower, range: fullRange)
        t.languages = languages(lower, range: fullRange)
        t.isCached = cached(lower, range: fullRange)
        t.seeders = firstMatch(Regex.seeders, in: lower, range: fullRange).flatMap { Int($0) }
        if matches(Regex.bitDepth10, lower, range: fullRange) { t.bitDepth = 10 }
        if let line = lower.split(separator: "\n", omittingEmptySubsequences: false).first(where: { $0.contains(".mkv") || $0.contains(".mp4") }) {
            let s = String(line)
            t.releaseGroup = firstMatch(Regex.releaseGroup, in: s, range: NSRange(location: 0, length: s.utf16.count))
        }
        return t
    }

    @inline(__always)
    private static func matches(_ regex: NSRegularExpression, _ text: String, range: NSRange) -> Bool {
        regex.firstMatch(in: text, options: [], range: range) != nil
    }

    @inline(__always)
    private static func firstMatch(_ regex: NSRegularExpression, in text: String, range: NSRange) -> String? {
        guard let match = regex.firstMatch(in: text, options: [], range: range) else { return nil }
        let group = match.numberOfRanges > 1 ? match.range(at: 1) : match.range
        guard let r = Range(group, in: text) else { return nil }
        return String(text[r])
    }

    static func matches(_ pattern: String, _ text: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func first(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        return firstMatch(regex, in: text, range: NSRange(text.startIndex..., in: text))
    }

    static func resolution(_ s: String) -> VideoResolution {
        resolution(s, range: NSRange(location: 0, length: s.utf16.count))
    }

    private static func resolution(_ s: String, range: NSRange) -> VideoResolution {
        if matches(Regex.res4k, s, range: range) || s.contains("✨ 4k") { return .uhd4k }
        if matches(Regex.res1440, s, range: range) { return .uhd1440 }
        if matches(Regex.res1080, s, range: range) { return .hd1080 }
        if matches(Regex.res720, s, range: range) { return .hd720 }
        if matches(Regex.resSD, s, range: range) { return .sd }
        return .unknown
    }

    static func quality(_ s: String) -> ReleaseQuality {
        quality(s, range: NSRange(location: 0, length: s.utf16.count))
    }

    private static func quality(_ s: String, range: NSRange) -> ReleaseQuality {
        if matches(Regex.qRemux, s, range: range) { return .remux }
        if matches(Regex.qBluray, s, range: range) { return .bluray }
        if matches(Regex.qWebDL, s, range: range) { return .webdl }
        if matches(Regex.qWebRip, s, range: range) { return .webrip }
        if matches(Regex.qWeb, s, range: range) { return .webdl }
        if matches(Regex.qHDTV, s, range: range) { return .hdtv }
        if matches(Regex.qCAM, s, range: range) { return .cam }
        if matches(Regex.qTS, s, range: range) { return .telesync }
        if matches(Regex.qTC, s, range: range) { return .telecine }
        if matches(Regex.qSCR, s, range: range) { return .screener }
        return .unknown
    }

    static func videoCodec(_ s: String) -> String? {
        videoCodec(s, range: NSRange(location: 0, length: s.utf16.count))
    }

    private static func videoCodec(_ s: String, range: NSRange) -> String? {
        if matches(Regex.codecHEVC, s, range: range) { return "HEVC" }
        if matches(Regex.codecH264, s, range: range) { return "H264" }
        if matches(Regex.codecAV1, s, range: range) { return "AV1" }
        if matches(Regex.codecVP9, s, range: range) { return "VP9" }
        if matches(Regex.codecXviD, s, range: range) { return "XviD" }
        return nil
    }

    static func hdr(_ s: String) -> [String] {
        hdr(s, range: NSRange(location: 0, length: s.utf16.count))
    }

    private static func hdr(_ s: String, range: NSRange) -> [String] {
        var out: [String] = []
        if matches(Regex.hdrDV, s, range: range) { out.append("DV") }
        if matches(Regex.hdr10Plus, s, range: range) { out.append("HDR10+") }
        else if matches(Regex.hdr10, s, range: range) { out.append("HDR10") }
        else if matches(Regex.hdr, s, range: range) { out.append("HDR") }
        if matches(Regex.hlg, s, range: range) { out.append("HLG") }
        return out
    }

    /// The sound as separate badges, the codec and then Atmos: "DD+" and "Atmos" for a Dolby Digital Plus Atmos
    /// release, where `audioCodec` folds the two into "Atmos".
    public static func audioBadges(_ text: String) -> [String] {
        let lower = text.lowercased()
        let range = NSRange(location: 0, length: lower.utf16.count)
        let atmos = matches(Regex.atmos, lower, range: range)
        let codec: String?
        if atmos {
            let stripped = lower.replacingOccurrences(of: "atmos", with: " ")
            codec = audioCodec(stripped, range: NSRange(location: 0, length: stripped.utf16.count))
        } else {
            codec = audioCodec(lower, range: range)
        }
        return [codec, atmos ? "Atmos" : nil].compactMap { $0 }
    }

    static func audioCodec(_ s: String) -> String? {
        audioCodec(s, range: NSRange(location: 0, length: s.utf16.count))
    }

    private static func audioCodec(_ s: String, range: NSRange) -> String? {
        if matches(Regex.atmos, s, range: range) { return matches(Regex.trueHD, s, range: range) ? "TrueHD Atmos" : "Atmos" }
        if matches(Regex.trueHD, s, range: range) { return "TrueHD" }
        if matches(Regex.dtsHDMA, s, range: range) { return "DTS-HD MA" }
        if matches(Regex.dtsX, s, range: range) { return "DTS:X" }
        if matches(Regex.dts, s, range: range) { return "DTS" }
        if matches(Regex.ddPlus, s, range: range) { return "DD+" }
        // "DD5.1" is Dolby Digital, though there is no word boundary between the DD and the 5; "DD+", "DDP" and "E-AC-3" are Plus.
        if matches(Regex.dd, s, range: range) { return "DD" }
        if matches(Regex.aac, s, range: range) { return "AAC" }
        if matches(Regex.flac, s, range: range) { return "FLAC" }
        if matches(Regex.opus, s, range: range) { return "Opus" }
        if matches(Regex.mp3, s, range: range) { return "MP3" }
        return nil
    }

    /// Largest size mentioned, in bytes. Add-ons sometimes list per-file and total sizes.
    public static func size(_ s: String) -> Int64? {
        let lower = s.lowercased()
        return size(lower, range: NSRange(location: 0, length: lower.utf16.count))
    }

    private static func size(_ lower: String, range: NSRange) -> Int64? {
        var best: Int64?
        for match in Regex.size.matches(in: lower, options: [], range: range) {
            guard let vr = Range(match.range(at: 1), in: lower), let ur = Range(match.range(at: 2), in: lower) else { continue }
            let rawNum = lower[vr]
            let value = rawNum.contains(",") ? Double(rawNum.replacingOccurrences(of: ",", with: ".")) : Double(rawNum)
            guard let value else { continue }
            let unit = lower[ur]
            let multiplier: Double = unit.hasPrefix("t") ? 1_099_511_627_776 : unit.hasPrefix("g") ? 1_073_741_824 : 1_048_576
            let bytes = Int64(value * multiplier)
            best = max(best ?? 0, bytes)
        }
        return best
    }

    static let languageNames: [(name: String, patterns: [String])] = [
        ("English", ["english", "🇬🇧", "🇺🇸", "\\beng\\b"]),
        ("Hindi", ["hindi", "🇮🇳", "\\bhin\\b"]),
        ("Tamil", ["tamil", "\\btam\\b"]),
        ("Telugu", ["telugu", "\\btel\\b"]),
        ("Malayalam", ["malayalam", "\\bmal\\b"]),
        ("Kannada", ["kannada", "\\bkan\\b"]),
        ("Bengali", ["bengali", "\\bben\\b"]),
        ("Spanish", ["spanish", "español", "castellano", "latino", "🇪🇸", "🇲🇽", "\\bspa\\b"]),
        ("French", ["french", "français", "\\bvff\\b", "\\bvf\\b", "🇫🇷", "\\bfre\\b"]),
        ("German", ["german", "deutsch", "🇩🇪", "\\bger\\b"]),
        ("Italian", ["italian", "italiano", "🇮🇹", "\\bita\\b"]),
        ("Portuguese", ["portuguese", "português", "🇧🇷", "🇵🇹", "\\bpor\\b"]),
        ("Russian", ["russian", "🇷🇺", "\\brus\\b"]),
        ("Japanese", ["japanese", "🇯🇵", "\\bjpn\\b"]),
        ("Korean", ["korean", "🇰🇷", "\\bkor\\b"]),
        ("Chinese", ["chinese", "mandarin", "cantonese", "🇨🇳", "\\bchi\\b"]),
        ("Arabic", ["arabic", "🇸🇦", "\\bara\\b"]),
        ("Turkish", ["turkish", "🇹🇷", "\\btur\\b"]),
        ("Polish", ["polish", "🇵🇱", "\\bpol\\b"]),
        ("Dutch", ["dutch", "🇳🇱", "\\bdut\\b"]),
        ("Multi", ["\\bmulti\\b", "dual audio", "\\bdual\\b"]),
    ]

    static func languages(_ s: String) -> [String] {
        let lower = s.lowercased()
        return languages(lower, range: NSRange(location: 0, length: lower.utf16.count))
    }

    private static func languages(_ lower: String, range: NSRange) -> [String] {
        var out: [String] = []
        for entry in languageMatchers {
            if entry.literals.contains(where: { lower.contains($0) }) ||
               (entry.regex.map { matches($0, lower, range: range) } ?? false) {
                out.append(entry.name)
            }
        }
        return out
    }

    /// Debrid cache markers used by AIOStreams, Torrentio, Comet, MediaFusion and friends.
    static func cached(_ s: String) -> Bool? {
        let lower = s.lowercased()
        return cached(lower, range: NSRange(location: 0, length: lower.utf16.count))
    }

    private static func cached(_ lower: String, range: NSRange) -> Bool? {
        if matches(Regex.cachedMarker, lower, range: range) || lower.contains("⚡") || matches(Regex.cachedWord, lower, range: range) { return true }
        if matches(Regex.uncachedMarker, lower, range: range) || lower.contains("⏳") || matches(Regex.uncachedWord, lower, range: range) { return false }
        return nil
    }

    /// Season/episode from a filename: S01E02, 1x02, "Season 1 Episode 2".
    public static func episodeRef(in filename: String) -> EpisodeRef? {
        let lower = filename.lowercased()
        let range = NSRange(location: 0, length: lower.utf16.count)
        for regex in Regex.epPatterns {
            guard let match = regex.firstMatch(in: lower, options: [], range: range),
                  let sr = Range(match.range(at: 1), in: lower), let er = Range(match.range(at: 2), in: lower),
                  let s = Int(lower[sr]), let e = Int(lower[er]) else { continue }
            return EpisodeRef(season: s, episode: e)
        }
        return nil
    }

    /// "The.Matrix.1999.1080p.BluRay.x264.mkv" → ("the matrix", 1999)
    public static func titleAndYear(from filename: String) -> (title: String, year: Int?) {
        var name = filename
        if let dot = name.lastIndex(of: "."), name.distance(from: dot, to: name.endIndex) <= 5 { name = String(name[..<dot]) }
        name = name.replacingOccurrences(of: ".", with: " ").replacingOccurrences(of: "_", with: " ")
        var year: Int?
        let range = NSRange(location: 0, length: name.utf16.count)
        // The last year-like token is the release year ("Blade Runner 2049 (2017)").
        if let match = Regex.yearInTitle.matches(in: name, options: [], range: range).last(where: { $0.range.location > 0 }),
           let yr = Range(match.range(at: 1), in: name), let yi = Int(name[yr]) {
            year = yi
            name = String(name[..<yr.lowerBound])
        } else if let match = Regex.epOrResCutoff.firstMatch(in: name, options: [], range: range),
                  let r = Range(match.range, in: name) {
            name = String(name[..<r.lowerBound])
        }
        let title = name.replacingOccurrences(of: #"[\[\]()]"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        return (normalizeTitle(title), year)
    }

    /// Lowercase, ASCII-folded, punctuation-free form used for fuzzy title matching.
    public static func normalizeTitle(_ title: String) -> String {
        let folded = title.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        var out = String.UnicodeScalarView()
        out.reserveCapacity(folded.unicodeScalars.count)
        var pendingSpace = false
        for scalar in folded.unicodeScalars {
            if scalar == "&" {
                if !out.isEmpty { out.append(" ") }
                out.append(contentsOf: "and".unicodeScalars)
                pendingSpace = true
            } else if CharacterSet.alphanumerics.contains(scalar) {
                if pendingSpace && !out.isEmpty { out.append(" ") }
                pendingSpace = false
                out.append(scalar)
            } else if !out.isEmpty {
                pendingSpace = true
            }
        }
        return String(out)
    }

    public static func formatBytes(_ bytes: Int64) -> String {
        let gb = Double(bytes) / 1_073_741_824
        if gb >= 1 { return String(format: "%.2f GB", gb) }
        return String(format: "%.1f MB", Double(bytes) / 1_048_576)
    }
}
