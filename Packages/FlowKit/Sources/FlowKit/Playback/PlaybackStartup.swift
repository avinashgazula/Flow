import Foundation

/// Local opt-in startup measurements. Only a fixed stage and elapsed time can enter the log.
/// A separate instance belongs to each attempt, including a fallback to another engine.
public final class PlaybackStartup: @unchecked Sendable {
    public enum Stage: String, Sendable {
        case opening, warmHeader, firstMediaBytes, remuxReady, nativeAttached, builtInAttached
        case loaded, playing, clockMoving, videoReady, audioSelected, failed, cancelled
    }

    private let start = ContinuousClock.now
    private let lock = NSLock()
    private var recorded: Set<Stage> = []
    private let write: @Sendable (Stage, Int) -> Void

    public static func enabled(environment: [String: String] = ProcessInfo.processInfo.environment) -> PlaybackStartup? {
        guard environment["FLOW_PERF_DIAG"] == "1" else { return nil }
        return PlaybackStartup { stage, milliseconds in
            NSLog("MarqueePlayback %@ %ldms", stage.rawValue, milliseconds)
        }
    }

    init(write: @escaping @Sendable (Stage, Int) -> Void) { self.write = write }

    public static let isMeasuring = ProcessInfo.processInfo.environment["FLOW_PERF_DIAG"] == "1"

    /// One request for a part of a file: where in it, how much came and how long that took.
    static func note(read range: Range<Int64>, bytes: Int, status: Int, since asked: ContinuousClock.Instant, measuring: Bool = isMeasuring) {
        guard measuring else { return }
        let took = asked.duration(to: .now).components
        note("read at \(range.lowerBound / 1_048_576)MB got \(bytes / 1024)KB of \(range.count / 1024)KB status \(status) in \(took.seconds * 1000 + took.attoseconds / 1_000_000_000_000_000)ms", measuring: measuring)
    }

    /// A moment before the player exists: the app opening, a file being made ready. Never names, only what happened.
    public static func note(_ what: String, measuring: Bool = isMeasuring) {
        guard measuring else { return }
        NSLog("MarqueePlayback %@", what)
    }

    public func mark(_ stage: Stage) {
        let fresh = lock.withLock {
            guard !recorded.contains(.cancelled), !recorded.contains(.failed) else { return false }
            return recorded.insert(stage).inserted
        }
        guard fresh else { return }
        let elapsed = start.duration(to: .now).components
        write(stage, Int(elapsed.seconds * 1000 + elapsed.attoseconds / 1_000_000_000_000_000))
    }
}
