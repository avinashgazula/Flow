import Foundation

/// Random access to a file's bytes: a local file, or HTTP range requests against a stream.
public protocol ByteSource: Sendable {
    /// Total length in bytes, when known.
    func length() async throws -> Int64?
    /// Bytes in `range`; may return fewer at the end of the file.
    func read(_ range: Range<Int64>) async throws -> [UInt8]
}

public struct FileByteSource: ByteSource {
    public let url: URL
    public init(url: URL) { self.url = url }

    public func length() async throws -> Int64? {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes[.size] as? NSNumber)?.int64Value
    }

    public func read(_ range: Range<Int64>) async throws -> [UInt8] {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(range.lowerBound))
        let data = try handle.read(upToCount: Int(range.count)) ?? Data()
        return [UInt8](data)
    }
}

/// Bytes already in memory (tests, small files).
public struct MemoryByteSource: ByteSource {
    public let bytes: [UInt8]
    public init(_ bytes: [UInt8]) { self.bytes = bytes }
    public func length() async throws -> Int64? { Int64(bytes.count) }
    public func read(_ range: Range<Int64>) async throws -> [UInt8] {
        let lower = Int(min(range.lowerBound, Int64(bytes.count)))
        let upper = Int(min(range.upperBound, Int64(bytes.count)))
        return Array(bytes[lower..<upper])
    }
}

// MARK: - Model

public struct MatroskaColour: Hashable, Sendable, Codable {
    public var matrix: Int?
    public var bitsPerChannel: Int?
    public var range: Int?
    public var transfer: Int?
    public var primaries: Int?
    public var maxCLL: Int?
    public var maxFALL: Int?
    /// Mastering display: R, G, B, white point chromaticities (x, y) and max/min luminance.
    public var mastering: [Double]?

    /// 16 = SMPTE ST 2084 (PQ), 18 = ARIB STD-B67 (HLG).
    public var isPQ: Bool { transfer == 16 }
    public var isHLG: Bool { transfer == 18 }
}

public struct MatroskaTrack: Hashable, Sendable, Identifiable, Codable {
    public enum Kind: Int, Sendable, Codable { case video = 1, audio = 2, complex = 3, logo = 0x10, subtitle = 0x11, buttons = 0x12, control = 0x20, metadata = 0x21 }

    public var number: Int
    public var kind: Kind?
    public var codecID: String = ""
    public var codecPrivate: [UInt8] = []
    public var name: String?
    public var language: String = "eng"
    public var isEnabled = true
    public var isDefault = true
    public var isForced = false
    public var isHearingImpaired = false
    public var isCommentaryFlag = false
    /// Nanoseconds per frame, when the muxer recorded it.
    public var defaultDuration: Int64?
    public var codecDelay: Int64 = 0
    /// Nanoseconds of audio a decoder must run through before a seek target to sound right (Opus: 80 ms).
    public var seekPreRoll: Int64?
    /// Bytes removed from the start of every frame by "header stripping" compression.
    public var strippedHeader: [UInt8] = []
    public var isEncrypted = false
    public var isCompressedUnsupported = false
    /// Frames are zlib-compressed (common for subtitle tracks muxed by mkvmerge).
    public var isZlibCompressed = false

    // Video
    public var width = 0
    public var height = 0
    public var displayWidth: Int?
    public var displayHeight: Int?
    public var colour: MatroskaColour?
    /// Dolby Vision configuration record ("dvcC"/"dvvC" payload).
    public var dolbyVision: [UInt8]?
    public var dolbyVisionBoxType: String?

    // Audio
    public var sampleRate: Double = 0
    public var outputSampleRate: Double?
    public var channels = 0
    public var bitDepth: Int?

    public var id: Int { number }

    /// A commentary track, by flag or by name: never a stand-in for the soundtrack.
    public var isCommentary: Bool {
        isCommentaryFlag || (name?.range(of: "comment", options: .caseInsensitive) != nil)
    }
}

public struct MatroskaCue: Hashable, Sendable, Codable {
    /// Presentation time in nanoseconds.
    public var time: Int64
    public var track: Int
    /// Cluster offset relative to the Segment's payload.
    public var clusterPosition: Int64
    /// Block offset inside the cluster's payload, when written.
    public var relativePosition: Int64?
}

public struct MatroskaChapter: Hashable, Sendable, Codable {
    public var start: Int64
    public var end: Int64?
    public var title: String
}

