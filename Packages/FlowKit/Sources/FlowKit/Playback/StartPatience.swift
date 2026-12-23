import Foundation

/// How long a source may keep the viewer looking at the loading screen, and what to play instead when it is too slow.
/// A link that answers but trickles never fails, so nothing used to end the wait: a film on a slow connection was still
/// loading a minute and a half later, and every other source was one the viewer had to know to ask for.
public enum StartPatience {
    /// Try Another Source is offered from here. A source that is well starts within four to six seconds.
    public static let offerAfter = 8
    /// The player moves on by itself from here.
    public static let moveOnAfter = 25
    /// Sooner for one that hasn't even opened, which takes two or three seconds.
    public static let moveOnUnopenedAfter = 15
    /// An open one is judged by what has arrived after this long.
    public static let judgedAfterOpen = 8
    /// How much longer one that is nearly there gets: leaving it then would start the wait again for nothing.
    public static let graceWhenNearlyThere = 10
    /// After this many the connection itself is the slow part, and going through every source would only make it longer.
    public static let mostMoves = 2
    /// Seconds of film ready to play that a player should have started with. More than this and it isn't waiting for the network.
    public static let enoughToStart = 12.0

    /// `progress` is how far along the loading is, from 0 to 1. `sinceOpen` is how long ago the file was opened, nil until it
    /// has been, and `buffered` the seconds of it that have arrived since, or nil where the player can't say.
    public static func movesOn(waited: Int, sinceOpen: Int?, buffered: Double?, progress: Double, movesSoFar: Int, tryNextEnabled: Bool,
                               alternativesLeft: Int) -> Bool {
        guard tryNextEnabled, alternativesLeft > 0, movesSoFar < mostMoves else { return false }
        guard let sinceOpen else { return waited >= moveOnUnopenedAfter }
        // Arriving at less than half the speed it plays at: it might begin, but it could never go on.
        if sinceOpen >= judgedAfterOpen, let buffered, buffered < Double(sinceOpen) * 0.5 { return true }
        return waited >= moveOnAfter + (progress >= 0.85 ? graceWhenNearlyThere : 0)
    }

    /// Seconds of film that have to have played before a source counts as one that works.
    public static let settledAfter = 10.0

    /// A source that showed its first pictures and then stood still. `begun` is the seconds since they came, without any
    /// spent paused, and `played` the seconds of film since. It is judged as an open one is, by what has arrived.
    public static func stumbled(begun: Int, played: Double) -> Bool {
        begun >= judgedAfterOpen && played < Double(begun) * 0.5
    }

    /// Whether a player that has not begun is only short of data. Another player would have to fetch the same bytes again,
    /// from the beginning and just as slowly.
    public static func waitsForData(isOpen: Bool, isLocal: Bool, bufferedAhead: Double) -> Bool {
        isOpen && !isLocal && bufferedAhead < enoughToStart
    }

    /// The one to try after a source that was too slow: the best of those a good deal lighter, since the next in the list is
    /// usually as large as the one the connection just couldn't carry. With none lighter, the next in the list.
    public static func lighter(than slow: StreamSource, among others: [StreamSource]) -> StreamSource? {
        others.first { isLighter($0, than: slow) } ?? others.first
    }

    private static func isLighter(_ other: StreamSource, than slow: StreamSource) -> Bool {
        if let size = other.traits.sizeBytes, let slowSize = slow.traits.sizeBytes, size > 0, slowSize > 0 {
            return Double(size) <= Double(slowSize) * 0.6
        }
        return other.traits.resolution != .unknown && slow.traits.resolution != .unknown
            && other.traits.resolution.rawValue < slow.traits.resolution.rawValue
    }
}
