import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// One answer, handed over as it arrives rather than when all of it has.
public struct MovieStream: Sendable {
    public enum Event: Sendable { case response(HTTPURLResponse), data(Data) }
    let events: AsyncThrowingStream<Event, Error>
    let pause: @Sendable () -> Void
    let carryOn: @Sendable () -> Void
    let close: @Sendable () -> Void
}

/// A transport that can hand over an answer while it is still coming in.
public protocol MovieStreaming: Sendable {
    func stream(_ request: URLRequest) throws -> MovieStream
}

/// Inspect the response before accepting a body. A server that ignores Range can
/// otherwise send a whole film to a two-byte link check or a small container probe.
public struct MovieRangeTransport: HTTPTransport, MovieStreaming {
    private final class Connection: Sendable {
        let receiver: MovieRangeReceiver
        let session: URLSession

        init(_ configuration: URLSessionConfiguration) {
            receiver = MovieRangeReceiver()
            session = URLSession(configuration: configuration, delegate: receiver, delegateQueue: nil)
        }

        deinit { session.invalidateAndCancel() }
    }

    /// A session of its own for each: over HTTP/2, which most CDNs and proxies speak, one session puts every request on a
    /// single connection, so four ranges asked for at once came no faster than one wherever each connection is held back.
    private static let lanes = (0..<HTTPByteSource.mostConnections).map { _ in Connection(.default) }
    private static let traffic = Traffic()
    /// Only for tests; otherwise each request goes by the quietest lane.
    private let connection: Connection?
    private let matroska: Bool
    private let startup: PlaybackStartup?

    public init(matroska: Bool = false, startup: PlaybackStartup? = nil) {
        self.startup = startup
        self.matroska = matroska
        connection = nil
    }

    init(matroska: Bool, configuration: URLSessionConfiguration) {
        self.matroska = matroska
        startup = nil
        connection = Connection(configuration)
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard request.httpMethod == "GET", let range = request.value(forHTTPHeaderField: "Range"),
              let bytes = Self.byteRange(range, length: Int.max) else { throw URLError(.badURL) }
        if WriteGuard.isOn, WriteGuard.refuses(request) { throw FlowError.http(status: 403, body: nil) }
        var request = request
        // HTTPByteSource completes short responses from the next byte, including
        // unusually long segments. Never accept an unbounded response in one task.
        let limit = min(bytes.count, 16 * 1024 * 1024)
        if limit < bytes.count {
            request.setValue("bytes=\(bytes.lowerBound)-\(bytes.lowerBound + limit - 1)", forHTTPHeaderField: "Range")
        }
        let isProbe = !matroska && bytes.lowerBound == 0 && bytes.count == 64 * 1024
        if isProbe { request.timeoutInterval = 5 }
        // A small read stays on the first, which is open already; a new connection would cost it more than it gained.
        let host = request.url?.host ?? ""
        let lane = connection == nil && limit >= HTTPByteSource.parallelChunk ? Self.traffic.join(host, lanes: Self.lanes.count) : nil
        defer { if let lane { Self.traffic.leave(host, lane: lane) } }
        let connection = self.connection ?? Self.lanes[lane ?? 0]
        do {
            return try await connection.receiver.read(connection.session.dataTask(with: request), limit: limit,
                                                      isProbe: isProbe, allowsWholeFile: matroska && bytes.lowerBound == 0, startup: startup)
        } catch let error as URLError {
            throw FlowError.from(error)
        }
    }

    public func stream(_ request: URLRequest) throws -> MovieStream {
        if WriteGuard.isOn, WriteGuard.refuses(request) { throw FlowError.http(status: 403, body: nil) }
        let host = request.url?.host ?? ""
        let lane = connection == nil ? Self.traffic.join(host, lanes: Self.lanes.count) : nil
        let connection = self.connection ?? Self.lanes[lane ?? 0]
        let task = connection.session.dataTask(with: request)
        let events = connection.receiver.stream(task, startup: startup) {
            if let lane { Self.traffic.leave(host, lane: lane) }
        }
        return MovieStream(events: events, pause: { task.suspend() }, carryOn: { task.resume() }, close: { task.cancel() })
    }