public struct MatroskaHeader: Sendable, Codable {
    public var docType: String
    /// Identifies the opened file across renewed source URLs.
    public internal(set) var fileIdentity: String?
    /// Absolute offset of the Segment payload; cluster and seek positions are relative to it.
    public var segmentDataStart: Int64
    /// Absolute end of the Segment, when known.
    public var segmentEnd: Int64?
    public var timecodeScale: Int64 = 1_000_000
    /// Nanoseconds.
    public var duration: Int64?
    public var title: String?
    public var tracks: [MatroskaTrack] = []
    public var cues: [MatroskaCue] = []
    public var chapters: [MatroskaChapter] = []
    /// Absolute offset of the first Cluster.
    public var firstClusterPosition: Int64?

    public func track(_ number: Int) -> MatroskaTrack? { tracks.first { $0.number == number } }
}

public struct MatroskaBlock: Sendable {
    public var track: Int
    /// Presentation time in nanoseconds.
    public var time: Int64
    /// Nanoseconds, from BlockDuration when present.
    public var duration: Int64?
    public var isKeyframe: Bool
    /// Laced blocks carry several frames.
    public var frames: [[UInt8]]
}

public enum MatroskaError: Error, Equatable, LocalizedError {
    case notMatroska
    case unsupported(String)
    case malformed(String)

    public var errorDescription: String? {
        switch self {
        case .notMatroska: return "This isn't a Matroska file."
        case .unsupported(let what): return "Unsupported: \(what)."
        case .malformed(let what): return "The file looks damaged (\(what))."
        }
    }
}

// MARK: - Header

public enum MatroskaReader {
    /// Reads everything before the first cluster, then the Cues and Chapters wherever they live.
    public static func readHeader(_ source: ByteSource, probeSize: Int = 512 * 1024, cache: MatroskaHeaderCache? = nil) async throws -> MatroskaHeader {
        try await readOpening(source, probeSize: probeSize, cache: cache, clusterProbeSize: nil).header
    }

    static func readOpening(_ source: ByteSource, probeSize: Int = 512 * 1024, cache: MatroskaHeaderCache?,
                            clusterProbeSize: Int?, fromStart: Bool = false, checkTracks: ((MatroskaHeader) throws -> Void)? = nil,
                            didReadTracks: (@Sendable (MatroskaHeader) async -> Void)? = nil)
        async throws -> (header: MatroskaHeader, clusterProbe: [UInt8]) {
        // Someone starting at the beginning needs the whole first piece next, and asking for it separately is another trip.
        // Exactly that much once the index is known, and a guess until then.
        func openingSize(_ header: MatroskaHeader) -> Int? {
            clusterProbeSize.map { fromStart ? max($0, MatroskaRemuxer.firstPieceSize(header: header)) : $0 }
        }
        let length = try await source.length()
        let buffer = try await source.read(0..<Int64(probeSize))
        guard buffer.count >= 4, Array(buffer[0..<4]) == [0x1A, 0x45, 0xDF, 0xA3] else { throw MatroskaError.notMatroska }
        let cacheKey = MatroskaHeaderCache.key(head: buffer, length: length)
        if let remote = source as? HTTPByteSource { await cache?.remember(remote.url, as: cacheKey) }
        if let cache, var cached = await cache.header(for: cacheKey) {
            cached.fileIdentity = cacheKey
            try checkTracks?(cached)
            let position = cached.firstClusterPosition, size = openingSize(cached)
            async let cluster = readClusterProbe(source, at: position, size: size)
            await didReadTracks?(cached)
            return try await (cached, cluster)
        }
        var opening = try await parseHeader(source, buffer: buffer, length: length, probeSize: probeSize,
                                            openingSize: openingSize, checkTracks: checkTracks, didReadTracks: didReadTracks)
        var header = opening.header
        header.fileIdentity = cacheKey
        await cache?.store(header, for: cacheKey)
        opening.header = header
        return opening
    }

