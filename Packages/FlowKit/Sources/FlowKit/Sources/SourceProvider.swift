import Foundation

/// Anything that can offer playable sources for a movie or episode.
public protocol SourceProvider: Sendable {
    var providerID: String { get }
    var providerName: String { get }
    var category: SourceCategory { get }
    func sources(for request: PlaybackRequest) async throws -> [StreamSource]
}

#if !APP_STORE
// MARK: - Stremio add-ons

public struct AddonManifest: Codable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var version: String?
    public var description: String?
    public var logo: String?
    public var types: [String]?
    public var idPrefixes: [String]?
    public var resources: [Resource]

    public enum Resource: Codable, Hashable, Sendable {
        case name(String)
        case detailed(name: String, types: [String]?, idPrefixes: [String]?)

        public init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let s = try? c.decode(String.self) { self = .name(s); return }
            struct D: Decodable { var name: String; var types: [String]?; var idPrefixes: [String]? }
            let d = try c.decode(D.self)
            self = .detailed(name: d.name, types: d.types, idPrefixes: d.idPrefixes)
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.singleValueContainer()
            switch self {
            case .name(let s): try c.encode(s)
            case .detailed(let name, let types, let prefixes):
                try c.encode(["name": JSONValue.string(name),
                              "types": types.map { .array($0.map(JSONValue.string)) } ?? .null,
                              "idPrefixes": prefixes.map { .array($0.map(JSONValue.string)) } ?? .null])
            }
        }

        var name: String {
            switch self {
            case .name(let n): return n
            case .detailed(let n, _, _): return n
            }
        }
    }

    /// Whether this add-on can answer `stream` requests for the given type and id.
    public func servesStreams(type: String, id: String) -> Bool {
        for resource in resources where resource.name == "stream" {
            switch resource {
            case .name:
                let typeOK = types?.contains(type) ?? true
                let prefixOK = idPrefixes.map { $0.contains { id.hasPrefix($0) } } ?? true
                if typeOK && prefixOK { return true }
            case .detailed(_, let rTypes, let rPrefixes):
                let typeOK = (rTypes ?? types)?.contains(type) ?? true
                let prefixOK = (rPrefixes ?? idPrefixes).map { $0.contains { id.hasPrefix($0) } } ?? true
                if typeOK && prefixOK { return true }
            }
        }
        return false
    }
}

public struct AddonClient: SourceProvider {
    public var config: AddonConfig
    let http: HTTPClient
    let timeout: TimeInterval

    public init(config: AddonConfig, http: HTTPClient = HTTPClient(), timeout: TimeInterval = 15) {
        self.config = config
        self.http = http
        self.timeout = timeout
    }

    public var providerID: String { config.id }
    public var providerName: String { config.name }
    public var category: SourceCategory { .addons }

    public static func fetchManifest(_ url: URL, http: HTTPClient = HTTPClient()) async throws -> AddonManifest {
        // Accept stremio:// links copied from configure pages.
        var target = url
        if url.scheme == "stremio", let fixed = URL(string: "https" + url.absoluteString.dropFirst("stremio".count)) { target = fixed }
        return try await http.json(AddonManifest.self, HTTPRequest(.get, url: target))
    }

    struct StreamResponse: Decodable { var streams: [StreamDTO]? }

    struct StreamDTO: Decodable {
        var name: String?
        var title: String?
        var description: String?
        var url: String?
        var ytId: String?
        var infoHash: String?
        var fileIdx: Int?
        var externalUrl: String?
        var behaviorHints: Hints?

        struct Hints: Decodable {
            var bingeGroup: String?
            var filename: String?
            var videoSize: LossyInt?
            var notWebReady: Bool?
            var proxyHeaders: Proxy?
            struct Proxy: Decodable { var request: [String: String]? }
        }
    }

    /// Shown under the add-on's name when it was not asked: add-ons look titles up by IMDb id.
    static let missingIMDbNote = "Skipped: TMDB has no IMDb id for this title yet, and stream add-ons look titles up by it."

