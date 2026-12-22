import Foundation

/// Sends what `ScrobbleReporter` decides, one call at a time and in order, so a slow pause never lands after the resume.
/// It remembers which request each open play was for: a stop for the old episode can follow the new one's start.
@MainActor
public final class ScrobbleQueue {
    public typealias Send = @Sendable (ScrobbleAction, PlaybackRequest, Double) async -> Void

    private var reporter = ScrobbleReporter()
    private var requests: [String: PlaybackRequest] = [:]
    private var sending: Task<Void, Never>?

    public init() {}

    /// Returns the sending, for a caller that has to wait for it (a stop before the next title starts). With nothing new
    /// to say, that is whatever is still on its way.
    @discardableResult
    public func handle(_ event: ScrobbleReporter.Event, request: PlaybackRequest, position: Double, duration: Double, enabled: Bool,
                       send: @escaping Send) -> Task<Void, Never>? {
        let calls = take(event, request: request, position: position, duration: duration, enabled: enabled)
        guard !calls.isEmpty else { return sending }
        let previous = sending
        let task = Task {
            await previous?.value
            for call in calls { await send(call.action, call.request, call.percent) }
        }
        sending = task
        return task
    }

    /// The calls alone, for the Mac app quitting: nothing queued behind the main thread would still be sent.
    public func take(_ event: ScrobbleReporter.Event, request: PlaybackRequest, position: Double, duration: Double,
                     enabled: Bool) -> [(action: ScrobbleAction, request: PlaybackRequest, percent: Double)] {
        let calls = reporter.handle(event, title: request.id, position: position, duration: duration, enabled: enabled)
        guard !calls.isEmpty else { return [] }
        requests[request.id] = request
        let sends = calls.map { (action: $0.action, request: requests[$0.title] ?? request, percent: $0.percent) }
        for call in calls where call.action == .stop { requests[call.title] = nil }
        return sends
    }
}
