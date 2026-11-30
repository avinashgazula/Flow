import Foundation

/// How long Live TV waits for a channel's first picture before it tries the next way to play it (Apple's player first,
/// then the built-in decoder). A channel that sends nothing at all is given up on quickly, so a stream Apple's player
/// can't open reaches the decoder that can within seconds; one whose picture is still arriving, only slowly, is given
/// longer, because starting again elsewhere would throw away what has already come in.
public struct LiveStartPatience: Sendable {
    /// With nothing buffered yet, seconds before trying the next way.
    public static let nothingArriving: TimeInterval = 8
    /// Each time more arrives, at least this long again.
    public static let stillArriving: TimeInterval = 8
    /// However slowly it arrives, never longer than this.
    public static let longest: TimeInterval = 30
    /// For a player that can't say what it has buffered.
    public static let unmeasured: TimeInterval = 15

    private var giveUpAt: TimeInterval
    private var buffered: Double = 0

    /// `measured`: the player reports how much it has buffered.
    public init(measured: Bool) {
        giveUpAt = measured ? Self.nothingArriving : Self.unmeasured
    }

    /// Whether to stop waiting, `elapsed` seconds after the attempt began with `buffered` seconds of the stream in hand
    /// (nil for a player that can't say).
    public mutating func shouldGiveUp(after elapsed: TimeInterval, buffered now: Double?) -> Bool {
        if let now, now > buffered + 0.01 {
            buffered = now
            giveUpAt = min(Self.longest, max(giveUpAt, elapsed + Self.stillArriving))
        }
        return elapsed >= giveUpAt
    }
}