    /// The stream lookup. It skips the local HTTP cache: add-ons send `max-age` headers, and an empty answer from
    /// before a release would otherwise be reused for hours after the title came out.
    static func streamRequest(config: AddonConfig, id: String, type: String, timeout: TimeInterval) -> HTTPRequest {
        let url = config.baseURL.appendingPathComponent("stream").appendingPathComponent(type).appendingPathComponent("\(id).json")
        return HTTPRequest(.get, url: url, timeout: timeout, cachePolicy: .reloadIgnoringLocalCacheData)
    }

    public func sources(for request: PlaybackRequest) async throws -> [StreamSource] {
        guard let id = request.stremioID else { throw FlowError.unsupported(Self.missingIMDbNote) }
        let response = try await http.json(StreamResponse.self, Self.streamRequest(config: config, id: id, type: request.item.type.stremioType, timeout: timeout))
        return (response.streams ?? []).enumerated().compactMap { index, dto in
            Self.source(from: dto, index: index, config: config)
        }
    }

    static func source(from dto: StreamDTO, index: Int, config: AddonConfig) -> StreamSource? {
        let location: StreamLocation
        if let raw = dto.url, let url = URL(string: raw) {
            location = .url(url, headers: dto.behaviorHints?.proxyHeaders?.request ?? [:])
        } else if let hash = dto.infoHash {
            location = .torrent(infoHash: hash, fileIndex: dto.fileIdx)
        } else if let external = dto.externalUrl.flatMap(URL.init(string:)) {
            location = .external(external)
        } else if let yt = dto.ytId, let url = URL(string: "https://www.youtube.com/watch?v=\(yt)") {
            location = .external(url)
        } else {
            return nil
        }
        let body = dto.description ?? dto.title ?? ""
        var traits = StreamParser.parse(dto.name, body, dto.behaviorHints?.filename)
        if let size = dto.behaviorHints?.videoSize?.value, size > 0 { traits.sizeBytes = Int64(size) }
        let headline = dto.name?.components(separatedBy: "\n").first?.trimmingCharacters(in: .whitespaces)
        return StreamSource(
            id: "\(config.id)#\(index)",
            category: .addons,
            providerID: config.id,
            providerName: config.name,
            title: [dto.name, body].compactMap { $0 }.joined(separator: "\n"),
            detail: body,
            filename: dto.behaviorHints?.filename ?? headline,
            location: location,
            traits: traits,
            bingeGroup: dto.behaviorHints?.bingeGroup
        )
    }
}

#endif

// MARK: - Ranking

public enum SourceRanker {
    /// Orders sources: category order → provider order → (custom sort rules) → original order.
    /// The preferred resolution cap always applies; filters and the result cap only when custom ordering is on.
    /// `decodesAV1` false (devices without an AV1 decoder) moves AV1 encodes to the end.
    /// `decodesLosslessAudio` true (Flow's own DTS and TrueHD decoding is on) stops demoting those sources.
    /// `prefersHDR` false puts a provider's SDR versions ahead of its HDR ones at the same resolution.
    /// `preferredAudioLanguage` (a code like "en") puts a provider's sources in that language ahead of its others.
    private struct CompiledFilters {
        let excludeCinemaCaptures: Bool
        let excludeUncached: Bool
        let minResolution: VideoResolution
        let minSizeGB: Double?
        let maxSizeGB: Double?
        let excludedKeywords: [[UInt8]]
        let requiredKeywords: [[UInt8]]
        let excludedCodecs: Set<String>
        let preferredLanguages: [String]

        init(_ f: SourceFilters) {
            excludeCinemaCaptures = f.excludeCinemaCaptures
            excludeUncached = f.excludeUncached
            minResolution = f.minResolution
            minSizeGB = f.minSizeGB
            maxSizeGB = f.maxSizeGB
            excludedKeywords = f.excludedKeywords.map { Array($0.trimmingCharacters(in: .whitespaces).lowercased().utf8) }.filter { !$0.isEmpty }
            requiredKeywords = f.requiredKeywords.map { Array($0.trimmingCharacters(in: .whitespaces).lowercased().utf8) }.filter { !$0.isEmpty }
            excludedCodecs = Set(f.excludedCodecs.map { SourceRanker.codecName($0) })
            preferredLanguages = f.preferredLanguages.map { ($0.count <= 3 ? LanguageName.display($0) : $0).trimmingCharacters(in: .whitespaces).lowercased() }
        }
    }