    /// "bytes=100-199", "bytes=100-" or "bytes=-500" within a body of `length` bytes.
    public static func byteRange(_ header: String, length: Int) -> Range<Int>? {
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

/// How many big reads each lane is carrying, for each server.
final class Traffic: @unchecked Sendable {
    private let lock = NSLock()
    private var busy: [String: [Int]] = [:]

    /// The quietest lane, and the first of those, so a film read one piece at a time keeps to one open connection.
    func join(_ host: String, lanes: Int) -> Int {
        lock.withLock {
            var counts = busy[host] ?? [Int](repeating: 0, count: lanes)
            let lane = counts.indices.min { counts[$0] < counts[$1] } ?? 0
            counts[lane] += 1
            busy[host] = counts
            return lane
        }
    }

    func leave(_ host: String, lane: Int) {
        lock.withLock {
            busy[host]?[lane] -= 1
            if busy[host]?.allSatisfy({ $0 == 0 }) == true { busy[host] = nil }
        }
    }
}

/// Accumulates bounded ranges in the chunks delivered by URLSession.
private final class MovieRangeReceiver: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private struct Read {
        let continuation: CheckedContinuation<(Data, HTTPURLResponse), Error>
        let limit: Int
        let isProbe: Bool
        let allowsWholeFile: Bool
        let startup: PlaybackStartup?
        var body = Data()
    }

    private let lock = NSLock()
    private var reads: [Int: Read] = [:]
    private struct Streamed {
        let events: AsyncThrowingStream<MovieStream.Event, Error>.Continuation
        var startup: PlaybackStartup?
        let ended: @Sendable () -> Void
    }
    private var streams: [Int: Streamed] = [:]

    func stream(_ task: URLSessionDataTask, startup: PlaybackStartup?, ended: @escaping @Sendable () -> Void) -> AsyncThrowingStream<MovieStream.Event, Error> {
        AsyncThrowingStream { continuation in
            lock.withLock { streams[task.taskIdentifier] = Streamed(events: continuation, startup: startup, ended: ended) }
            continuation.onTermination = { _ in task.cancel() }
            task.resume()
        }
    }

    func read(_ task: URLSessionDataTask, limit: Int, isProbe: Bool, allowsWholeFile: Bool, startup: PlaybackStartup?) async throws -> (Data, HTTPURLResponse) {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.withLock {
                    guard !Task.isCancelled else {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    reads[task.taskIdentifier] = Read(continuation: continuation, limit: limit, isProbe: isProbe, allowsWholeFile: allowsWholeFile, startup: startup)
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
        if let streamed = lock.withLock({ streams[id] }) {
            // Only a part of the file is any use: an answer of another kind is for the ordinary request to make sense of.
            guard let http = response as? HTTPURLResponse, http.statusCode == 206 else {
                streamed.events.finish(throwing: URLError(.badServerResponse))
                completionHandler(.cancel)
                return
            }
            streamed.events.yield(.response(http))
            completionHandler(.allow)
            return
        }
        let disposition: URLSession.ResponseDisposition = lock.withLock {
            guard let read = reads[id] else { return .cancel }
            let result: Result<(Data, HTTPURLResponse), Error>
            if let http = response as? HTTPURLResponse {
                if (http.statusCode == 200 && !read.allowsWholeFile) || (read.isProbe && http.statusCode != 206) {
                    result = .failure(MatroskaError.unsupported("the movie server doesn't support byte ranges"))
                } else if http.statusCode != 206 && http.statusCode != 200 {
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
        let streamed = lock.withLock {
            let found = streams[id]
            streams[id]?.startup = nil
            return found
        }
        if let streamed {
            streamed.startup?.mark(.firstMediaBytes)
            streamed.events.yield(.data(data))
            return
        }
        var firstBytes: PlaybackStartup?
        lock.withLock {
            guard let limit = reads[id]?.limit, let count = reads[id]?.body.count else { return }
            guard data.count <= limit - count else {
                let read = reads.removeValue(forKey: id)
                dataTask.cancel()
                read?.continuation.resume(throwing: MatroskaError.unsupported("the movie server exceeded the requested range"))
                return
            }
            if count == 0 && !data.isEmpty { firstBytes = reads[id]?.startup }
            reads[id]?.body.append(data)
        }
        firstBytes?.mark(.firstMediaBytes)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let streamed = lock.withLock({ streams.removeValue(forKey: task.taskIdentifier) }) {
            streamed.ended()
            streamed.events.finish(throwing: error)
            return
        }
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