    private static func parseHeader(_ source: ByteSource, buffer: [UInt8], length: Int64?, probeSize: Int,
                                    openingSize: (MatroskaHeader) -> Int?, checkTracks: ((MatroskaHeader) throws -> Void)?,
                                    didReadTracks: (@Sendable (MatroskaHeader) async -> Void)?)
        async throws -> (header: MatroskaHeader, clusterProbe: [UInt8]) {

        let ebml = try EBML.readElement(buffer, at: 0)
        guard let ebmlEnd = ebml.end, ebmlEnd <= buffer.count else { throw MatroskaError.malformed("EBML header") }
        var docType = "matroska"
        for child in try EBML.children(buffer, from: ebml.dataStart, to: ebmlEnd) where child.id == MKV.docType {
            docType = EBML.string(buffer, child)
        }
        guard docType == "matroska" || docType == "webm" else { throw MatroskaError.notMatroska }

        let segment = try EBML.readElement(buffer, at: ebmlEnd)
        guard segment.id == MKV.segment else { throw MatroskaError.malformed("no Segment") }
        var header = MatroskaHeader(docType: docType, segmentDataStart: Int64(segment.dataStart))
        if let size = segment.size {
            header.segmentEnd = Int64(segment.dataStart + size)
        } else {
            header.segmentEnd = length
        }

        var seekPositions: [UInt32: Int64] = [:]
        var sawCues = false
        var sawChapters = false
        var offset = segment.dataStart

        // Walk top-level children until the first cluster. The window slides forward and jumps
        // straight over anything Flow doesn't need (attachments such as fonts can be many megabytes).
        var window = buffer
        var windowStart = 0
        let wanted: Set<UInt32> = [MKV.seekHead, MKV.info, MKV.tracks, MKV.cues, MKV.chapters]
        // How far the index can go: to whatever the file lists after it, or to the end.
        func indexSpan(at offset: Int64) -> Int64? {
            let next = seekPositions.values.filter { $0 > offset }.min()
            let end = header.segmentEnd.map { min($0, length ?? $0) } ?? length
            return next.map { $0 - offset } ?? end.map { $0 - header.segmentDataStart - offset }
        }
        var earlyIndex: Task<(bytes: [UInt8], element: EBML.Element)?, Error>?
        defer { earlyIndex?.cancel() }
        while true {
            if let segmentEnd = header.segmentEnd, Int64(offset) >= segmentEnd { break }
            if let length, Int64(offset) >= length { break }
            if offset - windowStart + 12 > window.count {
                // Past the fonts a file carries, often: a trip of its own, and the index needn't wait for it.
                if earlyIndex == nil, !sawCues, !header.tracks.isEmpty, source is HTTPByteSource, let place = seekPositions[MKV.cues] {
                    try checkTracks?(header)
                    let at = header.segmentDataStart + place, span = indexSpan(at: place)
                    earlyIndex = Task { try await readTopLevel(source, at: at, expecting: MKV.cues, indexedSpan: span) }
                }
                window = try await source.read(Int64(offset)..<Int64(offset + probeSize))
                windowStart = offset
                if window.count < 2 { break }
            }
            var element = try EBML.readElement(window, at: offset - windowStart)
            if element.id == MKV.cluster {
                header.firstClusterPosition = Int64(offset)
                break
            }
            guard let relativeEnd = element.end else { throw MatroskaError.malformed("unknown-size top-level element") }
            let end = windowStart + relativeEnd
            if wanted.contains(element.id) && relativeEnd > window.count {
                guard end - offset < 64 * 1024 * 1024 else { offset = end; continue }
                window = try await source.read(Int64(offset)..<Int64(end))
                windowStart = offset
                element = try EBML.readElement(window, at: 0)
                guard let refreshedEnd = element.end, refreshedEnd <= window.count else { throw MatroskaError.malformed("truncated header") }
            }
            switch element.id {
            case MKV.seekHead:
                for (id, position) in try parseSeekHead(window, element) { seekPositions[id] = position }
            case MKV.info:
                try parseInfo(window, element, into: &header)
            case MKV.tracks:
                header.tracks = try parseTracks(window, element)
            case MKV.cues:
                header.cues = try parseCues(window, element)
                sawCues = true
            case MKV.chapters:
                header.chapters = try parseChapters(window, element)
                sawChapters = true
            default:
                break
            }
            offset = end
        }

        // Before the index is asked for: from a distant server that takes seconds, wasted on a file something else will play.
        try checkTracks?(header)
        // Cues and chapters usually sit after the clusters. Their reads are independent.
        let cuesOffset = sawCues ? nil : seekPositions[MKV.cues]
        let cuesPosition = cuesOffset.map { header.segmentDataStart + $0 }
        let cuesSpan = cuesOffset.flatMap { indexSpan(at: $0) }
        let chaptersPosition = sawChapters ? nil : seekPositions[MKV.chapters].map { header.segmentDataStart + $0 }
        let firstCluster = header.firstClusterPosition, opening = openingSize(header), early = sawCues ? nil : earlyIndex
        async let clusterProbe = readClusterProbe(source, at: firstCluster, size: opening)
        async let cues = early != nil ? early?.value : readTopLevel(source, at: cuesPosition, expecting: MKV.cues, indexedSpan: cuesSpan)
        async let chapters = readTopLevel(source, at: chaptersPosition, expecting: MKV.chapters)
        await didReadTracks?(header)
        if let element = try await cues {
            header.cues = try parseCues(element.bytes, element.element)
        }
        let hasIndex = !header.cues.isEmpty
        if hasIndex {
            header.scaleCueTimes()
            header.cues.sort { $0.time < $1.time }
        }
        // The index is usually here before the opening is. Where the guess was short, the rest goes out now.
        let exact = hasIndex ? openingSize(header) : nil
        async let rest = (exact ?? 0) > (opening ?? 0) ? readClusterProbe(source, at: firstCluster, size: exact) : []
        if let element = try await chapters {
            header.chapters = (try? parseChapters(element.bytes, element.element)) ?? []
        }
        // A second SeekHead at the end sometimes indexes the Cues.
        if header.cues.isEmpty, let position = seekPositions[MKV.seekHead],
           let element = try await readTopLevel(source, at: header.segmentDataStart + position, expecting: MKV.seekHead) {
            let more = try parseSeekHead(element.bytes, element.element)
            if let cuesPosition = more.first(where: { $0.0 == MKV.cues })?.1,
               let cues = try await readTopLevel(source, at: header.segmentDataStart + cuesPosition, expecting: MKV.cues) {
                header.cues = try parseCues(cues.bytes, cues.element)
            }
        }
        if !hasIndex {
            header.scaleCueTimes()
            header.cues.sort { $0.time < $1.time }
        }
        let probe = try await clusterProbe, whole = try await rest
        return (header, whole.count > probe.count ? whole : probe)
    }

