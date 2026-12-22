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
