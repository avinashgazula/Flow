import Foundation
import FlowKit
#if canImport(Darwin)
import Darwin
#endif

/// A tiny HTTP server on 127.0.0.1 that hands AVPlayer remuxed HLS or buffered movie byte ranges.
/// Each playback registers under an unguessable token; nothing is reachable from other devices.
///
/// Plain BSD sockets rather than Network.framework: on iOS and tvOS, AVPlayer fetches HLS from a
/// system media process, and those connections are dropped by an NWListener restricted to loopback.
final class LocalHLSServer: @unchecked Sendable {
    static let shared = LocalHLSServer()

    private let lock = NSLock()
    private struct Listener {
        var fd: Int32 = -1
        var port: UInt16?
        /// The last port used: after iOS reclaims the socket of a suspended app, listening resumes
        /// there, so a paused player's playlist URLs keep working.
        var lastPort: UInt16 = 0
    }
    /// Scrubbing thumbnails have a port of their own. AVPlayer opens only a few connections to one address, and the
    /// hundreds of thumbnails it asks for at the start left the film's own segments waiting for a turn.
    private enum Channel: Int { case media, thumbnails }
    private var listeners = [Listener(), Listener()]
    private var routes: [String: MatroskaRemuxer] = [:]
    #if os(tvOS)
    private struct MovieRoute: Sendable {
        let source: BufferedMovieSource
        let rangeRejected: @Sendable () -> Void
    }
    private var movies: [String: MovieRoute] = [:]
    #endif
    private let acceptQueue = DispatchQueue(label: "app.flow.hls.accept", attributes: .concurrent)
    private let workQueue = DispatchQueue(label: "app.flow.hls.work", attributes: .concurrent)

    #if DEBUG
    /// The last requests AVPlayer made and how long each took, for the player check to print when a start stalls.
    private let debugLock = NSLock()
    private var debugEntries: [String] = []
    private let debugOrigin = Date()
    func debugNote(_ text: String) {
        debugLock.withLock {
            debugEntries.append(String(format: "%7.2f s  ", Date().timeIntervalSince(debugOrigin)) + text)
            if debugEntries.count > 80 { debugEntries.removeFirst(debugEntries.count - 80) }
        }
    }
    func debugSnapshot() -> [String] { debugLock.withLock { debugEntries } }

    /// The player check's stand-in for a media server that signs requests in by a key in the address, as Jellyfin does:
    /// a route registered here answers only requests carrying `ApiKey=<key>`, and its playlists name every URI with it.
    private var requiredKeys: [String: String] = [:]
    private(set) var keyedRequests = (accepted: 0, refused: 0)

    func requireKey(_ key: String, for token: String) {
        lock.withLock {
            requiredKeys[token] = key
            keyedRequests = (0, 0)
        }
    }

    /// Whether `query` carries the key `route` needs; true for routes without one.
    private func admits(route: String, query: String) -> Bool {
        lock.withLock {
            guard let key = requiredKeys[route] else { return true }
            let items = URLComponents(string: "?" + query)?.queryItems ?? []
            let ok = items.contains { $0.name == "ApiKey" && $0.value == key }
            if ok { keyedRequests.accepted += 1 } else { keyedRequests.refused += 1 }
            return ok
        }
    }

    /// A playlist whose URIs carry the route's key, as a server that signs in by address writes them.
    private func keyed(_ playlist: String, route: String) -> String {
        guard let key = lock.withLock({ requiredKeys[route] }) else { return playlist }
        func sign(_ uri: String) -> String { uri + (uri.contains("?") ? "&" : "?") + "ApiKey=" + key }
        return playlist.components(separatedBy: "\n").map { line in
            if line.isEmpty { return line }
            if !line.hasPrefix("#") { return sign(line) }
            guard let start = line.range(of: "URI=\""), let end = line[start.upperBound...].firstIndex(of: "\"") else { return line }
            return line.replacingCharacters(in: start.upperBound..<end, with: sign(String(line[start.upperBound..<end])))
        }.joined(separator: "\n")
    }
    #endif

