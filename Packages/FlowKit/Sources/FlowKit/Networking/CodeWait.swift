import Foundation

/// The wait while somebody approves a code on another screen (Plex, Quick Connect, Trakt, Simkl). It lasts minutes, over
/// which the service can ask for fewer questions and the connection can drop: on a phone, leaving Marquee to type the code
/// is enough. Neither means the code is dead, so the wait goes on.
struct CodeWait {
    /// Seconds to the next question.
    private(set) var interval: TimeInterval
    private var failingSince: Date?
    /// With no answer at all for this long, the person is better told.
    static let patience: TimeInterval = 60

    init(interval: TimeInterval) { self.interval = interval }

    mutating func answered() { failingSince = nil }

    /// Takes in a question that went wrong, or throws it on when waiting longer can't help.
    mutating func failed(_ error: Error, now: Date = Date()) throws {
        switch error as? FlowError {
        case .rateLimited(let retryAfter):
            // Plex refuses for good after a few minutes of asking every two seconds.
            interval = min(30, max(interval * 2, retryAfter ?? 0))
            failingSince = nil
        case .offline, .timedOut:
            try stillPatient(error, now: now)
        case .http(let status, _) where status >= 500:
            try stillPatient(error, now: now)
        default:
            throw error
        }
    }

    private mutating func stillPatient(_ error: Error, now: Date) throws {
        let since = failingSince ?? now
        failingSince = since
        if now.timeIntervalSince(since) >= Self.patience { throw error }
    }
}
