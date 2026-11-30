import Foundation

/// The remuxer's last few steps (segment reads, decoder set-up, decodes), timed from when it opened. Kept behind a
/// lock rather than on the actor, so a check that finds playback stuck can read it even while the actor is busy.
public final class RemuxTrace: @unchecked Sendable {
    private let lock = NSLock()
    private let began = Date()
    private var entries: [String] = []
    private let limit: Int

    public init(limit: Int = 40) { self.limit = limit }

    public func note(_ text: String) {
        let line = String(format: "%7.3f ", Date().timeIntervalSince(began)) + text + " [\(Thread.isMainThread ? "main" : "bg")]"
        lock.withLock {
            entries.append(line)
            if entries.count > limit { entries.removeFirst(entries.count - limit) }
        }
    }

    public var lines: [String] { lock.withLock { entries } }
}
