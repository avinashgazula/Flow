import Foundation

/// The window a stats page covers.
public enum StatsPeriod: String, CaseIterable, Hashable, Sendable, Identifiable {
    case thisYear, last30Days, allTime

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .thisYear: return "This Year"
        case .last30Days: return "Last 30 Days"
        case .allTime: return "All Time"
        }
    }
}

/// Viewing statistics ("Your Year in Flow"), computed from watch history. Pure and deterministic: days are
/// reckoned in the `calendar` passed in (the user's own by default), so tests can pin a time zone.
///
/// Rules worth knowing:
/// - The same episode (or film) logged twice on one day counts once; a rewatch on another day counts again.
/// - Watch time is the sum of runtimes. A show's `runtimeMinutes` is its typical episode length. A title that
///   isn't in `items`, or has no runtime, falls back to ``defaultEpisodeMinutes`` / ``defaultFilmMinutes``.
/// - Entries dated after today are ignored.
/// - A tracker can be told a whole series was watched without saying when: it dates every episode the same day, or the
///   day each one first aired. Those plays count towards the totals and genres, but nothing that is about days uses them.
public struct WatchStats: Equatable, Sendable {
    /// Assumed length of an episode whose runtime is unknown.
    public static let defaultEpisodeMinutes = 45
    /// Assumed length of a film whose runtime is unknown.
    public static let defaultFilmMinutes = 110

    public struct GenreShare: Equatable, Sendable, Identifiable {
        public var name: String
        public var minutes: Int
        /// 0...1 of the minutes attributed to genres. A title with several genres counts towards each.
        public var share: Double
        public var id: String { name }
    }

    /// Trakt opened in 2010, so a play dated before then carries the day the title came out.
    static let firstTrackedYear = 2010

    /// A show or film watched on more than one day.
    public struct ReturnedTo: Equatable, Sendable, Identifiable {
        public var key: MediaKey
        public var days: Int
        public var id: MediaKey { key }
    }

    /// One bar of the histogram.
    public struct Bucket: Equatable, Sendable, Identifiable {
        public var start: Date
        public var minutes: Int
        /// The bucket that contains today.
        public var isCurrent: Bool
        public var id: Date { start }
    }

    public enum Granularity: Sendable { case week, month, year }

    public let period: StatsPeriod
    public let totalMinutes: Int
    /// Distinct film plays (a film watched on two different days counts twice).
    public let filmsWatched: Int
    public let episodesWatched: Int
    public let showsWatched: Int
    public let topGenres: [GenreShare]
    /// What was come back to on the most days: how many episodes there are says more about the show than about the viewer.
    public let returnedTo: [ReturnedTo]
    /// Plays whose day can't be the one they were watched on, which the bars, the streak and the weekday leave out.
    public let undatedPlays: Int
    /// Consecutive days with at least one watch.
    public let longestStreak: Int
    public let longestStreakStart: Date?
    public let longestStreakEnd: Date?
    /// `Calendar` weekday (1...7) with the most watch time.
    public let busiestWeekday: Int?
    public let histogram: [Bucket]
    public let histogramGranularity: Granularity

    public var isEmpty: Bool { filmsWatched + episodesWatched == 0 }

