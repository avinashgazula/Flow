import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Who is waiting for a request. Work nobody is looking at yet (searching ahead for what Play would open, looking up
/// titles passing by) is background, and a server answers it only when nothing else of its own is waiting.
public enum RequestPriority: Sendable {
    case foreground, background

    /// The urgency of requests made from the current task and the tasks it starts; nil is foreground.
    @TaskLocal public static var urgency: RequestUrgency?

    /// Runs `work` with its requests in the background until `urgency` is promoted.
    public static func background<T>(_ urgency: RequestUrgency = RequestUrgency(), _ work: () throws -> T) rethrows -> T {
        try $urgency.withValue(urgency, operation: work)
    }

    public static func background<T>(_ urgency: RequestUrgency = RequestUrgency(), _ work: () async throws -> T) async rethrows -> T {
        try await $urgency.withValue(urgency, operation: work)
    }
}

/// Whether some work is still background. A search started ahead becomes foreground the moment someone waits for it,
/// including those of its requests already queued for their turn.
public final class RequestUrgency: @unchecked Sendable {
    private let lock = NSLock()
    private var promotion: (date: Date, instant: ContinuousClock.Instant)?
    private let scheduler: RequestScheduler

    public init(scheduler: RequestScheduler = .shared) { self.scheduler = scheduler }

    public var priority: RequestPriority { lock.withLock { promotion == nil ? .background : .foreground } }

    /// When someone started waiting for this work. Time limits count from here, not from when it began in the background:
    /// a search that sat behind other work mustn't give up a moment after the viewer pressed Play.
    public var promotedAt: Date? { lock.withLock { promotion?.date } }

    /// Use elapsed time for deadlines so a wall-clock change cannot shorten or prolong a search.
    func deadline(from start: ContinuousClock.Instant, limit: Duration) -> ContinuousClock.Instant {
        lock.withLock { max(start, promotion?.instant ?? start) + limit }
    }

    public func promote() {
        let changed = lock.withLock { () -> Bool in
            guard promotion == nil else { return false }
            promotion = (Date(), .now)
            return true
        }
        if changed { Task { await scheduler.reconsider() } }
    }
}

/// Decides when each request may go to its server. Every service shares one, so the rules hold across the app instead of
/// being remembered screen by screen: a server gets at most `perHost` requests at once, and background work goes one at a
/// time per server, after everything the viewer is waiting for. A media server that hands a search on to other services can
/// take four times as long to answer two at once, so a search started ahead would otherwise slow the one that was pressed.
public actor RequestScheduler {
    public static let shared = RequestScheduler()

    private struct Waiter {
        let id: UInt64
        let host: String
        let urgency: RequestUrgency?
        let resume: CheckedContinuation<RequestPriority, Error>
        var priority: RequestPriority { urgency?.priority ?? .foreground }
    }

    private let perHost: Int
    private var running: [String: (foreground: Int, background: Int)] = [:]
    private var waiting: [Waiter] = []
    private var nextID: UInt64 = 0

    public init(perHost: Int = 6) { self.perHost = max(1, perHost) }

    /// Runs `work` once its host has room for it, at the urgency of the calling task.
    public func run<T: Sendable>(host: String, urgency: RequestUrgency? = RequestPriority.urgency,
                                 _ work: @Sendable () async throws -> T) async throws -> T {
        let slot = try await admit(host: host, urgency: urgency)
        defer { finish(host: host, slot: slot) }
        return try await work()
    }

    /// How many requests are running for `host`, for tests.
    public func runningCount(_ host: String) -> (foreground: Int, background: Int) { running[host] ?? (0, 0) }

    /// Looks again at every queue, after some work became foreground.
    public func reconsider() {
        for host in Set(waiting.map(\.host)) { pump(host) }
    }

    private func admit(host: String, urgency: RequestUrgency?) async throws -> RequestPriority {
        let priority = urgency?.priority ?? .foreground
        if !waiting.contains(where: { $0.host == host }), canStart(host: host, priority: priority) {
            start(host: host, priority: priority)
            return priority
        }
        nextID &+= 1
        let id = nextID
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<RequestPriority, Error>) in
                enqueue(Waiter(id: id, host: host, urgency: urgency, resume: continuation))
            }
        } onCancel: {
            Task { await self.cancel(id) }
        }
    }

    private func enqueue(_ waiter: Waiter) {
        // Cancelled before it joined the queue: the cancel handler found nothing to remove.
        if Task.isCancelled { return waiter.resume.resume(throwing: CancellationError()) }
        waiting.append(waiter)
        pump(waiter.host)
    }

    private func canStart(host: String, priority: RequestPriority) -> Bool {
        let now = running[host] ?? (0, 0)
        guard now.foreground + now.background < perHost else { return false }
        switch priority {
        case .foreground: return true
        case .background:
            let foregroundWaiting = waiting.contains { $0.host == host && $0.priority == .foreground }
            return now.background == 0 && now.foreground == 0 && !foregroundWaiting
        }
    }

    private func start(host: String, priority: RequestPriority) {
        var now = running[host] ?? (0, 0)
        if priority == .foreground { now.foreground += 1 } else { now.background += 1 }
        running[host] = now
    }

    private func finish(host: String, slot: RequestPriority) {
        var now = running[host] ?? (0, 0)
        if slot == .foreground { now.foreground = max(0, now.foreground - 1) } else { now.background = max(0, now.background - 1) }
        running[host] = now.foreground + now.background == 0 ? nil : now
        pump(host)
    }

    /// Starts whoever can go now: foreground in the order they asked, then background.
    private func pump(_ host: String) {
        for priority in [RequestPriority.foreground, .background] {
            while let index = waiting.firstIndex(where: { $0.host == host && $0.priority == priority }),
                  canStart(host: host, priority: priority) {
                let waiter = waiting.remove(at: index)
                start(host: host, priority: priority)
                waiter.resume.resume(returning: priority)
            }
        }
    }

    private func cancel(_ id: UInt64) {
        guard let index = waiting.firstIndex(where: { $0.id == id }) else { return }
        let waiter = waiting.remove(at: index)
        waiter.resume.resume(throwing: CancellationError())
        pump(waiter.host)
    }
}

/// Sends every request through a `RequestScheduler`, keyed by the server's host and port.
public struct ScheduledTransport: HTTPTransport {
    public let inner: HTTPTransport
    public let scheduler: RequestScheduler

    public init(_ inner: HTTPTransport = URLSessionTransport(), scheduler: RequestScheduler = .shared) {
        self.inner = inner
        self.scheduler = scheduler
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let host = request.url.map { "\($0.host ?? ""):\($0.port ?? 0)" } ?? ""
        let inner = self.inner
        do {
            return try await scheduler.run(host: host) { try await inner.send(request) }
        } catch is CancellationError {
            throw FlowError.cancelled
        }
    }
}