    public static func rank(_ sources: [StreamSource], settings: SourceSettings, resolutionCap: VideoResolution, decodesAV1: Bool = true,
                            decodesLosslessAudio: Bool = false, prefersHDR: Bool = true, preferredAudioLanguage: String? = nil) -> [StreamSource] {
        let compiled = CompiledFilters(settings.filters)
        var list = sources.filter { $0.traits.resolution == .unknown || $0.traits.resolution <= resolutionCap }
        if settings.useCustomOrdering { list = list.filter { passes($0, compiled) } }

        let categoryIndex = Dictionary(uniqueKeysWithValues: settings.categoryOrder.enumerated().map { ($1, $0) })
        let providerIndexByCategory = settings.providerOrder.mapValues { Dictionary($0.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a }) }
        let qualityOrder = Dictionary(uniqueKeysWithValues: ReleaseQuality.allCases.enumerated().map { ($1, $0) })

        var cats = [Int]()
        var provs = [Int]()
        cats.reserveCapacity(list.count)
        provs.reserveCapacity(list.count)
        for source in list {
            cats.append(categoryIndex[source.category] ?? Int.max)
            provs.append(providerIndexByCategory[source.category.rawValue]?[source.providerID] ?? Int.max)
        }

        // Precompute sort rule values once per source when custom ordering is active instead of re-computing in O(N log N) comparisons.
        let sortKeys: [[Double]] = settings.useCustomOrdering && !settings.sortRules.isEmpty
            ? list.map { source in settings.sortRules.map { value(source, $0.key, compiled, qualityOrder: qualityOrder) } }
            : []

        var order = Array(list.indices)
        order.sort { i, j in
            let ci = cats[i], cj = cats[j]
            if ci != cj { return ci < cj }
            let pi = provs[i], pj = provs[j]
            if pi != pj { return pi < pj }
            let a = list[i], b = list[j]
            // Two providers can share a name; the ID keeps their sources from interleaving.
            if a.providerID != b.providerID {
                return (a.providerName, a.providerID) < (b.providerName, b.providerID)
            }
            if !sortKeys.isEmpty {
                let ki = sortKeys[i], kj = sortKeys[j]
                for (r, rule) in settings.sortRules.enumerated() where ki[r] != kj[r] {
                    return rule.descending ? ki[r] > kj[r] : ki[r] < kj[r]
                }
            }
            return i < j
        }
        list = order.map { list[$0] }

