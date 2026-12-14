import SwiftUI
import FlowKit

/// What's new and what's next from the shows and films you follow, day by day.
struct CalendarView: View {
    @Environment(AppModel.self) private var model
    @State private var entries: [CalendarEntry]?
    #if !os(tvOS)
    @State private var icsURL: URL?
    #endif

    /// Air dates are calendar days, not instants: keep them in UTC so a 9pm local evening doesn't shift the day.
    static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private var today: Date {
        Self.utc.date(from: Calendar.current.dateComponents([.year, .month, .day], from: Date())) ?? Date()
    }

    private func day(of entry: CalendarEntry) -> Date { Self.utc.startOfDay(for: entry.date) }

    private var justAired: [CalendarEntry] {
        (entries ?? []).filter { day(of: $0) < today }.reversed()
    }

    private var upcomingDays: [CalendarDay] {
        let upcoming = (entries ?? []).filter { day(of: $0) >= today }
        let grouped = Dictionary(grouping: upcoming, by: day(of:))
        return grouped.keys.sorted().map { CalendarDay(date: $0, entries: grouped[$0] ?? []) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.l) {
                BrowseHead("Upcoming")
                if !model.metadataSource.hasDiscovery {
                    NeedsTMDBView(title: "Release Dates Need TMDB",
                                  line: "Air dates for new episodes and films come from TMDB. Add a free key in Settings → Metadata to see what's coming.")
                        .padding(.top, Theme.Space.xl)
                } else if let entries {
                    if entries.isEmpty {
                        BrowseEmpty(title: "Nothing Coming Up",
                                    message: "New episodes of the shows in your library, and films on your watchlist, appear here as their dates approach.")
                    } else {
                        if !justAired.isEmpty { justAiredSection }
                        ForEach(upcomingDays) { day in
                            daySection(day)
                        }
                        #if !os(tvOS)
                        if let icsURL {
                            ShareLink(item: icsURL) { Text("Add All to Calendar") }
                                .buttonStyle(GlassButtonStyle(compact: true))
                                .padding(.horizontal, Theme.Space.gutter)
                        }
                        #endif
                    }
                } else {
                    placeholder
                }
            }
            .padding(.bottom, Theme.Space.xl)
        }
        .scrollIndicators(.hidden)
        .browsePage("Upcoming")
        .holdsFocusWhileLoading(entries == nil && model.metadataSource.hasDiscovery)
        .task(id: model.contentVersion) {
            let loaded = await model.calendar()
            withAnimation(Theme.Motion.state) { entries = loaded }
        }
        .refreshable { entries = await model.calendar() }
        #if !os(tvOS)
        // One file with every upcoming event, as the website's Add All to Calendar. Aired entries are left out.
        .onChange(of: entries) { icsURL = CalendarExport.icsFile(for: upcomingDays.flatMap(\.entries)) }
        #endif
    }

    // MARK: Sections

    private var justAiredSection: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            SectionHead("Just Aired")
            VStack(spacing: 0) {
                ForEach(justAired) { entry in CalendarRow(entry: entry, dayLabel: relativeDay(day(of: entry))) }
            }
            .padding(.horizontal, Theme.Space.rowGutter)
        }
    }

    private func daySection(_ day: CalendarDay) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            SectionHead(relativeDay(day.date))
            VStack(spacing: 0) {
                ForEach(day.entries) { entry in CalendarRow(entry: entry, dayLabel: nil) }
            }
            .padding(.horizontal, Theme.Space.rowGutter)
        }
    }

    private var placeholder: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            Capsule().fill(Theme.Palette.tint1).frame(width: 140, height: 22)
            ForEach(0..<4, id: \.self) { _ in
                RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.Palette.tint1).frame(height: Platform.isTV ? 160 : 84)
            }
        }
        .padding(.horizontal, Theme.Space.gutter)
        .shimmering()
        .accessibilityHidden(true)
    }

    // MARK: Dates

    private func relativeDay(_ date: Date) -> String {
        let days = Self.utc.dateComponents([.day], from: today, to: date).day ?? 0
        switch days {
        case 0: return "Today"
        case 1: return "Tomorrow"
        case -1: return "Yesterday"
        case 2...6, -6 ... -2: return Self.format(date, "EEEE")
        default: return Self.format(date, "MMM d")
        }
    }

    private static let formatLock = NSLock()
    nonisolated(unsafe) private static var formatters: [String: DateFormatter] = [:]

    static func format(_ date: Date, _ template: String) -> String {
        let key = "\(Locale.current.identifier)|\(template)"
        return formatLock.withLock {
            let formatter: DateFormatter
            if let cached = formatters[key] {
                formatter = cached
            } else {
                let created = DateFormatter()
                created.timeZone = utc.timeZone
                created.setLocalizedDateFormatFromTemplate(template)
                formatters[key] = created
                formatter = created
            }
            return formatter.string(from: date)
        }
    }
}

