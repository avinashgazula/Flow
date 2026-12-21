import Foundation

/// Where the title on screen has got to, written every few seconds while it plays. The library only hears of a viewing when
/// it pauses or ends, so without this an app that dies mid-film (a crash, the system wanting the memory, a power cut)
/// would lose the viewer's place. It is a small file of its own: the library holds everything ever watched, which is far
/// too much to write that often.
public struct SavedPlace: Codable, Equatable, Sendable {
    public static let fileName = "place"

    public var request: PlaybackRequest
    public var position: Double
    public var duration: Double
    public var savedAt: Date

    /// Nil without a title to file it under or a length to measure it against.
    public init?(request: PlaybackRequest, position: Double, duration: Double, savedAt: Date = Date()) {
        guard request.item.key != nil, position.isFinite, duration.isFinite, duration > 0 else { return nil }
        self.request = request
        self.position = position
        self.duration = duration
        self.savedAt = savedAt
    }

    public enum Outcome: Equatable, Sendable {
        /// The library already knows as much or more, or too little was watched to keep.
        case nothing
        case watched
        case progress(PlaybackProgress)
    }

    /// What the library should make of a place found at launch. Anything it heard about the title since (a pause just before
    /// the app went, another device carrying on) is newer and stays.
    public func outcome(progress: [PlaybackProgress], history: [HistoryEntry], watchedThresholdPercent: Double) -> Outcome {
        guard let key = request.item.key else { return .nothing }
        // Kept to the second, as saved dates are.
        let since = savedAt.addingTimeInterval(-1)
        if progress.contains(where: { $0.key == key && $0.updatedAt > since }) { return .nothing }
        if history.contains(where: { $0.key == key && $0.watchedAt > since }) { return .nothing }
        switch PlayerProgress.saveOutcome(position: position, duration: duration, finished: false, watchedThresholdPercent: watchedThresholdPercent) {
        case .ignore: return .nothing
        case .watched: return .watched
        case .progress(let percent):
            return .progress(PlaybackProgress(key: key, episode: request.episodeRef, percent: percent, positionSeconds: position,
                                              durationSeconds: duration, updatedAt: savedAt))
        }
    }
}