    private static func readClusterProbe(_ source: ByteSource, at position: Int64?, size: Int?) async throws -> [UInt8] {
        guard let position, let size else { return [] }
        let range = position..<(position + Int64(size))
        if let remote = source as? HTTPByteSource { return try await remote.readOpeningCluster(range) }
        return try await source.read(range)
    }

    /// Reads the indexed element, fetching the remainder if it exceeds the probe.
    static func readTopLevel(_ source: ByteSource, at position: Int64?, expecting id: UInt32,
                             indexedSpan: Int64? = nil) async throws -> (bytes: [UInt8], element: EBML.Element)? {
        guard let position else { return nil }
        // What the file lists next, or its end, often gives the exact size of Cues. Trust it only as a bounded read hint, then
        // verify the size in the element itself. A show with a keyframe every second has 5 MB of them, and what a first read
        // left out took a second one.
        let probeSize: Int64
        if let indexedSpan, (12...(8 * 1024 * 1024)).contains(indexedSpan) {
            probeSize = indexedSpan
        } else {
            probeSize = id == MKV.cues ? 1024 * 1024 : 32 * 1024
        }
        let range = position..<(position + probeSize)
        var bytes = if let remote = source as? HTTPByteSource { try await remote.readIndex(range) } else { try await source.read(range) }
        guard let probe = try? EBML.readElement(bytes, at: 0), probe.id == id, let size = probe.size else { return nil }
        let total = probe.dataStart + size
        if bytes.count < total {
            bytes += try await source.read((position + Int64(bytes.count))..<(position + Int64(total)))
        }
        guard bytes.count >= total else { return nil }
        bytes = Array(bytes.prefix(total))
        return (bytes, try EBML.readElement(bytes, at: 0))
    }

    static func parseSeekHead(_ b: [UInt8], _ e: EBML.Element) throws -> [(UInt32, Int64)] {
        var out: [(UInt32, Int64)] = []
        for seek in try EBML.children(b, from: e.dataStart, to: e.end!) where seek.id == MKV.seek {
            var id: UInt32?
            var position: Int64?
            for child in try EBML.children(b, from: seek.dataStart, to: seek.end!) {
                if child.id == MKV.seekID { id = UInt32(truncatingIfNeeded: EBML.uint(b, child)) }
                if child.id == MKV.seekPosition { position = Int64(EBML.uint(b, child)) }
            }
            if let id, let position { out.append((id, position)) }
        }
        return out
    }

