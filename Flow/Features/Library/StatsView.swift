import SwiftUI
import Charts
import FlowKit

/// "Your watching in Marquee": watching statistics computed from the tracker's history.
struct StatsView: View {
    /// How much history to pull; a Trakt account can hold far more than anyone's stats need.
    private static let historyLimit = 2000
    /// Titles to look up for runtimes and genres, most recent first. Anything beyond uses default runtimes.
    private static let hydrateLimit = 300
    /// Titles looked up for the first, quick pass.
    private static let quickHydrateLimit = 40

    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var period: StatsPeriod = .thisYear
    @State private var entries: [HistoryEntry] = []
    @State private var items: [MediaKey: MediaItem] = [:]
    @State private var stats: WatchStats?
    @State private var loading = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.l) {
                BrowseHead("Stats")
                BrowseToolbar { periodPicker }
                if loading {
                    placeholder
                } else if entries.isEmpty {
                    BrowseEmpty(title: "No History Yet",
                                message: "Watch something, or connect Trakt or Simkl in Settings → Account, and your stats appear here.")
                } else if let stats, !stats.isEmpty {
                    content(stats)
                } else {
                    BrowseEmpty(title: "Nothing Watched",
                                message: "There's no history for \(period.title.lowercased()). Try another period.")
                }
            }
            .padding(.bottom, Theme.Space.xl)
        }
        .scrollIndicators(.hidden)
        .browsePage("Stats")
        .task(id: model.contentVersion) { await load() }
        .onChange(of: period) { _, _ in recompute() }
    }

    // MARK: Loading

    private func load() async {
        // The history the library already synced paints first, from a handful of lookups. The full pull
        // (up to 2000 plays over the network, then 300 title lookups) refines it a moment later, instead
        // of the page sitting on a placeholder until all of that finishes.
        if entries.isEmpty, !model.history.isEmpty {
            await show(model.history, hydrating: Self.quickHydrateLimit)
        }
        let fetched = (try? await model.tracker.history(limit: Self.historyLimit)) ?? []
        await show(fetched.isEmpty ? model.history : fetched, hydrating: Self.hydrateLimit)
    }

    private func show(_ history: [HistoryEntry], hydrating limit: Int) async {
        guard !Task.isCancelled else { return }
        var seen = Set<MediaKey>()
        let keys = history.map(\.key).filter { seen.insert($0).inserted }
        let hydrated = await model.hydrate(keys, limit: limit, forStats: true)
        // Cancelled (the library refreshed or the page went away): partial, and a newer task is coming.
        guard !Task.isCancelled else { return }
        entries = history
        items = Dictionary(hydrated.compactMap { item in item.key.map { ($0, item) } }, uniquingKeysWith: { a, _ in a })
        recompute()
        loading = false
    }

    private func recompute() {
        stats = WatchStats(period: period, entries: entries, items: items)
    }

    // MARK: Sections

    private var periodPicker: some View {
        HStack {
            SegmentedTabs(options: StatsPeriod.allCases.map { (value: $0, title: $0.title) }, selection: $period)
            Spacer(minLength: 0)
        }
    }

    private func content(_ stats: WatchStats) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.section) {
            // Only the figures roll. A fade had one period's bars and genres showing through the other's.
            hero(stats).animation(Theme.Motion.state, value: stats)
            Group {
                if !stats.histogram.isEmpty { histogram(stats) }
                if !stats.topGenres.isEmpty { genres(stats) }
                returnedTo(stats)
                if stats.longestStreak > 0 { habits(stats) }
            }
            .id(stats.period)
            .transition(.identity)
            .transaction(value: stats.period) { $0.animation = nil }
        }
    }

    private func hero(_ stats: WatchStats) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                // Another sentence, not another value of this one: a fade showed the longer one's end past the shorter one's.
                Text(Self.lead(for: stats.period))
                    .contentTransition(.identity)
                    .transaction { $0.animation = nil }
                    .font(Theme.Typeface.reading)
                    .foregroundStyle(Theme.Palette.muted)
                Text(WatchStats.durationText(minutes: stats.totalMinutes))
                    .font(Theme.Typeface.titleFace(56, .largeTitle))
                    .foregroundStyle(Theme.Palette.red)
                    // One line for every period: a second one moved the page, and its digits rolled over the row below.
                    .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                    .minimumScaleFactor(0.5)
                    .contentTransition(.numericText())
            }
            .accessibilityElement(children: .combine)
            tiles {
                StatTile(value: stats.filmsWatched.formatted(), label: stats.filmsWatched == 1 ? "Film" : "Films")
                StatTile(value: stats.episodesWatched.formatted(), label: stats.episodesWatched == 1 ? "Episode" : "Episodes")
                StatTile(value: stats.showsWatched.formatted(), label: stats.showsWatched == 1 ? "Show" : "Shows")
            }
        }
        .padding(.horizontal, Theme.Space.gutter)
    }

    private func histogram(_ stats: WatchStats) -> some View {
        let unit = Self.chartUnit(stats.histogramGranularity)
        let crowded = stats.histogram.count > 12
        let marks = WatchStats.histogramMarks(longest: stats.histogram.map(\.minutes).max() ?? 0)
        return VStack(alignment: .leading, spacing: Theme.Space.s) {
            SectionHead(Self.histogramTitle(stats.histogramGranularity))
            Chart(stats.histogram) { bucket in
                BarMark(x: .value("Date", bucket.start, unit: unit), y: .value("Minutes", bucket.minutes),
                        // One or two bars would otherwise take the whole width between them.
                        width: stats.histogram.count < 4 ? .fixed(72 * Theme.scale) : .automatic)
                    .foregroundStyle(bucket.isCurrent ? Theme.Palette.red : Theme.Palette.fg)
                    .cornerRadius(4 * Theme.scale, style: .continuous)
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: unit, count: crowded ? 3 : 1)) { value in
                    AxisValueLabel(centered: true) {
                        if let date = value.as(Date.self) { Text(date, format: Self.axisFormat(stats.histogramGranularity, crowded: crowded)) }
                    }
                    .foregroundStyle(Theme.Palette.muted)
                }
            }
            .chartYScale(domain: 0...(marks.last ?? 60))
            .chartYAxis {
                AxisMarks(position: .leading, values: marks) { value in
                    AxisGridLine().foregroundStyle(Theme.Palette.tint3)
                    AxisValueLabel {
                        if let minutes = value.as(Int.self) { Text(WatchStats.histogramLabel(minutes)) }
                    }
                    .foregroundStyle(Theme.Palette.muted)
                }
            }
            .frame(height: 180 * Theme.scale)
            .statFocus()
            .padding(.horizontal, Theme.Space.gutter)
            if stats.undatedPlays > 0 {
                Text(stats.undatedPlays == 1
                     ? "1 play isn’t shown here, because it was logged without the day you watched it."
                     : "\(stats.undatedPlays.formatted()) plays aren’t shown here, because they were logged without the day you watched them.")
                    .font(Theme.Typeface.caption)
                    .foregroundStyle(Theme.Palette.muted)
                    .padding(.horizontal, Theme.Space.gutter)
            }
        }
    }

    private static func chartUnit(_ granularity: WatchStats.Granularity) -> Calendar.Component {
        switch granularity {
        case .week: return .weekOfYear
        case .month: return .month
        case .year: return .year
        }
    }

    private static func histogramTitle(_ granularity: WatchStats.Granularity) -> String {
        switch granularity {
        case .week: return "Hours by Week"
        case .month: return "Hours by Month"
        case .year: return "Hours by Year"
        }
    }

    private static func axisFormat(_ granularity: WatchStats.Granularity, crowded: Bool) -> Date.FormatStyle {
        switch granularity {
        case .week: return .dateTime.month(.abbreviated).day()
        case .month: return crowded ? .dateTime.month(.abbreviated) : .dateTime.month(.narrow)
        case .year: return .dateTime.year()
        }
    }

    private func genres(_ stats: WatchStats) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            SectionHead("Top Genres")
            VStack(spacing: 0) {
                ForEach(stats.topGenres, id: \.id) { genre in
                    GenreRow(genre: genre)
                }
            }
            .statFocus()
            .padding(.horizontal, Theme.Space.gutter)
        }
    }

    @ViewBuilder
    private func returnedTo(_ stats: WatchStats) -> some View {
        let titles = stats.returnedTo.compactMap { title in items[title.key].map { ReturnedTitle(item: $0, days: title.days) } }
        if !titles.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                SectionHead("You Kept Coming Back To")
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: Theme.Space.card) {
                        ForEach(titles) { title in
                            PosterFilmCard(item: title.item, context: "stats", note: "\(title.days) days")
                        }
                    }
                    .padding(.horizontal, Theme.Space.gutter)
                    .padding(.vertical, Platform.isTV ? 36 : 6)
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned)
                .scrollClipDisabled()
                .pagingArrows(ids: titles.map(\.id), itemWidth: Platform.posterWidth + Theme.Space.card)
            }
        }
    }

    private func habits(_ stats: WatchStats) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            SectionHead("Habits")
            tiles {
                StatTile(value: Self.days(stats.longestStreak), label: "Longest Streak", detail: streakRange(stats))
                StatTile(value: Self.weekdayName(stats.busiestWeekday), label: "Favourite Day")
            }
            .padding(.horizontal, Theme.Space.gutter)
        }
    }

    private func streakRange(_ stats: WatchStats) -> String? {
        guard let start = stats.longestStreakStart, let end = stats.longestStreakEnd, stats.longestStreak > 1 else { return nil }
        let format: Date.FormatStyle = stats.period == .allTime ? .dateTime.month(.abbreviated).day().year() : .dateTime.month(.abbreviated).day()
        return "\(start.formatted(format)) – \(end.formatted(format))"
    }

    private static func lead(for period: StatsPeriod) -> String {
        switch period {
        case .thisYear: return "This year you've watched"
        case .last30Days: return "In the last 30 days you've watched"
        case .allTime: return "In total you've watched"
        }
    }

    private static func days(_ count: Int) -> String { count == 1 ? "1 day" : "\(count) days" }

    private static func weekdayName(_ weekday: Int?) -> String {
        let symbols = Calendar.current.weekdaySymbols
        guard let weekday, symbols.indices.contains(weekday - 1) else { return "–" }
        return symbols[weekday - 1]
    }

    /// A row of figures; stacked at accessibility text sizes, where three across would truncate.
    private func tiles<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: Theme.Space.xs))
            // Apple TV's ring round the chosen one stands clear of it on both sides.
            : AnyLayout(HStackLayout(alignment: .top, spacing: Platform.isTV ? Theme.Space.xl : Theme.Space.xs))
        return layout { content() }
    }

    // MARK: Loading placeholder

    private var placeholder: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            Capsule().fill(Theme.Palette.tint1).frame(width: 260 * Theme.scale, height: 44 * Theme.scale)
            HStack(spacing: Theme.Space.xs) {
                ForEach(0..<3, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.Palette.tint1).frame(height: 84 * Theme.scale)
                }
            }
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.Palette.tint1).frame(height: 230 * Theme.scale)
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.Palette.tint1).frame(height: 200 * Theme.scale)
        }
        .padding(.horizontal, Theme.Space.gutter)
        .shimmering()
        .accessibilityHidden(true)
    }
}

