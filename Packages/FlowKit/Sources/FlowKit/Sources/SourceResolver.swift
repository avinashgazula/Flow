import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Provider and link errors carry no addresses, credentials, response bodies or title data.
public enum SourceResolutionFailure: Error, LocalizedError, Equatable, Sendable {
    case noMatches, timeout, credentialsRefused, expiredRedirect, unsupportedRange, decodeFailure
    case cancelled, unavailable, unsupported, rateLimited

    public init(_ error: Error) {
        switch error {
        case let failure as Self: self = failure
        case is CancellationError, FlowError.cancelled, URLError.cancelled: self = .cancelled
        case FlowError.timedOut, URLError.timedOut: self = .timeout
        case FlowError.unauthorized, FlowError.missingCredential: self = .credentialsRefused
        case FlowError.notFound: self = .noMatches
        case FlowError.http(let status, _): self = Self(status: status)
        case FlowError.decoding, is DecodingError: self = .decodeFailure
        case FlowError.unsupported: self = .unsupported
        case FlowError.rateLimited: self = .rateLimited
        default: self = .unavailable
        }
    }

    public init(status: Int) {
        switch status {
        case 401, 403: self = .credentialsRefused
        case 408, 504: self = .timeout
        case 404: self = .noMatches
        case 410: self = .expiredRedirect
        case 416: self = .unsupportedRange
        case 429: self = .rateLimited
        default: self = .unavailable
        }
    }

    public var errorDescription: String? {
        switch self {
        case .noMatches: return "No matching file was found."
        case .timeout: return "The source took too long to respond. Try again."
        case .credentialsRefused: return "Check your sign-in for this source."
        case .expiredRedirect: return "The link has expired. Search again for a new link."
        case .unsupportedRange: return "This source couldn’t load part of the file. Try another source."
        case .decodeFailure: return "The response couldn’t be read. Try another source."
        case .cancelled: return "Search cancelled."
        case .unsupported: return "This source can’t look up this title."
        case .rateLimited: return "Too many requests. Try again later."
        case .unavailable: return "Couldn’t reach this source. Try again."
        }
    }

    func shouldRetry(_ category: SourceCategory, attempt: Int, hasIMDb: Bool) -> Bool {
        switch category {
        case .addons: return attempt == 0 && hasIMDb && [.noMatches, .timeout, .unavailable].contains(self)
        case .mediaServers: return attempt < 2 && self == .timeout
        default: return false
        }
    }
}

/// One resolver belongs to one signed-in app model. Resetting it invalidates every pending
/// result, including providers that finish successfully after cancellation.
@MainActor
public final class SourceResolver {
    /// Only fixed stage names and durations reach the performance log.
    private static let diagnostics = ProcessInfo.processInfo.environment["FLOW_PERF_DIAG"] == "1"
    private static func measure(_ stage: String, since start: ContinuousClock.Instant) {
        guard diagnostics else { return }
        let elapsed = start.duration(to: .now).components
        let ms = elapsed.seconds * 1_000 + elapsed.attoseconds / 1_000_000_000_000_000
        NSLog("MarqueePlayback %@ %lldms", stage, ms)
    }

    private struct Key: Hashable {
        let requestID: String
        let imdbID: String?
        let tvdbID: Int?
        let providers: [String]
        let timeout: TimeInterval
        let distribution: Distribution
    }

    private final class Flight<Value: Sendable> {
        var updates: [Value] = []
        var listeners: [UUID: AsyncStream<Value>.Continuation] = [:]
        var task: Task<Void, Never>?
        let urgency = RequestPriority.urgency

        func send(_ value: Value) {
            updates.append(value)
            for listener in listeners.values { listener.yield(value) }
        }

        func finish() {
            task?.cancel()
            task = nil
            for listener in listeners.values { listener.finish() }
            listeners.removeAll()
        }
    }

    private var searches: [Key: Flight<SourceUpdate>] = [:]
    private typealias Probe = Result<Void, SourceResolutionFailure>
    private var probes: [StreamSource: Flight<Probe>] = [:]
    private var checked: [StreamSource: ContinuousClock.Instant] = [:]
    private var revision = 0
    private struct Listing: Hashable {
        let requestID: String
        let providerID: String
        let distribution: Distribution
    }
    /// `earlier` holds links the same sign-in listed before a newer search replaced them.
    private var recent: [Listing: (date: ContinuousClock.Instant, locations: Set<StreamLocation>, earlier: Set<StreamLocation>)] = [:]

    public init() {}

    public func reset() {
        revision += 1
        for search in searches.values { search.finish() }
        searches.removeAll()
        for probe in probes.values { probe.finish() }
        probes.removeAll()
        checked.removeAll()
        recent.removeAll()
    }

    private func join<T>(_ flight: Flight<T>, remove: @escaping @MainActor (SourceResolver) -> Void) -> AsyncStream<T> {
        if RequestPriority.urgency == nil { flight.urgency?.promote() }
        let (stream, listener) = AsyncStream<T>.makeStream()
        let id = UUID()
        flight.listeners[id] = listener
        for update in flight.updates { listener.yield(update) }
        listener.onTermination = { [weak self, weak flight] _ in
            Task { @MainActor in
                guard let self, let flight else { return }
                flight.listeners[id] = nil
                if flight.listeners.isEmpty {
                    remove(self)
                    flight.finish()
                }
            }
        }
        return stream
    }