        // Within-provider preferences first: the playability demotions below are stable partitions, so
        // they keep this order and nothing a device can't play is pulled ahead of what it can.
        if !prefersHDR { list = sdrFirst(list) }
        if let language = preferredAudioLanguage, !language.isEmpty { list = audioLanguageFirst(list, language: language) }
        if settings.preferPlayableAudio, !decodesLosslessAudio {
            // Blu-ray remuxes often pair DTS-HD or TrueHD with a Dolby Digital *commentary*, so the
            // "DD" in their label doesn't make them playable. Try sources led by playable audio first.
            list = stablePartitionFront(list) { !needsAudioDecoder($0) }
        }
        if !decodesAV1 {
            list = stablePartitionFront(list) { !isAV1($0) }
        }
        if settings.useCustomOrdering, let cap = settings.resultCap, cap > 0 { list = Array(list.prefix(cap)) }
        return list
    }

    private static func stablePartitionFront(_ list: [StreamSource], _ front: (StreamSource) -> Bool) -> [StreamSource] {
        var first: [StreamSource] = []
        var rest: [StreamSource] = []
        first.reserveCapacity(list.count)
        for item in list {
            if front(item) { first.append(item) } else { rest.append(item) }
        }
        first.append(contentsOf: rest)
        return first
    }

    /// Within each provider and resolution, SDR before HDR; every group keeps the places it had, so
    /// the overall order (category, provider, sort rules) doesn't change.
    static func sdrFirst(_ list: [StreamSource]) -> [StreamSource] {
        struct Group: Hashable { let provider: String; let resolution: VideoResolution }
        var slots: [Group: [Int]] = [:]
        for (index, source) in list.enumerated() {
            slots[Group(provider: source.providerID, resolution: source.traits.resolution), default: []].append(index)
        }
        var out = list
        for indices in slots.values where indices.count > 1 {
            var front: [StreamSource] = []
            var back: [StreamSource] = []
            front.reserveCapacity(indices.count)
            for idx in indices {
                let s = list[idx]
                if s.traits.hdr.isEmpty { front.append(s) } else { back.append(s) }
            }
            var write = 0
            for s in front { out[indices[write]] = s; write += 1 }
            for s in back { out[indices[write]] = s; write += 1 }
        }
        return out
    }

    /// Within each provider, sources whose release names the language come first; every group keeps the
    /// places it had, so the overall order (category, provider, sort rules) doesn't change. A "Multi" or
    /// "Dual Audio" release counts: it carries the language among others.
    static func audioLanguageFirst(_ list: [StreamSource], language: String) -> [StreamSource] {
        let target = LanguageName.display(TrackSelection.primaryLanguage(language))
        let lowerTarget = target.lowercased()
        func matches(_ s: StreamSource) -> Bool {
            s.traits.languages.contains { $0 == target || $0 == "Multi" || $0.lowercased() == lowerTarget }
        }
        var slots: [String: [Int]] = [:]
        for (index, source) in list.enumerated() { slots[source.providerID, default: []].append(index) }
        var out = list
        for indices in slots.values where indices.count > 1 {
            var front: [StreamSource] = []
            var back: [StreamSource] = []
            front.reserveCapacity(indices.count)
            for idx in indices {
                let s = list[idx]
                if matches(s) { front.append(s) } else { back.append(s) }
            }
            var write = 0
            for s in front { out[indices[write]] = s; write += 1 }
            for s in back { out[indices[write]] = s; write += 1 }
        }
        return out
    }

    private static func containsLowercasedASCII(_ haystack: String, _ needleLower: [UInt8]) -> Bool {
        let count = needleLower.count
        guard count > 0 else { return true }
        var isPureASCII = true
        for b in needleLower where b >= 0x80 { isPureASCII = false; break }
        guard isPureASCII else {
            return String(decoding: needleLower, as: UTF8.self).withCString { _ in
                haystack.lowercased().contains(String(decoding: needleLower, as: UTF8.self))
            }
        }
        let hayCount = haystack.utf8.count
        guard hayCount >= count else { return false }
        let b0 = needleLower[0]
        return haystack.utf8.withContiguousStorageIfAvailable { buf -> Bool in
            let limit = buf.count - count
            var i = 0
            while i <= limit {
                var c = buf[i]
                if c >= 0x41 && c <= 0x5A { c |= 0x20 }
                if c == b0 {
                    var match = true
                    var k = 1
                    while k < count {
                        var ck = buf[i + k]
                        if ck >= 0x41 && ck <= 0x5A { ck |= 0x20 }
                        if ck != needleLower[k] { match = false; break }
                        k += 1
                    }
                    if match { return true }
                }
                i += 1
            }
            return false
        } ?? haystack.lowercased().contains(String(decoding: needleLower, as: UTF8.self))
    }

    public static func isAV1(_ s: StreamSource) -> Bool {
        s.traits.videoCodec?.uppercased() == "AV1"
    }

    /// True when the source's main audio is a codec Apple devices can't decode.
    public static func needsAudioDecoder(_ s: StreamSource) -> Bool {
        guard let codec = s.traits.audioCodec?.uppercased() else { return false }
        return codec.hasPrefix("DTS") || codec.hasPrefix("TRUEHD")
    }

    public static func passes(_ s: StreamSource, _ f: SourceFilters) -> Bool {
        passes(s, CompiledFilters(f))
    }

    private static func passes(_ s: StreamSource, _ f: CompiledFilters) -> Bool {
        let t = s.traits
        if f.excludeCinemaCaptures && t.quality.isCinemaCapture { return false }
        if f.excludeUncached && t.isCached == false { return false }
        if f.minResolution != .unknown && t.resolution != .unknown && t.resolution < f.minResolution { return false }
        if let size = t.sizeBytes {
            let gb = Double(size) / 1_073_741_824
            if let min = f.minSizeGB, gb < min { return false }
            if let max = f.maxSizeGB, gb > max { return false }
        }
        if !f.excludedKeywords.isEmpty || !f.requiredKeywords.isEmpty {
            func containsKeyword(_ needle: [UInt8]) -> Bool {
                if containsLowercasedASCII(s.title, needle) { return true }
                if let detail = s.detail, containsLowercasedASCII(detail, needle) { return true }
                if let filename = s.filename, containsLowercasedASCII(filename, needle) { return true }
                return false
            }
            if f.excludedKeywords.contains(where: containsKeyword) { return false }
            if !f.requiredKeywords.isEmpty && !f.requiredKeywords.contains(where: containsKeyword) { return false }
        }
        if let codec = t.videoCodec, !f.excludedCodecs.isEmpty, f.excludedCodecs.contains(codecName(codec)) { return false }
        return true
    }

    /// "H.264", "x264", "AVC" and "h264" are one codec; "HEVC", "x265", "h.265" another. The parser says "H264" and "HEVC",
    /// so a codec typed the way releases name it has to reach them.
    static func codecName(_ codec: String) -> String {
        let plain = String(codec.lowercased().filter { $0.isLetter || $0.isNumber })
        return ["x264": "h264", "avc": "h264", "x265": "hevc", "h265": "hevc"][plain] ?? plain
    }

    /// nil when every rule ties.
    static func compare(_ a: StreamSource, _ b: StreamSource, rules: [SourceSortRule], filters: SourceFilters) -> Bool? {
        let compiled = CompiledFilters(filters)
        let qualityOrder = Dictionary(uniqueKeysWithValues: ReleaseQuality.allCases.enumerated().map { ($1, $0) })
        for rule in rules {
            let va = value(a, rule.key, compiled, qualityOrder: qualityOrder)
            let vb = value(b, rule.key, compiled, qualityOrder: qualityOrder)
            if va != vb { return rule.descending ? va > vb : va < vb }
        }
        return nil
    }

    private static func value(_ s: StreamSource, _ key: SourceSortKey, _ filters: CompiledFilters, qualityOrder: [ReleaseQuality: Int]) -> Double {
        let t = s.traits
        switch key {
        case .resolution: return Double(t.resolution.rawValue)
        case .quality: return Double(qualityOrder[t.quality] ?? 0)
        case .size: return Double(t.sizeBytes ?? 0)
        case .cached: return t.isCached == true ? 2 : t.isCached == nil ? 1 : 0
        case .seeders: return Double(t.seeders ?? 0)
        case .hdr: return t.hdr.contains("DV") ? 3 : t.hdr.contains("HDR10+") ? 2 : t.hdr.isEmpty ? 0 : 1
        case .language:
            guard !filters.preferredLanguages.isEmpty else { return 0 }
            for (i, pref) in filters.preferredLanguages.enumerated() {
                if t.languages.contains(where: { $0.lowercased() == pref }) {
                    return Double(filters.preferredLanguages.count - i)
                }
            }
            return 0
        }
    }
}

