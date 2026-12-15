import Foundation

/// The Siri Remote reports absolute coordinates in a square from −1 to 1.
/// A short rest at the rim, or the beginning of a circle along it, separates a jog from swiping to another control.
public struct RemoteDial: Sendable {
    public init() {}
    private var angle: Double?
    private var since: Double = 0
    private var arc: Double = 0
    public private(set) var engaged = false

    /// A finger is at the rim. It may be about to turn, or only to click there, so a direction pressed now waits a moment.
    public var isTouched: Bool { angle != nil }

    /// Signed clockwise turns since the last sample. Lifting the finger reports (0, 0).
    public mutating func sample(x: Double, y: Double, time: Double) -> Double {
        guard hypot(x, y) >= (engaged ? 0.52 : 0.72) else {
            self = RemoteDial()
            return 0
        }
        let next = atan2(x, y)
        defer { angle = next }
        guard let angle else { since = time; return 0 }
        let delta = atan2(sin(next - angle), cos(next - angle))
        if !engaged {
            if abs(delta) > 0.15 { since = time }
            // Someone who starts turning at once never rests. A swipe crosses the middle and lifts out of the rim long
            // before it has followed it this far round.
            arc = abs(delta) < .pi / 2 ? arc + delta : 0
            engaged = time - since >= 0.18 || abs(arc) >= 0.7
            return 0
        }
        guard abs(delta) < .pi / 2 else { return 0 }
        return delta / (2 * .pi)
    }
}