    enum ServerError: LocalizedError {
        case couldNotStart(String)
        var errorDescription: String? {
            switch self {
            case .couldNotStart(let reason): return "Marquee couldn't start its playback server (\(reason))."
            }
        }
    }

    /// Serves `remuxer` and returns the master playlist URL plus a token for `unregister`.
    enum Playlist: String {
        case master = "master.m3u8"
        case muxed = "muxed.m3u8"
        case muxedMaster = "muxed-master.m3u8"
    }

    func register(_ remuxer: MatroskaRemuxer, playlist: Playlist = .master) throws -> (url: URL, token: String) {
        let port = try start(.media)
        let token = UUID().uuidString.lowercased()
        lock.withLock { routes[token] = remuxer }
        return (URL(string: "http://127.0.0.1:\(port)/\(token)/\(playlist.rawValue)")!, token)
    }

    func unregister(_ token: String) {
        lock.withLock {
            routes[token] = nil
            #if os(tvOS)
            if let movie = movies.removeValue(forKey: token) { Task { await movie.source.close() } }
            #endif
            #if DEBUG
            requiredKeys[token] = nil
            #endif
        }
    }

    #if os(tvOS)
    func register(_ movie: BufferedMovieSource, rangeRejected: @escaping @Sendable (String) -> Void) throws -> (url: URL, token: String) {
        let port = try start(.media)
        let token = UUID().uuidString.lowercased()
        lock.withLock { movies[token] = MovieRoute(source: movie, rangeRejected: { rangeRejected(token) }) }
        return (URL(string: "http://127.0.0.1:\(port)/\(token)/\(movie.filename)")!, token)
    }
    #endif

    // MARK: Listening

    private func start(_ channel: Channel) throws -> UInt16 {
        try lock.withLock {
            let lastPort = listeners[channel.rawValue].lastPort
            if let port = listeners[channel.rawValue].port { return port }
            let fd = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
            guard fd >= 0 else { throw ServerError.couldNotStart("socket \(errno)") }
            var on: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))

