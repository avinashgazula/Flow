import Foundation

/// What the screen a Continue Watching item opens offers: where the viewer stopped, how much is left, and the words
/// for both. With nothing worth resuming (never started, or under half a minute in) it offers Play alone.
public struct ResumeOffer: Equatable, Sendable {
    /// Where the viewer stopped, in seconds; nil when there is nothing worth resuming.
    public let position: Double?
    /// The title's length in seconds, when known.
    public let duration: Double?

    /// A place earlier than this is a start that was abandoned, not a place to come back to. The player ignores such a
    /// resume point too (`AppModel.startPlayback`).
    public static let minimumPosition: Double = 30

    public init(progress: PlaybackProgress?, runtimeMinutes: Int?) {
        let runtime = runtimeMinutes.flatMap { $0 > 0 ? Double($0) * 60 : nil }
        let total = progress?.durationSeconds.flatMap { $0 > 0 ? $0 : nil } ?? runtime
        duration = total
        if let at = progress?.resumePosition(runtimeSeconds: runtime), at >= Self.minimumPosition,
           ResumeDecision.shouldResume(at: at, duration: total ?? 0) {
            position = at
        } else {
            position = nil
        }
    }

    public var canResume: Bool { position != nil }

    /// How far in, 0...1, for the progress bar.
    public var fraction: Double {
        guard let position, let duration, duration > 0 else { return 0 }
        return min(1, max(0, position / duration))
    }

    /// "Resume from 42:10"; nil when there is nothing to resume.
    public var resumeTitle: String? { position.map { "Resume from \(Self.clock($0))" } }

    /// "38m left", "1h44 left" from where the viewer stopped (the whole length when there is no place to resume), the
    /// short form the facts line under every card uses; nil when the length isn't known.
    public var timeLeft: String? { minutesLeft.map(Reel.compactLeft(minutes:)) }

    /// The same for VoiceOver: "38 minutes left".
    public var spokenTimeLeft: String? { minutesLeft.map(Reel.spokenLeft(minutes:)) }

    private var minutesLeft: Int? {
        guard let duration else { return nil }
        let left = duration - (position ?? 0)
        guard left > 0 else { return nil }
        return max(1, Int((left / 60).rounded(.up)))
    }

    /// "42:10", or "1:02:10" past the hour.
    public static func clock(_ seconds: Double) -> String {
        let s = seconds.isFinite ? max(0, Int(seconds)) : 0
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }
}

extension SourceRanker {
    /// The source to start without showing the list, as the source picker's auto-play picks it: the one this title was
    /// last played from when it is still offered, else the first playable one in ranked order. Nil when nothing found
    /// can be played here, so the caller shows the list and its reasons.
    public static func autoPick(_ ranked: [StreamSource], remembered: LastSource?) -> StreamSource? {
        remembered?.match(in: ranked) ?? ranked.first(where: \.isPlayable)
    }

    /// A provider that hasn't answered yet.
    public struct PendingProvider: Hashable, Sendable {
        public let category: SourceCategory
        public let id: String
        public let name: String

        public init(category: SourceCategory, id: String, name: String) {
            self.category = category
            self.id = id
            self.name = name
        }
    }

    /// Whether `candidate` (from `autoPick`) would still be the choice whatever the providers in `pending` answer, so it
    /// can start now. The file this title was last played from always would be: nothing outranks it, so a slow provider
    /// higher up the list is no reason to wait.
    public static func isSettled(_ candidate: StreamSource, remembered: LastSource?, pending: [PendingProvider], settings: SourceSettings) -> Bool {
        guard !pending.isEmpty else { return true }
        if let remembered {
            if remembered.isSameFile(as: candidate) { return true }
            // Its provider may yet offer the same file, or (another episode) the same release.
            if pending.contains(where: { $0.id == remembered.providerID }) { return false }
            if remembered.match(in: [candidate]) != nil { return true }
        }
        // Whoever hasn't answered may have a better file.
        if settings.autoPlay == .highestQuality { return false }
        func place(_ category: SourceCategory, _ id: String, _ name: String) -> (Int, Int, String, String) {
            (settings.categoryOrder.firstIndex(of: category) ?? Int.max,
             settings.providerOrder[category.rawValue]?.firstIndex(of: id) ?? Int.max, name, id)
        }
        let best = place(candidate.category, candidate.providerID, candidate.providerName)
        return pending.allSatisfy { place($0.category, $0.id, $0.name) > best }
    }
}