    static func parseInfo(_ b: [UInt8], _ e: EBML.Element, into header: inout MatroskaHeader) throws {
        var rawDuration: Double?
        for child in try EBML.children(b, from: e.dataStart, to: e.end!) {
            switch child.id {
            case MKV.timecodeScale: header.timecodeScale = min(max(1, Int64(EBML.uint(b, child))), 1_000_000_000)
            case MKV.duration: rawDuration = EBML.float(b, child)
            case MKV.title: header.title = EBML.string(b, child)
            default: break
            }
        }
        // A corrupt duration (NaN, infinite, negative or absurd) is ignored rather than trusted.
        if let rawDuration {
            let ns = rawDuration * Double(header.timecodeScale)
            if ns.isFinite, ns > 0, ns < 1e17 { header.duration = Int64(ns) }
        }
    }

    static func parseTracks(_ b: [UInt8], _ e: EBML.Element) throws -> [MatroskaTrack] {
        var tracks: [MatroskaTrack] = []
        for entry in try EBML.children(b, from: e.dataStart, to: e.end!) where entry.id == MKV.trackEntry {
            var t = MatroskaTrack(number: 0)
            var bcp47: String?
            for child in try EBML.children(b, from: entry.dataStart, to: entry.end!) {
                switch child.id {
                case MKV.trackNumber: t.number = Int(EBML.uint(b, child))
                case MKV.trackType: t.kind = MatroskaTrack.Kind(rawValue: Int(EBML.uint(b, child)))
                case MKV.flagEnabled: t.isEnabled = EBML.uint(b, child) != 0
                case MKV.flagDefault: t.isDefault = EBML.uint(b, child) != 0
                case MKV.flagForced: t.isForced = EBML.uint(b, child) != 0
                case MKV.flagHearingImpaired: t.isHearingImpaired = EBML.uint(b, child) != 0
                case MKV.flagCommentary: t.isCommentaryFlag = EBML.uint(b, child) != 0
                case MKV.defaultDuration: t.defaultDuration = Int64(EBML.uint(b, child))
                case MKV.name: t.name = EBML.string(b, child)
                case MKV.language: t.language = EBML.string(b, child)
                case MKV.languageBCP47: bcp47 = EBML.string(b, child)
                case MKV.codecID: t.codecID = EBML.string(b, child)
                case MKV.codecPrivate: t.codecPrivate = EBML.bytes(b, child)
                case MKV.codecDelay: t.codecDelay = Int64(EBML.uint(b, child))
                case MKV.seekPreRoll: t.seekPreRoll = Int64(EBML.uint(b, child))
                case MKV.contentEncodings: try parseEncodings(b, child, into: &t)
                case MKV.video: try parseVideo(b, child, into: &t)
                case MKV.audio:
                    for a in try EBML.children(b, from: child.dataStart, to: child.end!) {
                        switch a.id {
                        case MKV.samplingFrequency: t.sampleRate = EBML.float(b, a)
                        case MKV.outputSamplingFrequency: t.outputSampleRate = EBML.float(b, a)
                        case MKV.channels: t.channels = Int(EBML.uint(b, a))
                        case MKV.bitDepth: t.bitDepth = Int(EBML.uint(b, a))
                        default: break
                        }
                    }
                case MKV.blockAdditionMapping:
                    var type: UInt64 = 0
                    var extra: [UInt8] = []
                    for m in try EBML.children(b, from: child.dataStart, to: child.end!) {
                        if m.id == MKV.blockAddIDType { type = EBML.uint(b, m) }
                        if m.id == MKV.blockAddIDExtraData { extra = EBML.bytes(b, m) }
                    }
                    if type == 0x6476_6343 || type == 0x6476_7643 || type == 0x6476_7743, !extra.isEmpty {
                        t.dolbyVision = extra
                        t.dolbyVisionBoxType = type == 0x6476_6343 ? "dvcC" : (type == 0x6476_7643 ? "dvvC" : "dvwC")
                    }
                default: break
                }
            }
            if let bcp47, !bcp47.isEmpty { t.language = bcp47 }
            if !(1...768_000).contains(t.sampleRate) { t.sampleRate = 8000 }
            if let rate = t.outputSampleRate, !(1...768_000).contains(rate) { t.outputSampleRate = nil }
            if t.channels == 0 { t.channels = 1 }
            tracks.append(t)
        }
        return tracks
    }

