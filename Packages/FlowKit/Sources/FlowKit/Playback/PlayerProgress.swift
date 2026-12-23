import Foundation

/// How far through a title the viewer is, when that is reported or saved, and what counts as watched.
public enum PlayerProgress {
    /// Seconds between progress reports to a media server while playing.
    public static let reportInterval: Double = 10
    /// A stream that ends before this many seconds of playback is a failure, not a finished viewing.
    public static let shortestRealViewing: Double = 5
    /// Playback has run long enough for subtitle auto-sync to listen to the soundtrack.
    public static let longEnoughSeconds: Double = 60

    public static func reportIsDue(secondsSinceLastReport: Double) -> Bool { secondsSinceLastReport > reportInterval }

    public static func hasPlayedLongEnough(_ seconds: Double) -> Bool { seconds >= longEnoughSeconds }

    /// Waiting for more with nothing left to come: Apple's player sometimes gets to the last frame and never says it ended.
    public static func isWaitingAtTheEnd(position: Double, duration: Double) -> Bool {
        duration.isFinite && duration > 0 && position >= duration - 0.5
    }

    /// Percent of the length, not capped (a playhead a little past a short length reads over 100), 0 when the length is unknown.
    public static func percent(position: Double, duration: Double) -> Double {
        duration > 0 ? position / duration * 100 : 0
    }

    /// Where the viewer is, which isn't always what the player's clock says. A seek on its way counts as arrived, and so does
    /// a place the stream is being opened (or opened again) at: the clock reads 0:00 until it gets there, and keeping that
    /// would lose the viewer's place if they left first.
    public static func place(seekingTo target: Double?, openingAt opening: Double?, clock: Double) -> Double {
        target ?? opening ?? clock
    }

    /// Where a finished viewing counts as having stopped: a completed one is at least at the end.
    public static func stopPosition(completed: Bool, currentTime: Double, duration: Double) -> Double {
        completed ? max(currentTime, duration) : currentTime
    }

    /// The percent sent with a "stopped" report to a tracker, capped at 100.
    public static func stopPercent(position: Double, duration: Double) -> Double {
        duration > 0 ? min(100, position / duration * 100) : 0
    }

    /// Where a seek may go: not before the start, and not past the end when the length is known.
    public static func clampedSeekTarget(_ seconds: Double, duration: Double) -> Double {
        max(0, duration > 0 ? min(seconds, duration) : seconds)
    }

    // MARK: Saving a viewing

    public enum SaveOutcome: Equatable, Sendable {
        /// The title (or episode) is watched: mark it, drop its resume point.
        case watched
        /// Keep a resume point at this percent.
        case progress(percent: Double)
        /// Too little watched to keep, or no length to measure against.
        case ignore
    }

    /// A viewing that finished, or got to the viewer's "Mark Watched At" percent, is watched. Anything past 1 percent
    /// but short of that keeps a resume point. With no length nothing is saved.
    public static func saveOutcome(position: Double, duration: Double, finished: Bool, watchedThresholdPercent: Double) -> SaveOutcome {
        guard duration > 0 else { return .ignore }
        let percent = min(100, position / duration * 100)
        if finished || percent >= watchedThresholdPercent { return .watched }
        if percent > 1 { return .progress(percent: percent) }
        return .ignore
    }

    // MARK: When the stream ends

    public enum EndOfStream: Equatable, Sendable {
        /// It ended without really playing: an error, never a finished viewing.
        case unexpected
        /// Record it as watched and close the player.
        case finishAndClose
        /// Record this one and start the next episode (or ask "Are You Still Watching?").
        case advance
        /// Record it and end on "Because You Watched".
        case showSuggestions
    }

    /// Whether a stream that says it is over stopped well before its length. The built-in player reports a connection that
    /// stayed down as an ordinary end of file, and taking its word for it marked a half-watched film as watched.
    /// `lastCut` is where the previous such stop was: a file that stops twice at the same place in its last tenth is over,
    /// and its length was only an estimate.
    public static func wasCutShort(at place: Double, duration: Double, lastCut: Double?) -> Bool {
        guard duration.isFinite, duration > 0, place < duration - max(30, duration * 0.02) else { return false }
        if let lastCut, abs(place - lastCut) < 5, place >= duration * 0.9 { return false }
        return true
    }

    /// `sleepEndsWithItem` is the sleep timer set to "End of Episode or Movie".
    public static func endOfStream(didStart: Bool, currentTime: Double, sleepEndsWithItem: Bool, hasUpNext: Bool, autoPlayNext: Bool, hasSuggestions: Bool) -> EndOfStream {
        guard didStart, currentTime > shortestRealViewing else { return .unexpected }
        if sleepEndsWithItem { return .finishAndClose }
        if hasUpNext, autoPlayNext { return .advance }
        if !hasUpNext, hasSuggestions { return .showSuggestions }
        return .finishAndClose
    }
}

/// The last working position survives until a replacement actually plays.
public struct PendingSourceSwitch: Sendable {
    public let position: Double
    public let duration: Double
    private var firstEarlyTick: Double?
    private var startsOver = false

    public init(position: Double, duration: Double) {
        self.position = position
        self.duration = duration
    }

    public mutating func beginAttempt() {
        firstEarlyTick = nil
        startsOver = false
    }

    /// A different cut starts at zero. It may still fail before its first frame.
    public mutating func incompatible() { startsOver = true }

    /// Called only for playing ticks after the seek finished. Some streams ignore a
    /// seek. Two seconds of advancing media prove their clock is no longer stale.
    public mutating func accepts(_ seconds: Double) -> Bool {
        if startsOver || seconds >= position - min(ResumeDecision.longestRewind, position / 2) { return true }
        if let firstEarlyTick, seconds >= firstEarlyTick { return seconds - firstEarlyTick >= 2 }
        firstEarlyTick = seconds
        return false
    }
}
