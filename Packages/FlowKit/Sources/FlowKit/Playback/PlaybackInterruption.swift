import Foundation

/// A call, an alarm or Siri taking the sound: whether the film goes on by itself afterwards. Only one that was playing does. The
/// system offers to resume whatever had the sound, a film the viewer had paused before the phone rang included.
public struct PlaybackInterruption: Equatable, Sendable {
    /// Apple's player stops by itself, and may have done so just before anyone is told of the interruption.
    static let justStopped: TimeInterval = 1

    private var stoppedAt: Date?
    private var pausedByHand = false
    private var resumes = false

    public init() {}

    /// The viewer, or the app for them, paused.
    public mutating func paused() {
        pausedByHand = true
        stoppedAt = nil
        resumes = false
    }

    public mutating func played() {
        pausedByHand = false
        stoppedAt = nil
    }

    /// The player reports that it has stopped.
    public mutating func stopped(now: Date = Date()) {
        if !pausedByHand, stoppedAt == nil { stoppedAt = now }
    }

    public mutating func began(isPlaying: Bool, now: Date = Date()) {
        resumes = !pausedByHand && (isPlaying || stoppedAt.map { now.timeIntervalSince($0) < Self.justStopped } == true)
    }

    /// Whether to play on.
    public mutating func ended(systemOffersToResume: Bool) -> Bool {
        defer { resumes = false }
        return resumes && systemOffersToResume
    }
}