// MARK: - Aggregation

public enum SourceUpdate: Sendable {
    case loading(providerID: String, name: String)
    case loaded(providerID: String, sources: [StreamSource])
    case failed(providerID: String, name: String, error: String)
    case finished
}

public enum SourceAggregator {
    /// Queries every provider concurrently, yielding results as each one answers. `distribution` drops and relabels what
    /// the running build doesn't offer (add-on results, release-scene labels in the App Store build).
    public static func stream(_ providers: [SourceProvider], request: PlaybackRequest, timeout: TimeInterval,
                              distribution: Distribution = .full, retryEmpty: Bool = false, serverPause: TimeInterval = 5) -> AsyncStream<SourceUpdate> {
        AsyncStream { continuation in
            let task = Task {
                let began = ContinuousClock.now
                let urgency = RequestPriority.urgency
                func withinRetryWindow() -> Bool {
                    let end = urgency?.deadline(from: began, limit: .seconds(60)) ?? (began + .seconds(60))
                    return ContinuousClock.now < end
                }
                var batch = providers.filter { distribution.sourceCategories.contains($0.category) }
                for attempt in 0...2 {
                    guard !batch.isEmpty, !Task.isCancelled else { break }
                    for p in batch { continuation.yield(.loading(providerID: p.providerID, name: p.providerName)) }
                    var found = false
                    var timedOut = Set<String>()
                    await withTaskGroup(of: (SourceUpdate, Bool).self) { group in
                        for provider in batch {
                            // A server can be asking services of its own. Giving up doesn't stop it, and asking again only adds
                            // to its queue, so it gets longer than an add-on does.
                            let limit = provider.category == .mediaServers ? timeout * 2 + 5 : timeout
                            group.addTask {
                                do {
                                    let sources = try await withTimeout(limit, restartingWhen: urgency) { try await provider.sources(for: request) }
                                    return (.loaded(providerID: provider.providerID, sources: distribution.prepare(sources.filter { !SourceSafety.isUnsafe($0) })), false)
                                } catch {
                                    let failure = SourceUpdate.failed(providerID: provider.providerID, name: provider.providerName, error: error.localizedDescription)
                                    if case FlowError.timedOut = error { return (failure, true) }
                                    return (failure, false)
                                }
                            }
                        }
                        for await (update, timeout) in group {
                            if timeout, case .failed(let id, _, _) = update { timedOut.insert(id) }
                            if case .loaded(_, let sources) = update, !sources.isEmpty { found = true }
                            continuation.yield(update)
                        }
                    }
                    // A cold media server may still be resolving the file when the
                    // first request expires. Never delay an available alternative.
                    guard retryEmpty, !found, !Task.isCancelled else { break }
                    batch = batch.filter {
                        (attempt == 0 && $0.category == .addons && request.stremioID != nil) ||
                        ($0.category == .mediaServers && timedOut.contains($0.providerID) && withinRetryWindow())
                    }
                    // What the server was still looking for is often ready a moment later.
                    if batch.contains(where: { $0.category == .mediaServers }) { try? await Task.sleep(for: .seconds(serverPause)) }
                }
                continuation.yield(.finished)
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Collects all results at once.
    public static func collect(_ providers: [SourceProvider], request: PlaybackRequest, timeout: TimeInterval,
                               distribution: Distribution = .full) async -> [StreamSource] {
        var all: [StreamSource] = []
        for await update in stream(providers, request: request, timeout: timeout, distribution: distribution) {
            if case .loaded(_, let sources) = update { all += sources }
        }
        return all
    }
}

/// Runs `operation`, throwing `FlowError.timedOut` if it takes longer than `seconds`.
public func withTimeout<T: Sendable>(_ seconds: TimeInterval, restartingWhen urgency: RequestUrgency? = nil,
                                     _ operation: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await operation() }
        group.addTask {
            let clock = ContinuousClock()
            try await waitForSearchDeadline(from: clock.now, limit: .seconds(seconds), urgency: urgency) {
                try await clock.sleep(until: $0)
            }
            throw FlowError.timedOut
        }
        guard let result = try await group.next() else { throw FlowError.timedOut }
        group.cancelAll()
        return result
    }
}

/// A promotion can extend the deadline once, even while the original timer is asleep.
func waitForSearchDeadline(from start: ContinuousClock.Instant, limit: Duration, urgency: RequestUrgency?,
                           sleep: (ContinuousClock.Instant) async throws -> Void) async throws {
    let end = urgency?.deadline(from: start, limit: limit) ?? (start + limit)
    try await sleep(end)
    if let extended = urgency?.deadline(from: start, limit: limit), extended > end {
        try await sleep(extended)
    }
}