            func bind(_ port: UInt16) -> Bool {
                var address = sockaddr_in()
                address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                address.sin_family = sa_family_t(AF_INET)
                address.sin_port = port.bigEndian
                address.sin_addr.s_addr = inet_addr("127.0.0.1")
                return withUnsafePointer(to: &address) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
                } == 0
            }
            let bound = (lastPort != 0 && bind(lastPort)) || bind(0)
            guard bound, listen(fd, 32) == 0 else {
                let error = errno
                close(fd)
                throw ServerError.couldNotStart("bind \(error)")
            }
            var actual = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            _ = withUnsafeMutablePointer(to: &actual) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
            }
            let chosen = UInt16(bigEndian: actual.sin_port)
            listeners[channel.rawValue] = Listener(fd: fd, port: chosen, lastPort: chosen)
            acceptQueue.async { [weak self] in self?.acceptLoop(fd, channel) }
            return chosen
        }
    }

    private func acceptLoop(_ fd: Int32, _ channel: Channel) {
        while true {
            let client = accept(fd, nil, nil)
            if client < 0 {
                let error = errno
                if error == EINTR || error == ECONNABORTED { continue }
                if error == EMFILE || error == ENFILE || error == EAGAIN { usleep(50_000); continue }
                // The socket is gone (iOS reclaims them from suspended apps). Listen again on the
                // same port while anything is still registered.
                let active = lock.withLock { () -> Bool in
                    if listeners[channel.rawValue].fd == fd { listeners[channel.rawValue].fd = -1; listeners[channel.rawValue].port = nil }
                    #if os(tvOS)
                    return !routes.isEmpty || !movies.isEmpty
                    #else
                    return !routes.isEmpty
                    #endif
                }
                close(fd)
                if active { _ = try? start(channel) }
                return
            }
            var on: Int32 = 1
            setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            var timeout = timeval(tv_sec: 60, tv_usec: 0)
            setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
            workQueue.async { [weak self] in self?.serve(client) }
        }
    }

    // MARK: Requests

    /// HTTP/1.1 keep-alive: AVPlayer reuses one connection for many segment fetches.
    private func serve(_ fd: Int32) {
        defer { close(fd) }
        var pending = [UInt8]()
        var chunk = [UInt8](repeating: 0, count: 16 * 1024)
        while true {
            // Read until the end of the request headers.
            var headerEnd: Int?
            while headerEnd == nil {
                if let end = Self.find(pending, [13, 10, 13, 10]) { headerEnd = end; break }
                let n = recv(fd, &chunk, chunk.count, 0)
                if n <= 0 { return }
                pending += chunk[0..<n]
                if pending.count > 64 * 1024 { return }
            }
            let head = String(decoding: pending[0..<headerEnd!], as: UTF8.self)
            pending.removeFirst(headerEnd! + 4)
            let keepAlive = respond(to: head, on: fd)
            if !keepAlive { return }
        }
    }

    /// Answers one request; returns whether the connection stays open.
    private func respond(to head: String, on fd: Int32) -> Bool {
        let lines = head.components(separatedBy: "\r\n")
        let parts = lines.first?.split(separator: " ") ?? []
        guard parts.count >= 2 else { return send(fd, status: 400, keepAlive: false) }
        let method = String(parts[0])
        let pieces = String(parts[1]).components(separatedBy: "?")
        var target = pieces[0]
        let query = pieces.dropFirst().joined(separator: "?")
        if let scheme = target.range(of: "://"), let slash = target[scheme.upperBound...].firstIndex(of: "/") {
            target = String(target[slash...]) // absolute-form request target
        }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let keepAlive = headers["connection"]?.lowercased() != "close"
        let pathParts = target.split(separator: "/", maxSplits: 1).map(String.init)
        #if os(tvOS)
        if pathParts.count == 2, let movie = lock.withLock({ movies[pathParts[0]] }), pathParts[1] == movie.source.filename {
            guard method == "GET" || method == "HEAD" else { return send(fd, status: 400, keepAlive: false) }
            return sendMovie(movie, range: headers["range"], headOnly: method == "HEAD", on: fd, keepAlive: keepAlive)
        }
        #endif
        guard pathParts.count == 2, let remuxer = lock.withLock({ routes[pathParts[0]] }) else {
            return send(fd, status: 404, keepAlive: keepAlive)
        }
        #if DEBUG
        guard admits(route: pathParts[0], query: query) else { return send(fd, status: 401, keepAlive: keepAlive) }
        #else
        _ = query
        #endif

        // The remuxer is async; this worker thread waits for it.
        let started = Date()
        #if DEBUG
        debugNote("-> \(method) \(pathParts[1])")
        #endif
        let semaphore = DispatchSemaphore(value: 0)
        let box = ResponseBox()
        let work = Task.detached {
            do { box.response = try await remuxer.respond(to: pathParts[1]) } catch { box.failed = true }
            semaphore.signal()
        }
        while semaphore.wait(timeout: .now() + .milliseconds(200)) == .timedOut {
            // The player closes the connection when it no longer wants the segment, as after a skip.
            guard Self.hasHungUp(fd) else { continue }
            work.cancel()
            return false
        }
        #if DEBUG
        debugNote("<- \(pathParts[1]) \(box.response == nil ? (box.failed ? "failed" : "none") : "ok") after \(Int(Date().timeIntervalSince(started) * 1000)) ms")
        #endif

        guard let response = box.response else {
            let line = "hls \(method) \(pathParts[1]) -> \(box.failed ? 502 : 404)"
            Task { @MainActor in ScreenshotTour.log(line) }
            return send(fd, status: box.failed ? 502 : 404, keepAlive: keepAlive && !box.failed)
        }
        let body: [UInt8]
        let type: String
        switch response {
        case .playlist(let playlist):
            let text = withThumbnailAddress(playlist, route: pathParts[0])
            #if DEBUG
            body = Array(keyed(text, route: pathParts[0]).utf8)
            #else
            body = Array(text.utf8)
            #endif
            type = "application/vnd.apple.mpegurl"
        case .text(let text): body = Array(text.utf8); type = "text/vtt; charset=utf-8"
        case .media(let bytes): body = bytes; type = "video/mp4"
        }
        // Media segments only: the tour log shows what the player asked for and how long building it took.
        if case .media = response {
            let line = "hls \(method) \(pathParts[1]) -> \(body.count) bytes in \(Int(Date().timeIntervalSince(started) * 1000)) ms"
            Task { @MainActor in ScreenshotTour.log(line) }
        }
        return send(fd, status: 200, type: type, body: body, range: headers["range"], headOnly: method == "HEAD", keepAlive: keepAlive)
    }

    /// The thumbnails' playlist by its full address, on their own port. Its entries are relative, so they follow it there.
    private func withThumbnailAddress(_ playlist: String, route: String) -> String {
        guard playlist.contains("URI=\"iframes.m3u8\""), let port = try? start(.thumbnails) else { return playlist }
        return playlist.replacingOccurrences(of: "URI=\"iframes.m3u8\"", with: "URI=\"http://127.0.0.1:\(port)/\(route)/iframes.m3u8\"")
    }

    private static func hasHungUp(_ fd: Int32) -> Bool {
        var byte: UInt8 = 0
        let count = recv(fd, &byte, 1, MSG_PEEK | MSG_DONTWAIT)
        return count == 0 || (count < 0 && errno == ECONNRESET)
    }

    private final class ResponseBox: @unchecked Sendable {
        var response: MatroskaRemuxer.Response?
        var failed = false
    }

    #if os(tvOS)
    private func sendMovie(_ route: MovieRoute, range: String?, headOnly: Bool, on fd: Int32, keepAlive: Bool) -> Bool {
        let movie = route.source
        let span: Range<Int>
        if let range {
            guard let parsed = Self.byteRange(range, length: movie.length) else {
                let invalid = "HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */\(movie.length)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                _ = writeAll(fd, Array(invalid.utf8)[...])
                return false
            }
            span = parsed
        } else {
            span = 0..<movie.length
        }
        let status = range == nil ? "200 OK" : "206 Partial Content"
        let contentRange = range == nil ? "" : "Content-Range: bytes \(span.lowerBound)-\(span.upperBound - 1)/\(movie.length)\r\n"
        let head = "HTTP/1.1 \(status)\r\nContent-Type: \(movie.contentType)\r\nContent-Length: \(span.count)\r\nAccept-Ranges: bytes\r\n"
            + contentRange + "Connection: \(keepAlive ? "keep-alive" : "close")\r\n\r\n"
        guard writeAll(fd, Array(head.utf8)[...]) else { return false }
        if headOnly { return keepAlive }

        var timeout = timeval(tv_sec: 15, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        let box = MovieBlockBox()
        let ready = DispatchSemaphore(value: 0)
        var offset = span.lowerBound
        while offset < span.upperBound {
            let start = offset
            let end = span.upperBound
            Task.detached {
                defer { ready.signal() }
                do {
                    box.bytes = try await movie.bytes(from: start, before: end)
                } catch MatroskaError.unsupported {
                    box.bytes = nil
                    route.rangeRejected()
                } catch {
                    box.bytes = nil
                }
            }
            guard ready.wait(timeout: .now() + 20) == .success else { return false }
            guard let bytes = box.bytes, !bytes.isEmpty, writeAll(fd, bytes) else { return false }
            offset += bytes.count
        }
        return keepAlive
    }

    private final class MovieBlockBox: @unchecked Sendable {
        var bytes: ArraySlice<UInt8>?
    }
    #endif

    private func send(_ fd: Int32, status: Int, type: String = "text/plain", body: [UInt8] = [], range: String? = nil,
                      headOnly: Bool = false, keepAlive: Bool) -> Bool {
        var status = status
        var payload = body[...]
        var extra = ""
        if status == 200, let range, let slice = Self.byteRange(range, length: body.count) {
            status = 206
            payload = body[slice]
            extra = "Content-Range: bytes \(slice.lowerBound)-\(slice.upperBound - 1)/\(body.count)\r\n"
        }
        let reason = [200: "OK", 206: "Partial Content", 400: "Bad Request", 401: "Unauthorized", 404: "Not Found", 502: "Bad Gateway"][status] ?? "Error"
        let head = "HTTP/1.1 \(status) \(reason)\r\nContent-Type: \(type)\r\nContent-Length: \(payload.count)\r\n"
            + "Accept-Ranges: bytes\r\nCache-Control: no-cache\r\n" + extra
            + "Connection: \(keepAlive ? "keep-alive" : "close")\r\n\r\n"
        guard writeAll(fd, Array(head.utf8)[...]) else { return false }
        if !headOnly, !payload.isEmpty, !writeAll(fd, payload) { return false }
        return keepAlive
    }

    private func writeAll(_ fd: Int32, _ bytes: ArraySlice<UInt8>) -> Bool {
        var offset = bytes.startIndex
        while offset < bytes.endIndex {
            let written = bytes[offset...].withUnsafeBytes { Darwin.send(fd, $0.baseAddress, $0.count, 0) }
            if written <= 0 {
                if written < 0, errno == EINTR { continue }
                return false
            }
            offset += written
        }
        return true
    }

    private static func find(_ haystack: [UInt8], _ needle: [UInt8]) -> Int? {
        guard haystack.count >= needle.count else { return nil }
        for i in 0...(haystack.count - needle.count) where haystack[i] == needle[0] && Array(haystack[i..<(i + needle.count)]) == needle {
            return i
        }
        return nil
    }

    /// "bytes=100-199", "bytes=100-" or "bytes=-500" within a body of `length` bytes.
    static func byteRange(_ header: String, length: Int) -> Range<Int>? {
        guard header.hasPrefix("bytes="), !header.contains(",") else { return nil }
        let bounds = header.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
        guard bounds.count == 2 else { return nil }
        if bounds[0].isEmpty, let suffix = Int(bounds[1]), suffix > 0, length > 0 { return max(0, length - suffix)..<length }
        guard let lower = Int(bounds[0]), lower >= 0, lower < length else { return nil }
        let upper: Int
        if bounds[1].isEmpty {
            upper = length
        } else if let last = Int(bounds[1]), last >= lower {
            upper = min(last, length - 1) + 1
        } else {
            return nil
        }
        return lower < upper ? lower..<upper : nil
    }
}