struct CalendarDay: Identifiable {
    let date: Date
    let entries: [CalendarEntry]
    var id: Date { date }
}

/// One episode or film as a row: its still, then what it is and when. Aired episodes play straight away.
private struct CalendarRow: View {
    let entry: CalendarEntry
    /// Set for entries listed outside their own day heading (Just Aired).
    let dayLabel: String?
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if entry.hasAired {
                Button { Task { await model.play(entry.item, episode: entry.episode) } } label: { content }
            } else {
                NavigationLink(value: Route.detail(entry.item, zoom: "calendar-\(entry.id)")) { content }
            }
        }
        .buttonStyle(BrowseRowStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.spoken(model: model, day: dayLabel))
        .accessibilityAddTraits(.isButton)
        .contextMenu {
            Button { model.navigate(to: .detail(entry.item)) } label: { Label("Go to Details", systemImage: "info.circle") }
            #if !os(tvOS)
            if !entry.hasAired { AddToCalendarButton(item: entry.item, episode: entry.episode, date: entry.date) }
            #endif
            MediaContextMenu(item: entry.item)
        }
    }

    private var stillWidth: CGFloat { Platform.isPhone ? 112 : 144 * Theme.scale }

    private var line: some View {
        // Under Just Aired every row is new, so "New" would only repeat the heading; a premiere still says so.
        let label = dayLabel != nil && entry.label == "New" ? nil : entry.label
        let rest = [dayLabel, entry.meta].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        return HStack(spacing: 0) {
            if let label {
                Text(label).rowInk(Theme.Palette.red)
                if !rest.isEmpty { Text(" · ").rowInk(Theme.Palette.faint) }
            }
            Text(rest).rowInk(Theme.Palette.muted)
        }
    }

    private var content: some View {
        HStack(spacing: Theme.Space.m) {
            RowThumb(url: TMDBImage.url(entry.episode?.stillPath, size: .still) ?? entry.item.smallBackdropURL ?? entry.item.tmdbPosterURL,
                     title: entry.item.title, width: stillWidth, height: stillWidth * 9 / 16)
            // The title, then one quiet line under it, as on every card: what is special about it in red, the day when
            // the row is not under its own day, then the episode. The title has the row's whole width.
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.item.title).font(Theme.Typeface.rowTitle).lineLimit(1)
                line
                    .font(Theme.Typeface.facts)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }
}

@MainActor
private extension CalendarEntry {
    /// What is special about it, if anything: a premiere, a film's release day, or a new episode.
    var label: String? {
        guard let episode else { return hasAired ? "Out Now" : "Release" }
        if episode.number == 1 { return episode.season == 1 ? "Series Premiere" : "Season Premiere" }
        return hasAired ? "New" : nil
    }

    /// The line under the title: an episode's code and name ("S3 E3 · Glass House", written as on every card), or a
    /// film's year and genre.
    var meta: String {
        if let episode { return [episode.shortCode, episode.title].filter { !$0.isEmpty }.joined(separator: " · ") }
        return item.shortMeta
    }

    func isWatched(in model: AppModel) -> Bool {
        guard let episode else { return false }
        return model.isEpisodeWatched(item, episode.ref)
    }

    func spoken(model: AppModel, day: String?) -> String {
        var extra: [String] = []
        if let label { extra.append(label) }
        if let day { extra.append(day) }
        if isWatched(in: model) { extra.append("watched") }
        return Reel.spokenListing(title: item.title, episode: episode?.ref, extra: extra)
    }
}
