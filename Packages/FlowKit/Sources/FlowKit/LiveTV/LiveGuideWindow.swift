import Foundation

/// Only the channels near the viewport need a schedule. Artwork and names can change
/// without invalidating the slice or the remote's focus.
public struct LiveGuideWindow: Sendable {
    public struct Request: Equatable, Sendable {
        fileprivate struct Key: Hashable, Sendable {
            let channel: Channel.ID
            let guide: String?
        }

        fileprivate let keys: [Key]
        fileprivate let revision: Int
        fileprivate let start: Date
        fileprivate let hours: Double

        public init(rows: ArraySlice<Channel>, revision: Int, start: Date, hours: Double) {
            keys = rows.map { Key(channel: $0.id, guide: $0.epgID) }
            self.revision = revision
            self.start = start
            self.hours = hours
        }
    }

    public struct Row: Sendable {
        public let programmes: [Programme]
        public let boundaries: [Date]
    }

    private var request: Request?
    private var rows: [Request.Key: Row] = [:]

    public init() {}

    public func row(for channel: Channel, start: Date) -> Row? {
        guard request?.start == start else { return nil }
        return rows[.init(channel: channel.id, guide: channel.epgID)]
    }

    /// Runs on the package's generic executor. Scrolling one row usually means
    /// one new lookup. Never retain programmes from pages left behind.
    public func preparing(_ next: Request, guide: EPG) async throws -> Self {
        try Task.checkCancellation()
        if request == next { return self }
        let reuse = request?.revision == next.revision && request?.start == next.start && request?.hours == next.hours
        var result = Self()
        result.request = next
        for key in next.keys {
            try Task.checkCancellation()
            if reuse, let cached = rows[key] {
                result.rows[key] = cached
                continue
            }
            let programmes = guide.schedule(for: key.guide, from: next.start, hours: next.hours)
            var dates: Set<Date> = [next.start]
            for programme in programmes {
                if programme.start > next.start { dates.insert(programme.start) }
                if programme.end > next.start { dates.insert(programme.end) }
            }
            result.rows[key] = Row(programmes: programmes, boundaries: dates.sorted())
        }
        return result
    }
}