#if os(tvOS)
/// Reads contiguous runs ahead of AVPlayer's small MP4 range requests. Offsets and encoded samples
/// stay identical to the origin, including when a Dolby Vision sample description needs repair.
actor BufferedMovieSource {
    private struct Block {
        let id = UUID()
        let task: Task<[UInt8], Error>
    }
    let length: Int
    let filename: String
    let contentType: String
    let hasDolbyVisionCorrections: Bool
    let buffersDolbyVisionBaseLayer: Bool
    private let source: HTTPByteSource
    private let corrections: [Int: UInt8]
    private let blockSize = 4 * 1024 * 1024
    private let blockLimit = 20
    private var blocks: [Int: Block] = [:]
    private var order: [Int] = []
    private var finished: Set<Int> = []
    /// Blocks the player is waiting for now, with how many requests want each.
    private var demanded: [Int: Int] = [:]
    private var lastStart: Int?
    private var closed = false

    static func open(url: URL, headers: [String: String], checksDolbyVision: Bool, checksBaseLayer: Bool,
                     startsAtBeginning: Bool) async throws -> BufferedMovieSource {
        let source = HTTPByteSource(url: url, headers: headers, transport: MovieRangeTransport(), headSize: 64 * 1024)
        guard let length = try await source.length(), let size = Int(exactly: length), size > 0 else {
            throw URLError(.badServerResponse)
        }
        let corrections = checksDolbyVision || checksBaseLayer
            ? ((try? await MP4DolbyVision.corrections(in: source, length: size)) ?? [:]) : [:]
        // The original sample entry lets AVPlayer decode the base layer on an SDR display.
        let movie = BufferedMovieSource(source: source, length: size, ext: url.pathExtension.lowercased(),
                                        corrections: checksDolbyVision ? corrections : [:],
                                        buffersDolbyVisionBaseLayer: checksBaseLayer && !corrections.isEmpty)
        if movie.hasDolbyVisionCorrections || (movie.buffersDolbyVisionBaseLayer && startsAtBeginning) { await movie.prefetchIndex() }
        return movie
    }

    private init(source: HTTPByteSource, length: Int, ext: String, corrections: [Int: UInt8], buffersDolbyVisionBaseLayer: Bool) {
        self.source = source
        self.length = length
        self.corrections = corrections
        hasDolbyVisionCorrections = !corrections.isEmpty
        self.buffersDolbyVisionBaseLayer = buffersDolbyVisionBaseLayer
        filename = "movie.\(ext)"
        contentType = ext == "mov" ? "video/quicktime" : "video/mp4"
    }

    func bytes(from offset: Int, before end: Int) async throws -> ArraySlice<UInt8> {
        guard !closed, offset >= 0, offset < end, end <= length else { throw URLError(.cancelled) }
        // AVPlayer probes the file header before fetching media. The length probe already
        // cached these bytes, so it can answer without waiting for a full media block.
        if offset < 64 * 1024 {
            var prefix = try await source.read(Int64(offset)..<Int64(min(end, 64 * 1024)))
            guard !closed else { throw URLError(.cancelled) }
            Self.apply(corrections, to: &prefix, at: offset)
            return prefix[...]
        }
        let start = (offset / blockSize) * blockSize
        // After a jump the old place's read-ahead would share the connection with the new one's, so it stops.
        if let lastStart, start < lastStart || start > lastStart + 4 * blockSize { dropReadAhead(awayFrom: start) }
        lastStart = start
        demanded[start, default: 0] += 1
        defer {
            let left = (demanded[start] ?? 1) - 1
            demanded[start] = left > 0 ? left : nil
        }
        let requested = block(at: start)
        var ahead = start
        for _ in 0..<3 where length - ahead > blockSize {
            ahead += blockSize
            _ = block(at: ahead)
        }
        do {
            let bytes = try await requested.task.value
            guard !closed else { throw URLError(.cancelled) }
            let first = offset - start
            return bytes[first..<min(bytes.count, end - start)]
        } catch {
            if blocks[start]?.id == requested.id {
                blocks[start] = nil
                order.removeAll { $0 == start }
            }
            throw error
        }
    }

    private func dropReadAhead(awayFrom start: Int) {
        for (offset, block) in blocks where !finished.contains(offset) && demanded[offset] == nil
            && !(start...(start + 3 * blockSize)).contains(offset) {
            block.task.cancel()
            blocks[offset] = nil
            order.removeAll { $0 == offset }
        }
    }

    private func finish(_ start: Int, id: UUID) {
        if blocks[start]?.id == id { finished.insert(start) }
    }

    private func block(at start: Int) -> Block {
        order.removeAll { $0 == start }
        order.append(start)
        if let block = blocks[start] { return block }
        // One a request is waiting for stays, however long ago it was asked for: dropping it would close that connection.
        if order.count > blockLimit, let oldest = order.first(where: { $0 != start && demanded[$0] == nil }) {
            order.removeAll { $0 == oldest }
            finished.remove(oldest)
            blocks.removeValue(forKey: oldest)?.task.cancel()
        }
        finished.remove(start)
        let end = start + min(blockSize, length - start)
        let task = Task { [source, corrections] in
            var bytes = try await source.read(Int64(start)..<Int64(end))
            guard bytes.count == end - start else { throw URLError(.badServerResponse) }
            Self.apply(corrections, to: &bytes, at: start)
            return bytes
        }
        let block = Block(task: task)
        blocks[start] = block
        Task { if (try? await task.value) != nil { finish(start, id: block.id) } }
        return block
    }

    private func prefetchIndex() {
        let indexBlocks = Set(corrections.keys.map { ($0 / blockSize) * blockSize })
        for offset in indexBlocks.isEmpty ? [0] : indexBlocks.sorted() { _ = block(at: offset) }
    }

    private static func apply(_ corrections: [Int: UInt8], to bytes: inout [UInt8], at start: Int) {
        for (offset, value) in corrections where offset >= start && offset - start < bytes.count {
            bytes[offset - start] = value
        }
    }

    func close() {
        closed = true
        for block in blocks.values { block.task.cancel() }
        blocks.removeAll()
        order.removeAll()
    }
}