    private static func parseEncodings(_ b: [UInt8], _ e: EBML.Element, into t: inout MatroskaTrack) throws {
        for encoding in try EBML.children(b, from: e.dataStart, to: e.end!) where encoding.id == MKV.contentEncoding {
            for child in try EBML.children(b, from: encoding.dataStart, to: encoding.end!) {
                if child.id == MKV.contentEncryption { t.isEncrypted = true }
                if child.id == MKV.contentCompression {
                    var algorithm: UInt64 = 0
                    var settings: [UInt8] = []
                    for c in try EBML.children(b, from: child.dataStart, to: child.end!) {
                        if c.id == MKV.contentCompAlgo { algorithm = EBML.uint(b, c) }
                        if c.id == MKV.contentCompSettings { settings = EBML.bytes(b, c) }
                    }
                    switch algorithm {
                    case 0: t.isZlibCompressed = true
                    case 3: t.strippedHeader = settings
                    default: t.isCompressedUnsupported = true
                    }
                }
            }
        }
    }

    private static func parseVideo(_ b: [UInt8], _ e: EBML.Element, into t: inout MatroskaTrack) throws {
        for v in try EBML.children(b, from: e.dataStart, to: e.end!) {
            switch v.id {
            case MKV.pixelWidth: t.width = Int(EBML.uint(b, v))
            case MKV.pixelHeight: t.height = Int(EBML.uint(b, v))
            case MKV.displayWidth: t.displayWidth = Int(EBML.uint(b, v))
            case MKV.displayHeight: t.displayHeight = Int(EBML.uint(b, v))
            case MKV.colour:
                var c = MatroskaColour()
                for field in try EBML.children(b, from: v.dataStart, to: v.end!) {
                    switch field.id {
                    case MKV.matrixCoefficients: c.matrix = Int(EBML.uint(b, field))
                    case MKV.bitsPerChannel: c.bitsPerChannel = Int(EBML.uint(b, field))
                    case MKV.colourRange: c.range = Int(EBML.uint(b, field))
                    case MKV.transferCharacteristics: c.transfer = Int(EBML.uint(b, field))
                    case MKV.primaries: c.primaries = Int(EBML.uint(b, field))
                    case MKV.maxCLL: c.maxCLL = Int(EBML.uint(b, field))
                    case MKV.maxFALL: c.maxFALL = Int(EBML.uint(b, field))
                    case MKV.masteringMetadata:
                        var values = [Double](repeating: 0, count: 10)
                        var found = false
                        for m in try EBML.children(b, from: field.dataStart, to: field.end!) where (0x55D1...0x55DA).contains(m.id) {
                            values[Int(m.id - 0x55D1)] = EBML.float(b, m)
                            found = true
                        }
                        if found { c.mastering = values }
                    default: break
                    }
                }
                t.colour = c
            default: break
            }
        }
    }

    static func parseCues(_ b: [UInt8], _ e: EBML.Element) throws -> [MatroskaCue] {
        var cues: [MatroskaCue] = []
        for point in try EBML.children(b, from: e.dataStart, to: e.end!) where point.id == MKV.cuePoint {
            var time: Int64 = 0
            var positions: [(Int, Int64, Int64?)] = []
            for child in try EBML.children(b, from: point.dataStart, to: point.end!) {
                if child.id == MKV.cueTime { time = Int64(EBML.uint(b, child)) }
                if child.id == MKV.cueTrackPositions {
                    var track = 0
                    var cluster: Int64 = 0
                    var relative: Int64?
                    for p in try EBML.children(b, from: child.dataStart, to: child.end!) {
                        switch p.id {
                        case MKV.cueTrack: track = Int(EBML.uint(b, p))
                        case MKV.cueClusterPosition: cluster = Int64(EBML.uint(b, p))
                        case MKV.cueRelativePosition: relative = Int64(EBML.uint(b, p))
                        default: break
                        }
                    }
                    positions.append((track, cluster, relative))
                }
            }
            for (track, cluster, relative) in positions {
                // Times are in timecode-scale units here; the caller scales them once it knows the scale.
                cues.append(MatroskaCue(time: time, track: track, clusterPosition: cluster, relativePosition: relative))
            }
        }
        return cues
    }