private struct ReturnedTitle: Identifiable {
    let item: MediaItem
    let days: Int
    var id: String { item.id }
}

/// One number and its name beneath. The hours above are the page's one figure in the mark colour; these are ink.
private struct StatTile: View {
    let value: String
    let label: String
    var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xxs) {
            Text(value)
                .font(Theme.Typeface.titleFace(40, .largeTitle).monospacedDigit())
                .foregroundStyle(Theme.Palette.fg)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .contentTransition(.numericText())
            Text(label)
                .font(Theme.Typeface.headline)
                .foregroundStyle(Theme.Palette.muted)
                .lineLimit(1)
            if let detail {
                Text(detail)
                    .font(Theme.Typeface.caption)
                    .foregroundStyle(Theme.Palette.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .statFocus()
    }
}

/// A genre's name and its share.
private struct GenreRow: View {
    let genre: WatchStats.GenreShare

    private var percent: String { genre.share.formatted(.percent.precision(.fractionLength(0))) }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(genre.name).font(Theme.Typeface.rowTitle).lineLimit(1)
            Spacer(minLength: Theme.Space.s)
            Text(percent).font(Theme.Typeface.body.monospacedDigit()).foregroundStyle(Theme.Palette.muted)
        }
        .padding(.vertical, Theme.Space.xs)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(genre.name), \(percent)")
    }
}

private extension View {
    /// Apple TV scrolls by moving focus, so content that isn't focusable would be skipped past; the cells take focus
    /// and show it as a thick ring in the action colour.
    @ViewBuilder func statFocus() -> some View {
        #if os(tvOS)
        // The ring stands clear of the words, which have no card round them.
        padding(Theme.Space.s).modifier(StatFocusFrame()).padding(-Theme.Space.s)
        #else
        self
        #endif
    }
}

#if os(tvOS)
private struct StatFocusFrame: ViewModifier {
    // Not the environment's isFocused: with a plain focusable() it stays false, and nothing on screen looked selected.
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .focusable()
            .focused($focused)
            .overlay {
                RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                    .strokeBorder(Theme.Palette.focus, lineWidth: Theme.Rule.focus)
                    .opacity(focused ? 1 : 0)
            }
            .animation(reduceMotion ? .easeOut(duration: 0.12) : Theme.Motion.snappySpring, value: focused)
    }
}
#endif
