import Foundation
import Observation

/// The seconds left before the next episode starts by itself. It runs once for each episode: turned down, it stays away
/// until `reset()`, when another episode has taken over.
@MainActor
@Observable
public final class UpNextCountdown {
    /// What the card shows; nil hides it.
    public private(set) var remaining: Int?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let second: @Sendable () async -> Void

    /// `second` waits for one tick; tests pass their own.
    public init(second: @escaping @Sendable () async -> Void = { try? await Task.sleep(nanoseconds: 1_000_000_000) }) {
        self.second = second
    }

    /// Counting, or already turned down for this episode.
    public var isSpent: Bool { task != nil }

    public func start(from seconds: Int, then advance: @escaping @MainActor () async -> Void) {
        guard task == nil else { return }
        task = Task { [weak self, second] in
            for left in stride(from: seconds, through: 1, by: -1) {
                guard let self, !Task.isCancelled else { return }
                self.remaining = left
                await second()
            }
            guard let self, !Task.isCancelled else { return }
            // Let go of this task before moving on: switching episodes cancels the countdown, and cancelling the task
            // it's running in would cancel the search for the next episode's source.
            self.task = nil
            await Task { await advance() }.value
        }
    }

    /// Turned down, or overtaken by the end screen.
    public func cancel() {
        task?.cancel()
        remaining = nil
    }

    /// Takes the card away without spending the countdown (the still-watching question has its place).
    public func hide() { remaining = nil }

    /// Another episode is on: it gets a countdown of its own.
    public func reset() {
        cancel()
        task = nil
    }
}