    public func updates(for request: PlaybackRequest, providers: [SourceProvider], timeout: TimeInterval,
                        distribution: Distribution = .full, fresh: Bool = false) -> AsyncStream<SourceUpdate> {
        let key = Key(requestID: request.id, imdbID: request.item.ids.imdb, tvdbID: request.item.ids.tvdb,
                      providers: providers.map { "\($0.category.rawValue):\($0.providerID)" }.sorted(),
                      timeout: timeout, distribution: distribution)
        let search: Flight<SourceUpdate>
        if let running = searches[key], !fresh,
           !(RequestPriority.urgency == nil && running.urgency != nil && running.updates.contains(where: { if case .failed = $0 { true } else { false } })) {
            search = running
        } else {
            searches[key]?.finish()
            search = Flight()
            searches[key] = search
            let started = ContinuousClock.now
            search.task = Task { [weak self, weak search] in
                var responded = false
                var playable = false
                for await update in SourceAggregator.stream(providers, request: request, timeout: timeout, distribution: distribution, retryEmpty: true) {
                    guard let search, !Task.isCancelled, self?.searches[key] === search else { return }
                    if Self.diagnostics, !responded {
                        switch update {
                        case .loaded, .failed:
                            Self.measure("first-provider-response", since: started)
                            responded = true
                        default: break
                        }
                    }
                    if case .loaded(let id, let sources) = update, let self {
                        if Self.diagnostics, !playable, sources.contains(where: \.isPlayable) {
                            Self.measure("first-playable-listing", since: started)
                            playable = true
                        }
                        let listing = Listing(requestID: request.id, providerID: id, distribution: distribution)
                        let before = self.recent[listing].map { $0.locations.union($0.earlier) } ?? []
                        self.recent[listing] = (.now, Set(sources.map(\.location)), before.count > 2_000 ? [] : before)
                        if self.recent.count > 40, let oldest = self.recent.min(by: { $0.value.date < $1.value.date }) {
                            self.recent[oldest.key] = nil
                        }
                    }
                    search.send(update)
                }
                guard let search, self?.searches[key] === search else { return }
                Self.measure("source-search", since: started)
                self?.searches[key] = nil
                search.finish()
            }
        }
        return join(search) { [weak search] owner in
            if owner.searches[key] === search { owner.searches[key] = nil }
        }
    }

    /// A provider may rotate links or reorder its results. Never identify a cut by row index.
    ///
    /// An older link this sign-in listed is asked first: most still work, and the provider may be slow, down or counting
    /// requests. One that no listing here vouches for may belong to an earlier sign-in, so it is always looked up.
    public func resolveSwitch(_ source: StreamSource, for request: PlaybackRequest, providers: [SourceProvider],
                              timeout: TimeInterval, distribution: Distribution = .full,
                              transport: HTTPTransport = MovieRangeTransport(), listingLifetime: Duration = .seconds(300)) async throws -> StreamSource {
        let started = ContinuousClock.now
        defer { Self.measure("switch-resolution", since: started) }
        try Task.checkCancellation()
        guard PlayedFiles.canKeep(source) else { return source }
        let listing = Listing(requestID: request.id, providerID: source.providerID, distribution: distribution)
        let listed = recent[listing]
        if let listed, listed.date.duration(to: .now) < listingLifetime, listed.locations.contains(source.location) { return source }
        let matching = providers.filter { $0.providerID == source.providerID && $0.category == source.category }
        guard !matching.isEmpty else { throw SourceResolutionFailure.noMatches }
        let scope = revision
        var answersWithoutRanges = false
        if let listed, listed.locations.contains(source.location) || listed.earlier.contains(source.location) {
            do {
                try await check(source, transport: transport)
                return source
            } catch let failure as SourceResolutionFailure {
                answersWithoutRanges = failure == .unsupportedRange
            }
        }
        let wanted = LastSource(source)
        var failure = SourceResolutionFailure.noMatches
        for await update in updates(for: request, providers: matching, timeout: timeout, distribution: distribution) {
            guard !Task.isCancelled, scope == revision else { throw CancellationError() }
            switch update {
            case .loaded(_, let sources):
                for candidate in sources where wanted.isSameFile(as: candidate) {
                    if let size = source.traits.sizeBytes, let other = candidate.traits.sizeBytes, size != other { continue }
                    return candidate
                }
                failure = .noMatches
            case .failed(_, _, let error): failure = error
            default: break
            }
        }
        guard !Task.isCancelled, scope == revision else { throw CancellationError() }
        // The link is alive, only served whole. The built-in player can open that, and nothing better turned up.
        if answersWithoutRanges { return source }
        throw failure
    }

    /// Trust only the link and headers actually checked. A negative probe is a reason to
    /// ask providers for a current link, never a reason to remove a file from their results.
    public func check(_ source: StreamSource, transport: HTTPTransport = MovieRangeTransport()) async throws {
        let started = ContinuousClock.now
        defer { Self.measure("saved-link-check", since: started) }
        try Task.checkCancellation()
        let scope = revision
        if let date = checked[source], date.duration(to: .now) < .seconds(300) { return }
        let probe: Flight<Probe>
        if let running = probes[source] {
            probe = running
        } else {
            probe = Flight()
            probes[source] = probe
            probe.task = Task { [weak self, weak probe] in
                let result = await PlayedFiles.probe(source, transport: transport)
                guard let self, let probe, !Task.isCancelled, self.probes[source] === probe else { return }
                self.probes[source] = nil
                if case .success = result {
                    self.checked = self.checked.filter { $0.value.duration(to: .now) < .seconds(300) }
                    self.checked[source] = .now
                }
                probe.send(result)
                probe.finish()
            }
        }
        let replies = join(probe) { [weak probe] owner in
            if owner.probes[source] === probe { owner.probes[source] = nil }
        }
        for await reply in replies {
            guard scope == revision, !Task.isCancelled else { throw CancellationError() }
            return try reply.get()
        }
        throw CancellationError()
    }
}
