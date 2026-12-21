import Foundation

/// Counts the frames the screen should have shown and didn't, from the times a display link calls. Plain arithmetic, so it has
/// tests; the app feeds it.
public struct FrameCounter: Equatable, Sendable {
    /// A gap this long is seen as a stutter rather than one frame out of place.
    public static let hitch = 0.05

    public private(set) var frames = 0
    public private(set) var dropped = 0
    public private(set) var hitches = 0
    public private(set) var worst = 0.0
    public private(set) var seconds = 0.0
    private var last: Double?

    public init() {}

    /// `duration` is how long one frame lasts on this screen at the moment.
    public mutating func step(at time: Double, duration: Double) {
        defer { last = time }
        guard let last, duration > 0, time > last else { return }
        let gap = time - last
        seconds += gap
        frames += 1
        // Half a frame of slack: links are called a little early or late without anything being missed.
        guard gap > duration * 1.5 else { return }
        dropped += Int((gap / duration).rounded()) - 1
        worst = max(worst, gap)
        if gap >= Self.hitch { hitches += 1 }
    }

    /// The link stopped on purpose (the app left the screen), so the next gap isn't one.
    public mutating func pause() { last = nil }

    /// What to log, and a fresh count. Nil when too little was shown to say anything.
    public mutating func take() -> [String: Double]? {
        defer { let kept = last; self = FrameCounter(); last = kept }
        guard seconds >= 1 else { return nil }
        return ["seconds": seconds, "frames": Double(frames), "dropped": Double(dropped), "hitches": Double(hitches), "worst_ms": worst * 1000]
    }
}
