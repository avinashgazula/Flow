import Foundation

/// Whether a live picture is still moving. A player can go on saying it plays while the feed behind it has stopped sending
/// new pictures, so only the clock moving forward counts.
public struct LivePlayhead: Sendable {
    /// Seconds a picture may stand still before the channel is tuned to again.
    public static let frozenAfter: TimeInterval = 12

    private var position: Double?
    private var movedAt: TimeInterval
    /// The clock has gone from one time to another. A stream can say it plays with its clock stuck where it began.
    public private(set) var hasMoved = false

    public init(at now: TimeInterval = 0) { movedAt = now }

    /// Notes the player's clock at `now`, and says whether it moved. A jump back counts too: a live feed starts its clock again after a break.
    @discardableResult
    public mutating func note(position next: Double, at now: TimeInterval) -> Bool {
        guard next.isFinite else { return false }
        if let position {
            if abs(next - position) < 0.05 { return false }
            hasMoved = true
        }
        position = next
        movedAt = now
        return true
    }

    /// Paused by the viewer, or waiting for more to arrive, which has a limit of its own: standing still is expected.
    public mutating func rest(at now: TimeInterval) { movedAt = now }

    public func isFrozen(at now: TimeInterval) -> Bool { now - movedAt >= Self.frozenAfter }
}

/// How often Live TV tunes to a channel again after it stops. Hours of viewing with a break now and then is a channel worth
/// coming back to every time; one that stops again straight away isn't.
public struct LiveReconnect: Sendable {
    /// Playing this long shows the channel works, so earlier breaks no longer count.
    public static let steady: TimeInterval = 60
    public static let attempts = 3

    private var breaks = 0
    private var hasPlayed = false

    public init() {}

    /// After every way to play the channel was tried: `played` is how long the one that worked lasted, nil when none did.
    /// A channel that never started isn't tried again.
    public mutating func shouldTryAgain(afterPlaying played: TimeInterval?) -> Bool {
        if let played {
            hasPlayed = true
            if played >= Self.steady { breaks = 0 }
        }
        guard hasPlayed else { return false }
        breaks += 1
        return breaks <= Self.attempts
    }
}
