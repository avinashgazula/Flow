import Foundation

/// Extracts quality traits from free-form stream text (add-on titles, filenames, server media info).
public enum StreamParser {
    /// Whether the end of a link is a code and not a name: a run of letters longer than any word, with nothing after the last
    /// dot that a film's file ends in. The player's Details listed one of those as the file.
    public static func isLinkCode(_ last: String) -> Bool {
        let ending = (last as NSString).pathExtension
        if (2...4).contains(ending.count), ending.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) { return false }
        return last.split(whereSeparator: { $0 == "." || $0 == " " }).contains { word in
            word.count >= 32 && word.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
        }
    }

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

        static let res4k = compile(#"\b(2160p|4k)\b"#)
        /// The disc it came from, not the size of this copy: "1080p UHD BluRay" is 1080p. It counts only when no size is named.
        static let resUHD = compile(#"\buhd\b"#)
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
        var bytes = [UInt8]()
        bytes.reserveCapacity(text.utf8.count)
        var hasNonASCII = false
        for b in text.utf8 {
            if b >= 0x41 && b <= 0x5A {
                bytes.append(b | 0x20)
            } else {
                bytes.append(b)
                if b >= 0x80 { hasNonASCII = true }
            }
        }
        return bytes.withUnsafeBufferPointer { buf in
            var traits = FastByteParser.parse(buf, text: text, hasNonASCII: hasNonASCII)
            if hasNonASCII, let spoken = spokenLanguages(text) { traits.languages = spoken }
            return traits
        }
    }

    /// The languages an add-on lists for a file: "🌎 English • Japanese📝 English • Arabic • Thai" is spoken in two and has
    /// subtitles in three. Nil when the text has neither list, and the names anywhere in it are all there is to go by.
    static func spokenLanguages(_ text: String) -> [String]? {
        // Said in the same list, of the sound and not of a language.
        let others: Set = ["unknown", "dubbed", "dub", "subbed", "original"]
        if let start = text.range(of: "🌎") {
            // The list ends with its line, or at the next picture: flags aside, each one starts another fact.
            let list = String(String.UnicodeScalarView(text[start.upperBound...].unicodeScalars.prefix {
                $0 != "\n" && (!(0x1F300...0x1FAFF).contains($0.value))
            }))
            var found: [String] = []
            for part in list.split(whereSeparator: { "•·|/,".contains($0) }) {
                let name = part.trimmingCharacters(in: .whitespaces.union(.init(charactersIn: "\u{FE0F}")))
                let known = languages(name)
                let plain = (3...24).contains(name.count) && name.allSatisfy { $0.isLetter || $0 == " " } && !others.contains(name.lowercased())
                for language in known.isEmpty && plain ? [name] : known where !found.contains(language) { found.append(language) }
            }
            if !found.isEmpty { return found }
        }
        guard text.contains("📝") else { return nil }
        return languages(text.components(separatedBy: "\n").map { $0.components(separatedBy: "📝")[0] }.joined(separator: "\n"))
    }

    private enum FastByteParser {
        // Masks preserve exact priority ordering across unordered scanning.
        private static let res4k: UInt8 = 1 << 0
        private static let res1440: UInt8 = 1 << 1
        private static let res1080: UInt8 = 1 << 2
        private static let res720: UInt8 = 1 << 3
        private static let resSD: UInt8 = 1 << 4
        private static let resUHD: UInt8 = 1 << 5

        private static let qRemux: UInt16 = 1 << 0
        private static let qBluray: UInt16 = 1 << 1
        private static let qWebDL: UInt16 = 1 << 2
        private static let qWebRip: UInt16 = 1 << 3
        private static let qWeb: UInt16 = 1 << 4
        private static let qHDTV: UInt16 = 1 << 5
        private static let qCAM: UInt16 = 1 << 6
        private static let qTS: UInt16 = 1 << 7
        private static let qTC: UInt16 = 1 << 8
        private static let qSCR: UInt16 = 1 << 9

        private static let vcHEVC: UInt8 = 1 << 0
        private static let vcH264: UInt8 = 1 << 1
        private static let vcAV1: UInt8 = 1 << 2
        private static let vcVP9: UInt8 = 1 << 3
        private static let vcXviD: UInt8 = 1 << 4

        private static let hdrDV: UInt8 = 1 << 0
        private static let hdr10Plus: UInt8 = 1 << 1
        private static let hdr10: UInt8 = 1 << 2
        private static let hdrAny: UInt8 = 1 << 3
        private static let hdrHLG: UInt8 = 1 << 4

        private static let acAtmos: UInt16 = 1 << 0
        private static let acTrueHD: UInt16 = 1 << 1
        private static let acDTSHDMA: UInt16 = 1 << 2
        private static let acDTSX: UInt16 = 1 << 3
        private static let acDTS: UInt16 = 1 << 4
        private static let acDDPlus: UInt16 = 1 << 5
        private static let acDD: UInt16 = 1 << 6
        private static let acAAC: UInt16 = 1 << 7
        private static let acFLAC: UInt16 = 1 << 8
        private static let acOpus: UInt16 = 1 << 9
        private static let acMP3: UInt16 = 1 << 10

        @inline(__always)
        private static func eq(_ b: UnsafeBufferPointer<UInt8>, _ s: Int, _ e: Int, _ lit: StaticString) -> Bool {
            let count = e - s
            guard count == lit.utf8CodeUnitCount else { return false }
            let p = lit.utf8Start
            for k in 0..<count where b[s + k] != p[k] { return false }
            return true
        }

        @inline(__always)
        private static func containsASCII(_ b: UnsafeBufferPointer<UInt8>, _ s: Int, _ e: Int, _ lit: StaticString) -> Bool {
            let m = lit.utf8CodeUnitCount
            guard e - s >= m, m > 0 else { return false }
            let p = lit.utf8Start
            let first = p[0]
            let limit = e - m
            var i = s
            while i <= limit {
                if b[i] == first {
                    var ok = true
                    var k = 1
                    while k < m {
                        if b[i + k] != p[k] { ok = false; break }
                        k += 1
                    }
                    if ok { return true }
                }
                i += 1
            }
            return false
        }

        @inline(__always)
        private static func hasPrefix(_ b: UnsafeBufferPointer<UInt8>, _ s: Int, _ e: Int, _ lit: StaticString) -> Bool {
            let m = lit.utf8CodeUnitCount
            guard e - s >= m else { return false }
            let p = lit.utf8Start
            for k in 0..<m where b[s + k] != p[k] { return false }
            return true
        }

        @inline(__always)
        private static func hasSuffix(_ b: UnsafeBufferPointer<UInt8>, _ s: Int, _ e: Int, _ lit: StaticString) -> Bool {
            let m = lit.utf8CodeUnitCount
            guard e - s >= m else { return false }
            let p = lit.utf8Start
            let offset = e - m
            for k in 0..<m where b[offset + k] != p[k] { return false }
            return true
        }

        @inline(__always)
        private static func isWord(_ byte: UInt8) -> Bool {
            (byte >= 0x61 && byte <= 0x7A) || (byte >= 0x30 && byte <= 0x39) || byte == 0x5F
        }

        @inline(__always)
        private static func isDigit(_ byte: UInt8) -> Bool {
            byte >= 0x30 && byte <= 0x39
        }

        static func parse(_ b: UnsafeBufferPointer<UInt8>, text: String, hasNonASCII: Bool) -> StreamTraits {
            var res: UInt8 = 0
            var qual: UInt16 = 0
            var vcodec: UInt8 = 0
            var hdr: UInt8 = 0
            var acodec: UInt16 = 0
            var langs: UInt32 = 0
            var cachedFlag: Bool?
            var seenCachedTrue = false
            var seenCachedFalse = false
            var channels: String?
            var bestSize: Int64?
            var seeders: Int?
            var bitDepth: Int?
            var hasBracket = false

            var p2s = 0, p2e = 0
            var p1s = 0, p1e = 0
            var sep2: UInt8 = 0 // separator before p1 (0x20, 0x2D, 0x2E, 0=none, 1=other)
            var sep1: UInt8 = 0 // separator before cur

            let n = b.count
            var i = 0
            while i < n {
                let c = b[i]
                if isWord(c) {
                    let s = i
                    i += 1
                    while i < n && isWord(b[i]) { i += 1 }
                    let e = i
                    let len = e - s
                    let b0 = b[s]

                    // 1. Single-word checks keyed by first byte & length
                    switch b0 {
                    case 0x31: // '1'
                        if len == 5 && eq(b, s, e, "1080p") { res |= res1080 }
                        else if len == 5 && eq(b, s, e, "1080i") { res |= res1080 }
                        else if len == 5 && eq(b, s, e, "1440p") { res |= res1440 }
                        else if len == 5 && eq(b, s, e, "10bit") { bitDepth = 10 }
                    case 0x32: // '2'
                        if len == 5 && eq(b, s, e, "2160p") { res |= res4k }
                    case 0x33: // '3'
                        if len == 4 && eq(b, s, e, "360p") { res |= resSD }
                    case 0x34: // '4'
                        if len == 2 && eq(b, s, e, "4k") { res |= res4k }
                        else if len == 4 && eq(b, s, e, "480p") { res |= resSD }
                    case 0x35: // '5'
                        if len == 4 && eq(b, s, e, "576p") { res |= resSD }
                    case 0x37: // '7'
                        if len == 4 && eq(b, s, e, "720p") { res |= res720 }
                    case 0x61: // 'a'
                        if len == 3 {
                            if eq(b, s, e, "av1") { vcodec |= vcAV1 }
                            else if eq(b, s, e, "avc") { vcodec |= vcH264 }
                            else if eq(b, s, e, "aac") { acodec |= acAAC }
                            else if eq(b, s, e, "ara") { langs |= 1 << 16 }
                            else if eq(b, s, e, "ac3") && !(p1s < p1e && eq(b, p1s, p1e, "e") && (sep1 == 0x2D || sep1 == 0)) { acodec |= acDD }
                        } else if len == 4 {
                            if eq(b, s, e, "amzn") { qual |= qWebDL }
                            else if eq(b, s, e, "atvp") { qual |= qWebDL }
                        } else if len == 5 && eq(b, s, e, "atmos") {
                            acodec |= acAtmos
                        }
                    case 0x62: // 'b'
                        if len == 3 && eq(b, s, e, "ben") { langs |= 1 << 6 }
                        else if len == 4 && (eq(b, s, e, "bd25") || eq(b, s, e, "bd50")) { qual |= qBluray }
                        else if len == 5 && (eq(b, s, e, "bdrip") || eq(b, s, e, "brrip")) { qual |= qBluray }
                        else if len == 6 && eq(b, s, e, "bluray") { qual |= qBluray }
                        else if len == 7 && eq(b, s, e, "bdremux") { qual |= qBluray }
                    case 0x63: // 'c'
                        if len == 3 {
                            if eq(b, s, e, "cam") { qual |= qCAM }
                            else if eq(b, s, e, "chi") { langs |= 1 << 15 }
                        } else if len == 6 {
                            if eq(b, s, e, "camrip") { qual |= qCAM }
                            else if eq(b, s, e, "cached") { seenCachedTrue = true }
                        }
                    case 0x64: // 'd'
                        if len >= 2 && b[s + 1] == 0x64 { // "dd..."
                            if len >= 3 && b[s + 2] == 0x70 { acodec |= acDDPlus }
                            else if len == 2 {
                                if e < n && b[e] == 0x2B { acodec |= acDDPlus }
                                else { acodec |= acDD }
                            } else if isDigit(b[s + 2]) {
                                acodec |= acDD
                            }
                        } else if len == 2 && eq(b, s, e, "dv") {
                            hdr |= hdrDV
                        } else if len == 3 {
                            if eq(b, s, e, "dts") { acodec |= acDTS }
                            else if eq(b, s, e, "dsr") { qual |= qHDTV }
                            else if eq(b, s, e, "dut") { langs |= 1 << 19 }
                        } else if len == 4 {
                            if eq(b, s, e, "dovi") { hdr |= hdrDV }
                            else if eq(b, s, e, "divx") { vcodec |= vcXviD }
                            else if eq(b, s, e, "dsnp") { qual |= qWebDL }
                            else if eq(b, s, e, "dtsx") { acodec |= acDTSX }
                            else if eq(b, s, e, "dual") { langs |= 1 << 20 }
                        } else if len == 6 {
                            if eq(b, s, e, "dvdrip") { res |= resSD }
                            else if eq(b, s, e, "dvdscr") { qual |= qSCR }
                        }
                    case 0x65: // 'e'
                        if len == 3 && eq(b, s, e, "eng") { langs |= 1 << 0 }
                        else if len == 4 && eq(b, s, e, "eac3") { acodec |= acDDPlus }
                    case 0x66: // 'f'
                        if len == 3 {
                            if eq(b, s, e, "fhd") { res |= res1080 }
                            else if eq(b, s, e, "fre") { langs |= 1 << 8 }
                        } else if len == 4 && eq(b, s, e, "flac") {
                            acodec |= acFLAC
                        }
                    case 0x67: // 'g'
                        if len == 3 && eq(b, s, e, "ger") { langs |= 1 << 9 }
                    case 0x68: // 'h'
                        if len == 3 {
                            if eq(b, s, e, "hdr") { hdr |= hdrAny }
                            else if eq(b, s, e, "hlg") { hdr |= hdrHLG }
                            else if eq(b, s, e, "hin") { langs |= 1 << 1 }
                        } else if len == 4 {
                            if eq(b, s, e, "hevc") || eq(b, s, e, "h265") { vcodec |= vcHEVC }
                            else if eq(b, s, e, "h264") { vcodec |= vcH264 }
                            else if eq(b, s, e, "hdtv") { qual |= qHDTV }
                            else if eq(b, s, e, "hmax") { qual |= qWebDL }
                            else if eq(b, s, e, "hdts") { qual |= qTS }
                            else if eq(b, s, e, "hdtc") { qual |= qTC }
                        } else if len == 5 {
                            if eq(b, s, e, "hdcam") { qual |= qCAM }
                            else if eq(b, s, e, "hdr10") {
                                if e < n && b[e] == 0x2B { hdr |= hdr10Plus }
                                else { hdr |= hdr10 }
                            }
                        } else if len >= 9 && containsASCII(b, s, e, "hdr10plus") {
                            hdr |= hdr10Plus
                        }
                    case 0x69: // 'i'
                        if len == 3 && eq(b, s, e, "ita") { langs |= 1 << 10 }
                        else if len == 7 && eq(b, s, e, "instant") { seenCachedTrue = true }
                    case 0x6A: // 'j'
                        if len == 3 && eq(b, s, e, "jpn") { langs |= 1 << 13 }
                    case 0x6B: // 'k'
                        if len == 3 {
                            if eq(b, s, e, "kan") { langs |= 1 << 5 }
                            else if eq(b, s, e, "kor") { langs |= 1 << 14 }
                        }
                    case 0x6D: // 'm'
                        if len == 3 {
                            if eq(b, s, e, "mp3") { acodec |= acMP3 }
                            else if eq(b, s, e, "mal") { langs |= 1 << 4 }
                        } else if len == 5 && eq(b, s, e, "multi") {
                            langs |= 1 << 20
                        }
                    case 0x6E: // 'n'
                        if len == 2 && eq(b, s, e, "nf") { qual |= qWebDL }
                    case 0x6F: // 'o'
                        if len == 4 && eq(b, s, e, "opus") { acodec |= acOpus }
                    case 0x70: // 'p'
                        if len == 3 {
                            if eq(b, s, e, "por") { langs |= 1 << 11 }
                            else if eq(b, s, e, "pol") { langs |= 1 << 18 }
                        } else if len == 4 && (eq(b, s, e, "pdtv") || eq(b, s, e, "pdvd")) {
                            if b[s + 1] == 0x64 && b[s + 2] == 0x74 { qual |= qHDTV }
                            else { qual |= qTS }
                        }
                    case 0x72: // 'r'
                        if len == 3 && eq(b, s, e, "rus") { langs |= 1 << 12 }
                        else if len == 5 && eq(b, s, e, "remux") { qual |= qRemux }
                    case 0x73: // 's'
                        if len == 2 && eq(b, s, e, "sd") { res |= resSD }
                        else if len == 3 {
                            if eq(b, s, e, "scr") { qual |= qSCR }
                            else if eq(b, s, e, "spa") { langs |= 1 << 7 }
                        } else if len == 4 && (eq(b, s, e, "seed")) {
                            if seeders == nil { seeders = parseDigitsAfter(b, e) }
                        } else if len == 5 && eq(b, s, e, "seeds") {
                            if seeders == nil { seeders = parseDigitsAfter(b, e) }
                        } else if len == 6 && eq(b, s, e, "seeder") {
                            if seeders == nil { seeders = parseDigitsAfter(b, e) }
                        } else if len == 7 && eq(b, s, e, "seeders") {
                            if seeders == nil { seeders = parseDigitsAfter(b, e) }
                        } else if len == 8 && eq(b, s, e, "screener") {
                            qual |= qSCR
                        }
                    case 0x74: // 't'
                        if len == 2 {
                            if eq(b, s, e, "ts") { qual |= qTS }
                            else if eq(b, s, e, "tc") { qual |= qTC }
                        } else if len == 3 {
                            if eq(b, s, e, "tam") { langs |= 1 << 2 }
                            else if eq(b, s, e, "tel") { langs |= 1 << 3 }
                            else if eq(b, s, e, "tur") { langs |= 1 << 17 }
                        } else if len == 6 && eq(b, s, e, "truehd") {
                            acodec |= acTrueHD
                        } else if len == 8 && (eq(b, s, e, "telesync") || eq(b, s, e, "telecine")) {
                            if b[s + 4] == 0x73 { qual |= qTS }
                            else { qual |= qTC }
                        }
                    case 0x75: // 'u'
                        if len == 3 && eq(b, s, e, "uhd") { res |= resUHD }
                        else if len == 8 && eq(b, s, e, "uncached") { seenCachedFalse = true }
                    case 0x76: // 'v'
                        if len == 2 && eq(b, s, e, "vf") { langs |= 1 << 8 }
                        else if len == 3 {
                            if eq(b, s, e, "vp9") { vcodec |= vcVP9 }
                            else if eq(b, s, e, "vff") { langs |= 1 << 8 }
                        }
                    case 0x77: // 'w'
                        if len == 3 && eq(b, s, e, "web") { qual |= qWeb }
                        else if len == 5 && eq(b, s, e, "webdl") { qual |= qWebDL }
                        else if len == 6 && eq(b, s, e, "webrip") { qual |= qWebRip }
                    case 0x78: // 'x'
                        if len == 4 {
                            if eq(b, s, e, "x265") { vcodec |= vcHEVC }
                            else if eq(b, s, e, "x264") { vcodec |= vcH264 }
                            else if eq(b, s, e, "xvid") { vcodec |= vcXviD }
                        }
                    default:
                        break
                    }

                    // 2. Literal substring language names & multi-char phrases inside long tokens (`len >= 5`)
                    if len >= 5 {
                        matchWordAndFlags(b, s, e, &langs, &hdr)
                    }

                    // 3. Size units (`tb`, `tib`, `gb`, `gib`, `mb`, `mib`) standalone OR directly glued to digits ("42gb")
                    if len >= 2 && b[e - 1] == 0x62 {
                        var unitLen = 0
                        var mult: Double = 0
                        if hasSuffix(b, s, e, "tb") { unitLen = 2; mult = 1_099_511_627_776 }
                        else if hasSuffix(b, s, e, "tib") { unitLen = 3; mult = 1_099_511_627_776 }
                        else if hasSuffix(b, s, e, "gb") { unitLen = 2; mult = 1_073_741_824 }
                        else if hasSuffix(b, s, e, "gib") { unitLen = 3; mult = 1_073_741_824 }
                        else if hasSuffix(b, s, e, "mb") { unitLen = 2; mult = 1_048_576 }
                        else if hasSuffix(b, s, e, "mib") { unitLen = 3; mult = 1_048_576 }
                        if unitLen > 0 {
                            let unitStart = e - unitLen
                            if unitStart == s || isDigit(b[unitStart - 1]) {
                                if let parsed = parseSizeBefore(b, unitStart, mult) {
                                    bestSize = max(bestSize ?? 0, parsed)
                                }
                            }
                        }
                    }

                    // 4. Two-word & three-word sequences using exact separators
                    if p1s < p1e {
                        let p1Len = p1e - p1s
                        let p1b0 = b[p1s]
                        if p1b0 == 0x62 && p1Len == 3 && eq(b, p1s, p1e, "blu") && (sep1 == 0x2D || sep1 == 0) && len == 3 && eq(b, s, e, "ray") {
                            qual |= qBluray
                        } else if p1b0 == 0x77 && p1Len == 3 && eq(b, p1s, p1e, "web") {
                            if (sep1 == 0x2D || sep1 == 0x20 || sep1 == 0) && len == 2 && eq(b, s, e, "dl") { qual |= qWebDL }
                            else if (sep1 == 0x2D || sep1 == 0) && len == 3 && eq(b, s, e, "rip") { qual |= qWebRip }
                        } else if p1b0 == 0x68 && p1Len == 1 {
                            if sep1 == 0x2E || sep1 == 0 {
                                if len == 3 && eq(b, s, e, "265") { vcodec |= vcHEVC }
                                else if len == 3 && eq(b, s, e, "264") { vcodec |= vcH264 }
                            }
                        } else if p1b0 == 0x68 && p1Len == 2 && eq(b, p1s, p1e, "hd") && (sep1 == 0x2D || sep1 == 0) {
                            if len == 3 && eq(b, s, e, "cam") { qual |= qCAM }
                            else if len == 2 && eq(b, s, e, "ts") { qual |= qTS }
                            else if len == 2 && eq(b, s, e, "tc") { qual |= qTC }
                        } else if p1b0 == 0x63 && p1Len == 3 && eq(b, p1s, p1e, "cam") && (sep1 == 0x2D || sep1 == 0) && len == 3 && eq(b, s, e, "rip") {
                            qual |= qCAM
                        } else if p1b0 == 0x64 && p1Len == 3 && eq(b, p1s, p1e, "dvd") && (sep1 == 0x2D || sep1 == 0) && len == 3 && eq(b, s, e, "scr") {
                            qual |= qSCR
                        } else if p1b0 == 0x31 && p1Len == 2 && eq(b, p1s, p1e, "10") && (sep1 == 0x20 || sep1 == 0x2D || sep1 == 0) && len == 3 && eq(b, s, e, "bit") {
                            bitDepth = 10
                        } else if p1b0 == 0x64 && p1Len == 5 && eq(b, p1s, p1e, "dolby") && (sep1 == 0x20 || sep1 == 0) {
                            if len == 6 && eq(b, s, e, "vision") { hdr |= hdrDV }
                            else if len == 7 && eq(b, s, e, "digital") {
                                // Check whether followed by " plus"
                                if hasFollowingWord(b, from: e, sep: 0x20, word: "plus") {
                                    acodec |= acDDPlus
                                } else {
                                    acodec |= acDD
                                }
                            }
                        } else if p1b0 == 0x64 && p1Len == 3 && eq(b, p1s, p1e, "dts") && (sep1 == 0x2D || sep1 == 0) {
                            if len == 1 && eq(b, s, e, "x") { acodec |= acDTSX }
                        } else if p1b0 == 0x64 && p1Len == 5 && eq(b, p1s, p1e, "dtshd") && (sep1 == 0x2E || sep1 == 0x20 || sep1 == 0) && len == 2 && eq(b, s, e, "ma") {
                            acodec |= acDTSHDMA
                        } else if p1b0 == 0x65 && p1Len == 1 && eq(b, p1s, p1e, "e") && (sep1 == 0x2D || sep1 == 0) && len == 3 && eq(b, s, e, "ac3") {
                            acodec |= acDDPlus
                        } else if p1b0 == 0x61 && p1Len == 2 && eq(b, p1s, p1e, "ac") && (sep1 == 0x2D || sep1 == 0) && len == 1 && eq(b, s, e, "3") {
                            let isEAC = p2s < p2e && eq(b, p2s, p2e, "e") && (sep2 == 0x2D || sep2 == 0)
                            if !isEAC { acodec |= acDD }
                        } else if p1b0 == 0x64 && p1Len == 4 && eq(b, p1s, p1e, "dual") && sep1 == 0x20 && len == 5 && eq(b, s, e, "audio") {
                            langs |= 1 << 20
                        }

                        // Three-word combinations
                        if p2s < p2e {
                            let p2Len = p2e - p2s
                            if p2Len == 3 && eq(b, p2s, p2e, "dts") && (sep2 == 0x2D || sep2 == 0) && p1Len == 2 && eq(b, p1s, p1e, "hd") && (sep1 == 0x2E || sep1 == 0x20 || sep1 == 0) && len == 2 && eq(b, s, e, "ma") {
                                acodec |= acDTSHDMA
                            } else if p2Len == 1 && eq(b, p2s, p2e, "e") && (sep2 == 0x2D || sep2 == 0) && p1Len == 2 && eq(b, p1s, p1e, "ac") && (sep1 == 0x2D || sep1 == 0) && len == 1 && eq(b, s, e, "3") {
                                acodec |= acDDPlus
                            }
                        }
                    }

                    // Audio channels right after `.` matching (?<!\d)([257]\.[01])(?!\d) (handles "5.1", "DDP5.1", "5.1ch")
                    if sep1 == 0x2E && p1s < p1e && channels == nil {
                        let d1 = b[p1e - 1], d2 = b[s]
                        let validBefore = (p1e - p1s == 1) || !isDigit(b[p1e - 2])
                        let validAfter = (s + 1 == e) || !isDigit(b[s + 1])
                        if validBefore && validAfter && (d1 == 0x32 || d1 == 0x35 || d1 == 0x37) && (d2 == 0x30 || d2 == 0x31) {
                            channels = d1 == 0x32 ? (d2 == 0x30 ? "2.0" : "2.1") : d1 == 0x35 ? (d2 == 0x30 ? "5.0" : "5.1") : (d2 == 0x30 ? "7.0" : "7.1")
                        }
                    }

                    // Shift 3-word window
                    p2s = p1s; p2e = p1e; sep2 = sep1
                    p1s = s; p1e = e
                    sep1 = 1

                    // Inspect separator directly after word
                    if i < n {
                        let next = b[i]
                        if next == 0x20 || next == 0x2D || next == 0x2E {
                            // Record exact separator if single character before next word
                            if i + 1 < n && isWord(b[i + 1]) { sep1 = next }
                            else if next == 0x20 { sep1 = 0x20 }
                        }
                    }
                } else {
                    if c == 0x5B { hasBracket = true }
                    // Reset 1-char separator if multiple non-word chars appear
                    if i > 0 && !isWord(b[i - 1]) { sep1 = 0 }
                    else if c == 0x20 || c == 0x2D || c == 0x2E { sep1 = c }
                    else { sep1 = 0 }
                    i += 1
                }
            }

            // Bracket markers `[rd+]`, `[rd]`, `[rd download]`, etc.
            if hasBracket {
                scanBrackets(b, &seenCachedTrue, &seenCachedFalse)
            }

            // Non-ASCII triggers (emoji flags, lightning, hourglass, seeders person icon, sparkles 4k, accented languages)
            if hasNonASCII {
                scanNonASCII(b, &res, &langs, &seenCachedTrue, &seenCachedFalse, &seeders)
            }

            var t = StreamTraits()
            if res & res4k != 0 { t.resolution = .uhd4k }
            else if res & res1440 != 0 { t.resolution = .uhd1440 }
            else if res & res1080 != 0 { t.resolution = .hd1080 }
            else if res & res720 != 0 { t.resolution = .hd720 }
            else if res & resSD != 0 { t.resolution = .sd }
            else if res & resUHD != 0 { t.resolution = .uhd4k }

            if qual & qRemux != 0 { t.quality = .remux }
            else if qual & qBluray != 0 { t.quality = .bluray }
            else if qual & qWebDL != 0 { t.quality = .webdl }
            else if qual & qWebRip != 0 { t.quality = .webrip }
            else if qual & qWeb != 0 { t.quality = .webdl }
            else if qual & qHDTV != 0 { t.quality = .hdtv }
            else if qual & qCAM != 0 { t.quality = .cam }
            else if qual & qTS != 0 { t.quality = .telesync }
            else if qual & qTC != 0 { t.quality = .telecine }
            else if qual & qSCR != 0 { t.quality = .screener }

            if vcodec & vcHEVC != 0 { t.videoCodec = "HEVC" }
            else if vcodec & vcH264 != 0 { t.videoCodec = "H264" }
            else if vcodec & vcAV1 != 0 { t.videoCodec = "AV1" }
            else if vcodec & vcVP9 != 0 { t.videoCodec = "VP9" }
            else if vcodec & vcXviD != 0 { t.videoCodec = "XviD" }

            var hdrOut: [String] = []
            if hdr & hdrDV != 0 { hdrOut.append("DV") }
            if hdr & hdr10Plus != 0 { hdrOut.append("HDR10+") }
            else if hdr & hdr10 != 0 { hdrOut.append("HDR10") }
            else if hdr & hdrAny != 0 { hdrOut.append("HDR") }
            if hdr & hdrHLG != 0 { hdrOut.append("HLG") }
            t.hdr = hdrOut

            if acodec & acAtmos != 0 { t.audioCodec = (acodec & acTrueHD != 0) ? "TrueHD Atmos" : "Atmos" }
            else if acodec & acTrueHD != 0 { t.audioCodec = "TrueHD" }
            else if acodec & acDTSHDMA != 0 { t.audioCodec = "DTS-HD MA" }
            else if acodec & acDTSX != 0 { t.audioCodec = "DTS:X" }
            else if acodec & acDTS != 0 { t.audioCodec = "DTS" }
            else if acodec & acDDPlus != 0 { t.audioCodec = "DD+" }
            else if acodec & acDD != 0 { t.audioCodec = "DD" }
            else if acodec & acAAC != 0 { t.audioCodec = "AAC" }
            else if acodec & acFLAC != 0 { t.audioCodec = "FLAC" }
            else if acodec & acOpus != 0 { t.audioCodec = "Opus" }
            else if acodec & acMP3 != 0 { t.audioCodec = "MP3" }

            t.audioChannels = channels
            t.sizeBytes = bestSize
            t.seeders = seeders
            t.bitDepth = bitDepth
            if seenCachedTrue { cachedFlag = true }
            else if seenCachedFalse { cachedFlag = false }
            t.isCached = cachedFlag

            if langs != 0 {
                let names = [
                    "English", "Hindi", "Tamil", "Telugu", "Malayalam", "Kannada", "Bengali",
                    "Spanish", "French", "German", "Italian", "Portuguese", "Russian", "Japanese",
                    "Korean", "Chinese", "Arabic", "Turkish", "Polish", "Dutch", "Multi",
                ]
                var out: [String] = []
                for idx in 0..<names.count where (langs & (1 << idx)) != 0 {
                    out.append(names[idx])
                }
                t.languages = out
            }

            t.releaseGroup = parseReleaseGroup(b)
            return t
        }

        private static func hasFollowingWord(_ b: UnsafeBufferPointer<UInt8>, from idx: Int, sep: UInt8, word: StaticString) -> Bool {
            guard idx < b.count, b[idx] == sep else { return false }
            let start = idx + 1
            let m = word.utf8CodeUnitCount
            guard start + m <= b.count else { return false }
            let p = word.utf8Start
            for k in 0..<m where b[start + k] != p[k] { return false }
            return start + m == b.count || !isWord(b[start + m])
        }

        private static func parseDigitsAfter(_ b: UnsafeBufferPointer<UInt8>, _ start: Int) -> Int? {
            var i = start
            if i < b.count && b[i] == 0x3A { i += 1 } // optional ':'
            while i < b.count && (b[i] == 0x20 || b[i] == 0x09 || b[i] == 0x0A || b[i] == 0x0D) { i += 1 }
            guard i < b.count, isDigit(b[i]) else { return nil }
            var val = 0
            while i < b.count && isDigit(b[i]) {
                val = val &* 10 &+ Int(b[i] - 0x30)
                i += 1
            }
            return val
        }

        private static func parseSizeBefore(_ b: UnsafeBufferPointer<UInt8>, _ unitStart: Int, _ mult: Double) -> Int64? {
            var j = unitStart
            while j > 0 && (b[j - 1] == 0x20 || b[j - 1] == 0x09) { j -= 1 }
            guard j > 0, isDigit(b[j - 1]) else { return nil }
            let numEnd = j
            while j > 0 && isDigit(b[j - 1]) { j -= 1 }
            var dotIdx = -1
            if j > 1 && (b[j - 1] == 0x2E || b[j - 1] == 0x2C) && isDigit(b[j - 2]) {
                dotIdx = j - 1
                j -= 1
                while j > 0 && isDigit(b[j - 1]) { j -= 1 }
            }
            let numStart = j
            if dotIdx < 0 {
                var intVal: Int64 = 0
                for k in numStart..<numEnd { intVal = intVal &* 10 &+ Int64(b[k] - 0x30) }
                return Int64(Double(intVal) * mult)
            }
            var whole = 0.0
            for k in numStart..<dotIdx { whole = whole * 10.0 + Double(b[k] - 0x30) }
            var frac = 0.0
            var div = 1.0
            for k in (dotIdx + 1)..<numEnd {
                div *= 10.0
                frac = frac * 10.0 + Double(b[k] - 0x30)
            }
            return Int64((whole + frac / div) * mult)
        }

        private static func matchWordAndFlags(_ b: UnsafeBufferPointer<UInt8>, _ s: Int, _ e: Int, _ langs: inout UInt32, _ hdr: inout UInt8) {
            if containsASCII(b, s, e, "hdr10plus") { hdr |= hdr10Plus }
            // Dispatch on first char of known language substrings so random words skip unneeded scans.
            for idx in s..<e {
                switch b[idx] {
                case 0x61: if containsASCII(b, idx, e, "arabic") { langs |= 1 << 16 }
                case 0x62: if containsASCII(b, idx, e, "bengali") { langs |= 1 << 6 }
                case 0x63:
                    if containsASCII(b, idx, e, "chinese") || containsASCII(b, idx, e, "cantonese") { langs |= 1 << 15 }
                    else if containsASCII(b, idx, e, "castellano") { langs |= 1 << 7 }
                case 0x64:
                    if containsASCII(b, idx, e, "deutsch") { langs |= 1 << 9 }
                    else if containsASCII(b, idx, e, "dutch") { langs |= 1 << 19 }
                case 0x65: if containsASCII(b, idx, e, "english") { langs |= 1 << 0 }
                case 0x66: if containsASCII(b, idx, e, "french") { langs |= 1 << 8 }
                case 0x67: if containsASCII(b, idx, e, "german") { langs |= 1 << 9 }
                case 0x68: if containsASCII(b, idx, e, "hindi") { langs |= 1 << 1 }
                case 0x69: if containsASCII(b, idx, e, "italian") || containsASCII(b, idx, e, "italiano") { langs |= 1 << 10 }
                case 0x6A: if containsASCII(b, idx, e, "japanese") { langs |= 1 << 13 }
                case 0x6B:
                    if containsASCII(b, idx, e, "korean") { langs |= 1 << 14 }
                    else if containsASCII(b, idx, e, "kannada") { langs |= 1 << 5 }
                case 0x6C: if containsASCII(b, idx, e, "latino") { langs |= 1 << 7 }
                case 0x6D:
                    if containsASCII(b, idx, e, "malayalam") { langs |= 1 << 4 }
                    else if containsASCII(b, idx, e, "mandarin") { langs |= 1 << 15 }
                case 0x70:
                    if containsASCII(b, idx, e, "portuguese") { langs |= 1 << 11 }
                    else if containsASCII(b, idx, e, "polish") { langs |= 1 << 18 }
                case 0x72: if containsASCII(b, idx, e, "russian") { langs |= 1 << 12 }
                case 0x73: if containsASCII(b, idx, e, "spanish") { langs |= 1 << 7 }
                case 0x74:
                    if containsASCII(b, idx, e, "tamil") { langs |= 1 << 2 }
                    else if containsASCII(b, idx, e, "telugu") { langs |= 1 << 3 }
                    else if containsASCII(b, idx, e, "turkish") { langs |= 1 << 17 }
                default: break
                }
            }
        }

        private static func scanBrackets(_ b: UnsafeBufferPointer<UInt8>, _ cachedTrue: inout Bool, _ cachedFalse: inout Bool) {
            let n = b.count
            var i = 0
            while i < n {
                guard b[i] == 0x5B else { i += 1; continue } // '['
                let s = i + 1
                var codeLen = 0
                if s + 2 < n {
                    let c0 = b[s], c1 = b[s + 1]
                    if (c0 == 0x72 && c1 == 0x64) || (c0 == 0x61 && c1 == 0x64) || (c0 == 0x70 && c1 == 0x6D) ||
                       (c0 == 0x74 && c1 == 0x62) || (c0 == 0x64 && c1 == 0x6C) || (c0 == 0x65 && c1 == 0x64) ||
                       (c0 == 0x6F && c1 == 0x63) || (c0 == 0x74 && c1 == 0x72) || (c0 == 0x65 && c1 == 0x62) {
                        codeLen = 2
                    } else if s + 3 < n && c0 == 0x70 && c1 == 0x6B && b[s + 2] == 0x70 {
                        codeLen = 3
                    }
                }
                if codeLen > 0 {
                    let after = s + codeLen
                    if after < n && b[after] == 0x2B && after + 1 < n && b[after + 1] == 0x5D {
                        cachedTrue = true
                    } else if after < n {
                        if b[after] == 0x5D { cachedFalse = true }
                        else if hasPrefix(b, after, n, " download]") || hasPrefix(b, after, n, "⏳]") { cachedFalse = true }
                    }
                }
                i += 1
            }
        }

        private static func scanNonASCII(_ b: UnsafeBufferPointer<UInt8>, _ res: inout UInt8, _ langs: inout UInt32, _ cachedTrue: inout Bool, _ cachedFalse: inout Bool, _ seeders: inout Int?) {
            let n = b.count
            var i = 0
            while i < n {
                let c = b[i]
                if c < 0x80 {
                    // Check ASCII prefixes of accented language names: espa\xc3\xb1ol, fran\xc3\xa7ais, portugu\xc3\xaas
                    if c == 0x65 && i + 8 <= n && b[i + 1] == 0x73 && b[i + 2] == 0x70 && b[i + 3] == 0x61 && b[i + 4] == 0xC3 && b[i + 5] == 0xB1 && b[i + 6] == 0x6F && b[i + 7] == 0x6C {
                        langs |= 1 << 7
                    } else if c == 0x66 && i + 9 <= n && b[i + 1] == 0x72 && b[i + 2] == 0x61 && b[i + 3] == 0x6E && b[i + 4] == 0xC3 && b[i + 5] == 0xA7 && b[i + 6] == 0x61 && b[i + 7] == 0x69 && b[i + 8] == 0x73 {
                        langs |= 1 << 8
                    } else if c == 0x70 && i + 10 <= n && b[i + 1] == 0x6F && b[i + 2] == 0x72 && b[i + 3] == 0x74 && b[i + 4] == 0x75 && b[i + 5] == 0x67 && b[i + 6] == 0x75 && b[i + 7] == 0xC3 && b[i + 8] == 0xAA && b[i + 9] == 0x73 {
                        langs |= 1 << 11
                    }
                    i += 1
                    continue
                }
                // Fast UTF-8 byte sequence matching for emoji symbols and flag pairs (0xF0 0x9F 0x87 ...):
                if c == 0xE2 { // ⚡ (E2 9A A1), ✨ (E2 9C A8), ⏳ (E2 8F B3)
                    if i + 2 < n && b[i + 1] == 0x9A && b[i + 2] == 0xA1 { cachedTrue = true; i += 3; continue }
                    if i + 2 < n && b[i + 1] == 0x8F && b[i + 2] == 0xB3 { cachedFalse = true; i += 3; continue }
                    if i + 5 < n && b[i + 1] == 0x9C && b[i + 2] == 0xA8 && b[i + 3] == 0x20 && b[i + 4] == 0x34 && b[i + 5] == 0x6B { res |= res4k; i += 6; continue }
                } else if c == 0xF0 && i + 3 < n && b[i + 1] == 0x9F {
                    let b2 = b[i + 2], b3 = b[i + 3]
                    if b2 == 0x91 && b3 == 0xA4 { // 👤 (F0 9F 91 A4)
                        if seeders == nil { seeders = parseDigitsAfter(b, i + 4) }
                        i += 4; continue
                    }
                    if b2 == 0x87 && i + 7 < n && b[i + 4] == 0xF0 && b[i + 5] == 0x9F && b[i + 6] == 0x87 {
                        // Regional indicator pair [A..Z] mapped via low byte (0xA6='A' .. 0xBF='Z')
                        let r1 = b3, r2 = b[i + 7]
                        switch (r1, r2) {
                        case (0xAC, 0xA7), (0xBA, 0xB8): langs |= 1 << 0 // GB, US
                        case (0xAE, 0xB3): langs |= 1 << 1 // IN
                        case (0xAA, 0xB8), (0xB2, 0xBD): langs |= 1 << 7 // ES, MX
                        case (0xAB, 0xB7): langs |= 1 << 8 // FR
                        case (0xA9, 0xAA): langs |= 1 << 9 // DE
                        case (0xAE, 0xB9): langs |= 1 << 10 // IT
                        case (0xA7, 0xB7), (0xB5, 0xB9): langs |= 1 << 11 // BR, PT
                        case (0xB7, 0xBA): langs |= 1 << 12 // RU
                        case (0xAF, 0xB5): langs |= 1 << 13 // JP
                        case (0xB0, 0xB7): langs |= 1 << 14 // KR
                        case (0xA8, 0xB3): langs |= 1 << 15 // CN
                        case (0xB8, 0xA6): langs |= 1 << 16 // SA
                        case (0xB9, 0xB7): langs |= 1 << 17 // TR
                        case (0xB5, 0xB1): langs |= 1 << 18 // PL
                        case (0xB3, 0xB1): langs |= 1 << 19 // NL
                        default: break
                        }
                        i += 8; continue
                    }
                }
                i += 1
            }
        }

        private static func parseReleaseGroup(_ b: UnsafeBufferPointer<UInt8>) -> String? {
            let n = b.count
            var lineStart = 0
            while lineStart < n {
                var lineEnd = lineStart
                while lineEnd < n && b[lineEnd] != 0x0A { lineEnd += 1 }
                if containsASCII(b, lineStart, lineEnd, ".mkv") || containsASCII(b, lineStart, lineEnd, ".mp4") {
                    var e = lineEnd
                    while e > lineStart && (b[e - 1] == 0x20 || b[e - 1] == 0x09 || b[e - 1] == 0x0D) { e -= 1 }
                    if hasSuffix(b, lineStart, e, ".mkv") || hasSuffix(b, lineStart, e, ".mp4") || hasSuffix(b, lineStart, e, ".avi") || hasSuffix(b, lineStart, e, ".m4v") {
                        e -= 4
                    } else if hasSuffix(b, lineStart, e, ".ts") {
                        e -= 3
                    }
                    var gStart = e
                    while gStart > lineStart {
                        let c = b[gStart - 1]
                        if (c >= 0x61 && c <= 0x7A) || (c >= 0x30 && c <= 0x39) { gStart -= 1 }
                        else { break }
                    }
                    let gLen = e - gStart
                    if gLen >= 2 && gLen <= 12 && gStart > lineStart && b[gStart - 1] == 0x2D {
                        return String(decoding: b[gStart..<e], as: UTF8.self)
                    }
                    return nil
                }
                lineStart = lineEnd + 1
            }
            return nil
        }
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
        if matches(Regex.resUHD, s, range: range) { return .uhd4k }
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