    static func parseChapters(_ b: [UInt8], _ e: EBML.Element) throws -> [MatroskaChapter] {
        var editions: [(isDefault: Bool, chapters: [MatroskaChapter])] = []
        for edition in try EBML.children(b, from: e.dataStart, to: e.end!) where edition.id == MKV.editionEntry {
            var isDefault = false
            var chapters: [MatroskaChapter] = []
            func atoms(_ parent: EBML.Element) throws {
                for atom in try EBML.children(b, from: parent.dataStart, to: parent.end!) {
                    if atom.id == MKV.editionFlagDefault { isDefault = EBML.uint(b, atom) != 0 }
                    guard atom.id == MKV.chapterAtom else { continue }
                    var start: Int64 = 0
                    var end: Int64?
                    var hidden = false
                    var title = ""
                    for child in try EBML.children(b, from: atom.dataStart, to: atom.end!) {
                        switch child.id {
                        case MKV.chapterTimeStart: start = Int64(EBML.uint(b, child))
                        case MKV.chapterTimeEnd: end = Int64(EBML.uint(b, child))
                        case MKV.chapterFlagHidden: hidden = EBML.uint(b, child) != 0
                        case MKV.chapterDisplay where title.isEmpty:
                            for d in try EBML.children(b, from: child.dataStart, to: child.end!) where d.id == MKV.chapString {
                                title = EBML.string(b, d)
                            }
                        default: break
                        }
                    }
                    if !hidden { chapters.append(MatroskaChapter(start: start, end: end, title: title)) }
                }
            }
            try atoms(edition)
            editions.append((isDefault, chapters))
        }
        let chosen = editions.first { $0.isDefault } ?? editions.first
        return (chosen?.chapters ?? []).sorted { $0.start < $1.start }
    }
}

extension MatroskaHeader {
    /// Cue times arrive in timecode-scale units; this puts them in nanoseconds.
    mutating func scaleCueTimes() {
        for i in cues.indices { cues[i].time = cues[i].time &* timecodeScale }
        cues.removeAll { $0.time < 0 || $0.time >= MatroskaClusterParser.maxTime }
    }
}

// MARK: - Clusters

public enum MatroskaClusterParser {
    /// Parses every block in `bytes`, which starts at a Cluster boundary.
    /// A trailing partial cluster is parsed as far as its complete children go.
    public static func blocks(_ b: [UInt8], timecodeScale: Int64, tracks: [MatroskaTrack]) throws -> [MatroskaBlock] {
        parseClusters(b, timecodeScale: timecodeScale, tracks: tracks).blocks
    }

    /// The overlap starts with the cluster shared by two HLS segments. Record its first block index
    /// during the same parse, so a large shared cluster never needs a second copy or demux pass.
    static func parseClusters(_ b: [UInt8], timecodeScale: Int64, tracks: [MatroskaTrack],
                              overlapFrom: Int? = nil) -> (blocks: [MatroskaBlock], overlapIndex: Int?) {
        let stripped = Dictionary(uniqueKeysWithValues: tracks.filter { !$0.strippedHeader.isEmpty }.map { ($0.number, $0.strippedHeader) })
        let zlib = Set(tracks.filter(\.isZlibCompressed).map(\.number))
        var out: [MatroskaBlock] = []
        var overlapIndex: Int?
        var i = 0
        while i + 4 < b.count {
            guard let cluster = try? EBML.readElement(b, at: i) else { break }
            guard cluster.id == MKV.cluster else {
                // Something else between clusters (Cues, Tags, Void): skip it if its size is known.
                guard let end = cluster.end else { break }
                i = end
                continue
            }
            let clusterEnd = min(cluster.end ?? b.count, b.count)
            if overlapIndex == nil, let overlapFrom, i >= overlapFrom { overlapIndex = out.count }
            var clusterTime: Int64 = 0
            var j = cluster.dataStart
            while j < clusterEnd {
                guard let child = try? EBML.readElement(b, at: j) else { break }
                if cluster.size == nil && MKV.topLevel.contains(child.id) { break }
                guard let childEnd = child.end, childEnd <= clusterEnd else { break }
                var block: MatroskaBlock?
                switch child.id {
                case MKV.timecode:
                    clusterTime = Int64(EBML.uint(b, child))
                case MKV.simpleBlock:
                    block = parseBlock(b, child.dataStart, childEnd, clusterTime: clusterTime, scale: timecodeScale, simple: true, stripped: stripped, zlib: zlib)
                case MKV.blockGroup:
                    var duration: Int64?
                    var hasReference = false
                    for g in (try? EBML.children(b, from: child.dataStart, to: childEnd)) ?? [] {
                        switch g.id {
                        case MKV.block:
                            block = parseBlock(b, g.dataStart, g.end!, clusterTime: clusterTime, scale: timecodeScale, simple: false, stripped: stripped, zlib: zlib)
                        case MKV.blockDuration: duration = min(Int64(EBML.uint(b, g)) &* timecodeScale, MatroskaClusterParser.maxTime)
                        case MKV.referenceBlock: hasReference = true
                        default: break
                        }
                    }
                    block?.duration = duration
                    block?.isKeyframe = !hasReference
                default:
                    break
                }
                if let block {
                    out.append(block)
                }
                j = childEnd
            }
            i = cluster.size == nil ? j : (cluster.end ?? b.count)
        }
        return (out, overlapIndex)
    }

