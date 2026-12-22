import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Inspect the response before accepting a body. A server that ignores Range can
/// otherwise send a whole film to a two-byte link check or a small container probe.
public struct MovieRangeTransport: HTTPTransport {
    private final class Connection: Sendable {
        let receiver: MovieRangeReceiver
        let session: URLSession

        init(_ configuration: URLSessionConfiguration) {
            receiver = MovieRangeReceiver()
            session = URLSession(configuration: configuration, delegate: receiver, delegateQueue: nil)
        }

        deinit { session.invalidateAndCancel() }
    }

    private static let shared = Connection(.default)
    private let connection: Connection
    private let matroska: Bool
    private let startup: PlaybackStartup?

    public init(matroska: Bool = false, startup: PlaybackStartup? = nil) {
        self.startup = startup
        self.matroska = matroska
        connection = Self.shared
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
        do {
            return try await connection.receiver.read(connection.session.dataTask(with: request), limit: limit,
                                                      isProbe: isProbe, allowsWholeFile: matroska && bytes.lowerBound == 0, startup: startup)
        } catch let error as URLError {
            throw FlowError.from(error)
        }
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
