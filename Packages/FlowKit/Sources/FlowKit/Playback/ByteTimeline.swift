import Foundation

/// Where in a file each moment of it is, for files that don't say: a transport stream (.m2ts, .ts) has no index.
///
/// A decoder looks for a moment in one by trying places and reading what time it is there. On a disc that is quick; over a
/// network each try is a request, and a skip in a 49 GB film took half a minute. Going to the likely place at once, and
/// again from what that place turned out to be, takes two or three.
public struct ByteTimeline: Equatable, Sendable {
    /// Moments whose place is known, in order, from the start to the end.
    private var points: [(time: Double, fraction: Double)]
    public let duration: Double

    public static func == (a: ByteTimeline, b: ByteTimeline) -> Bool {
        a.duration == b.duration && a.points.elementsEqual(b.points) { $0.time == $1.time && $0.fraction == $1.fraction }
    }

    public init?(duration: Double) {
        guard duration.isFinite, duration > 0 else { return nil }
        self.duration = duration
        points = [(0, 0), (duration, 1)]
    }

    /// The file's position (0–1) for a moment, on the line between the nearest two places known.
    public func fraction(for time: Double) -> Double {
        let time = min(max(0, time), duration)
        guard let after = points.firstIndex(where: { $0.time >= time }), after > 0 else { return 0 }
        let a = points[after - 1], b = points[after]
        guard b.time > a.time else { return a.fraction }
        return a.fraction + (b.fraction - a.fraction) * (time - a.time) / (b.time - a.time)
    }

    /// Remembers what time it was at a place. One that contradicts its neighbours (a clock that starts over inside the
    /// file) is left out, since every guess near it would be wrong.
    public mutating func learn(time: Double, fraction: Double) {
        guard time.isFinite, fraction.isFinite, time > 0, time < duration, fraction > 0, fraction < 1,
              let after = points.firstIndex(where: { $0.time >= time }), after > 0,
              points[after].time > time, points[after - 1].fraction < fraction, fraction < points[after].fraction else { return }
        points.insert((time, fraction), at: after)
    }

    /// Near enough to stop looking: a little early, so that nothing asked for is missed.
    public static func isNear(_ landed: Double, target: Double) -> Bool { landed <= target + 1 && landed >= target - 6 }

    /// Where to aim for a target: just before it, so the first picture that can be shown isn't already past it.
    public static func aim(for target: Double) -> Double { max(0, target - 2) }
}