    static let maxTime: Int64 = 100_000_000_000_000_000

    static func parseBlock(_ b: [UInt8], _ start: Int, _ end: Int, clusterTime: Int64, scale: Int64, simple: Bool, stripped: [Int: [UInt8]], zlib: Set<Int> = []) -> MatroskaBlock? {
        var i = start
        guard let (trackNumber, _, _) = try? EBML.readVInt(b, &i), i + 3 <= end else { return nil }
        let relative = Int16(bitPattern: UInt16(b[i]) << 8 | UInt16(b[i + 1]))
        let flags = b[i + 2]
        i += 3
        let track = Int(trackNumber)
        // Times beyond about three years only come from corrupt files; dropping those blocks keeps
        // every later calculation (×90 kHz, + delays) clear of overflow.
        let (time, overflow) = (clusterTime &+ Int64(relative)).multipliedReportingOverflow(by: scale)
        guard !overflow, time > -Self.maxTime, time < Self.maxTime else { return nil }
        let keyframe = simple ? (flags & 0x80) != 0 : true

        var frames: [[UInt8]] = []
        switch (flags >> 1) & 0x03 {
        case 0:
            frames = [Array(b[i..<end])]
        case 1: // Xiph lacing
            guard i < end else { return nil }
            let count = Int(b[i]) + 1
            i += 1
            var sizes: [Int] = []
            for _ in 0..<(count - 1) {
                var size = 0
                while i < end {
                    let v = Int(b[i]); i += 1
                    size += v
                    if v != 255 { break }
                }
                sizes.append(size)
            }
            frames = slice(b, &i, end, sizes: sizes)
        case 2: // fixed-size lacing
            guard i < end else { return nil }
            let count = Int(b[i]) + 1
            i += 1
            let size = (end - i) / count
            frames = (0..<count).map { k in Array(b[(i + k * size)..<(i + (k + 1) * size)]) }
        default: // EBML lacing
            guard i < end else { return nil }
            let count = Int(b[i]) + 1
            i += 1
            guard let (first, _, _) = try? EBML.readVInt(b, &i), first <= UInt64(end - i) else { return nil }
            var sizes = [Int(first)]
            var total = Int(first)
            for _ in 1..<max(1, count - 1) where count > 2 {
                guard let (raw, length, _) = try? EBML.readVInt(b, &i),
                      (1...8).contains(length),
                      raw <= UInt64(Int64.max) else { return nil }
                // Signed difference: subtract half the range for this length.
                let bias = (Int64(1) << (7 * length - 1)) - 1
                let delta = Int64(raw) - bias
                guard let previous = sizes.last,
                      let next64 = Int64(exactly: previous)?.addingReportingOverflow(delta),
                      !next64.overflow,
                      next64.partialValue >= 0,
                      let next = Int(exactly: next64.partialValue),
                      next <= end - i - total else { return nil }
                sizes.append(next)
                total += next
            }
            frames = slice(b, &i, end, sizes: sizes)
        }
        if zlib.contains(track) {
            frames = frames.map { frame in
                guard frame.count > 2, let inflated = try? Inflate.raw(Data(frame), offset: 2) else { return frame }
                return [UInt8](inflated)
            }
        }
        if let prefix = stripped[track] { frames = frames.map { prefix + $0 } }
        return MatroskaBlock(track: track, time: time, duration: nil, isKeyframe: keyframe, frames: frames)
    }

    /// Frames with explicit sizes, then the remainder as the last frame.
    private static func slice(_ b: [UInt8], _ i: inout Int, _ end: Int, sizes: [Int]) -> [[UInt8]] {
        var frames: [[UInt8]] = []
        for size in sizes {
            guard size >= 0, i + size <= end else { return frames }
            frames.append(Array(b[i..<(i + size)]))
            i += size
        }
        if i <= end { frames.append(Array(b[i..<end])) }
        return frames
    }
}
