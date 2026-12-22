import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Counts how each service answers, passing every request through unchanged. A service is named only when it is one everybody's
/// app talks to; anything the viewer set up themselves is just "own".
public final class NetworkTally: @unchecked Sendable {
    public static let slow = 3.0
    static let known = ["api.themoviedb.org": "tmdb", "api4.thetvdb.com": "tvdb", "api.trakt.tv": "trakt", "api.simkl.com": "simkl", "api.mdblist.com": "mdblist",
                        "mdblist.com": "mdblist", "www.thesportsdb.com": "sportsdb", "api.opensubtitles.com": "opensubtitles", "api.introdb.app": "introdb"]

    private struct Count { var requests = 0, failed = 0, slow = 0; var total = 0.0, worst = 0.0; var error: String? }
    private let lock = NSLock()
    private var counts: [String: Count] = [:]
    private var on = false

    public init() {}

    public var isOn: Bool {
        get { lock.withLock { on } }
        set { lock.withLock { on = newValue; if !newValue { counts = [:] } } }
    }

    func note(host: String?, seconds: Double, error: String?) {
        let service = Self.known[host?.lowercased() ?? ""] ?? "own"
        lock.withLock {
            guard on else { return }
            var count = counts[service] ?? Count()
            count.requests += 1
            count.total += seconds
            count.worst = max(count.worst, seconds)
            if seconds >= Self.slow { count.slow += 1 }
            if let error { count.failed += 1; count.error = error }
            counts[service] = count
        }
    }

    /// One event per service since the last time.
    public func take() -> [DiagnosticEvent] {
        let taken = lock.withLock { () -> [String: Count] in defer { counts = [:] }; return counts }
        return taken.sorted { $0.key < $1.key }.map { service, count in
            DiagnosticEvent("net", numbers: ["requests": Double(count.requests), "failed": Double(count.failed), "slow": Double(count.slow),
                                             "average_ms": count.total / Double(count.requests) * 1000, "worst_ms": count.worst * 1000],
                            codes: ["service": service].merging(count.error.map { ["error": $0] } ?? [:]) { a, _ in a })
        }
    }
}

public struct MeasuredTransport: HTTPTransport {
    let inner: HTTPTransport
    let tally: NetworkTally

    public init(_ inner: HTTPTransport, tally: NetworkTally) {
        self.inner = inner
        self.tally = tally
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard tally.isOn else { return try await inner.send(request) }
        let start = ContinuousClock.now
        func seconds() -> Double { let d = (ContinuousClock.now - start).components; return Double(d.seconds) + Double(d.attoseconds) / 1e18 }
        do {
            let answer = try await inner.send(request)
            tally.note(host: request.url?.host, seconds: seconds(), error: answer.1.statusCode >= 500 || answer.1.statusCode == 429 ? "http.\(answer.1.statusCode)" : nil)
            return answer
        } catch {
            let code = DiagnosticEvent.code(of: error)
            // Leaving a screen cancels what it was loading: that says nothing about the service.
            if code != "flow.cancelled", !(error is CancellationError) { tally.note(host: request.url?.host, seconds: seconds(), error: code) }
            throw error
        }
    }
}