    public init(period: StatsPeriod, entries: [HistoryEntry], items: [MediaKey: MediaItem] = [:], now: Date = Date(), calendar: Calendar = .current) {
        self.period = period
        let today = calendar.startOfDay(for: now)
        let year = calendar.dateInterval(of: .year, for: now)
        var lower: Date?
        var upper = calendar.date(byAdding: .day, value: 1, to: today) ?? now
        switch period {
        case .thisYear:
            lower = year?.start
            if let end = year?.end { upper = min(upper, end) }
        case .last30Days:
            lower = calendar.date(byAdding: .day, value: -29, to: today)
        case .allTime:
            break
        }

        // One play per title/episode per day.
        struct PlayID: Hashable { var key: MediaKey; var episode: EpisodeRef?; var day: Date }
        struct Play { var key: MediaKey; var day: Date; var minutes: Int }
        var seen = Set<PlayID>()
        var plays: [Play] = []
        // Newest first, which the show tie-break below relies on.
        for entry in entries.sorted(by: { $0.watchedAt > $1.watchedAt }) {
            guard entry.watchedAt < upper, lower.map({ entry.watchedAt >= $0 }) ?? true else { continue }
            let day = calendar.startOfDay(for: entry.watchedAt)
            guard seen.insert(PlayID(key: entry.key, episode: entry.episode, day: day)).inserted else { continue }
            let fallback = entry.key.type == .movie ? Self.defaultFilmMinutes : Self.defaultEpisodeMinutes
            let known = items[entry.key]?.runtimeMinutes.flatMap { $0 > 0 ? $0 : nil }
            plays.append(Play(key: entry.key, day: day, minutes: known ?? fallback))
        }

        totalMinutes = plays.reduce(0) { $0 + $1.minutes }
        filmsWatched = plays.filter { $0.key.type == .movie }.count
        let episodePlays = plays.filter { $0.key.type == .show }
        episodesWatched = episodePlays.count
        showsWatched = Set(episodePlays.map(\.key)).count

        // Genres, by watch time.
        var genreMinutes: [String: Int] = [:]
        for play in plays {
            for genre in items[play.key]?.genres ?? [] { genreMinutes[genre.name, default: 0] += play.minutes }
        }
        let attributed = genreMinutes.values.reduce(0, +)
        topGenres = genreMinutes
            .sorted { ($0.value, $1.key) > ($1.value, $0.key) }
            .prefix(5)
            .map { GenreShare(name: $0.key, minutes: $0.value, share: attributed > 0 ? Double($0.value) / Double(attributed) : 0) }

        var minutesByDay: [Date: Int] = [:]
        for play in plays { minutesByDay[play.day, default: 0] += play.minutes }
        let firstTracked = calendar.date(from: DateComponents(year: Self.firstTrackedYear, month: 1, day: 1)) ?? .distantPast
        let dated = plays.filter { $0.day >= firstTracked && minutesByDay[$0.day, default: 0] <= 24 * 60 }
        undatedPlays = plays.count - dated.count

        // By days, then time; ties go to the more recently watched.
        struct Visits { var days = Set<Date>(); var minutes = 0; var last: Int }
        var visits: [MediaKey: Visits] = [:]
        for (index, play) in dated.enumerated() {
            visits[play.key, default: Visits(last: index)].days.insert(play.day)
            visits[play.key]?.minutes += play.minutes
        }
        returnedTo = visits
            .filter { $0.value.days.count > 1 }
            .sorted { a, b in
                (a.value.days.count, a.value.minutes, b.value.last, b.key.description) > (b.value.days.count, b.value.minutes, a.value.last, a.key.description)
            }
            .prefix(5)
            .map { ReturnedTo(key: $0.key, days: $0.value.days.count) }

        // Streak: the longest run of consecutive calendar days.
        let days = Set(dated.map(\.day)).sorted()
        var bestLength = 0
        var bestStart: Date?
        var bestEnd: Date?
        var runLength = 0
        var runStart: Date?
        var previous: Date?
        for day in days {
            if let previous, calendar.dateComponents([.day], from: previous, to: day).day == 1 {
                runLength += 1
            } else {
                runLength = 1
                runStart = day
            }
            if runLength > bestLength {
                bestLength = runLength
                bestStart = runStart
                bestEnd = day
            }
            previous = day
        }
        longestStreak = bestLength
        longestStreakStart = bestStart
        longestStreakEnd = bestEnd

        // Busiest weekday, by watch time (the earlier weekday wins a tie).
        var weekdayMinutes: [Int: Int] = [:]
        for play in dated { weekdayMinutes[calendar.component(.weekday, from: play.day), default: 0] += play.minutes }
        busiestWeekday = weekdayMinutes.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key

        // Histogram: months for a year, weeks for 30 days, months (or years past two) for everything.
        let earliest = days.first
        let granularity: Granularity
        switch period {
        case .thisYear: granularity = .month
        case .last30Days: granularity = .week
        case .allTime:
            let months = earliest.flatMap { calendar.dateComponents([.month], from: $0, to: now).month } ?? 0
            granularity = months > 24 ? .year : .month
        }
        histogramGranularity = granularity
        let component: Calendar.Component = granularity == .week ? .weekOfYear : granularity == .month ? .month : .year
        func bucketStart(_ date: Date) -> Date { calendar.dateInterval(of: component, for: date)?.start ?? date }
        if let first = period == .thisYear ? year?.start : lower ?? earliest {
            // A year shows all twelve months, so the bars keep their place as the year fills in.
            let last = period == .thisYear ? (year?.end ?? now).addingTimeInterval(-1) : now
            let currentStart = bucketStart(now)
            var minutesByBucket: [Date: Int] = [:]
            for play in dated { minutesByBucket[bucketStart(play.day), default: 0] += play.minutes }
            var buckets: [Bucket] = []
            var cursor = bucketStart(first)
            while cursor <= last {
                buckets.append(Bucket(start: cursor, minutes: minutesByBucket[cursor] ?? 0, isCurrent: cursor == currentStart))
                guard let next = calendar.date(byAdding: component, value: 1, to: cursor) else { break }
                cursor = next
            }
            histogram = buckets
        } else {
            histogram = []
        }
    }

    /// "45 minutes", "20 hours" or "3 days 4 hours": the hero line.
    public static func durationText(minutes: Int) -> String {
        func unit(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
        let hours = minutes / 60
        if hours >= 48 {
            let rest = hours % 24
            return rest == 0 ? unit(hours / 24, "day") : "\(unit(hours / 24, "day")) \(unit(rest, "hour"))"
        }
        if hours >= 1 { return unit(hours, "hour") }
        return unit(minutes, "minute")
    }
}

extension WatchStats {
    /// The lines behind the histogram, in minutes: from nothing to the longest bar, four steps at most, each of them a length
    /// people say. Chosen by the chart itself they fell on half hours, and read "0h, 0h, 1h, 1h, 2h".
    public static func histogramMarks(longest minutes: Int) -> [Int] {
        let longest = max(minutes, 1)
        var steps = [5, 10, 15, 30, 60, 120, 300]
        while steps[steps.count - 1] * 4 < longest { steps.append(steps[steps.count - 1] * 2) }
        let step = steps.first { $0 * 4 >= longest } ?? 60
        return Array(stride(from: 0, through: (longest + step - 1) / step * step, by: step))
    }

    /// "30m", "2h", "1h30".
    public static func histogramLabel(_ minutes: Int) -> String {
        let (hours, rest) = minutes.quotientAndRemainder(dividingBy: 60)
        if hours == 0 { return minutes == 0 ? "0" : "\(rest)m" }
        return rest == 0 ? "\(hours)h" : "\(hours)h\(rest)"
    }
}
