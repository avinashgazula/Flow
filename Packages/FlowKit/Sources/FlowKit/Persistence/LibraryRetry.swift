import Foundation

/// How long to wait before asking a tracker again after it couldn't be reached.
public enum LibraryRetry {
    /// Seconds to wait once `failures` retries have already been made; nil when it's time to stop until the next sync.
    public static func delay(after failures: Int) -> Double? {
        let waits = [4.0, 15, 60]
        return waits.indices.contains(failures) ? waits[failures] : nil
    }
}
