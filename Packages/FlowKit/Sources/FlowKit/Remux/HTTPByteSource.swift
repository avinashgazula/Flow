import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Reads a remote file with HTTP range requests, the way the remuxer needs: small reads for the
/// header and index, then one request per segment.
public actor HTTPByteSource: ByteSource {
    public let url: URL
    public let headers: [String: String]
    private let transport: HTTPTransport
    private var knownLength: Int64?
    private var head: (range: Range<Int64>, bytes: [UInt8])?
    private var resumeCluster: (range: Range<Int64>, bytes: [UInt8])?
    private var openingCluster: (range: Range<Int64>, bytes: [UInt8])?
    /// Where the first request ended up after redirects (debrid links bounce through a resolver);
    /// later requests go straight there.
    private var resolvedURL: URL?
    /// How much the first request reads: enough for the header and the opening clusters, in one round trip.
    private let headSize: Int64
    private let openingTimeout: TimeInterval
    /// How long a server that has answered once may stay silent. One that takes only so many connections leaves the rest
    /// hanging, and half a minute of that is a film that has stopped.
    private let patience: TimeInterval

    public init(url: URL, headers: [String: String] = [:], transport: HTTPTransport = MovieRangeTransport(matroska: true),
                headSize: Int64 = 3 * 1024 * 1024, openingTimeout: TimeInterval = 20, patience: TimeInterval = 10,
                streamsOpening: Bool = false, holdsOpening: Duration = .seconds(10)) {
        openingIdle = holdsOpening
        self.url = url
        self.headers = headers
        self.transport = transport
        self.headSize = headSize
        self.openingTimeout = openingTimeout
        self.patience = patience
        streaming = streamsOpening ? transport as? MovieStreaming : nil
    }

    deinit { opening?.stream.close() }

    // MARK: The opening, as one answer

    /// The start of the file coming in on one connection, `head` growing with it. A server that looks a link up again for
    /// every request takes a second over each, however little is asked for: the header, the opening and the first pieces of
    /// the film were four of those one after another, before anything could be shown.
    private struct Opening {
        let stream: MovieStream
        /// Where the answer ends.
        let end: Int64
        let asked = ContinuousClock.now
        /// How long the server took to begin.
        var delay: Duration?
        var began: ContinuousClock.Instant?
        var received: Int64 = 0
        /// How far anyone has asked to read.
        var wanted: Int64 = 0
        var pausedAt: ContinuousClock.Instant?
        var isPaused: Bool { pausedAt != nil }
        var touched = 0
    }

    private let streaming: MovieStreaming?
    private var opening: Opening?
    private var hasStreamed = false
    /// The server said nothing at all in the time it had: asking again would only take as long.
    private var neverAnswered = false
    private var waiting: [UUID: (upTo: Int64, turn: CheckedContinuation<Void, Never>)] = [:]

    private static let openingLength: Int64 = 16 * 1024 * 1024
    /// Read beyond what was asked for, so the next piece is on its way. Little: someone carrying on from their place needs
    /// only the header, and on a slow link the rest is in the way of the place.
    private static let openingLead: Int64 = 512 * 1024
    /// How long the connection is kept for a film nobody goes on with.
    private let openingIdle: Duration

    private func startOpening() {
        guard let streaming, !hasStreamed, head == nil else { return }
        hasStreamed = true
        guard let stream = try? streaming.stream(request(for: 0..<Self.openingLength, to: url, timeout: openingTimeout)) else { return }
        PlaybackStartup.note("asking at 0MB, as it comes")
        opening = Opening(stream: stream, end: Self.openingLength)
        Task { [weak self] in
            var timedOut = false
            do {
                for try await event in stream.events {
                    guard let self, await self.took(event) else { break }
                }
            } catch {
                timedOut = (error as? URLError)?.code == .timedOut
            }
            stream.close()
            await self?.endOpening(timedOut: timedOut)
        }
    }

    /// False when the answer is no use, or nobody needs more of it.
    private func took(_ event: MovieStream.Event) -> Bool {
        guard let now = opening else { return false }
        switch event {
        case .response(let response):
            guard let header = response.value(forHTTPHeaderField: "Content-Range"), header.lowercased().hasPrefix("bytes 0-"),
                  let total = Self.total(from: header), total > 0, knownLength == nil || knownLength == total else { return false }
            knownLength = total
            if resolvedURL == nil, let final = response.url, final != url { resolvedURL = final }
            opening?.delay = now.asked.duration(to: .now)
            opening?.began = .now
        case .data(let data):
            guard knownLength != nil else { return false }
            let at = now.received
            let end = at + Int64(data.count)
            opening?.received = end
            if head == nil { head = (0..<0, []) }
            // Something else may have read on from here already.
            if let held = head?.range.upperBound, held < end, held >= at {
                head?.bytes.append(contentsOf: data.dropFirst(Int(held - at)))
                head?.range = 0..<end
            }
            wake()
            if end >= min(Self.openingLength, knownLength ?? .max) { return false }
            pauseIfAhead()
        }
        return true
    }

    private func pauseIfAhead() {
        guard let now = opening, !now.isPaused, now.received >= now.wanted + Self.openingLead else { return }
        opening?.pausedAt = .now
        now.stream.pause()
        let touched = now.touched
        Task { [weak self, openingIdle] in
            try? await Task.sleep(for: openingIdle)
            await self?.closeIfIdle(since: touched)
        }
    }

    private func closeIfIdle(since touched: Int) {
        guard let now = opening, now.isPaused, now.touched == touched else { return }
        now.stream.close()
        endOpening()
    }

    private func endOpening(timedOut: Bool = false) {
        neverAnswered = timedOut && opening?.delay == nil
        opening = nil
        // An answer that brought nothing leaves the ordinary first request to be made.
        if head?.bytes.isEmpty == true { head = nil }
        wake()
    }

    private func wake() {
        let received = opening?.received ?? .max
        for (id, waiter) in waiting where waiter.upTo <= received {
            waiting[id] = nil
            waiter.turn.resume()
        }
    }

    /// Waits while the opening brings this part, for as long as that is the quickest way to it.
    private func awaitOpening(_ range: Range<Int64>) async throws {
        while let now = opening, range.lowerBound < now.end {
            let end = min(range.upperBound, now.end, knownLength ?? .max)
            guard now.received < end else { return }
            if quickerApart(now, upTo: end) { return }
            opening?.wanted = max(now.wanted, end)
            opening?.touched += 1
            if let pausedAt = now.pausedAt {
                // Time spent held back says nothing about how fast the server is. Counted, it made a file opened ahead look so
                // slow that its open connection was left for four new ones, a second or more away.
                opening?.began = now.began.map { $0 + pausedAt.duration(to: .now) }
                opening?.pausedAt = nil
                now.stream.carryOn()
            }
            // Looked at again on the way: how fast it comes is not known at the start.
            let step = min(end, now.received + Self.openingLead)
            let id = UUID()
            await withTaskCancellationHandler {
                await withCheckedContinuation { turn in
                    if Task.isCancelled { turn.resume() } else { waiting[id] = (step, turn) }
                }
            } onCancel: {
                Task { await self.stopWaiting(id) }
            }
            try Task.checkCancellation()
            if neverAnswered { throw FlowError.timedOut }
        }
    }

    private func stopWaiting(_ id: UUID) { waiting.removeValue(forKey: id)?.turn.resume() }

    /// A server that holds every connection back sends several parts at once sooner than one after another, even with the
    /// wait for it to begin again.
    private func quickerApart(_ now: Opening, upTo end: Int64) -> Bool {
        guard let delay = now.delay, let began = now.began, now.received >= Self.openingLead, !now.isPaused, !parallelRefused,
              end - now.received >= 2 * Self.parallelChunk else { return false }
        let took = Self.seconds(began.duration(to: .now))
        guard took > 0 else { return false }
        let left = Double(end - now.received) / (Double(now.received) / took)
        return left > Self.seconds(delay) * 1.5 + left / Double(parallelism)
    }

    private static func seconds(_ duration: Duration) -> Double {
        let parts = duration.components
        return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
    }

    /// Where the first request ended up after redirects, once one has been made.
    public func finalURL() -> URL? { resolvedURL ?? (knownLength != nil ? url : nil) }

    /// Reuse a successful range redirect if the native player hands off to the built-in decoder.
    /// Never replay custom headers or embedded credentials to a redirect destination.
    public func decoderRedirect() -> URL? {
        DecoderRedirect.destination(from: url, to: resolvedURL, headers: headers)
    }

    /// Bytes advertised by the last range response, without making a fresh request after a parse error.
    public var advertisedLength: Int64? { knownLength }

    public func length() async throws -> Int64? {
        if knownLength == nil { _ = try await read(0..<1) }
        return knownLength
    }

    /// Retain the opening cluster bytes even when attachments separate them from the header.
    ///
    /// Asked for while a shorter stretch of it is on its way, only the rest is sent for. Giving up waiting leaves the request to
    /// finish, as at the saved place (`warmResume`).
    func readOpeningCluster(_ range: Range<Int64>) async throws -> [UInt8] {
        let under = openingRead
        if let under, under.range.lowerBound == range.lowerBound, under.range.upperBound >= range.upperBound {
            let bytes = try await under.task.value
            try Task.checkCancellation()
            return Array(bytes.prefix(range.count))
        }
        let task = Task { try await self.fetchOpening(range, after: under?.range.lowerBound == range.lowerBound ? under : nil) }
        openingRead = (range, task)
        let bytes = try await task.value
        try Task.checkCancellation()
        return bytes
    }

    private typealias OpeningRead = (range: Range<Int64>, task: Task<[UInt8], Error>)
    private var openingRead: OpeningRead?

    private func fetchOpening(_ range: Range<Int64>, after under: OpeningRead?) async throws -> [UInt8] {
        defer { if openingRead?.range == range { openingRead = nil } }
        var bytes: [UInt8]
        if let under {
            async let rest = load(under.range.upperBound..<range.upperBound)
            bytes = try await under.task.value
            let more = try await rest
            // Short of what was asked for, there is no more of the file.
            if bytes.count == under.range.count { bytes += more }
        } else {
            bytes = try await load(range)
        }
        try Task.checkCancellation()
        keepOpening(bytes, from: range.lowerBound)
        return bytes
    }

    private func keepOpening(_ bytes: [UInt8], from start: Int64) {
        let end = start + Int64(bytes.count)
        if let head, head.range.contains(start) || start == head.range.upperBound, end > head.range.upperBound {
            self.head = (0..<end, Array(head.bytes.prefix(Int(start))) + bytes)
        } else if !bytes.isEmpty, head?.range.contains(start) != true {
            if let held = openingCluster, held.range.contains(start) || start == held.range.upperBound {
                guard end > held.range.upperBound else { return }
                openingCluster = (held.range.lowerBound..<end, Array(held.bytes.prefix(Int(start - held.range.lowerBound))) + bytes)
            } else {
                openingCluster = (start..<end, bytes)
            }
        }
    }

    /// All of this is here already, or as much as the file has.
    private func holds(_ range: Range<Int64>) -> Bool {
        let end = knownLength.map { min(range.upperBound, $0) } ?? range.upperBound
        return [head, openingCluster, resumeCluster].contains { held in
            held.map { $0.range.contains(range.lowerBound) && $0.range.upperBound >= end } ?? false
        }
    }

    /// The file's index and chapters, read ahead of Play and by the player itself: the same few hundred kilobytes, from the end
    /// of the file, a second or so away. Whoever comes second waits for the first one's answer. Giving up waiting leaves the
    /// request to finish, since the other may want it.
    private var indexReads: [Range<Int64>: Task<[UInt8], Error>] = [:]

    func readIndex(_ range: Range<Int64>) async throws -> [UInt8] {
        if let under = indexReads[range] { return try await under.value }
        let task = Task { try await self.read(range) }
        indexReads[range] = task
        do {
            return try await task.value
        } catch {
            indexReads[range] = nil
            throw error
        }
    }

    /// Keep one bounded stretch around the saved place, separate from the track/codec probe at the start. A range that
    /// carries on from what is already held makes that stretch longer.
    ///
    /// Giving up waiting leaves the request to finish: a press comes while it is under way as often as not, and the player then
    /// goes on with it instead of asking for the same again.
    func warmResume(_ range: Range<Int64>) async throws {
        if let held = resumeCluster?.range, held.lowerBound <= range.lowerBound, held.upperBound >= range.upperBound { return }
        if resumeRead?.range != range {
            resumeRead?.task.cancel()
            resumeRead = (range, Task { [weak self] in try await self?.warm(range) })
        }
        guard let under = resumeRead else { return }
        try await under.task.value
        try Task.checkCancellation()
    }

    private var resumeRead: (range: Range<Int64>, task: Task<Void, Error>)?

    /// Nobody is going to play this file after all.
    public func letGo() {
        resumeRead?.task.cancel()
        resumeRead = nil
        openingRead?.task.cancel()
        openingRead = nil
    }

    private func warm(_ range: Range<Int64>) async throws {
        defer { if resumeRead?.range == range { resumeRead = nil } }
        let bytes = try await load(range)
        try Task.checkCancellation()
        if let held = resumeCluster, held.range.upperBound == range.lowerBound {
            resumeCluster = (held.range.lowerBound..<(held.range.upperBound + Int64(bytes.count)), held.bytes + bytes)
            return
        }
        resumeCluster = (range.lowerBound..<(range.lowerBound + Int64(bytes.count)), bytes)
    }

    public func read(_ range: Range<Int64>) async throws -> [UInt8] {
        // On its way already.
        if let under = resumeRead, under.range.contains(range.lowerBound), resumeCluster?.range.contains(range.lowerBound) != true {
            _ = try? await under.task.value
            try Task.checkCancellation()
        }
        if let under = openingRead, under.range.contains(range.lowerBound), !holds(range) {
            _ = try? await under.task.value
            try Task.checkCancellation()
        }
        return try await load(range)
    }

    private func load(_ range: Range<Int64>) async throws -> [UInt8] {
        guard !range.isEmpty else { return [] }
        if head == nil, range.lowerBound < headSize { startOpening() }
        // What lies past the end of the open connection needn't wait for it to get there. The first two seconds of a big film are
        // 25 MB, of which the connection brings 16.
        if let end = opening?.end, let length = knownLength, range.lowerBound < end, min(range.upperBound, length) >= end + Self.parallelChunk {
            async let rest = load(end..<range.upperBound)
            let start = try await load(range.lowerBound..<end)
            let more = try await rest
            return start.count == Int(end - range.lowerBound) ? start + more : start
        }
        try await awaitOpening(range)
        if let length = knownLength, range.lowerBound >= length { return [] }
        let upper = knownLength.map { min(range.upperBound, $0) } ?? range.upperBound
        // Header parsing makes many small reads near the start; serve them from the first chunk.
        let start = head?.range.contains(range.lowerBound) == true ? head : openingCluster
        if let cached = resumeCluster?.range.contains(range.lowerBound) == true ? resumeCluster : start,
           cached.range.contains(range.lowerBound) {
            let from = Int(range.lowerBound - cached.range.lowerBound)
            let cachedEnd = min(upper, cached.range.upperBound)
            let prefix = cached.bytes[from..<Int(cachedEnd - cached.range.lowerBound)]
            if cachedEnd == upper { return Array(prefix) }
            // A large opening segment often overlaps the header probe. Fetch only the missing tail.
            // Not through `read`, which would have the stretch around the saved place wait for itself.
            return Array(prefix) + (try await load(cachedEnd..<upper))
        }
        let isHead = head == nil && range.lowerBound < headSize
        let lower = isHead ? 0 : range.lowerBound
        let fetchUpper = isHead ? max(upper, headSize) : upper
        // Big reads (4K segments) go out as parallel range requests: CDNs often cap each connection.
        if !isHead, !parallelRefused, knownLength != nil, fetchUpper - lower >= 2 * Self.parallelChunk {
            do {
                return try await parallelFetch(lower..<fetchUpper)
            } catch {
                try Task.checkCancellation()
                // Some hosts limit connections per file: carry on one request at a time.
                parallelRefused = true
            }
        }
        if isHead {
            // URLSession resets its idle timer as data arrives. Bound the whole
            // opening read too, in case a server trickles bytes indefinitely.
            let bytes = try await withTimeout(60) {
                try await self.complete(lower..<fetchUpper, opening: true)
            }
            head = (0..<Int64(bytes.count), bytes)
            let from = Int(range.lowerBound)
            guard from < bytes.count else { return [] }
            return Array(bytes[from..<min(bytes.count, from + Int(upper - range.lowerBound))])
        }
        let bytes = try await complete(lower..<fetchUpper)
        return Array(bytes.prefix(Int(upper - range.lowerBound)))
    }

    /// Each part of a big read is at least this size. The pieces a film starts with are only a few megabytes, and those are
    /// the ones the viewer waits for.
    static let parallelChunk: Int64 = 1024 * 1024
    private let parallelism = 4
    private var parallelRefused = false

    /// Reads going on at once, however many pieces of the film are wanted: more, and some servers start to refuse.
    static let mostConnections = 6
    /// How many of those this server has shown it can take.
    private(set) var allowed = HTTPByteSource.mostConnections
    private var connections = 0
    private var queue: [(id: UUID, offset: Int64, turn: CheckedContinuation<Void, Error>)] = []

    /// Waits for a free connection. The earliest part of the film goes first: it is the one the player is stopped at, and
    /// what is read ahead of it used to take an equal share of a slow link.
    private func takeConnection(for offset: Int64) async throws {
        try Task.checkCancellation()
        if connections < allowed {
            connections += 1
            return
        }
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (turn: CheckedContinuation<Void, Error>) in
                // Cancelled before it could join the queue, where nothing would look for it again.
                guard !Task.isCancelled else {
                    turn.resume(throwing: CancellationError())
                    return
                }
                queue.append((id: id, offset: offset, turn: turn))
            }
        } onCancel: {
            Task { await self.leaveQueue(id) }
        }
    }

    private func leaveQueue(_ id: UUID) {
        guard let place = queue.firstIndex(where: { $0.id == id }) else { return }
        queue.remove(at: place).turn.resume(throwing: CancellationError())
    }

    private func giveConnectionBack() {
        guard connections <= allowed, let next = queue.indices.min(by: { queue[$0].offset < queue[$1].offset }) else {
            connections -= 1
            return
        }
        // Handed straight on, so the count stays as it is.
        queue.remove(at: next).turn.resume()
    }

    private func part(_ range: Range<Int64>) async throws -> [UInt8] {
        try await takeConnection(for: range.lowerBound)
        defer { giveConnectionBack() }
        return try await complete(range, parallel: true)
    }

    private func parallelFetch(_ range: Range<Int64>) async throws -> [UInt8] {
        let total = range.upperBound - range.lowerBound
        // No more parts than there are connections for. A part that has to wait for one begins again with the second or so a
        // distant server takes to answer anything, where a longer part would have been done.
        let ways = Int64(min(parallelism, max(2, allowed - connections - queue.count)))
        let size = max(Self.parallelChunk, (total + ways - 1) / ways)
        let parts = stride(from: range.lowerBound, to: range.upperBound, by: Int(size)).map { $0..<min($0 + size, range.upperBound) }
        let pieces = try await withThrowingTaskGroup(of: (Int, [UInt8]).self) { group in
            for (index, part) in parts.enumerated() {
                group.addTask { (index, try await self.part(part)) }
            }
            var out = [[UInt8]](repeating: [], count: parts.count)
            for try await (index, bytes) in group { out[index] = bytes }
            return out
        }
        return pieces.flatMap { $0 }
    }

    /// One range, re-requesting the remainder from servers that cap a response's size.
    private func complete(_ range: Range<Int64>, parallel: Bool = false, opening: Bool = false) async throws -> [UInt8] {
        var bytes: [UInt8] = []
        var next = range.lowerBound
        while next < min(range.upperBound, knownLength ?? range.upperBound) {
            let more = try await fetch(next..<range.upperBound, parallel: parallel, opening: opening)
            if more.isEmpty {
                guard knownLength.map({ next >= $0 }) ?? true else {
                    throw MatroskaError.unsupported("the server ended a byte range early")
                }
                break
            }
            bytes += more
            next += Int64(more.count)
        }
        return bytes
    }

    private func request(for range: Range<Int64>, to destination: URL, timeout: TimeInterval) -> URLRequest {
        var request = URLRequest(url: destination)
        // FoundationNetworking needs an explicit override of the session timeout.
        request.timeoutInterval = timeout
        // CDNs in front of debrid resolvers reject requests without a real client name (Cloudflare 1010).
        request.setValue("Marquee/1.0 (AppleCoreMedia compatible)", forHTTPHeaderField: "User-Agent")
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        request.setValue("bytes=\(range.lowerBound)-\(range.upperBound - 1)", forHTTPHeaderField: "Range")
        return request
    }

    private func fetch(_ range: Range<Int64>, parallel: Bool, opening: Bool) async throws -> [UInt8] {
        // Keep custom origin headers on the resolver request. Let URLSession handle credentials
        // across redirects instead of replaying those headers directly to a different host.
        let destination = headers.isEmpty ? (resolvedURL ?? url) : url
        var request = request(for: range, to: destination, timeout: opening ? openingTimeout : knownLength == nil ? 30 : patience)
        let width = allowed
        var attempt = 0
        while true {
            var answeredBy = request.url
            do {
                try Task.checkCancellation()
                let asked = ContinuousClock.now
                PlaybackStartup.note("asking at \(range.lowerBound / 1_048_576)MB for \(range.count / 1024)KB")
                let (data, response) = try await transport.send(request)
                PlaybackStartup.note(read: range, bytes: data.count, status: response.statusCode, since: asked)
                answeredBy = response.url ?? request.url
                switch response.statusCode {
                case 206:
                    let header = response.value(forHTTPHeaderField: "Content-Range")
                    let count = Int64(data.count)
                    guard count > 0, count <= range.upperBound - range.lowerBound,
                          let header, let slash = header.firstIndex(of: "/"),
                          header[..<slash].lowercased() == "bytes \(range.lowerBound)-\(range.lowerBound + count - 1)" else {
                        throw MatroskaError.unsupported("the server returned a different byte range")
                    }
                    if let total = Self.total(from: header) {
                        guard total >= range.lowerBound + count, knownLength == nil || knownLength == total else {
                            throw MatroskaError.unsupported("the file size changed during playback")
                        }
                        knownLength = total
                    }
                    if resolvedURL == nil, let final = response.url, final != url { resolvedURL = final }
                    return [UInt8](data)
                case 200:
                    // The server ignored Range and sent the whole file. That only works for a small file
                    // read from the start; anything bigger can't be seeked.
                    guard range.lowerBound == 0, Int64(data.count) <= max(Int64(range.count), headSize) else {
                        throw MatroskaError.unsupported("this server doesn't support seeking (no range requests)")
                    }
                    knownLength = Int64(data.count)
                    return [UInt8](data.prefix(Int(range.count)))
                case 416:
                    return []
                default:
                    throw FlowError.http(status: response.statusCode, body: nil)
                }
            } catch let error as MatroskaError {
                throw error
            } catch {
                try Task.checkCancellation()
                if opening, case FlowError.timedOut = error { throw error }
                if case let FlowError.http(status, _) = error {
                    if parallel && status == 429 { throw error }
                    // URLSession can follow a redirect inside the original request.
                    // A CDN refusal may clear when the resolver picks another destination.
                    if answeredBy == url && [400, 401, 403, 404, 405, 410, 451].contains(status) { throw error }
                }
                // Fewer at a time from here on. Those that were sent together and fail together count once.
                if parallel, allowed == width { allowed = max(2, width / 2) }
                attempt += 1
                PlaybackStartup.note("asking again at \(range.lowerBound / 1_048_576)MB, attempt \(attempt), after \((error as? URLError).map { "URL error \($0.code.rawValue)" } ?? "\(error)".prefix(40).description)")
                // A resolved link can expire; start again from the original.
                if request.url != url {
                    if resolvedURL == request.url { resolvedURL = nil }
                    request.url = url
                }
                // About four seconds of patience in all: enough to ride out a Wi-Fi handover.
                if attempt >= 4 { throw error }
                try await Task.sleep(nanoseconds: 500_000_000 << UInt64(attempt - 1))
            }
        }
    }

    /// "bytes 0-1023/146515" → 146515
    static func total(from contentRange: String?) -> Int64? {
        guard let contentRange, let slash = contentRange.lastIndex(of: "/") else { return nil }
        return Int64(contentRange[contentRange.index(after: slash)...])
    }
}
