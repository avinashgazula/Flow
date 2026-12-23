import Foundation

/// What the player does with a saved place once the stream is open and its length is known (or not).
/// The built-in player and Apple's player share this: only the way each one seeks differs.
public enum ResumeDecision: Equatable, Sendable {
    /// Only compare measured lengths, never a catalogue runtime or a tracker percentage.
    /// Allow for frame-rate conversions and small differences in credits.
    public static func compatible(previous: Double?, duration: Double) -> Bool {
        guard let previous, previous.isFinite, previous > 0, duration.isFinite, duration > 0 else { return true }
        return abs(previous - duration) <= max(60, min(previous, duration) * 0.05)
    }

    /// A server often returns zero for a file this device hasn't opened yet.
    public static func serverPosition(_ seconds: Double?) -> Double? {
        guard let seconds, seconds.isFinite, seconds >= ResumeOffer.minimumPosition else { return nil }
        return seconds
    }

    /// Play from the start: the saved place is unusable (zero, or at or near the end of this stream).
    case playFromStart
    /// Jump to the saved place and play.
    case seek(Double)
    /// Hold still and ask "Resume or start over?".
    case ask(Double)

    /// A resume point this close to the end (seconds) is ignored: seeking there would "finish" the stream
    /// at once. It can come from another cut or another source of the same title.
    public static let endMargin: Double = 30

    /// Resume only when the position is known to be well before the end of this stream. A length that isn't
    /// known (zero, negative, NaN or infinite) can't contradict the saved place, so it resumes.
    public static func shouldResume(at position: Double, duration: Double) -> Bool {
        guard position.isFinite, position > 0 else { return false }
        guard duration.isFinite, duration > 0 else { return true }
        return position < duration - endMargin
    }

    /// Trakt and Simkl remember how far in someone got as a percentage, and the time on the Resume button is that share of the
    /// length the catalogue lists. Streams can be much shorter or longer than that (a finale listed at 72 minutes that runs
    /// 46), so once the stream's own length is known the same share of it is the real place.
    public static func place(_ saved: Double, estimatedOver listed: Double?, duration: Double) -> Double {
        guard let listed, listed > 0, duration.isFinite, duration > 0 else { return saved }
        return saved / listed * duration
    }

    /// A saved place as the player takes it: in seconds, with the length it is a share of when it was kept as a percentage.
    /// A title whose length nobody knows yet still has its place. The percentage is held over a stand-in length until the
    /// stream says how long it is; dropped, as it used to be, the film started again from the beginning.
    public static func saved(_ progress: PlaybackProgress?, runtimeSeconds: Double) -> (position: Double, estimatedOver: Double?)? {
        guard let progress else { return nil }
        if let position = progress.positionSeconds { return (position, nil) }
        let known = [progress.durationSeconds, runtimeSeconds].compactMap { $0 }.filter { $0.isFinite && $0 > 0 }
        let listed = (known + [standInLength])[0]
        guard progress.percent.isFinite, progress.percent > 0 else { return nil }
        return (listed * progress.percent / 100, listed)
    }

    /// Two hours. Only shares of it are used, never the length itself.
    static let standInLength: Double = 7200

    /// The playhead carried into a new stream (another source, or the same one reopened after a stall) only lands
    /// this far (seconds) short of the end, or the stream "finishes" at once.
    public static let carryOverMargin: Double = 2

    /// Whether the new stream should start where the last one was. Unlike a saved place, this one is kept even in the
    /// last half minute (a stall during the credits comes back to the credits); only a place at or past the end of a
    /// shorter stream, such as another cut, starts from the beginning instead. An unknown length can't contradict it.
    public static func carriesOver(_ position: Double, duration: Double) -> Bool {
        guard position.isFinite, position > 0 else { return false }
        guard duration.isFinite, duration > 0 else { return true }
        return position < duration - carryOverMargin
    }

    /// `saved` is where the last viewing stopped; `duration` is what the stream reports now.
    public static func decide(saved: Double, duration: Double, askToResume: Bool) -> ResumeDecision {
        guard shouldResume(at: saved, duration: duration) else { return .playFromStart }
        return askToResume ? .ask(saved) : .seek(saved)
    }

    /// How much of a film may be seen again when it is taken up from the nearest place it can start at.
    public static let longestRewind: Double = 15

    /// Whether a film taken up at `position` began too far before the `place` that was asked for.
    public static func startsTooEarly(_ position: Double, place: Double) -> Bool {
        position.isFinite && position < place - longestRewind
    }

    /// Where a stream of known length will start, so it can be opened there at once; nil when it starts at the
    /// beginning or the viewer has yet to answer. The same rules place the playhead once the player is ready.
    public static func knownStart(carriedOver: Double?, saved: Double?, estimatedOver listed: Double?, duration: Double, askToResume: Bool,
                                  previousDuration: Double? = nil) -> Double? {
        guard compatible(previous: previousDuration, duration: duration) else { return nil }
        if let carriedOver { return carriesOver(carriedOver, duration: duration) ? carriedOver : nil }
        guard let saved, case .seek(let position) = decide(saved: place(saved, estimatedOver: listed, duration: duration),
                                                          duration: duration, askToResume: askToResume) else { return nil }
        return position
    }

    /// Whether Apple's player waits for the viewer's answer before it plays at all. It does for any saved
    /// place, even one `decide` will turn out to ignore once the length is known (then it plays at once).
    public static func holdsPlaybackForAnswer(saved: Double?, askToResume: Bool) -> Bool {
        saved != nil && askToResume
    }

    /// Where an external player should start: the playhead once the viewer is past the first half
    /// minute, otherwise the saved place (nil when there is none).
    public static func externalStart(currentTime: Double, saved: Double?) -> Double? {
        currentTime > 30 ? currentTime : saved
    }
}
