import Foundation

/// The engine clock, the viewer's destination and what may be saved have different lifetimes.
/// Only the active attempt can advance this timeline. A replacement must prove its position
/// before it can displace the last working file's progress.
public struct PlaybackTimeline: Sendable {
    public struct Attempt: Equatable, Sendable {
        fileprivate var number: UInt64 = 0
    }

    private enum Opening: Sendable {
        case idle, waiting(Double), jumping(Double)
    }

    public private(set) var attempt = Attempt()
    public private(set) var clock: Double = 0
    public private(set) var seekTarget: Double?
    public private(set) var replacement: PendingSourceSwitch?
    public var previousDuration: Double?
    private var opening = Opening.idle

    public init() {}

    public var carriedPosition: Double? {
        if case .waiting(let value) = opening { return value }
        return nil
    }

    public var openingJump: Double? {
        if case .jumping(let value) = opening { return value }
        return nil
    }

    public var position: Double {
        replacement?.position ?? seekTarget ?? openingJump ?? carriedPosition ?? clock
    }

    public func reportingDuration(_ duration: Double) -> Double { replacement?.duration ?? duration }

    public mutating func recover(at seconds: Double?) {
        guard let seconds, seconds.isFinite, seconds >= 0 else { return }
        opening = .waiting(seconds)
    }

    public mutating func changeSource(duration: Double) {
        guard replacement == nil, position > 0 else { return }
        replacement = PendingSourceSwitch(position: position, duration: duration)
    }

    public mutating func beginAttempt(hasSavedResume: Bool = false) {
        attempt.number &+= 1
        replacement?.beginAttempt()
        if let replacement {
            recover(at: replacement.position)
            previousDuration = replacement.duration > 0 ? replacement.duration : nil
        } else if !hasSavedResume, carriedPosition == nil {
            recover(at: seekTarget ?? openingJump)
        }
        seekTarget = nil
    }

    public mutating func resetTitle() {
        let last = attempt
        self = Self()
        attempt = last
        attempt.number &+= 1
    }

    /// Both engines apply the same file-length check, before issuing an opening seek.
    public mutating func loaded(duration: Double) -> (compatible: Bool, jump: Double?) {
        let compatible = ResumeDecision.compatible(previous: previousDuration, duration: duration)
        previousDuration = nil
        let target = carriedPosition
        opening = .idle
        guard let target else { return (compatible, nil) }
        guard compatible, ResumeDecision.carriesOver(target, duration: duration) else {
            replacement?.incompatible()
            return (compatible, nil)
        }
        return (compatible, target)
    }

    public mutating func beginJump(_ seconds: Double) { opening = .jumping(seconds) }
    public mutating func endJump() { opening = .idle }

    public mutating func seek(to seconds: Double, userInitiated: Bool) {
        guard seconds.isFinite else { return }
        if userInitiated {
            if let replacement {
                self.replacement = PendingSourceSwitch(position: seconds, duration: replacement.duration)
            }
            if carriedPosition != nil { recover(at: seconds) }
            if openingJump != nil { endJump() }
        }
        seekTarget = seconds
    }

    public mutating func endSeek(at seconds: Double? = nil) {
        if let seconds, seconds.isFinite { clock = seconds }
        seekTarget = nil
    }

    public mutating func tick(_ seconds: Double, attempt: Attempt, playing: Bool) -> Bool {
        guard self.attempt == attempt, seconds.isFinite, seconds >= 0, openingJump == nil,
              carriedPosition == nil, seekTarget == nil else { return false }
        if replacement != nil {
            guard playing, replacement?.accepts(seconds) == true else { return false }
            replacement = nil
        }
        clock = seconds
        return true
    }

    public func canFinish(attempt: Attempt, started: Bool) -> Bool {
        self.attempt == attempt && started && replacement == nil && carriedPosition == nil && openingJump == nil
    }
}
