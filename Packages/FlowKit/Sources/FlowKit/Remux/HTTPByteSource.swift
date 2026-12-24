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
                headSize: Int64 = 3 * 1024 * 1024, openingTimeout: TimeInterval = 20, patience: TimeInterval = 10) {
        self.url = url
        self.headers = headers
        self.transport = transport
        self.headSize = headSize
        self.openingTimeout = openingTimeout
        self.patience = patience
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
    func readOpeningCluster(_ range: Range<Int64>) async throws -> [UInt8] {
        let bytes = try await read(range)
        let end = range.lowerBound + Int64(bytes.count)
        if let head, head.range.contains(range.lowerBound) || range.lowerBound == head.range.upperBound,
           end > head.range.upperBound {
            self.head = (0..<end, Array(head.bytes.prefix(Int(range.lowerBound))) + bytes)
        } else if !bytes.isEmpty, head?.range.contains(range.lowerBound) != true,
                  openingCluster.map({ $0.range.lowerBound == range.lowerBound && $0.range.upperBound >= end }) != true {
            openingCluster = (range.lowerBound..<end, bytes)
        }
        return bytes
    }

    /// Keep one bounded stretch around the saved place, separate from the track/codec probe at the start. A range that
    /// carries on from what is already held makes that stretch longer.
    func warmResume(_ range: Range<Int64>) async throws {
        let bytes = try await read(range)
        try Task.checkCancellation()
        if let held = resumeCluster, held.range.upperBound == range.lowerBound {
            resumeCluster = (held.range.lowerBound..<(held.range.upperBound + Int64(bytes.count)), held.bytes + bytes)
            return
        }
        resumeCluster = (range.lowerBound..<(range.lowerBound + Int64(bytes.count)), bytes)
    }

    public func read(_ range: Range<Int64>) async throws -> [UInt8] {
        guard !range.isEmpty else { return [] }
        if let length = knownLength, range.lowerBound >= length { return [] }
        let upper = knownLength.map { min(range.upperBound, $0) } ?? range.upperBound
        // Header parsing makes many small reads near the start; serve them from the first chunk.
        let opening = head?.range.contains(range.lowerBound) == true ? head : openingCluster
        if let cached = resumeCluster?.range.contains(range.lowerBound) == true ? resumeCluster : opening,
           cached.range.contains(range.lowerBound) {
            let from = Int(range.lowerBound - cached.range.lowerBound)
            let cachedEnd = min(upper, cached.range.upperBound)
            let prefix = cached.bytes[from..<Int(cachedEnd - cached.range.lowerBound)]
            if cachedEnd == upper { return Array(prefix) }
            // A large opening segment often overlaps the header probe. Fetch only the missing tail.
            return Array(prefix) + (try await read(cachedEnd..<upper))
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
        let size = max(Self.parallelChunk, (total + Int64(parallelism) - 1) / Int64(parallelism))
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

    private func fetch(_ range: Range<Int64>, parallel: Bool, opening: Bool) async throws -> [UInt8] {
        // Keep custom origin headers on the resolver request. Let URLSession handle credentials
        // across redirects instead of replaying those headers directly to a different host.
        let destination = headers.isEmpty ? (resolvedURL ?? url) : url
        var request = URLRequest(url: destination)
        // FoundationNetworking needs an explicit override of the session timeout.
        request.timeoutInterval = opening ? openingTimeout : knownLength == nil ? 30 : patience
        let width = allowed
        // CDNs in front of debrid resolvers reject requests without a real client name (Cloudflare 1010).
        request.setValue("Marquee/1.0 (AppleCoreMedia compatible)", forHTTPHeaderField: "User-Agent")
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        request.setValue("bytes=\(range.lowerBound)-\(range.upperBound - 1)", forHTTPHeaderField: "Range")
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
