import Foundation

/// How often a stream has dropped and been opened again, kept in one place for both engines.
/// A change of file starts afresh; drops far apart in a long film each get their own tries (`PlayerRouting`).
public struct ReconnectBudget: Equatable, Sendable {
    public private(set) var used = 0
    private var last: Date?
    /// Where the stream last stopped short of its length.
    private var cutShortAt: Double?

    public init() {}

    public func secondsSinceLast(now: Date = Date()) -> Double? { last.map { now.timeIntervalSince($0) } }

    /// Takes on what the routing decided. Only a reconnect counts as a try, and dates it.
    public mutating func apply(_ decision: PlayerRouting.ItemFailureDecision, now: Date = Date()) {
        used = decision.recoveries
        if decision.action == .reconnect { last = now }
    }

    /// The engine says the file is over at `place`: true when that is a dropped connection, not the end. Stopping twice at
    /// the same place near the end is a file a little shorter than it says.
    public mutating func wasCutShort(at place: Double, duration: Double) -> Bool {
        guard PlayerProgress.wasCutShort(at: place, duration: duration, lastCut: cutShortAt) else { return false }
        cutShortAt = place
        return true
    }
}