/// Rejects a server that ignores a byte range before reading its body.
struct MovieRangeTransport: HTTPTransport {
    private static let receiver = MovieRangeReceiver()
    private static let session = URLSession(configuration: .default, delegate: receiver, delegateQueue: nil)

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard let range = request.value(forHTTPHeaderField: "Range"),
              let bytes = LocalHLSServer.byteRange(range, length: Int.max), bytes.count <= 4 * 1024 * 1024 else {
            throw URLError(.badURL)
        }
        var request = request
        let isProbe = bytes.lowerBound == 0 && bytes.count == 64 * 1024
        if isProbe { request.timeoutInterval = 5 }
        return try await Self.receiver.read(Self.session.dataTask(with: request), limit: bytes.count, isProbe: isProbe)
    }
}

/// Accumulates bounded ranges in the chunks delivered by URLSession.
private final class MovieRangeReceiver: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private struct Read {
        let continuation: CheckedContinuation<(Data, HTTPURLResponse), Error>
        let limit: Int
        let isProbe: Bool
        var body = Data()
    }

    private let lock = NSLock()
    private var reads: [Int: Read] = [:]

    func read(_ task: URLSessionDataTask, limit: Int, isProbe: Bool) async throws -> (Data, HTTPURLResponse) {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.withLock {
                    guard !Task.isCancelled else {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    reads[task.taskIdentifier] = Read(continuation: continuation, limit: limit, isProbe: isProbe)
                    task.resume()
                }
            }
        } onCancel: {
            self.lock.withLock { task.cancel() }
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let id = dataTask.taskIdentifier
        let disposition: URLSession.ResponseDisposition = lock.withLock {
            guard let read = reads[id] else { return .cancel }
            let result: Result<(Data, HTTPURLResponse), Error>
            if let http = response as? HTTPURLResponse {
                if http.statusCode == 200 || (read.isProbe && http.statusCode != 206) {
                    result = .failure(MatroskaError.unsupported("the movie server doesn't support byte ranges"))
                } else if http.statusCode != 206 {
                    result = .success((Data(), http))
                } else if http.expectedContentLength > Int64(read.limit) {
                    result = .failure(MatroskaError.unsupported("the movie server exceeded the requested range"))
                } else {
                    return .allow
                }
            } else {
                result = .failure(URLError(.badServerResponse))
            }
            reads[id] = nil
            read.continuation.resume(with: result)
            return .cancel
        }
        completionHandler(disposition)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let id = dataTask.taskIdentifier
        lock.withLock {
            guard let limit = reads[id]?.limit, let count = reads[id]?.body.count else { return }
            guard data.count <= limit - count else {
                let read = reads.removeValue(forKey: id)
                dataTask.cancel()
                read?.continuation.resume(throwing: MatroskaError.unsupported("the movie server exceeded the requested range"))
                return
            }
            reads[id]?.body.append(data)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let read = lock.withLock({ reads.removeValue(forKey: task.taskIdentifier) }) else { return }
        if let error {
            if read.isProbe, task.response == nil, (error as? URLError)?.code != .cancelled {
                read.continuation.resume(throwing: MatroskaError.unsupported("the movie server did not answer the range probe"))
            } else {
                read.continuation.resume(throwing: error)
            }
        } else if let http = task.response as? HTTPURLResponse {
            read.continuation.resume(returning: (read.body, http))
        } else {
            read.continuation.resume(throwing: URLError(.badServerResponse))
        }
    }
}
#endif
