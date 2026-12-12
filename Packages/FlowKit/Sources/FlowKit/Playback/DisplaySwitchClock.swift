import Foundation

/// Whether the TV is changing its refresh rate or dynamic range, worked out from the system's start and end events.
///
/// tvOS has a flag for this, but it can't be relied on: it still says no for a moment after a change was asked for,
/// and when one change starts before the last has ended (leaving a film and opening another) it says yes until the
/// app quits. Times are seconds on any steady clock.
public struct DisplaySwitchClock: Sendable {
    /// How long after asking a change may take to begin. Nothing by then means the TV was in the right mode already.
    public static let grace: Double = 0.25
    /// A change that never reports its end stops holding playback back after this long.
    public static let longest: Double = 4

    private var began: Double?
    /// Events are followed in the order they arrive: one change can end in the same instant another begins.
    private var isUnderway = false

    public init() {}

    public mutating func begin(at time: Double) {
        began = time
        isUnderway = true
    }

    public mutating func end() { isUnderway = false }

    /// `requested` is when playback last asked for a display mode.
    public func isSwitching(requested: Double, now: Double) -> Bool {
        if isUnderway, let began, now - began < Self.longest { return true }
        // A change that has begun and ended since it was asked for is over; before it begins there is only the asking.
        if let began, began >= requested { return false }
        return now - requested < Self.grace
    }
}
