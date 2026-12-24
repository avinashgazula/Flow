import Foundation
#if canImport(CoreMedia)
import CoreMedia
import CoreVideo
#endif

/// Turns a Matroska file into HLS that AVPlayer plays natively, without re-encoding:
/// video and each playable audio track become fragmented-MP4 renditions, text subtitles
/// become WebVTT. Segments are cut at the file's own keyframe index (Cues) and built on
/// demand from HTTP range reads, so seeking anywhere costs one segment's worth of data.
public actor MatroskaRemuxer {
    public struct OutputTrack: Sendable, Identifiable {
        public enum Role: Sendable { case video, audio, subtitle, bitmap }
        public let role: Role
        public let source: MatroskaTrack
        public let codecString: String
        public let timescale: UInt32
        public let label: String
        let sampleEntry: [UInt8]
        /// PCM samples per frame for fixed-frame audio codecs.
        let frameSamples: Int
        let codec: Codec
        /// Dolby Atmos in Dolby Digital Plus (joint object coding).
        public var isAtmos = false
        /// Dolby tracks: how many dB quieter than mastered the decoder plays them (31 minus the declared
        /// dialogue level), which `setLoudnessBoost` can give back.
        public var loudnessHeadroom: Int?
        /// Dolby Vision profile 7 played as 8.1: each sample's RPUs are rewritten and its enhancement layer dropped.
        public var convertsToProfile81 = false
        /// Bytes in each NAL unit's length prefix (from the HEVC configuration).
        var nalLengthSize = 4
        var hevcParameterSets: HEVCParameterSets?
        var supplementalCodec: String?
        /// Whether compatible mode can remove the video metadata and use the base layer.
        public internal(set) var canStripDolbyVision = false
        /// A soundtrack's first frame, played once where the track has nothing (see `quiet`).
        var openingFrame: [UInt8]?
        /// For tracks decoded on the device: what decodes them and how its samples line up with the timestamps.
        var decodeSetup: AudioDecoderSetup?

        public var id: Int { source.number }
        public var language: String { source.language }
        /// DTS, TrueHD, Opus, Vorbis or another codec decoded on the device: its decoder carries state from one segment to the next.
        public var isDecodedOnDevice: Bool { codec == .decoded }
    }

    enum Codec: Sendable { case h264, hevc, av1, aac, mp3, ac3, eac3, flac, decoded, text, ass, pgs, vobsub }

    public struct Skipped: Sendable, Hashable {
        public let track: MatroskaTrack
        public let reason: String
    }

    public struct Segment: Sendable, Hashable {
        public let index: Int
        /// Nanoseconds.
        public let start: Int64
        public let end: Int64
        let byteStart: Int64
        let byteEnd: Int64
        public var duration: Double { Double(end - start) / 1e9 }
    }

    public nonisolated let header: MatroskaHeader
    public nonisolated let video: OutputTrack?
    public nonisolated let audio: [OutputTrack]
    public nonisolated let subtitles: [OutputTrack]
    /// Picture-based subtitles (Blu-ray PGS): not part of the HLS; Flow decodes and draws them itself.
    public nonisolated let bitmapSubtitles: [OutputTrack]
    public nonisolated let skipped: [Skipped]
    public nonisolated let segments: [Segment]
    public nonisolated let duration: Double
    /// Added to every track's timestamps so B-frame reordering never needs a negative
    /// composition offset (nanoseconds). Zero when the video has no B-frames.
    public nonisolated let presentationDelay: Int64
    /// Keyframes, a few seconds apart, for the I-frame playlist that gives Apple TV's scrubber its
    /// thumbnails. Each is fetched on its own, so scrubbing never downloads whole segments.
    public nonisolated let trickPlayFrames: [MatroskaCue]
    /// Opened with `compatible`: no Dolby Vision configuration or Atmos signalling.
    public nonisolated let isCompatible: Bool
    public nonisolated let signalsAtmos: Bool

    /// The file's average data rate, from its segment plan.
    public nonisolated var bytesPerSecond: Double {
        let duration = segments.reduce(0) { $0 + $1.duration }
        guard duration > 0 else { return 0 }
        return Double(segments.reduce(Int64(0)) { $0 + ($1.byteEnd - $1.byteStart) }) / duration
    }

    /// False when the only playable audio is commentary: the soundtrack itself can't be played.
    public nonisolated var hasPlayableSoundtrack: Bool { audio.contains { !$0.source.isCommentary } }

    /// Timed steps for diagnosing a start that never finishes.
    public nonisolated let trace = RemuxTrace()
    private let source: ByteSource
    private var cache: [Int: LoadedSegment] = [:]
    private var cacheOrder: [Int] = []
    private var cachedSourceBytes = 0
    private static let demuxCacheLimit = 80 * 1024 * 1024
    private var inflight: [Int: Task<LoadedSegment, Error>] = [:]
    /// The segment each open request from the player is for, the last one asked for, and those it hung up on.
    private var wanted: [UUID: Int] = [:]
    private var lastWanted: Int?
    private var abandoned: Set<Int> = []
    private var prefetching: Set<Int> = []
    private var isClosed = false
    private var thumbnails: [(index: Int, bytes: [UInt8])] = []
    private var thumbnailsInFlight: [Int: Task<[UInt8]?, Error>] = [:]
    /// How many requests wait for each thumbnail.
    private var thumbnailCallers: [Int: Int] = [:]
    private var thumbnailBeingRead: Int?
    private var thumbnailQueue: Task<Void, Never>?
    private var videoInFlight: [Int: Task<[UInt8], Error>] = [:]
    /// AVPlayer can issue overlapping range requests or retry a fragment. Keep recent results within a fixed memory budget.
    private var finishedVideo: [(index: Int, bytes: [UInt8])] = []
    private static let videoCacheLimit = 32 * 1024 * 1024

    private struct LoadedSegment: Sendable {
        var blocks: [MatroskaBlock]
        var overlapIndex: Int?
        var sourceBytes: Int
    }
    private var bitmapTrack: Int?
    private var textTrack: Int?
    private var textCues: [SubtitleCue] = []
    private var textSegments = Set<Int>()
    private var bitmapDecoder = BitmapDecoder.pgs(PGSDecoder())
    private var bitmapCues: [BitmapSubtitle] = []
    private var decodedSegments = Set<Int>()
    private var transcoders: [Int: AudioTranscoder] = [:]
    /// Segments of decoded tracks already built, newest last. The player gives up on a request after about two seconds and asks
    /// again; without this every retry would decode the same segment once more, and none would ever finish in time.
    private typealias AudioFragment = (samples: [MP4.Sample], time: UInt64)
    private var finishedDecodedSegments: [(key: String, fragment: AudioFragment)] = []
    /// Soundtracks the device's own decoder has given at least some sound for.
    private var heardTracks: Set<Int> = []
    private var decodedInFlight: [String: Task<AudioFragment, Error>] = [:]
    /// Each decoded track's latest decode, which the next one waits for: a track's decoder carries on from segment to segment.
    private var decodeQueue: [Int: Task<Void, Never>] = [:]
    /// dB of Dolby headroom to give back (see `DolbyLoudness`); applies to segments built from now on.
    private var loudnessBoost = 0

    /// Plays Dolby Digital and Dolby Digital Plus tracks up to `dB` louder. Segments already handed to
    /// the player keep their level, so reload the item to hear it at once.
    public func setLoudnessBoost(_ dB: Int) { loudnessBoost = max(0, min(30, dB)) }

    /// Reads the header and enough of the first clusters to configure Dolby audio, then plans segments.
    /// `targetSegment` nil picks a length from the file's bitrate (see `segmentLength`).
    /// `preferredAudioLanguage` (ISO 639 or BCP 47) makes that language's soundtrack the default;
    /// `fallbackAudioLanguages` are tried, in order, when the file has none in it.
    /// `compatible` drops the extras some players refuse: the Dolby Vision configuration (the HDR10 base
    /// layer still plays) and Atmos signalling (the 5.1 bed still plays). Flow retries with it when a stream fails.
    public static let clusterProbeSize = 2 * 1024 * 1024
    /// How far into a film the first frame of a soundtrack is looked for.
    private static let longestFrameSearch = 12 * 1024 * 1024

    public static func open(_ source: ByteSource, targetSegment: Double? = nil, preferredAudioLanguage: String? = nil,
                            fallbackAudioLanguages: [String] = [], headerCache: MatroskaHeaderCache? = nil, compatible: Bool = false, dolbyVision: Bool = true,
                            convertProfile7: Bool = false, signalAtmos: Bool = true, headerProbeSize: Int = 512 * 1024,
                            clusterProbeSize: Int = MatroskaRemuxer.clusterProbeSize, fromStart: Bool = false,
                            canShow: (@Sendable (_ codecID: String, _ codec: String) -> Bool)? = nil,
                            prepareDisplay: (@Sendable (Float, VideoFormatDescription) async -> Void)? = nil) async throws -> MatroskaRemuxer {
        // AC-3 and E-AC-3 configuration comes from a real frame, so look at the start of the file.
        // Read that probe alongside the seek index so both are ready for the first segment.
        let didReadTracks: (@Sendable (MatroskaHeader) async -> Void)?
        if let prepareDisplay {
            didReadTracks = { header in
                guard header.firstClusterPosition != nil,
                      let track = header.tracks.first(where: { $0.kind == .video && $0.isEnabled }),
                      // Without these the header can't say whether the film is HDR. The player asks again once it has them.
                      track.codecID != "V_MPEGH/ISO/HEVC" || !HEVCParameterSets.isMissing(from: track.codecPrivate),
                      case .success(let output) = Self.videoOutput(track, label: "", keepDolbyVision: dolbyVision && !compatible,
                                                                   convertProfile7: convertProfile7),
                      let format = Self.displayFormat(output) else { return }
                await prepareDisplay(format.refreshRate, format.description)
            }
        } else {
            didReadTracks = nil
        }
        let checkTracks: (MatroskaHeader) throws -> Void = { header in
            try Self.checkPicture(header.tracks, keepDolbyVision: dolbyVision && !compatible, convertProfile7: convertProfile7, canShow: canShow)
        }
        let (header, probe) = try await MatroskaReader.readOpening(source, probeSize: headerProbeSize, cache: headerCache, clusterProbeSize: clusterProbeSize,
                                                                 fromStart: fromStart, checkTracks: checkTracks,
                                                                 didReadTracks: didReadTracks)
        guard header.firstClusterPosition != nil else { throw MatroskaError.malformed("no clusters") }
        // The first few megabytes describe the tracks; the rest is there to be played.
        var probeBlocks = (try? MatroskaClusterParser.blocks(Array(probe.prefix(clusterProbeSize)), timecodeScale: header.timecodeScale, tracks: header.tracks)) ?? []
        var firstFrames: [Int: [UInt8]] = [:]
        for block in probeBlocks where firstFrames[block.track] == nil { firstFrames[block.track] = block.frames.first }
        // A busy opening can hold more picture than that before the first sound. These soundtracks can't be described without a
        // frame, and leaving them out sent the whole film to the other player.
        let needsFrame = header.tracks.filter { $0.isEnabled && ["A_AC3", "A_EAC3"].contains($0.codecID) }.map(\.number)
        if let start = header.firstClusterPosition, needsFrame.contains(where: { firstFrames[$0] == nil }) {
            var opening = Array(probe.prefix(clusterProbeSize))
            // In one large read, which goes out in parallel parts: a trip for each small one took a second apiece.
            while opening.count < Self.longestFrameSearch, needsFrame.contains(where: { firstFrames[$0] == nil }) {
                let from = start + Int64(opening.count)
                let range = from..<(start + Int64(Self.longestFrameSearch))
                let more: [UInt8]
                if let remote = source as? HTTPByteSource { more = try await remote.readOpeningCluster(range) } else { more = try await source.read(range) }
                guard !more.isEmpty else { break }
                opening += more
                probeBlocks = (try? MatroskaClusterParser.blocks(opening, timecodeScale: header.timecodeScale, tracks: header.tracks)) ?? probeBlocks
                for block in probeBlocks where firstFrames[block.track] == nil { firstFrames[block.track] = block.frames.first }
            }
            PlaybackStartup.note("looked for the first sound in \(opening.count / 1024)KB: "
                + needsFrame.map { firstFrames[$0].map { $0.prefix(8).map { String(format: "%02x", $0) }.joined() } ?? "none" }.joined(separator: ", "))
        }

        var video: OutputTrack?
        var audio: [OutputTrack] = []
        var subtitles: [OutputTrack] = []
        var skipped: [Skipped] = []
        var bitmaps: [OutputTrack] = []
        for listed in header.tracks where listed.isEnabled {
            var track = listed
            if track.codecID == "V_MPEGH/ISO/HEVC", HEVCParameterSets.isMissing(from: track.codecPrivate),
               let keyframe = probeBlocks.first(where: { $0.track == track.number && $0.isKeyframe })?.frames.first,
               let completed = HEVCParameterSets.completed(track.codecPrivate, from: keyframe) {
                track.codecPrivate = completed
            }
            switch Self.output(for: track, firstFrame: firstFrames[track.number], compatible: compatible, dolbyVision: dolbyVision,
                               convertProfile7: convertProfile7) {
            case .success(let out):
                switch out.role {
                case .video where video == nil: video = out
                case .video: skipped.append(Skipped(track: track, reason: "Extra video track"))
                case .audio:
                    var sound = out
                    sound.openingFrame = firstFrames[track.number].flatMap { out.codec == .ac3 ? AC3.frames($0).first : $0 }
                    audio.append(sound)
                case .subtitle: subtitles.append(out)
                case .bitmap: bitmaps.append(out)
                }
            case .failure(let reason):
                skipped.append(Skipped(track: track, reason: reason.message))
            }
        }

        if let unsupportedVideo = skipped.first(where: { $0.track.kind == .video }), video == nil {
            throw MatroskaError.unsupported(unsupportedVideo.reason)
        }
        if video == nil && audio.isEmpty {
            throw MatroskaError.unsupported(skipped.first?.reason ?? "no playable tracks")
        }
        audio = Self.ordered(audio, preferredLanguages: ([preferredAudioLanguage].compactMap { $0 }) + fallbackAudioLanguages)

        let duration = Double(header.duration ?? 0) / 1e9
        let target = targetSegment ?? Self.segmentLength(header: header)
        let segments = try Self.plan(header: header, anchorTrack: video?.source.number ?? audio.first!.source.number, target: target)
        let delay = video.map { Self.reorderDelay(probeBlocks.filter { $0.track == video!.id }, frame: $0.source.defaultDuration) } ?? 0
        return MatroskaRemuxer(source: source, header: header, video: video, audio: audio, subtitles: subtitles, bitmapSubtitles: bitmaps,
                               skipped: skipped, segments: segments, duration: duration, presentationDelay: delay,
                               isCompatible: compatible, signalAtmos: signalAtmos)
    }

    /// Throws as soon as the list of tracks shows that this picture isn't one to remux, before the rest of the file is asked for.
    static func checkPicture(_ tracks: [MatroskaTrack], keepDolbyVision: Bool, convertProfile7: Bool,
                             canShow: ((_ codecID: String, _ codec: String) -> Bool)?) throws {
        var refusal: String?
        for track in tracks where track.kind == .video && track.isEnabled {
            // What its header leaves out may be in the first picture.
            if track.codecID == "V_MPEGH/ISO/HEVC", HEVCParameterSets.isMissing(from: track.codecPrivate) { return }
            switch output(for: track, firstFrame: nil, compatible: !keepDolbyVision, dolbyVision: keepDolbyVision, convertProfile7: convertProfile7) {
            case .success(let picture):
                guard let canShow, !canShow(track.codecID, picture.codecString) else { return }
                throw MatroskaError.unsupported("this device can't show \(picture.codecString)")
            case .failure(let reason): refusal = refusal ?? reason.message
            }
        }
        if let refusal { throw MatroskaError.unsupported(refusal) }
    }

    static func resumeIndex(in segments: [Segment], seconds: Double?) -> Int? {
        guard let seconds, seconds.isFinite, seconds > 0 else { return nil }
        let time = seconds * 1e9
        return segments.firstIndex { Double($0.start) <= time && time < Double($0.end) }
    }

    /// The most that is read of a piece before anyone has pressed Play: all of it, up to some 100 Mb/s. Short of the whole piece
    /// the rest is another trip, for the very films that take longest.
    private static let openedAhead: Int64 = 28 * 1024 * 1024

    private static func opening(of segment: Segment) -> Range<Int64>? {
        let count = min(segment.byteEnd - segment.byteStart, openedAhead)
        return count > 0 ? segment.byteStart..<(segment.byteStart + count) : nil
    }

    /// Asks for the viewer's place in a file this device has opened before, without waiting for the server to say it is the same
    /// file: its answer to the first request takes a second or more, and until it came the place couldn't be looked up. Should
    /// the file have changed, these bytes are from a place nobody asks for.
    public static func prefetchKnownPlace(_ source: HTTPByteSource, cache: MatroskaHeaderCache, resumeAt: Double?) async {
        guard resumeAt != nil, let header = await cache.header(at: source.url),
              let video = header.tracks.first(where: { $0.isEnabled && $0.kind == .video }),
              let segments = try? plan(header: header, anchorTrack: video.number, target: segmentLength(header: header)),
              let index = resumeIndex(in: segments, seconds: resumeAt), index > 0, let range = opening(of: segments[index]) else { return }
        try? await source.warmResume(range)
    }

    /// Warms the index and opening media without creating a player or selecting tracks.
    public static func prefetchOpening(_ source: HTTPByteSource, headerProbeSize: Int, cache: MatroskaHeaderCache, resumeAt: Double? = nil,
                                       indexOnly: Bool = false, pieces: Int = 2) async throws {
        let (header, _) = try await MatroskaReader.readOpening(source, probeSize: headerProbeSize, cache: cache,
                                                               clusterProbeSize: clusterProbeSize, fromStart: !indexOnly && (resumeAt ?? 0) <= 0)
        guard !indexOnly, let video = header.tracks.first(where: { $0.isEnabled && $0.kind == .video }) else { return }
        let segments = try plan(header: header, anchorTrack: video.number, target: segmentLength(header: header))
        guard let first = segments.first else { return }
        let limit = openedAhead
        if let index = resumeIndex(in: segments, seconds: resumeAt), index > 0 {
            let segment = segments[index]
            guard let range = opening(of: segment) else { return }
            let count = Int64(range.count)
            try await source.warmResume(range)
            // The saved place is often near the end of its segment, and the player waits for the next one before it
            // plays. Held back until the first is safely here, so a quick Select still finds that one.
            guard pieces > 1, index + 1 < segments.count, segments[index + 1].byteStart <= segment.byteEnd, count < limit else { return }
            let next = segment.byteEnd..<min(segments[index + 1].byteEnd, segment.byteEnd + limit)
            if !next.isEmpty { try await source.warmResume(next) }
            return
        }
        for segment in segments.prefix(pieces) where segment.byteEnd > first.byteStart {
            try Task.checkCancellation()
            let count = min(segment.byteEnd - first.byteStart, limit)
            _ = try await source.readOpeningCluster(first.byteStart..<(first.byteStart + count))
            if count == limit { break }
        }
    }

    /// The soundtrack first (the viewer's first language the file has, then the file's default, then any
    /// other non-commentary track), commentaries last, so what plays unprompted is the film's own audio.
    static func ordered(_ audio: [OutputTrack], preferredLanguages: [String]) -> [OutputTrack] {
        func rank(_ t: OutputTrack) -> (Int, Int, Int, Int) {
            let language = preferredLanguages.firstIndex { TrackSelection.matches(t.language, $0) } ?? Int.max
            return (t.source.isCommentary ? 1 : 0, language, t.source.isDefault ? 0 : 1, t.source.number)
        }
        return audio.sorted { rank($0) < rank($1) }
    }

    /// How far presentation runs ahead of decode order in the opening frames, with headroom.
    static func reorderDelay(_ blocks: [MatroskaBlock], frame: Int64?) -> Int64 {
        let pts = blocks.map(\.time)
        let sorted = pts.sorted()
        let reorder = zip(sorted, pts).map { $0 - $1 }.max() ?? 0
        guard reorder > 0 else { return 0 }
        let frameDuration = frame ?? 41_708_333
        return min(1_000_000_000, max(reorder * 2, frameDuration * 3))
    }

    private init(source: ByteSource, header: MatroskaHeader, video: OutputTrack?, audio: [OutputTrack], subtitles: [OutputTrack],
                 bitmapSubtitles: [OutputTrack], skipped: [Skipped], segments: [Segment], duration: Double, presentationDelay: Int64,
                 isCompatible: Bool = false, signalAtmos: Bool = true) {
        self.isCompatible = isCompatible
        self.signalsAtmos = signalAtmos && !isCompatible && audio.contains(where: \.isAtmos)
        self.bitmapSubtitles = bitmapSubtitles
        self.presentationDelay = presentationDelay
        self.source = source
        self.header = header
        self.video = video
        self.audio = audio
        self.subtitles = subtitles
        self.skipped = skipped
        self.segments = segments
        self.duration = duration
        self.trickPlayFrames = video.map { Self.trickPlayFrames(header: header, track: $0.id) } ?? []
    }

    static func trickPlayFrames(header: MatroskaHeader, track: Int, spacing: Double = 3) -> [MatroskaCue] {
        var out: [MatroskaCue] = []
        for cue in header.cues where cue.track == track {
            if let last = out.last, Double(cue.time - last.time) / 1e9 < spacing { continue }
            out.append(cue)
        }
        return out.count >= 2 ? out : []
    }

    // MARK: Planning

    /// Six seconds for ordinary files; shorter for high-bitrate ones (4K remuxes run 60–100 Mb/s),
    /// so each segment stays near 10 MB and playback after a seek starts without a long download.
    static func segmentLength(header: MatroskaHeader) -> Double {
        guard let end = header.segmentEnd, let ns = header.duration, ns > 0 else { return 6 }
        let bytesPerSecond = Double(end - header.segmentDataStart) / (Double(ns) / 1e9)
        guard bytesPerSecond > 0 else { return 6 }
        return min(6, max(2, (10_000_000 / bytesPerSecond).rounded()))
    }

    /// How much of the file the first piece takes. Before the index is here, about two seconds of it and on to the next
    /// keyframe (see `plan`), and little more, since on a slow connection everything here is waited for.
    static func firstPieceSize(header: MatroskaHeader) -> Int {
        if !header.cues.isEmpty, let video = header.tracks.first(where: { $0.isEnabled && $0.kind == .video }),
           let first = try? plan(header: header, anchorTrack: video.number, target: segmentLength(header: header)).first {
            return opening(of: first)?.count ?? 0
        }
        guard let end = header.segmentEnd, let ns = header.duration, ns > 0 else { return 0 }
        let bytesPerSecond = Double(end - header.segmentDataStart) / (Double(ns) / 1e9)
        return Int(min(12 * 1024 * 1024, max(0, bytesPerSecond * min(3, segmentLength(header: header)))))
    }

    static func plan(header: MatroskaHeader, anchorTrack: Int, target: Double) throws -> [Segment] {
        var cues = header.cues.filter { $0.track == anchorTrack }
        if cues.isEmpty { cues = header.cues }
        guard !cues.isEmpty else { throw MatroskaError.unsupported("this file has no seek index (Cues)") }
        let base = header.segmentDataStart
        let end = header.segmentEnd ?? Int64.max
        let total = header.duration ?? (cues.last!.time + Int64(target * 1e9))
        let clusterStarts = Array(Set(header.cues.map(\.clusterPosition))).sorted()

        // Boundaries every `target` seconds or so, always on a cue (keyframe). The opening
        // segments are shorter, so the first picture arrives after a small download.
        var boundaries: [MatroskaCue] = [cues[0]]
        for cue in cues.dropFirst() {
            // Audio ownership is split at cluster boundaries. Starting twice in the
            // same cluster would feed every packet in it to both segments.
            guard cue.clusterPosition > boundaries.last!.clusterPosition else { continue }
            let length = boundaries.count < 3 ? min(target, 2) : target
            if Double(cue.time - boundaries.last!.time) / 1e9 >= length * 0.9 { boundaries.append(cue) }
        }

        func rangeEnd(after boundary: MatroskaCue) -> Int64 {
            // If the keyframe opens its cluster, the previous segment ends where that cluster starts.
            if let relative = boundary.relativePosition, relative <= 16 { return base + boundary.clusterPosition }
            let next = clusterStarts.first { $0 > boundary.clusterPosition }
            return next.map { base + $0 } ?? end
        }

        var segments: [Segment] = []
        for (i, boundary) in boundaries.enumerated() {
            let next = i + 1 < boundaries.count ? boundaries[i + 1] : nil
            let start = i == 0 ? 0 : boundary.time
            let segmentEnd = next?.time ?? max(total, boundary.time + 1_000_000)
            let byteEnd = next.map(rangeEnd(after:)) ?? end
            let byteStart = i == 0 ? (header.firstClusterPosition ?? base + boundary.clusterPosition) : base + boundary.clusterPosition
            segments.append(Segment(index: i, start: start, end: segmentEnd,
                                    byteStart: byteStart, byteEnd: max(byteEnd, byteStart + 1)))
        }
        return segments
    }

    // MARK: Track support

    struct Unsupported: Error { let message: String }

    /// `dolbyVision` false plays Dolby Vision as its HDR10 base layer (profile 5, which has none, keeps it).
    /// `convertProfile7` plays UHD Blu-ray Dolby Vision (profile 7) as profile 8.1 (see `DolbyVisionRPU`).
    static func output(for t: MatroskaTrack, firstFrame: [UInt8]?, compatible: Bool = false, dolbyVision: Bool = true,
                       convertProfile7: Bool = false) -> Result<OutputTrack, Unsupported> {
        if t.isEncrypted { return .failure(Unsupported(message: "Encrypted track")) }
        if t.isCompressedUnsupported { return .failure(Unsupported(message: "Compressed track (zlib)")) }
        let label = trackLabel(t)
        switch t.kind {
        case .video:
            return videoOutput(t, label: label, keepDolbyVision: dolbyVision && !compatible, convertProfile7: convertProfile7)
        case .audio:
            return audioOutput(t, firstFrame: firstFrame, label: label)
        case .subtitle:
            switch t.codecID {
            case "S_TEXT/UTF8", "S_TEXT/WEBVTT":
                return .success(OutputTrack(role: .subtitle, source: t, codecString: "wvtt", timescale: 1000, label: label, sampleEntry: [], frameSamples: 0, codec: .text))
            case "S_TEXT/ASS", "S_TEXT/SSA", "S_ASS", "S_SSA":
                return .success(OutputTrack(role: .subtitle, source: t, codecString: "wvtt", timescale: 1000, label: label, sampleEntry: [], frameSamples: 0, codec: .ass))
            case "S_HDMV/PGS":
                return .success(OutputTrack(role: .bitmap, source: t, codecString: "pgs", timescale: 1000, label: label, sampleEntry: [], frameSamples: 0, codec: .pgs))
            case "S_VOBSUB":
                return .success(OutputTrack(role: .bitmap, source: t, codecString: "vobsub", timescale: 1000, label: label, sampleEntry: [], frameSamples: 0, codec: .vobsub))
            default: return .failure(Unsupported(message: "Subtitle format \(t.codecID)"))
            }
        default:
            return .failure(Unsupported(message: "Track type"))
        }
    }

    private static func videoOutput(_ t: MatroskaTrack, label: String, keepDolbyVision: Bool, convertProfile7: Bool) -> Result<OutputTrack, Unsupported> {
        var children: [UInt8] = []
        var type: String
        var codecString: String
        let codec: Codec
        switch t.codecID {
        case "V_MPEG4/ISO/AVC":
            guard t.codecPrivate.count >= 4 else { return .failure(Unsupported(message: "H.264 without configuration")) }
            type = "avc1"
            codec = .h264
            children = MP4.box("avcC", t.codecPrivate)
            codecString = String(format: "avc1.%02X%02X%02X", t.codecPrivate[1], t.codecPrivate[2], t.codecPrivate[3])
        case "V_MPEGH/ISO/HEVC":
            guard t.codecPrivate.count >= 23 else { return .failure(Unsupported(message: "HEVC without configuration")) }
            type = "hvc1"
            codec = .hevc
            children = MP4.box("hvcC", t.codecPrivate)
            codecString = hevcCodecString(t.codecPrivate)
        case "V_AV1":
            guard t.codecPrivate.count >= 4 else { return .failure(Unsupported(message: "AV1 without configuration")) }
            type = "av01"
            codec = .av1
            children = MP4.box("av1C", t.codecPrivate)
            codecString = av1CodecString(t.codecPrivate, colour: t.colour)
        case "V_MPEG2": return .failure(Unsupported(message: "MPEG-2 video"))
        case "V_MS/VFW/FOURCC": return .failure(Unsupported(message: "Legacy video (VC-1, DivX or Xvid)"))
        case "V_VP8", "V_VP9": return .failure(Unsupported(message: t.codecID == "V_VP9" ? "VP9 video" : "VP8 video"))
        default: return .failure(Unsupported(message: "Video format \(t.codecID)"))
        }

        let dolbyProfile = t.dolbyVision.flatMap { $0.count >= 4 ? $0[2] >> 1 : nil }
        var source = t
        if codec == .hevc, dolbyProfile != 5, source.colour?.transfer == nil || source.colour?.transfer == 2 {
            let hevcEntry = MP4.visualSampleEntry(type, width: t.width, height: t.height, children: children)
            if let detected = Self.colourFromDolbyVision(t.dolbyVision) ?? Self.hevcColour(sampleEntry: hevcEntry) {
                var colour = source.colour ?? MatroskaColour()
                colour.transfer = detected.transfer
                if colour.matrix == nil || colour.matrix == 2 { colour.matrix = detected.matrix }
                if colour.primaries == nil || colour.primaries == 2 { colour.primaries = detected.primaries }
                if colour.range == nil || colour.range == 0 { colour.range = detected.range }
                source.colour = colour
            }
        }
        if codec == .hevc, dolbyProfile == 5 {
            // Profile 5 is in Dolby's color space. Apple requires an explicit nclx atom with all three indices unspecified.
            children += MP4.colr(MatroskaColour(matrix: 2, transfer: 2, primaries: 2))
        } else if let colour = source.colour.flatMap({ $0.primaries != nil || $0.transfer != nil ? $0 : nil }) ?? Self.colourFromDolbyVision(t.dolbyVision) {
            children += MP4.colr(colour)
            if let mastering = colour.mastering { children += MP4.mdcv(mastering) }
            if colour.maxCLL != nil || colour.maxFALL != nil { children += MP4.clli(maxCLL: colour.maxCLL ?? 0, maxFALL: colour.maxFALL ?? 0) }
        }
        var supplementalCodec: String?
        // Apple plays Dolby Vision profiles 5 and 8. Others (7, from UHD Blu-rays) play as their HDR10
        // base layer: without the Dolby Vision configuration, the decoder ignores the enhancement layer.
        if let dv = t.dolbyVision, let boxType = t.dolbyVisionBoxType, dv.count >= 4, codec == .hevc, [5, 8].contains(Int(dv[2] >> 1)),
           keepDolbyVision || Int(dv[2] >> 1) == 5 {
            let profile = Int(dv[2] >> 1)
            let level = Int((dv[2] & 1) << 5 | dv[3] >> 3)
            children += MP4.box(boxType, dv)
            if profile == 5 {
                // Profile 5 has no HDR10 base layer: it must be signalled as Dolby Vision.
                type = "dvh1"
                codecString = String(format: "dvh1.%02d.%02d", profile, level)
            } else if dv.count >= 5 {
                let compatibility = dv[4] >> 4
                if compatibility == 1 || compatibility == 4 {
                    let brand = compatibility == 1 ? "db1p" : "db4h"
                    supplementalCodec = String(format: "dvh1.08.%02d/%@", level, brand)
                }
            }
        }
        var converts = false
        if keepDolbyVision, convertProfile7, codec == .hevc, let dv = t.dolbyVision, dv.count >= 5, dv[2] >> 1 == 7 {
            // Profile 8 at the same level: RPU and base layer present, no enhancement layer, HDR10-compatible base.
            let level = Int((dv[2] & 1) << 5 | dv[3] >> 3)
            var record = [UInt8](repeating: 0, count: 24)
            record[0] = 1
            record[2] = UInt8(8 << 1 | (level >> 5))
            record[3] = UInt8((level & 0x1F) << 3 | 1 << 2 | 1)
            record[4] = 1 << 4
            children += MP4.box("dvvC", record)
            supplementalCodec = String(format: "dvh1.08.%02d/db1p", level)
            converts = true
        }
        if let dw = t.displayWidth, let dh = t.displayHeight, dw > 0, dh > 0, t.width > 0, t.height > 0, dw * t.height != dh * t.width {
            children += MP4.pasp(h: dw * t.height, v: dh * t.width)
        }
        let entry = MP4.visualSampleEntry(type, width: t.width, height: t.height, children: children)
        var out = OutputTrack(role: .video, source: source, codecString: codecString, timescale: 90000, label: label, sampleEntry: entry, frameSamples: 0, codec: codec)
        out.convertsToProfile81 = converts
        out.supplementalCodec = supplementalCodec
        out.canStripDolbyVision = converts || (keepDolbyVision && dolbyProfile == 8 && t.dolbyVisionBoxType != nil && codec == .hevc)
        if codec == .hevc {
            out.nalLengthSize = Int(t.codecPrivate[21] & 3) + 1
            out.hevcParameterSets = HEVCParameterSets(configuration: t.codecPrivate, lengthSize: out.nalLengthSize)
        }
        return .success(out)
    }

    private static func audioOutput(_ t: MatroskaTrack, firstFrame: [UInt8]?, label: String) -> Result<OutputTrack, Unsupported> {
        let rate = Int(t.sampleRate)
        switch t.codecID {
        case let id where id.hasPrefix("A_AAC"):
            let asc = t.codecPrivate.isEmpty ? AAC.audioSpecificConfig(codecID: id, sampleRate: t.sampleRate, channels: t.channels) : t.codecPrivate
            let entry = MP4.audioSampleEntry("mp4a", channels: t.channels, sampleRate: rate, children: MP4.esds(objectType: 0x40, decoderSpecificInfo: asc, bitrate: 0))
            return .success(OutputTrack(role: .audio, source: t, codecString: "mp4a.40.\(AAC.objectType(asc))", timescale: UInt32(rate), label: label, sampleEntry: entry, frameSamples: 1024, codec: .aac))
        case "A_MPEG/L3":
            let entry = MP4.audioSampleEntry("mp4a", channels: t.channels, sampleRate: rate, children: MP4.esds(objectType: 0x6B, decoderSpecificInfo: [], bitrate: 0))
            return .success(OutputTrack(role: .audio, source: t, codecString: "mp4a.40.34", timescale: UInt32(rate), label: label, sampleEntry: entry,
                                        frameSamples: firstFrame.map(MP3.samplesPerFrame) ?? 1152, codec: .mp3))
        case "A_AC3":
            guard let frame = firstFrame, let h = AC3.parse(frame) else { return .failure(Unsupported(message: "AC-3 stream without a readable frame")) }
            let entry = MP4.audioSampleEntry("ac-3", channels: h.channels, sampleRate: h.sampleRate, children: MP4.box("dac3", AC3.dac3(h)))
            var out = OutputTrack(role: .audio, source: t, codecString: "ac-3", timescale: UInt32(h.sampleRate), label: label, sampleEntry: entry, frameSamples: 1536, codec: .ac3)
            out.loudnessHeadroom = DolbyLoudness.dialogueLevel(frame).map { $0 == 0 ? 0 : 31 - $0 }
            return .success(out)
        case "A_EAC3":
            guard let frame = firstFrame, let dec3 = EAC3.dec3(frame), let first = EAC3.parse(frame) else {
                return .failure(Unsupported(message: "E-AC-3 stream without a readable frame"))
            }
            let entry = MP4.audioSampleEntry("ec-3", channels: EAC3.channels(frame), sampleRate: first.sampleRate, children: MP4.box("dec3", dec3))
            let atmos = EAC3.isAtmos(frame)
            // "English (Dolby Digital Plus 5.1)" → "English (Dolby Atmos)"
            let shown = atmos ? label.replacingOccurrences(of: #"Dolby Digital Plus [0-9.]+"#, with: "Dolby Atmos", options: .regularExpression) : label
            var out = OutputTrack(role: .audio, source: t, codecString: "ec-3", timescale: UInt32(first.sampleRate), label: shown, sampleEntry: entry,
                                  frameSamples: EAC3.samples(in: frame), codec: .eac3, isAtmos: atmos)
            out.loudnessHeadroom = DolbyLoudness.dialogueLevel(frame).map { $0 == 0 ? 0 : 31 - $0 }
            return .success(out)
        case "A_FLAC":
            guard let dfLa = FLAC.dfLa(t.codecPrivate) else { return .failure(Unsupported(message: "FLAC without stream info")) }
            let entry = MP4.audioSampleEntry("fLaC", channels: t.channels, sampleRate: rate, children: MP4.fullBox("dfLa") { w in w.append(dfLa) })
            return .success(OutputTrack(role: .audio, source: t, codecString: "fLaC", timescale: UInt32(rate), label: label, sampleEntry: entry,
                                        frameSamples: firstFrame.flatMap(FLAC.blockSize) ?? 4096, codec: .flac))
        case let id where decodedCodecIDs.contains(id):
            // Decoded by the app's decoder (FFmpeg), or by FlowKit for PCM, and re-encoded as lossless 24-bit FLAC.
            // AVPlayer plays Opus in MP4 files but not through HLS (checked on macOS 15 and the iOS 26 and
            // tvOS 26 simulators: the stream ends at once), so Opus is decoded like the rest.
            let name = Self.decodedCodecName(t)
            guard let setup = AudioDecoderSetup.resolve(for: t), setup.sampleRate > 0 else { return .failure(Unsupported(message: "\(name) audio")) }
            guard (1...8).contains(setup.channels) else {
                return .failure(Unsupported(message: "\(name) audio with \(setup.channels) channels"))
            }
            guard makeDecoder(for: t, setup: setup) != nil else { return .failure(Unsupported(message: "\(name) audio")) }
            let encoder = FLACEncoder(sampleRate: setup.sampleRate, channels: setup.channels, bitsPerSample: 24)
            let entry = MP4.audioSampleEntry("fLaC", channels: setup.channels, sampleRate: setup.sampleRate, children: MP4.fullBox("dfLa") { w in w.append(encoder.dfLa) })
            var out = OutputTrack(role: .audio, source: t, codecString: "fLaC", timescale: UInt32(setup.sampleRate), label: label, sampleEntry: entry,
                                  frameSamples: FLACEncoder.blockSize, codec: .decoded)
            out.decodeSetup = setup
            return .success(out)
        default: return .failure(Unsupported(message: "Audio format \(t.codecID)"))
        }
    }

    /// What a track Flow decodes is called when it can't be: "Opus", "DTS", "Uncompressed PCM"…
    static func decodedCodecName(_ t: MatroskaTrack) -> String {
        switch t.codecID {
        case "A_DTS": return "DTS"
        case "A_TRUEHD", "A_MLP": return "Dolby TrueHD"
        case "A_OPUS": return "Opus"
        case "A_VORBIS": return "Vorbis"
        case "A_MPEG/L1": return "MP1"
        case "A_MPEG/L2": return "MP2"
        case "A_ALAC": return "ALAC"
        case "A_WAVPACK4": return "WavPack"
        case "A_TTA1": return "TTA"
        case let id where id.hasPrefix("A_PCM"): return "Uncompressed PCM"
        default: return AudioDecoderSetup.resolve(for: t)?.codec.displayName ?? "Windows audio"
        }
    }

    static func hevcCodecString(_ c: [UInt8]) -> String {
        let space = Int(c[1] >> 6)
        let tier = (c[1] >> 5) & 1
        let profile = Int(c[1] & 0x1F)
        var compat = UInt32(c[2]) << 24 | UInt32(c[3]) << 16 | UInt32(c[4]) << 8 | UInt32(c[5])
        var reversed: UInt32 = 0
        for _ in 0..<32 { reversed = reversed << 1 | (compat & 1); compat >>= 1 }
        var constraints = Array(c[6..<12])
        while constraints.last == 0 { constraints.removeLast() }
        let level = Int(c[12])
        var parts = ["hvc1", ["", "A", "B", "C"][space] + String(profile), String(reversed, radix: 16, uppercase: true), (tier == 1 ? "H" : "L") + String(level)]
        parts += constraints.map { String(format: "%02X", $0) }
        return parts.joined(separator: ".")
    }

    static func av1CodecString(_ c: [UInt8], colour: MatroskaColour?) -> String {
        let profile = Int(c[1] >> 5)
        let level = Int(c[1] & 0x1F)
        let tier = (c[2] >> 7) & 1
        let highBitDepth = (c[2] >> 6) & 1
        let twelveBit = (c[2] >> 5) & 1
        let depth = highBitDepth == 1 ? (twelveBit == 1 ? 12 : 10) : 8
        return "av01.\(profile)." + String(format: "%02d", level) + (tier == 1 ? "H" : "M") + "." + String(format: "%02d", depth)
    }

    /// "Stereo", "5.1", "7.1"…
    static func channelLayoutName(_ channels: Int) -> String {
        switch channels {
        case 1: return "Mono"
        case 2: return "Stereo"
        case 3: return "3.0"
        case 4: return "4.0"
        case 5: return "5.0"
        case 6: return "5.1"
        case 7: return "6.1"
        case 8...: return "7.1"
        default: return "\(channels)ch"
        }
    }

    static func trackLabel(_ t: MatroskaTrack) -> String {
        let language = LanguageName.display(t.language)
        if let name = t.name?.trimmingCharacters(in: .whitespaces), !name.isEmpty, name.lowercased() != language.lowercased() {
            return name.localizedCaseInsensitiveContains(language) ? name : "\(language) – \(name)"
        }
        guard t.kind == .audio else { return language }
        let codec: String
        switch t.codecID {
        case "A_AC3": codec = "Dolby Digital"
        case "A_EAC3": codec = "Dolby Digital Plus"
        case "A_FLAC": codec = "FLAC"
        case "A_MPEG/L3": codec = "MP3"
        case "A_DTS": codec = "DTS"
        case "A_TRUEHD", "A_MLP": codec = "Dolby TrueHD"
        default: codec = t.codecID.hasPrefix("A_AAC") ? "AAC" : (AudioDecoderSetup.resolve(for: t)?.codec.displayName ?? t.codecID)
        }
        let layout = channelLayoutName(t.channels)
        return "\(language) (\(codec) \(layout))"
    }

    // MARK: Description

    /// "HEVC · 3840×2160 · 23.976 fps · Dolby Vision 8.1", for the player's info panel.
    public nonisolated var videoSummary: String? {
        guard let v = video?.source else { return nil }
        var parts: [String] = []
        switch v.codecID {
        case "V_MPEG4/ISO/AVC": parts.append("H.264")
        case "V_MPEGH/ISO/HEVC": parts.append("HEVC")
        case "V_AV1": parts.append("AV1")
        default: parts.append(v.codecID)
        }
        parts.append("\(v.width)×\(v.height)")
        if let frame = v.defaultDuration, frame > 0 {
            let fps = 1e9 / Double(frame)
            parts.append((abs(fps - fps.rounded()) < 0.01 ? String(Int(fps.rounded())) : String(format: "%.3f", fps)) + " fps")
        }
        if let video, video.supplementalCodec == nil, !video.codecString.hasPrefix("dvh1."), v.dolbyVision != nil {
            parts.append(videoRange == "PQ" ? "HDR10" : videoRange)
        } else {
            parts.append(Self.dynamicRange(v, convertedTo81: video?.convertsToProfile81 == true))
        }
        return parts.joined(separator: " · ")
    }

    static func dynamicRange(_ v: MatroskaTrack, convertedTo81: Bool = false) -> String {
        if let dv = v.dolbyVision, dv.count >= 5 {
            let profile = Int(dv[2] >> 1)
            let compatibility = Int(dv[4] >> 4)
            let name = compatibility > 0 ? "Dolby Vision \(profile).\(compatibility)" : "Dolby Vision \(profile)"
            if convertedTo81 { return name + " (plays as 8.1)" }
            return [5, 8].contains(profile) ? name : name + " (plays as HDR10)"
        }
        if v.colour?.isPQ == true { return v.colour?.maxCLL != nil || v.colour?.mastering != nil ? "HDR10" : "PQ" }
        if v.colour?.isHLG == true { return "HLG" }
        return "SDR"
    }

    /// Tracks Flow decodes itself and re-encodes as FLAC, e.g. "DTS (English)" or "Opus (Japanese)".
    public nonisolated var decodedSummary: [String] {
        audio.filter { $0.codec == .decoded }.map { track in
            "\(Self.decodedCodecName(track.source)) (\(LanguageName.display(track.source.language)))"
        }
    }

    /// What was left out and why, e.g. "DTS audio (English)".
    public nonisolated var skippedSummary: [String] {
        skipped.map { item in
            let language = LanguageName.display(item.track.language)
            return item.track.kind == .video ? item.reason : "\(item.reason) (\(language))"
        }
    }

    // MARK: Playlists

    /// HLS requires each rendition name to be unique within its group. MKVs often contain
    /// several subtitle tracks with the same language and title.
    static func uniqueRenditionNames(_ names: [String]) -> [String] {
        var used = Set<String>()
        return names.map { base in
            var name = base
            var suffix = 2
            while !used.insert(name.lowercased()).inserted {
                name = "\(base) (\(suffix))"
                suffix += 1
            }
            return name
        }
    }

    public func masterPlaylist() -> String { masterPlaylist(muxed: false) }

    private func masterPlaylist(muxed: Bool) -> String {
        // SUPPLEMENTAL-CODECS requires protocol version 10; VIDEO-RANGE requires version 8.
        let version = video?.supplementalCodec != nil ? 10 : video != nil ? 8 : 7
        var lines = ["#EXTM3U", "#EXT-X-VERSION:\(version)", "#EXT-X-INDEPENDENT-SEGMENTS"] + playlistStartTag
        let audioNames = Self.uniqueRenditionNames(audio.map(\.label))
        var autoAudio = Set<String>()
        for (i, a) in audio.enumerated() where !muxed {
            let language = LanguageName.bcp47(a.language)
            let auto = autoAudio.insert(language).inserted
            var attrs = ["TYPE=AUDIO", "GROUP-ID=\"audio\"", "NAME=\"\(Self.quoted(audioNames[i]))\"", "LANGUAGE=\"\(language)\"",
                         "DEFAULT=\(i == 0 ? "YES" : "NO")", "AUTOSELECT=\(auto ? "YES" : "NO")", "CHANNELS=\"\(a.isAtmos && signalsAtmos ? "16/JOC" : String(a.source.channels))\""]
            attrs.append("URI=\"\(a.id).m3u8\"")
            lines.append("#EXT-X-MEDIA:" + attrs.joined(separator: ","))
        }
        let subtitleNames = Self.uniqueRenditionNames(subtitles.map { s in
            s.label + (s.source.isForced && !s.label.localizedCaseInsensitiveContains("forced") ? " (Forced)" : "")
        })
        var autoSubtitles = Set<String>()
        for (i, s) in subtitles.enumerated() {
            let language = LanguageName.bcp47(s.language)
            let autoKey = "\(language):\(s.source.isForced):\(s.source.isHearingImpaired)"
            let firstMatchingSubtitle = autoSubtitles.insert(autoKey).inserted
            let auto = firstMatchingSubtitle || s.source.isHearingImpaired
            var attrs = ["TYPE=SUBTITLES", "GROUP-ID=\"subs\"", "NAME=\"\(Self.quoted(subtitleNames[i]))\"",
                         "LANGUAGE=\"\(language)\"", "DEFAULT=NO", "AUTOSELECT=\(auto ? "YES" : "NO")", "FORCED=\(s.source.isForced ? "YES" : "NO")"]
            if s.source.isHearingImpaired {
                attrs.append("CHARACTERISTICS=\"public.accessibility.transcribes-spoken-dialog,public.accessibility.describes-music-and-sound\"")
            }
            attrs.append("URI=\"\(s.id).m3u8\"")
            lines.append("#EXT-X-MEDIA:" + attrs.joined(separator: ","))
        }
        let codecs = ([video?.codecString] + Array(Set(audio.map(\.codecString))).sorted()).compactMap { $0 }
        var inf = ["BANDWIDTH=\(peakBandwidth)", "AVERAGE-BANDWIDTH=\(averageBandwidth)", "CODECS=\"\(codecs.joined(separator: ","))\""]
        if let v = video {
            inf.append("RESOLUTION=\(v.source.width)x\(v.source.height)")
            if let frame = v.source.defaultDuration, frame > 0 { inf.append(String(format: "FRAME-RATE=%.3f", 1e9 / Double(frame))) }
            inf.append("VIDEO-RANGE=\(videoRange)")
            if let codec = v.supplementalCodec { inf.append("SUPPLEMENTAL-CODECS=\"\(codec)\"") }
        }
        if !muxed, !audio.isEmpty, video != nil { inf.append("AUDIO=\"audio\"") }
        if !subtitles.isEmpty { inf.append("SUBTITLES=\"subs\"") }
        lines.append("#EXT-X-STREAM-INF:" + inf.joined(separator: ","))
        lines.append(muxed ? "muxed.m3u8" : video.map { "\($0.id).m3u8" } ?? "\(audio[0].id).m3u8")
        if let v = video, !trickPlayFrames.isEmpty {
            // One keyframe every few seconds: a small fraction of the full stream.
            let bandwidth = max(64_000, averageBandwidth / 30)
            let supplemental = v.supplementalCodec.map { "SUPPLEMENTAL-CODECS=\"\($0)\"," } ?? ""
            lines.append("#EXT-X-I-FRAME-STREAM-INF:BANDWIDTH=\(bandwidth),CODECS=\"\(v.codecString)\",RESOLUTION=\(v.source.width)x\(v.source.height),"
                         + supplemental + "VIDEO-RANGE=\(videoRange),URI=\"iframes.m3u8\"")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    public func mediaPlaylist(track: Int) -> String? {
        let isSubtitle = subtitles.contains { $0.id == track }
        guard isSubtitle || video?.id == track || audio.contains(where: { $0.id == track }) else { return nil }
        return mediaPlaylist(path: String(track), isSubtitle: isSubtitle)
    }

    private func mediaPlaylist(path: String, isSubtitle: Bool) -> String {
        let target = Int((segments.map(\.duration).max() ?? 6).rounded(.up))
        var lines = ["#EXTM3U", "#EXT-X-VERSION:7", "#EXT-X-TARGETDURATION:\(max(1, target))", "#EXT-X-PLAYLIST-TYPE:VOD", "#EXT-X-MEDIA-SEQUENCE:0", "#EXT-X-INDEPENDENT-SEGMENTS"] + playlistStartTag
        if !isSubtitle { lines.append("#EXT-X-MAP:URI=\"\(path)/init.mp4\"") }
        for s in segments {
            lines.append(String(format: "#EXTINF:%.5f,", s.duration))
            lines.append("\(path)/\(s.index).\(isSubtitle ? "vtt" : "m4s")")
        }
        lines.append("#EXT-X-ENDLIST")
        return lines.joined(separator: "\n") + "\n"
    }

    public func iframePlaylist() -> String? {
        guard let v = video, !trickPlayFrames.isEmpty else { return nil }
        let total = header.duration ?? (trickPlayFrames.last!.time + 3_000_000_000)
        func length(_ i: Int) -> Double {
            let end = i + 1 < trickPlayFrames.count ? trickPlayFrames[i + 1].time : max(total, trickPlayFrames[i].time + 1_000_000_000)
            return Double(end - trickPlayFrames[i].time) / 1e9
        }
        let target = Int((trickPlayFrames.indices.map(length).max() ?? 3).rounded(.up))
        var lines = ["#EXTM3U", "#EXT-X-VERSION:7", "#EXT-X-TARGETDURATION:\(max(1, target))", "#EXT-X-PLAYLIST-TYPE:VOD",
                     "#EXT-X-MEDIA-SEQUENCE:0", "#EXT-X-I-FRAMES-ONLY", "#EXT-X-INDEPENDENT-SEGMENTS", "#EXT-X-MAP:URI=\"\(v.id)/init.mp4\""]
        if trickPlayFrames[0].time > 0 {
            // I-frame playlists cover the whole timeline; the first keyframe stands in for the opening.
            lines.append(String(format: "#EXTINF:%.5f,", Double(trickPlayFrames[0].time) / 1e9 + length(0)))
            lines.append("\(v.id)/i0.m4s")
        }
        for i in trickPlayFrames.indices where !(i == 0 && trickPlayFrames[0].time > 0) {
            lines.append(String(format: "#EXTINF:%.5f,", length(i)))
            lines.append("\(v.id)/i\(i).m4s")
        }
        lines.append("#EXT-X-ENDLIST")
        return lines.joined(separator: "\n") + "\n"
    }

    /// One keyframe as a fragment: reads its cluster's opening bytes, growing the read only when the
    /// keyframe runs past them.
    public func iframeSegment(index: Int) async throws -> [UInt8]? {
        guard let v = video, let keyframe = try await keyframe(index: index) else { return nil }
        let data = Self.videoSampleData(keyframe, track: v)
        let frameLength = UInt64(v.source.defaultDuration.map { $0 * 9 / 100_000 } ?? 3750)
        let sample = MP4.Sample(data: data, duration: UInt32(clamping: frameLength), compositionOffset: Int32(clamping: presentationDelay * 9 / 100_000), isSync: true)
        return MP4.fragment(sequence: UInt32(index + 1), baseDecodeTime: UInt64(max(0, keyframe.time) * 9 / 100_000), samples: [sample], isVideo: true)
    }

    /// Scrubbing thumbnails, one at a time and only between the picture's own reads. Apple's player asks for hundreds as
    /// soon as a film starts; fetched as they came, four at a time, they took the connection from the film and kept its
    /// buffer at a quarter of what it should hold. Finished ones are kept briefly: the player hangs up on a slow one and
    /// asks again.
    private func thumbnail(index: Int) async throws -> [UInt8]? {
        if let ready = thumbnails.first(where: { $0.index == index }) { return ready.bytes }
        if let task = thumbnailsInFlight[index] { return try await waited(for: task, index: index) }
        let previous = thumbnailQueue
        let task = Task(priority: .utility) { () throws -> [UInt8]? in
            await previous?.value
            let patience = ContinuousClock.now + .seconds(3)
            while !self.inflight.isEmpty, ContinuousClock.now < patience { try await Task.sleep(for: .milliseconds(60)) }
            try Task.checkCancellation()
            // Once its bytes are on the way they are worth keeping, even if the player has hung up: from here it isn't
            // cancelled, and a request for it again joins this one.
            self.thumbnailBeingRead = index
            defer {
                self.thumbnailBeingRead = nil
                self.thumbnailsInFlight[index] = nil
            }
            let bytes = try await self.iframeSegment(index: index)
            if let bytes {
                self.thumbnails.append((index, bytes))
                if self.thumbnails.count > 12 { self.thumbnails.removeFirst() }
            }
            return bytes
        }
        thumbnailQueue = Task { _ = try? await task.value }
        thumbnailsInFlight[index] = task
        return try await waited(for: task, index: index)
    }

    /// One the player gave up on before its turn came leaves the queue, so it can't hold up the one being looked at. Only
    /// once nobody wants it: the player often asks again before it has hung up.
    private func waited(for task: Task<[UInt8]?, Error>, index: Int) async throws -> [UInt8]? {
        thumbnailCallers[index, default: 0] += 1
        let caller = ThumbnailCaller()
        defer { leave(caller, task: task, index: index) }
        return try await withTaskCancellationHandler { try await task.value } onCancel: {
            Task { await self.leave(caller, task: task, index: index) }
        }
    }

    private final class ThumbnailCaller: @unchecked Sendable { var left = false }

    /// Only ever called on this actor, which is what guards `caller`.
    private func leave(_ caller: ThumbnailCaller, task: Task<[UInt8]?, Error>, index: Int) {
        guard !caller.left else { return }
        caller.left = true
        let others = (thumbnailCallers[index] ?? 1) - 1
        thumbnailCallers[index] = others > 0 ? others : nil
        guard others <= 0, thumbnailBeingRead != index, thumbnailsInFlight[index] == task else { return }
        task.cancel()
        // A later request starts afresh instead of joining what was stopped.
        thumbnailsInFlight[index] = nil
    }

    /// The keyframe nearest before `seconds`, as one coded picture (length-prefixed NAL units for
    /// H.264 and HEVC), for scrubbing previews. Its time is in seconds.
    public func previewFrame(at seconds: Double) async throws -> (data: [UInt8], time: Double)? {
        guard let index = trickPlayIndex(at: seconds), let block = try await keyframe(index: index) else { return nil }
        return (block.frames.count == 1 ? block.frames[0] : block.frames.flatMap { $0 }, Double(block.time) / 1e9)
    }

    /// The index of the trick-play frame shown for `seconds`.
    public nonisolated func trickPlayIndex(at seconds: Double) -> Int? {
        guard !trickPlayFrames.isEmpty else { return nil }
        let target = Int64(seconds * 1e9)
        return (trickPlayFrames.lastIndex { $0.time <= target }) ?? 0
    }

    private func keyframe(index: Int) async throws -> MatroskaBlock? {
        guard let v = video, trickPlayFrames.indices.contains(index) else { return nil }
        let cue = trickPlayFrames[index]
        let start = header.segmentDataStart + cue.clusterPosition
        let fileEnd = header.segmentEnd ?? Int64.max
        guard start >= 0, start < fileEnd else { return nil }
        var length: Int64 = max(256 * 1024, min(cue.relativePosition ?? 0, 16 * 1024 * 1024) + 128 * 1024)
        var keyframe: MatroskaBlock?
        for _ in 0..<4 {
            let bytes = try await source.read(start..<min(fileEnd, start + length))
            let blocks = try MatroskaClusterParser.blocks(bytes, timecodeScale: header.timecodeScale, tracks: header.tracks)
            if let found = blocks.first(where: { $0.track == v.id && $0.isKeyframe && $0.time >= cue.time - 2_000_000 }) { keyframe = found; break }
            guard let needed = Self.firstIncompleteChildEnd(bytes), Int64(needed) > length, needed < 32 * 1024 * 1024 else { break }
            length = Int64(needed)
        }
        return keyframe
    }

    /// Where the first cluster child that `bytes` cuts off would end, so a re-read can include it.
    static func firstIncompleteChildEnd(_ b: [UInt8]) -> Int? {
        guard let cluster = try? EBML.readElement(b, at: 0), cluster.id == MKV.cluster else { return nil }
        var j = cluster.dataStart
        while j < b.count {
            guard let child = try? EBML.readElement(b, at: j), let end = child.end else { return nil }
            if end > b.count { return end }
            j = end
        }
        return nil
    }

    /// Use the same sample entry the HLS initialization segment carries, including Dolby Vision.
    /// tvOS can reject an HDR variant before AVAsset can load its preferred display criteria.
    /// An ordinary picture has one too: the TV still changes its frame rate, which takes as long.
    public nonisolated var displayFormat: (refreshRate: Float, description: VideoFormatDescription)? {
        Self.displayFormat(video)
    }

    /// Whether the picture needs the TV's HDR or Dolby Vision mode, which decides the version AVPlayer picks.
    public nonisolated var isHDR: Bool { videoRange != "SDR" }

    private static func displayFormat(_ video: OutputTrack?) -> (refreshRate: Float, description: VideoFormatDescription)? {
        guard let video, let duration = video.source.defaultDuration, duration > 0,
              let description = MP4.videoFormatDescription(sampleEntry: video.sampleEntry) else { return nil }
        return (Float(1e9 / Double(duration)), description)
    }

    private nonisolated var videoRange: String { Self.videoRange(video) }

    private static func videoRange(_ video: OutputTrack?) -> String {
        guard let video else { return "SDR" }
        if let codec = video.supplementalCodec { return codec.hasSuffix("/db4h") ? "HLG" : "PQ" }
        if video.codecString.hasPrefix("dvh1.05.") { return "PQ" }
        let v = video.source
        let colour = v.colour.flatMap { $0.transfer != nil ? $0 : nil } ?? Self.colourFromDolbyVision(v.dolbyVision)
        if colour?.isPQ == true || (v.dolbyVision != nil && colour == nil) { return "PQ" }
        if colour?.isHLG == true { return "HLG" }
        return "SDR"
    }

    /// Core Media recovers the HEVC SPS color information from hvcC even without an MP4 colr box.
    private static func hevcColour(sampleEntry: [UInt8]) -> MatroskaColour? {
        #if canImport(CoreMedia)
        guard let description = MP4.videoFormatDescription(sampleEntry: sampleEntry) else { return nil }
        func codePoint(_ key: CFString, _ toCodePoint: (CFString?) -> Int32) -> Int? {
            guard let value = CMFormatDescriptionGetExtension(description, extensionKey: key) as? String else { return nil }
            let code = toCodePoint(value as CFString)
            return code > 0 && code != 2 ? Int(code) : nil
        }
        guard let transfer = codePoint(kCMFormatDescriptionExtension_TransferFunction, CVTransferFunctionGetIntegerCodePointForString) else { return nil }
        let fullRange = CMFormatDescriptionGetExtension(description, extensionKey: kCMFormatDescriptionExtension_FullRangeVideo) as? Bool
        return MatroskaColour(
            matrix: codePoint(kCMFormatDescriptionExtension_YCbCrMatrix, CVYCbCrMatrixGetIntegerCodePointForString),
            range: fullRange.map { $0 ? 2 : 1 },
            transfer: transfer,
            primaries: codePoint(kCMFormatDescriptionExtension_ColorPrimaries, CVColorPrimariesGetIntegerCodePointForString)
        )
        #else
        return nil
        #endif
    }

    /// What a Dolby Vision stream's base layer is, from its compatibility ID, for files whose Matroska
    /// header says nothing about colour (common in WEB-DLs): 1 is HDR10, 2 SDR (BT.709), 4 HLG, 6 UHD Blu-ray HDR10.
    static func colourFromDolbyVision(_ dv: [UInt8]?) -> MatroskaColour? {
        guard let dv, dv.count >= 5 else { return nil }
        switch Int(dv[4] >> 4) {
        // 6 is UHD Blu-ray's HDR10 base (profile 7).
        case 1, 6: return MatroskaColour(matrix: 9, transfer: 16, primaries: 9)
        case 2: return MatroskaColour(matrix: 1, transfer: 1, primaries: 1)
        case 4: return MatroskaColour(matrix: 9, transfer: 18, primaries: 9)
        default: return nil
        }
    }

    private var peakBandwidth: Int {
        let peak = segments.map { Double($0.byteEnd - $0.byteStart) * 8 / max($0.duration, 0.5) }.max() ?? 5_000_000
        return max(64_000, Int(peak * 1.1)) + decodedAudioBandwidth
    }

    private var averageBandwidth: Int {
        guard let last = segments.last, let first = segments.first, duration > 0 else { return peakBandwidth }
        return max(64_000, Int(Double(last.byteEnd - first.byteStart) * 8 / duration)) + decodedAudioBandwidth
    }

    /// Audio decoded on the device is served as lossless FLAC, which can be many times the size of the track in the
    /// file (Opus especially). The playlist promises room for the largest such track at its uncompressed rate, so the
    /// player doesn't report segments that exceed the bandwidth it was told.
    private var decodedAudioBandwidth: Int {
        audio.compactMap { $0.codec == .decoded ? $0.decodeSetup : nil }.map { $0.sampleRate * $0.channels * 24 }.max() ?? 0
    }

    private static func quoted(_ s: String) -> String { s.replacingOccurrences(of: "\"", with: "'") }

    // MARK: Segments

    public func initSegment(track: Int) -> [UInt8]? {
        guard let t = output(track), t.role != .subtitle else { return nil }
        return MP4.initSegment(trackInfo(t))
    }

    private func trackInfo(_ t: OutputTrack) -> MP4.TrackInfo {
        var info = MP4.TrackInfo(isVideo: t.role == .video, timescale: t.timescale, language: t.language, sampleEntry: t.sampleEntry)
        info.width = t.source.width
        info.height = t.source.height
        if let dw = t.source.displayWidth, let dh = t.source.displayHeight, dw > 0, dh > 0 {
            info.displayWidth = t.source.height * dw / dh
            info.displayHeight = t.source.height
        }
        return info
    }

    /// The single media playlist lets tvOS read the format description before selecting an HDR variant.
    public nonisolated var supportsMuxedHDR: Bool {
        videoRange != "SDR" && !audio.isEmpty
    }

    /// Use the preferred soundtrack. If it needs decoding, a same-language surround track
    /// avoids that work and can retain Atmos when the file also carries it in E-AC-3.
    public nonisolated var muxedHDRSoundtrack: OutputTrack? {
        guard supportsMuxedHDR, let preferred = audio.first else { return nil }
        guard preferred.isDecodedOnDevice, !preferred.source.isCommentary, preferred.language != "und" else { return preferred }
        return audio.first {
            !$0.isDecodedOnDevice && !$0.source.isCommentary &&
                $0.source.channels >= min(preferred.source.channels, 6) &&
                TrackSelection.matches($0.language, preferred.language)
        } ?? preferred
    }

    private func muxedSegment(video: OutputTrack, audio: OutputTrack, index: Int) async throws -> [UInt8] {
        let data = try await loaded(index)
        let segment = segments[index]
        let sound = try await audioFragment(track: audio, segment: segment, loaded: data)
        let (picture, videoTime) = videoSamples(data.blocks.filter { $0.track == video.id }, segment: segment, track: video)
        return MP4.fragment(sequence: UInt32(index + 1), tracks: [
            .init(id: 1, decodeTime: videoTime, samples: picture, isVideo: true),
            .init(id: 2, decodeTime: sound.time, samples: sound.samples, isVideo: false),
        ])
    }

    public func mediaSegment(track: Int, index: Int) async throws -> [UInt8]? {
        guard let t = output(track), t.role != .subtitle, segments.indices.contains(index) else { return nil }
        if t.role == .video { return try await videoSegment(index: index, track: t) }
        let data = try await loaded(index)
        let audio = try await audioFragment(track: t, segment: segments[index], loaded: data)
        return MP4.fragment(sequence: UInt32(index + 1), baseDecodeTime: audio.time, samples: audio.samples, isVideo: false)
    }

    private func audioFragment(track t: OutputTrack, segment: Segment, loaded: LoadedSegment) async throws -> AudioFragment {
        let index = segment.index
        let track = t.id
        // Two segments can read the same cluster. Give its audio to the next segment exactly once.
        // Distinct TrueHD packets can share a millisecond timestamp, even across a cluster boundary.
        let blocks = loaded.blocks.prefix(loaded.overlapIndex ?? loaded.blocks.count).filter { $0.track == track }
        guard t.codec == .decoded else {
            let fragment = audioSamples(blocks, segment: segment, track: t)
            return Self.isMissing(fragment, segment: segment, delay: presentationDelay, rate: t.timescale) ? Self.quiet(t, segment: segment, delay: presentationDelay) : fragment
        }
        let key = "\(track)/\(index)"
        if let cached = finishedDecodedSegments.first(where: { $0.key == key }) { return cached.fragment }
        // A retry of a segment still being decoded waits for that decode rather than starting another.
        if let task = decodedInFlight[key] { return try await task.value }
        guard let transcoder = transcoder(for: t) else {
            return Self.quiet(t, segment: segment, delay: presentationDelay)
        }
        // Decoding and FLAC encoding take a second or two a segment on a slow device. They run off this actor, so
        // the picture segment the player is waiting for meanwhile doesn't queue behind them and time out. One
        // decode at a time per track, in the order asked, keeps consecutive segments joined.
        let previous = decodeQueue[t.id]
        trace.note("decode \(key) queued (waits \(previous != nil)) prio \(Task.currentPriority.rawValue)")
        let trace = self.trace
        let task = Task.detached(priority: Task.currentPriority) { () throws -> AudioFragment in
            trace.note("decode \(key) running")
            await previous?.value
            // A jump leaves a queue of segments nobody will hear. Decoding them first is what kept the new place waiting.
            try Task.checkCancellation()
            trace.note("decode \(key) previous done")
            // Opus after a seek: the decoder first runs through the end of the previous segment, which the
            // player never hears, so the music starts clean instead of with a click.
            var prime: [MatroskaBlock] = []
            if let setup = t.decodeSetup, setup.seekPreRoll > 0, index > 0, let first = blocks.first, transcoder.lastSegment != index - 1 {
                let reach = first.time - Int64(setup.seekPreRoll) * 1_000_000_000 / Int64(setup.sampleRate) - 40_000_000
                prime = try await self.blocks(for: index - 1).filter { $0.track == t.id && $0.time >= reach && $0.time < first.time }
            }
            var (samples, base) = self.decodedSamples(blocks, segment: segment, track: t, transcoder: transcoder, prime: prime)
            if !samples.isEmpty { await self.heard(t.id) }
            if Self.isMissing((samples, base), segment: segment, delay: self.presentationDelay, rate: t.timescale) {
                (samples, base) = Self.quiet(t, segment: segment, delay: self.presentationDelay)
                // Should the track come back, it is timed afresh from there and not from where it stopped.
                transcoder.lastSegment = -2
            }
            trace.note("decode \(key) decoded \(samples.count) frames, the last of \(samples.last?.duration ?? 0) samples")
            return (samples, base)
        }
        decodeQueue[t.id] = Task { _ = try? await task.value }
        decodedInFlight[key] = task
        defer { if decodedInFlight[key] == task { decodedInFlight[key] = nil } }
        let fragment = try await task.value
        if !finishedDecodedSegments.contains(where: { $0.key == key }) {
            finishedDecodedSegments.append((key, fragment))
            if finishedDecodedSegments.count > 8 { finishedDecodedSegments.removeFirst() }
        }
        return fragment
    }

    /// Where the playlists tell the player to begin; nil for the beginning.
    private var playlistStart: Double?

    /// Names the saved place in the playlists. Without it Apple's player downloads the film's whole opening segment
    /// before it will jump, tens of megabytes the viewer never sees, even when the saved segment is already here.
    /// Call it before the player asks for a playlist.
    public func startPlaylists(at seconds: Double?) {
        playlistStart = Self.resumeIndex(in: segments, seconds: seconds).flatMap { $0 > 0 ? seconds : nil }
    }

    private var playlistStartTag: [String] {
        playlistStart.map { [String(format: "#EXT-X-START:TIME-OFFSET=%.3f,PRECISE=YES", $0)] } ?? []
    }

    /// Builds the first segments of the soundtrack the player starts with, when it is decoded on the device, so they are
    /// ready before the player asks. Apple's player gives a local request about two seconds before it calls it lost, and
    /// on a slow device the first decoded segment can take that long: requests that keep timing out at the start can leave
    /// the player waiting for ever. Kept with the other finished segments, so the player's own request returns at once.
    /// False only when sustained input packets produced no audio. Missing network data,
    /// a late soundtrack, decoder priming and actual PCM silence are all valid here.
    @discardableResult
    public func prepareStart(segments count: Int = 2, muxed: Bool = false) async -> Bool {
        guard !Task.isCancelled else { return true }
        let start = Self.resumeIndex(in: segments, seconds: playlistStart) ?? 0
        let soundtrack = muxed ? muxedHDRSoundtrack : audio.first
        guard let first = soundtrack, first.codec == .decoded else {
            // Fetch the opening bytes while AVPlayer is preparing the item and checking display criteria.
            prefetch(start)
            #if os(tvOS)
            // The muxed HDR playlist can need both segments before the first picture.
            if supportsMuxedHDR { prefetch(start + 1) }
            #endif
            return true
        }
        var emptySince: Int64?
        var packets = 0
        var producedSound = false
        for index in start..<min(start + count, segments.count) {
            guard !Task.isCancelled else { return true }
            trace.note("prepareStart \(index) of \(segments.count)")
            guard let data = try? await loaded(index), !Task.isCancelled,
                  let fragment = try? await audioFragment(track: first, segment: segments[index], loaded: data) else { continue }
            // A segment without sound is filled with silence, so only the decoder's own output counts.
            if !fragment.samples.isEmpty, heardTracks.contains(first.id) { producedSound = true }
            guard !producedSound else { continue }
            for block in data.blocks.prefix(data.overlapIndex ?? data.blocks.count) where block.track == first.id {
                if emptySince == nil { emptySince = block.time }
                packets += block.frames.count
                if let emptySince, packets >= 32, block.time >= emptySince,
                   block.time.subtractingReportingOverflow(emptySince).partialValue >= 1_000_000_000 {
                    trace.note("decoder produced no audio from the opening packets")
                    return false
                }
            }
        }
        trace.note("prepareStart done")
        return true
    }

    /// A stretch of soundtrack from `seconds` on, as a fragmented MP4 (the audio track's init segment and
    /// `count` media segments), for song recognition. DTS and TrueHD come out as FLAC, like the stream itself.
    public func audioClip(at seconds: Double, track: Int? = nil, count: Int = 2) async throws -> [UInt8]? {
        guard let output = track.flatMap({ id in audio.first { $0.id == id } }) ?? audio.first,
              var bytes = initSegment(track: output.id), !segments.isEmpty else { return nil }
        let time = Int64(seconds * 1e9)
        let first = segments.firstIndex { time < $0.end } ?? segments.count - 1
        for index in first..<min(segments.count, first + max(1, count)) {
            guard let media = try await mediaSegment(track: output.id, index: index) else { break }
            bytes += media
        }
        return bytes
    }

    public func subtitleSegment(track: Int, index: Int) async throws -> String? {
        guard let t = subtitles.first(where: { $0.id == track }), segments.indices.contains(index) else { return nil }
        let segment = segments[index]
        let isLast = index == segments.count - 1
        let blocks = try await blocks(for: index).filter { $0.track == track && (index == 0 || $0.time >= segment.start) && (isLast || $0.time < segment.end) }
        var out = "WEBVTT\nX-TIMESTAMP-MAP=MPEGTS:\(presentationDelay * 9 / 100_000),LOCAL:00:00:00.000\n\n"
        for block in blocks {
            guard let text = Self.subtitleText(block, track: t) else { continue }
            let end = block.time + (block.duration ?? 3_000_000_000)
            out += "\(SubtitleText.vttTime(block.time)) --> \(SubtitleText.vttTime(end))\n\(text)\n\n"
        }
        return out
    }

    /// A text subtitle's line, with the markup WebVTT understands; nil when there is nothing to show.
    private static func subtitleText(_ block: MatroskaBlock, track: OutputTrack) -> String? {
        guard let frame = block.frames.first else { return nil }
        let raw = String(decoding: frame, as: UTF8.self)
        let text = track.codec == .ass ? SubtitleText.fromASSEvent(raw) : SubtitleText.cleanSRT(raw)
        return text.isEmpty ? nil : text
    }

    public func chapters() -> [MatroskaChapter] { header.chapters }

    private func output(_ track: Int) -> OutputTrack? {
        if video?.id == track { return video }
        return audio.first { $0.id == track } ?? subtitles.first { $0.id == track }
    }

    private func videoSegment(index: Int, track: OutputTrack) async throws -> [UInt8] {
        if let cached = finishedVideo.firstIndex(where: { $0.index == index }) {
            let fragment = finishedVideo.remove(at: cached)
            finishedVideo.append(fragment)
            return fragment.bytes
        }
        if let task = videoInFlight[index] { return try await task.value }
        let task = Task.detached(priority: Task.currentPriority) {
            // Frame conversion and MP4 assembly run outside this actor so audio and playlist requests can keep moving.
            let loaded = try await self.loaded(index)
            return self.buildVideoFragment(loaded, index: index, track: track)
        }
        videoInFlight[index] = task
        defer { if videoInFlight[index] == task { videoInFlight[index] = nil } }
        let bytes = try await task.value
        if bytes.count <= Self.videoCacheLimit {
            finishedVideo.append((index, bytes))
            while finishedVideo.count > 2 || finishedVideo.reduce(0, { $0 + $1.bytes.count }) > Self.videoCacheLimit {
                finishedVideo.removeFirst()
            }
        }
        return bytes
    }

    private nonisolated func buildVideoFragment(_ loaded: LoadedSegment, index: Int, track: OutputTrack) -> [UInt8] {
        let blocks = loaded.blocks.filter { $0.track == track.id }
        let (samples, base) = videoSamples(blocks, segment: segments[index], track: track)
        return MP4.fragment(sequence: UInt32(index + 1), baseDecodeTime: base, samples: samples, isVideo: true)
    }

    private nonisolated func videoSamples(_ blocks: [MatroskaBlock], segment: Segment, track: OutputTrack) -> ([MP4.Sample], UInt64) {
        let tolerance: Int64 = 2_000_000
        let isLast = segment.index == segments.count - 1
        guard !blocks.isEmpty else { return ([], UInt64(max(0, segment.start) * 9 / 100_000)) }
        let startIndex = blocks.firstIndex { $0.isKeyframe && $0.time >= segment.start - tolerance } ?? 0
        var endIndex = blocks.count
        if !isLast, startIndex + 1 < blocks.count, let next = blocks[(startIndex + 1)...].firstIndex(where: { $0.isKeyframe && $0.time >= segment.end - tolerance }) {
            endIndex = next
        }
        let chosen = startIndex < endIndex ? Array(blocks[startIndex..<endIndex]) : []
        guard !chosen.isEmpty else { return ([], UInt64(max(0, segment.start) * 9 / 100_000)) }

        let frame = track.source.defaultDuration
        func snap(_ t: Int64) -> Int64 {
            guard let frame, frame > 0 else { return t }
            return Int64((Double(t) / Double(frame)).rounded()) * frame
        }
        let presentation = chosen.map { snap(max(0, $0.time)) }
        let dts = presentation.sorted().map { $0 * 9 / 100_000 }
        let pts = presentation.map { ($0 + presentationDelay) * 9 / 100_000 }
        let fallback = Int64(frame.map { $0 * 9 / 100_000 } ?? 3750)
        var samples: [MP4.Sample] = []
        samples.reserveCapacity(chosen.count)
        for (i, block) in chosen.enumerated() {
            let duration = i + 1 < dts.count ? dts[i + 1] - dts[i] : fallback
            samples.append(MP4.Sample(data: Self.videoSampleData(block, track: track),
                                      duration: UInt32(clamping: max(1, duration)),
                                      compositionOffset: Int32(clamping: max(0, pts[i] - dts[i])),
                                      isSync: block.isKeyframe))
        }
        return (samples, UInt64(max(0, dts[0])))
    }

    private static func videoSampleData(_ block: MatroskaBlock, track: OutputTrack) -> [UInt8] {
        let raw = block.frames.count == 1 ? block.frames[0] : block.frames.flatMap { $0 }
        let data = track.hevcParameterSets?.removingRepeatedUnits(from: raw) ?? raw
        return track.convertsToProfile81 ? DolbyVisionRPU.profile81Sample(data, lengthSize: track.nalLengthSize) : data
    }

    private func heard(_ track: Int) { heardTracks.insert(track) }

    /// Whether a segment has no sound of its own. A muxer can also write a track's last frames long after their time, beside pictures
    /// from much later: a few frames that all end before the segment begins are not its sound. A file that stores all its sound late
    /// is not such a case, since each of its segments is full.
    static func isMissing(_ fragment: ([MP4.Sample], UInt64), segment: Segment, delay: Int64, rate: UInt32) -> Bool {
        let length = fragment.0.reduce(Int64(0)) { $0 + Int64($1.duration) }
        let start = (max(0, segment.start) + delay) * Int64(rate) / 1_000_000_000
        let half = max(0, segment.end - max(0, segment.start)) * Int64(rate) / 2_000_000_000
        return length == 0 || (length < half && Int64(clamping: fragment.1) + length <= start)
    }

    /// What a soundtrack plays in a segment it has no sound for. A dub or a commentary can stop before the film does, and
    /// Apple's player gave up on the whole film when it was handed an empty piece. It begins a frame in, so that it never
    /// overlaps the end of the sound before it.
    static func quiet(_ track: OutputTrack, segment: Segment, delay: Int64) -> ([MP4.Sample], UInt64) {
        let rate = Int64(track.timescale)
        let start = (max(0, segment.start) + delay) * rate / 1_000_000_000
        let length = max(0, segment.end - max(0, segment.start)) * rate / 1_000_000_000
        if track.codec == .decoded {
            let channels = track.decodeSetup?.channels ?? max(1, min(8, track.source.channels))
            var encoder = FLACEncoder(sampleRate: Int(rate), channels: channels, bitsPerSample: 24)
            let size = Int64(FLACEncoder.blockSize), silence = [Int32](repeating: 0, count: FLACEncoder.blockSize * channels)
            let samples = (0..<max(1, length / size - 1)).map { index in
                let position = start + size * (index + 1)
                let frame = silence.withUnsafeBufferPointer { encoder.encodeFrame($0, count: FLACEncoder.blockSize, sampleNumber: UInt64(position)) }
                return MP4.Sample(data: frame, duration: UInt32(size), isSync: true)
            }
            return (samples, UInt64(start + size))
        }
        let size = Int64(max(1, track.frameSamples))
        if let frame = SilentAudio.frame(for: track) {
            let sample = MP4.Sample(data: frame, duration: UInt32(size), isSync: true)
            return ([MP4.Sample](repeating: sample, count: Int(max(1, length / size - 1))), UInt64(start + size))
        }
        // No silence in this format: the track's own first frame, a thirtieth of a second of a film's opening, is held.
        guard let frame = track.openingFrame, !frame.isEmpty else { return ([], UInt64(start)) }
        return ([MP4.Sample(data: frame, duration: UInt32(clamping: max(size, length - size)), isSync: true)], UInt64(start + size))
    }

    private func audioSamples(_ blocks: [MatroskaBlock], segment: Segment, track: OutputTrack) -> ([MP4.Sample], UInt64) {
        // Every frame stored in this segment's bytes, whatever its timestamp: muxers interleave audio a
        // little ahead of or behind the video, so filtering by time would drop frames at the boundaries.
        let chosen = blocks
        let rate = Int64(track.timescale)
        guard let first = chosen.first else { return ([], UInt64((max(0, segment.start) + presentationDelay) * rate / 1_000_000_000)) }
        var samples: [MP4.Sample] = []
        for block in chosen {
            let frames: [[UInt8]] = track.codec == .ac3 ? block.frames.flatMap(AC3.frames) : block.frames
            for frame in frames {
                let duration: Int
                switch track.codec {
                case .eac3: duration = EAC3.samples(in: frame)
                case .flac: duration = FLAC.blockSize(frame) ?? track.frameSamples
                case .mp3: duration = MP3.samplesPerFrame(frame)
                default: duration = track.frameSamples
                }
                let data = loudnessBoost > 0 && (track.codec == .ac3 || track.codec == .eac3) ? DolbyLoudness.boost(frame, dB: loudnessBoost) : frame
                samples.append(MP4.Sample(data: data, duration: UInt32(duration), isSync: true))
            }
        }
        return (samples, UInt64((max(0, first.time) + presentationDelay) * rate / 1_000_000_000))
    }

    /// The running decoder for a decoded track, made on its first segment. Nil when there's no decoder for it.
    private func transcoder(for track: OutputTrack) -> AudioTranscoder? {
        if let existing = transcoders[track.id] { return existing }
        trace.note("making decoder for \(track.source.codecID)")
        defer { trace.note("made decoder for \(track.source.codecID): \(transcoders[track.id] != nil)") }
        let channels = track.decodeSetup?.channels ?? max(1, min(8, track.source.channels))
        guard let made = track.decodeSetup.flatMap({ Self.makeDecoder(for: track.source, setup: $0) })
            .map({ AudioTranscoder(decoder: $0, sampleRate: Int(track.timescale), channels: channels) }) else { return nil }
        transcoders[track.id] = made
        return made
    }

    /// DTS, TrueHD, Opus, Vorbis or another codec, decoded and re-encoded as FLAC. Consecutive segments continue one
    /// decoder, so they join seamlessly; after a seek the decoder starts afresh, timed from the first frame it decodes
    /// (Opus: from the block's own timestamp, less its CodecDelay, so the picture and the sound stay in step).
    /// Runs outside the actor, one segment of a track at a time (see `decodeQueue`).
    private nonisolated func decodedSamples(_ blocks: [MatroskaBlock], segment: Segment, track: OutputTrack, transcoder: AudioTranscoder,
                                            prime: [MatroskaBlock]) -> ([MP4.Sample], UInt64) {
        let isLast = segment.index == segments.count - 1
        // Every frame stored in this segment's bytes, whatever its timestamp: muxers interleave audio a
        // little ahead of or behind the video, so filtering by time would drop frames at the boundaries.
        let chosen = blocks
        let rate = Int64(track.timescale)
        if transcoder.lastSegment != segment.index - 1 || segment.index == 0 {
            transcoder.decoder.reset()
            transcoder.pending = []
            transcoder.nextSample = nil
            transcoder.skip = 0
            if let setup = track.decodeSetup, setup.codec == .opus {
                // The first packets decode to the encoder's lead-in (pre-skip), which isn't music; after a seek
                // the previous segment's last packets warm the decoder up instead.
                let atStart = segment.index == 0
                if atStart { transcoder.skip = setup.preSkip } else { for block in prime { for frame in block.frames { _ = transcoder.decoder.decode(frame) } } }
                if let first = chosen.first {
                    let origin = (first.time + presentationDelay) * rate / 1_000_000_000 - Int64(setup.timestampLead)
                    transcoder.nextSample = max(0, origin + (atStart ? Int64(setup.preSkip) : 0))
                }
            }
        }
        transcoder.lastSegment = segment.index
        let ch = transcoder.channels
        for block in chosen {
            for frame in block.frames {
                var decoded = transcoder.decoder.decode(frame)
                if transcoder.skip > 0, !decoded.isEmpty {
                    let dropped = min(transcoder.skip, decoded.count / ch)
                    decoded.removeFirst(dropped * ch)
                    transcoder.skip -= dropped
                }
                guard !decoded.isEmpty else { continue }
                if transcoder.nextSample == nil {
                    transcoder.nextSample = (max(0, block.time) + presentationDelay) * rate / 1_000_000_000
                }
                transcoder.pending += decoded
            }
        }
        let start = transcoder.nextSample ?? (max(0, segment.start) + presentationDelay) * rate / 1_000_000_000
        var samples: [MP4.Sample] = []
        var consumed = 0
        transcoder.pending.withUnsafeBufferPointer { buffer in
            let available = buffer.count / ch
            while available - consumed >= FLACEncoder.blockSize || (isLast && available > consumed) {
                let count = min(FLACEncoder.blockSize, available - consumed)
                let slice = UnsafeBufferPointer(rebasing: buffer[(consumed * ch)..<((consumed + count) * ch)])
                let frame = transcoder.encoder.encodeFrame(slice, count: count, sampleNumber: UInt64(clamping: start + Int64(consumed)))
                samples.append(MP4.Sample(data: frame, duration: UInt32(count), isSync: true))
                consumed += count
            }
        }
        transcoder.pending.removeFirst(consumed * ch)
        transcoder.nextSample = start + Int64(consumed)
        return (samples, UInt64(max(0, start)))
    }

    /// Demuxed blocks for a segment, shared by every rendition that asks for it. Start two
    /// segments ahead so a slow range request has more than one segment's playback time to finish.
    private func blocks(for index: Int) async throws -> [MatroskaBlock] { try await loaded(index).blocks }

    private func loaded(_ index: Int) async throws -> LoadedSegment {
        // Overlap the next read with this one. A high-bitrate segment can take longer to fetch than it takes to play.
        prefetch(index + 1)
        prefetch(index + 2)
        return try await load(index)
    }

    /// Another player has the film now. What was still being read ahead would share the connection with it as it opens, tens of
    /// megabytes in 4K.
    public func close() {
        isClosed = true
        thumbnailQueue?.cancel()
        inflight.values.forEach { $0.cancel() }
        thumbnailsInFlight.values.forEach { $0.cancel() }
        decodedInFlight.values.forEach { $0.cancel() }
    }

    private func prefetch(_ index: Int) {
        guard !isClosed, segments.indices.contains(index), prefetching.count < 2,
              cache[index] == nil, inflight[index] == nil, prefetching.insert(index).inserted else { return }
        trace.note("prefetch \(index)")
        Task(priority: .utility) {
            defer { self.prefetching.remove(index) }
            _ = try? await self.load(index)
        }
    }

    private func load(_ index: Int) async throws -> LoadedSegment {
        guard !isClosed else { throw CancellationError() }
        if let cached = cache[index] {
            cacheOrder.removeAll { $0 == index }
            cacheOrder.append(index)
            return cached
        }
        if let task = inflight[index] {
            trace.note("load \(index) joins in-flight read")
            return try await task.value
        }
        let segment = segments[index]
        let source = self.source
        let scale = header.timecodeScale
        let tracks = header.tracks
        // Where the next segment's bytes begin inside this one's, when they overlap.
        let shared = segments.indices.contains(index + 1) ? segments[index + 1].byteStart - segment.byteStart : 0
        let trace = self.trace
        trace.note("load \(index) read \(segment.byteEnd - segment.byteStart) bytes, prio \(Task.currentPriority.rawValue)")
        let task = Task.detached(priority: Task.currentPriority) { () throws -> LoadedSegment in
            trace.note("load \(index) reading")
            let bytes = try await source.read(segment.byteStart..<segment.byteEnd)
            trace.note("load \(index) read done")
            let aligned = Self.fromFirstCluster(bytes)
            let overlapFrom = shared > 0 && shared < Int64(bytes.count)
                ? max(0, Int(shared) - (bytes.count - aligned.count)) : nil
            let parsed = MatroskaClusterParser.parseClusters(aligned, timecodeScale: scale, tracks: tracks, overlapFrom: overlapFrom)
            return LoadedSegment(blocks: parsed.blocks, overlapIndex: parsed.overlapIndex, sourceBytes: bytes.count)
        }
        inflight[index] = task
        defer { if inflight[index] == task { inflight[index] = nil } }
        let loaded = try await task.value
        trace.note("load \(index) parsed \(loaded.blocks.count) blocks")
        if index >= segments.count - 3 {
            // Where each track stops, for a film that ends badly.
            let ends = Dictionary(grouping: loaded.blocks, by: \.track).sorted { $0.key < $1.key }
                .map { "\($0.key): \($0.value.count) from \($0.value.map(\.time).min()! / 1_000_000) to \($0.value.map(\.time).max()! / 1_000_000)" }
            trace.note("segment \(index) of \(segments.count), \(segment.start / 1_000_000)–\(segment.end / 1_000_000) ms; " + ends.joined(separator: ", "))
        }
        if cache[index] == nil {
            cache[index] = loaded
            cacheOrder.append(index)
            cachedSourceBytes += loaded.sourceBytes
            // Keep enough for lagging renditions without holding five large 4K clusters at once.
            while cacheOrder.count > 5 || (cacheOrder.count > 1 && cachedSourceBytes > Self.demuxCacheLimit) {
                if let expired = cache.removeValue(forKey: cacheOrder.removeFirst()) {
                    cachedSourceBytes -= expired.sourceBytes
                }
            }
            decodeBitmaps(loaded.blocks, segment: index)
            collectText(loaded.blocks, segment: index)
        }
        return loaded
    }

    /// Some muxers write seek positions a little off a cluster's start; resynchronise on the next
    /// Cluster ID rather than finding nothing.
    static func fromFirstCluster(_ bytes: [UInt8]) -> [UInt8] {
        let id: [UInt8] = [0x1F, 0x43, 0xB6, 0x75]
        guard bytes.count >= 4, Array(bytes[0..<4]) != id else { return bytes }
        // Other top-level elements (Cues, Tags, Void) may legitimately come first: those parse fine.
        if let first = try? EBML.readElement(bytes, at: 0), MKV.topLevel.contains(first.id) || first.id == 0xEC { return bytes }
        var i = 1
        while i + 4 <= bytes.count {
            if bytes[i] == 0x1F, bytes[i + 1] == 0x43, bytes[i + 2] == 0xB6, bytes[i + 3] == 0x75 { return Array(bytes[i...]) }
            i += 1
        }
        return bytes
    }

    // MARK: Text subtitles for the app to draw

    /// Chooses the text track whose lines are gathered as segments arrive (nil stops). The playlist with picture and sound in
    /// one has no room for subtitle tracks, so there the app draws them itself.
    public func selectTextSubtitle(_ track: Int?) {
        guard track != textTrack else { return }
        textTrack = track
        textCues = []
        textSegments = []
        for (index, loaded) in cache { collectText(loaded.blocks, segment: index) }
    }

    /// The lines gathered so far, in order.
    public func textSubtitleCues() -> [SubtitleCue] { textCues }

    private func collectText(_ blocks: [MatroskaBlock], segment: Int) {
        guard let track = subtitles.first(where: { $0.id == textTrack }), textSegments.insert(segment).inserted else { return }
        var found = textCues
        for block in blocks where block.track == track.id {
            guard let marked = Self.subtitleText(block, track: track) else { continue }
            let text = marked.components(separatedBy: "\n").map(SubtitleParser.stripTags).joined(separator: "\n")
            let start = Double(block.time) / 1e9, end = Double(block.time + (block.duration ?? 3_000_000_000)) / 1e9
            // Neighbouring segments can share a cluster, and with it a line.
            guard !text.isEmpty, !found.contains(where: { $0.start == start && $0.text == text }) else { continue }
            found.append(SubtitleCue(index: 0, start: start, end: end, text: text))
        }
        guard found.count != textCues.count else { return }
        // Segments arrive out of order after a jump.
        found.sort { $0.start < $1.start }
        for index in found.indices { found[index].index = index }
        textCues = found
    }

    // MARK: Picture subtitles

    /// Picture subtitles come as Blu-ray PGS or DVD VobSub.
    enum BitmapDecoder {
        case pgs(PGSDecoder)
        case vobsub(VobSubDecoder)

        mutating func decode(_ data: [UInt8], at seconds: Double) -> BitmapSubtitle? {
            switch self {
            case .pgs(var decoder):
                let cue = decoder.decode(data, at: seconds)
                self = .pgs(decoder)
                return cue
            case .vobsub(let decoder):
                return decoder.decode(data, at: seconds)
            }
        }
    }

    /// Chooses the picture subtitle track to decode as segments arrive (nil turns them off).
    public func selectBitmapSubtitle(_ track: Int?) {
        guard track != bitmapTrack else { return }
        bitmapTrack = track
        if let t = bitmapSubtitles.first(where: { $0.id == track }), t.codec == .vobsub {
            bitmapDecoder = .vobsub(VobSubDecoder(codecPrivate: t.source.codecPrivate, videoWidth: video?.source.width ?? 720, videoHeight: video?.source.height ?? 480))
        } else {
            bitmapDecoder = .pgs(PGSDecoder())
        }
        bitmapCues = []
        decodedSegments = []
        for (index, loaded) in cache { decodeBitmaps(loaded.blocks, segment: index) }
    }

    /// The picture subtitle on screen at `seconds` (media time), if any. Also prunes cues far behind.
    public func bitmapSubtitle(at seconds: Double) -> BitmapSubtitle? {
        if bitmapCues.count > 400 { bitmapCues.removeAll { ($0.end ?? $0.start) < seconds - 120 } }
        guard let index = bitmapCues.lastIndex(where: { $0.start <= seconds }) else { return nil }
        let cue = bitmapCues[index]
        guard !cue.objects.isEmpty, seconds < (cue.end ?? cue.start + 10) else { return nil }
        return cue
    }

    private func decodeBitmaps(_ blocks: [MatroskaBlock], segment: Int) {
        guard let track = bitmapTrack, !decodedSegments.contains(segment) else { return }
        decodedSegments.insert(segment)
        // Segments can arrive out of order after a seek; decode in time order and keep the list sorted.
        for block in blocks where block.track == track {
            let start = Double(block.time) / 1e9
            guard let frame = block.frames.first, !bitmapCues.contains(where: { $0.start == start }),
                  var cue = bitmapDecoder.decode(block.frames.count == 1 ? frame : block.frames.flatMap { $0 }, at: start) else { continue }
            if cue.end == nil, let duration = block.duration, duration > 0 { cue.end = start + Double(duration) / 1e9 }
            let position = bitmapCues.firstIndex { $0.start > start } ?? bitmapCues.count
            // One picture at a time: each ends, at the latest, where the next begins.
            if position > 0, (bitmapCues[position - 1].end ?? .infinity) > start { bitmapCues[position - 1].end = start }
            if position < bitmapCues.count, (cue.end ?? .infinity) > bitmapCues[position].start { cue.end = bitmapCues[position].start }
            bitmapCues.insert(cue, at: position)
        }
    }

    // MARK: Routing

    public enum Response: Sendable {
        case playlist(String)
        case media([UInt8])
        case text(String)
    }

    /// Answers the HLS client's requests: master.m3u8, <track>.m3u8, <track>/init.mp4, <track>/<n>.m4s, <track>/<n>.vtt.
    /// Cancelling it says the player hung up.
    public func respond(to path: String) async throws -> Response? {
        guard let file = path.split(separator: "/").last, file.hasSuffix(".m4s") || file.hasSuffix(".vtt"),
              let index = Int(file.dropLast(4)) else { return try await answer(path) }
        let request = UUID()
        wanted[request] = index
        lastWanted = index
        abandoned.remove(index)
        stopAbandonedReads()
        defer { wanted[request] = nil }
        return try await withTaskCancellationHandler {
            try await answer(path)
        } onCancel: {
            Task { await self.hungUp(request) }
        }
    }

    private func hungUp(_ request: UUID) {
        guard let index = wanted.removeValue(forKey: request) else { return }
        abandoned.insert(index)
        stopAbandonedReads()
    }

    /// Skipping through a film quickly leaves a segment behind at every press, tens of megabytes each in 4K, and the one the
    /// viewer stops at would wait behind them all. A read the player hung up on stops once it has asked for another part of
    /// the film. Not before: on a slow connection it hangs up after a couple of seconds and asks for the same segment again,
    /// which must join the read already under way.
    private func stopAbandonedReads() {
        let current = Array(wanted.values) + (lastWanted.map { [$0] } ?? [])
        for index in abandoned where !current.contains(where: { abs($0 - index) <= 1 }) {
            // The two after it were being read ahead.
            for read in index...(index + 2) where !current.contains(where: { ($0 - 1...$0 + 2).contains(read) }) {
                // Sound is decoded after its bytes have arrived, so there may be a decode to stop with no read left.
                for (key, decode) in decodedInFlight where key.hasSuffix("/\(read)") {
                    decode.cancel()
                    decodedInFlight[key] = nil
                }
                guard let task = inflight.removeValue(forKey: read) else { continue }
                trace.note("load \(read) abandoned")
                task.cancel()
                // A later request starts afresh instead of joining what was stopped.
                videoInFlight[read] = nil
                prefetching.remove(read)
            }
            abandoned.remove(index)
        }
    }

    private func answer(_ path: String) async throws -> Response? {
        let parts = path.split(separator: "/").map(String.init)
        guard let last = parts.last else { return nil }
        if parts.count == 1 {
            if last == "master.m3u8" { return .playlist(masterPlaylist()) }
            if last == "muxed-master.m3u8", supportsMuxedHDR, audio.count == 1 { return .playlist(masterPlaylist(muxed: true)) }
            if last == "muxed.m3u8", supportsMuxedHDR { return .playlist(mediaPlaylist(path: "muxed", isSubtitle: false)) }
            if last == "iframes.m3u8" { return iframePlaylist().map(Response.playlist) }
            guard last.hasSuffix(".m3u8"), let track = Int(last.dropLast(5)) else { return nil }
            return mediaPlaylist(track: track).map(Response.playlist)
        }
        if parts.count == 2, parts[0] == "muxed", let video, let audio = muxedHDRSoundtrack {
            if last == "init.mp4" { return .media(MP4.initSegment(tracks: [trackInfo(video), trackInfo(audio)])) }
            if last.hasSuffix(".m4s"), let index = Int(last.dropLast(4)), segments.indices.contains(index) {
                return .media(try await muxedSegment(video: video, audio: audio, index: index))
            }
            return nil
        }
        guard parts.count == 2, let track = Int(parts[0]) else { return nil }
        if last == "init.mp4" { return initSegment(track: track).map(Response.media) }
        if last.hasPrefix("i"), last.hasSuffix(".m4s"), let index = Int(last.dropFirst().dropLast(4)) {
            return try await thumbnail(index: index).map(Response.media)
        }
        if last.hasSuffix(".m4s"), let index = Int(last.dropLast(4)) {
            return try await mediaSegment(track: track, index: index).map(Response.media)
        }
        if last.hasSuffix(".vtt"), let index = Int(last.dropLast(4)) {
            return try await subtitleSegment(track: track, index: index).map(Response.text)
        }
        return nil
    }
}

// MARK: - Subtitle text

enum SubtitleText {
    static func vttTime(_ ns: Int64) -> String {
        let ms = max(0, ns / 1_000_000)
        return String(format: "%02d:%02d:%02d.%03d", ms / 3_600_000, (ms / 60_000) % 60, (ms / 1000) % 60, ms % 1000)
    }

    /// SRT text keeps <i>, <b>, <u>; anything else (font tags) is dropped.
    static func cleanSRT(_ s: String) -> String {
        var out = s.replacingOccurrences(of: "\r\n", with: "\n")
        out = out.replacingOccurrences(of: #"</?font[^>]*>"#, with: "", options: .regularExpression)
        out = out.replacingOccurrences(of: #"\{\\[^}]*\}"#, with: "", options: .regularExpression)
        return vttText(out.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Matroska ASS events are "ReadOrder,Layer,Style,Name,MarginL,MarginR,MarginV,Effect,Text".
    /// Italic and bold survive as WebVTT tags; vector drawings (signs drawn with \p1) are dropped.
    static func fromASSEvent(_ s: String) -> String {
        let fields = s.split(separator: ",", maxSplits: 8, omittingEmptySubsequences: false)
        let text = fields.count == 9 ? String(fields[8]) : s
        if text.range(of: #"\\p[1-9]"#, options: .regularExpression) != nil { return "" }
        var out = ""
        // Open tags, innermost last, so closing one never leaves them mis-nested.
        var open: [Character] = []
        func setOpen(_ tag: Character, _ on: Bool) {
            if on {
                guard !open.contains(tag) else { return }
                open.append(tag)
                out += "\u{1}\(tag)"
            } else if let index = open.lastIndex(of: tag) {
                let above = open[(index + 1)...]
                for t in above.reversed() { out += "\u{1}/\(t)" }
                out += "\u{1}/\(tag)"
                open.remove(at: index)
                for t in above { out += "\u{1}\(t)" }
            }
        }
        var rest = Substring(text)
        while let brace = rest.firstIndex(of: "{") {
            out += rest[..<brace]
            guard let close = rest[brace...].firstIndex(of: "}") else { rest = rest[brace...]; break }
            for tag in rest[rest.index(after: brace)..<close].split(separator: "\\") {
                switch tag {
                case "i1": setOpen("i", true)
                case "i0", "i": setOpen("i", false)
                case "b1": setOpen("b", true)
                case "b0", "b": setOpen("b", false)
                case "r": for t in open.reversed() { setOpen(t, false) }
                default: break
                }
            }
            rest = rest[rest.index(after: close)...]
        }
        out += rest
        for t in open.reversed() { out += "\u{1}/\(t)" }
        out = out.replacingOccurrences(of: "\\N", with: "\n").replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\h", with: " ")
        out = vttText(out.trimmingCharacters(in: .whitespacesAndNewlines))
        // Markers become tags only after escaping, so they can't be mistaken for text.
        for tag in ["i", "/i", "b", "/b"] { out = out.replacingOccurrences(of: "\u{1}" + tag, with: "<\(tag)>") }
        return out.replacingOccurrences(of: #"<([ib])></\1>"#, with: "", options: .regularExpression)
    }

    /// Escapes text for a WebVTT cue, keeping the simple formatting tags SRT uses (<i>, <b>, <u>),
    /// and never letting a line read as a cue timing ("-->").
    static func vttText(_ s: String) -> String {
        var out = ""
        var i = s.startIndex
        while i < s.endIndex {
            let c = s[i]
            if c == "<", let close = s[i...].firstIndex(of: ">") {
                let tag = s[s.index(after: i)..<close].lowercased()
                if ["i", "/i", "b", "/b", "u", "/u"].contains(tag) {
                    out += "<\(tag)>"
                    i = s.index(after: close)
                    continue
                }
            }
            switch c {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            default: out.append(c)
            }
            i = s.index(after: i)
        }
        return out
    }
}

// MARK: - Languages

public enum LanguageName {
    private static let codes: [String: (String, String)] = [
        "eng": ("en", "English"), "spa": ("es", "Spanish"), "fre": ("fr", "French"), "fra": ("fr", "French"), "ger": ("de", "German"),
        "deu": ("de", "German"), "ita": ("it", "Italian"), "por": ("pt", "Portuguese"), "jpn": ("ja", "Japanese"), "kor": ("ko", "Korean"),
        "chi": ("zh", "Chinese"), "zho": ("zh", "Chinese"), "rus": ("ru", "Russian"), "ara": ("ar", "Arabic"), "hin": ("hi", "Hindi"),
        "tam": ("ta", "Tamil"), "tel": ("te", "Telugu"), "dut": ("nl", "Dutch"), "nld": ("nl", "Dutch"), "swe": ("sv", "Swedish"),
        "nor": ("no", "Norwegian"), "dan": ("da", "Danish"), "fin": ("fi", "Finnish"), "pol": ("pl", "Polish"), "tur": ("tr", "Turkish"),
        "gre": ("el", "Greek"), "ell": ("el", "Greek"), "heb": ("he", "Hebrew"), "tha": ("th", "Thai"), "vie": ("vi", "Vietnamese"),
        "ind": ("id", "Indonesian"), "may": ("ms", "Malay"), "msa": ("ms", "Malay"), "cze": ("cs", "Czech"), "ces": ("cs", "Czech"),
        "hun": ("hu", "Hungarian"), "rum": ("ro", "Romanian"), "ron": ("ro", "Romanian"), "ukr": ("uk", "Ukrainian"), "per": ("fa", "Persian"),
        "fas": ("fa", "Persian"), "ben": ("bn", "Bengali"), "mal": ("ml", "Malayalam"), "kan": ("kn", "Kannada"), "mar": ("mr", "Marathi"),
        "urd": ("ur", "Urdu"), "fil": ("fil", "Filipino"), "tgl": ("tl", "Tagalog"), "bul": ("bg", "Bulgarian"), "hrv": ("hr", "Croatian"),
        "srp": ("sr", "Serbian"), "slv": ("sl", "Slovenian"), "slo": ("sk", "Slovak"), "slk": ("sk", "Slovak"), "lit": ("lt", "Lithuanian"),
        "lav": ("lv", "Latvian"), "est": ("et", "Estonian"), "ice": ("is", "Icelandic"), "isl": ("is", "Icelandic"), "cat": ("ca", "Catalan"),
        "baq": ("eu", "Basque"), "eus": ("eu", "Basque"), "glg": ("gl", "Galician"), "und": ("und", "Unknown"),
        // Mandarin and Cantonese are tagged as languages of their own in streams; the settings say Chinese.
        "cmn": ("zh", "Chinese"), "yue": ("zh", "Chinese"), "pan": ("pa", "Punjabi"),
        // The two-letter form of Bengali, which the system's own list calls Bangla.
        "bn": ("bn", "Bengali"),
    ]

    public static func bcp47(_ code: String) -> String {
        let lower = code.lowercased()
        if let match = codes[lower] { return match.0 }
        return lower.isEmpty ? "und" : lower
    }

    public static func display(_ code: String) -> String {
        let lower = code.lowercased()
        if let match = codes[lower] { return match.1 }
        if let name = Locale(identifier: "en").localizedString(forLanguageCode: lower) { return name }
        return code.isEmpty ? "Unknown" : code
    }
}
