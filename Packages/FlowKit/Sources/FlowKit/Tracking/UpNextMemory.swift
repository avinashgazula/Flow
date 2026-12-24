import Foundation

/// Up Next as it last stood, for the row to be there the moment the app opens. The tracking service can take several seconds to
/// answer after that, and nothing could be made ready to resume until it had.
public struct UpNextMemory: Codable, Equatable, Sendable {
    /// The service the row came from. Another one's row is somebody else's.
    let service: String
    let entries: [ContinueWatchingBuilder.Entry]

    public init(service: String, entries: [ContinueWatchingBuilder.Entry]) {
        self.service = service
        self.entries = entries
    }

    /// The row to open with. A place this device has kept since then, as after the app was closed in the middle of a film, is
    /// newer than the one remembered. Titles taken out of the row stay out.
    public func row(service: String, places: [PlaybackProgress], hidden: [MediaKey: Date] = [:]) -> [ContinueWatchingBuilder.Entry] {
        guard service == self.service else { return [] }
        let newest = Dictionary(places.map { ("\($0.key):\($0.episode?.code ?? "")", $0) }, uniquingKeysWith: { $0.updatedAt >= $1.updatedAt ? $0 : $1 })
        return entries.map { entry in
            guard let place = newest[entry.id], place.updatedAt > entry.updatedAt else { return entry }
            return ContinueWatchingBuilder.Entry(key: entry.key, episode: entry.episode, progress: place, updatedAt: place.updatedAt, isNextUp: false)
        }
        .filter { entry in hidden[entry.key].map { entry.updatedAt > $0 } ?? true }
        .sorted { $0.updatedAt > $1.updatedAt }
    }
}
