import SwiftUI
import FlowKit

struct LibraryView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.section) {
                #if os(tvOS)
                TabRootHead(title: "Library", note: watchedNote) { refreshButton }
                #else
                BrowseHead("Library", note: watchedNote)
                #endif
                // First on a phone and on Apple TV, where everything above it is a scroll or a press of the remote away.
                if Platform.isPhone || Platform.isTV { ContinueWatchingShelf(title: "Continue Watching") }
                index
                // Reads the downloads and the lists itself, so this page doesn't redraw with every download tick.
                LibraryEmptyState()

                if !Platform.isPhone && !Platform.isTV { ContinueWatchingShelf(title: "Continue Watching") }
                LibraryKeysShelf(title: "Watchlist", keys: model.watchlistKeys, route: .library(.watchlist))
                LibraryKeysShelf(title: "Watch History", keys: model.watchedKeys, route: .library(.history))
                LibraryKeysShelf(title: "Favourites", keys: model.favouriteKeys, route: .library(.favourites))

                ForEach(model.settings.shelves.filter { shelf in
                    switch shelf.source {
                    case .traktList, .mdblist, .mediaServerLibrary: return true
                    default: return false
                    }
                }) { shelf in
                    ShelfView(shelf: shelf, inLibraryTab: true)
                }
                // Every connected server's libraries, including those kept off Home: this tab is where everything you have is.
                ServerLibrariesIndex(servers: model.mediaServers.map(\.config))
            }
            .padding(.bottom, Theme.Space.l)
        }
        .browsePage("Library", root: true)
        .refreshable { await model.refreshLibrary(force: true) }
    }

    private var watchedNote: String { "\(model.watchedKeys.count.formatted()) watched" }

    private var refreshButton: some View {
        Button { Task { await model.refreshLibrary(force: true) } } label: {
            Label(model.isSyncing ? "Syncing…" : "Refresh Library", systemImage: "arrow.clockwise")
        }
        .buttonStyle(GlassButtonStyle(compact: true))
        .disabled(model.isSyncing)
    }

    private struct Entry: Identifiable {
        let title: String
        let subtitle: String
        let symbol: String
        let route: Route
        var id: String { title }
    }

    private var entries: [Entry] {
        let teams = model.settings.sports.followedTeams.count
        var items: [Entry] = [
            Entry(title: "Upcoming", subtitle: "New episodes and releases", symbol: "calendar", route: .calendar),
            Entry(title: "Sports", subtitle: teams == 0 ? "Follow your teams" : teams == 1 ? "1 team followed" : "\(teams) teams followed",
                  symbol: "sportscourt", route: .sports),
            Entry(title: "History", subtitle: Self.historySubtitle(model.watchedKeys.count), symbol: "clock.arrow.circlepath", route: .library(.history)),
            Entry(title: "Stats", subtitle: "Your watching", symbol: "chart.bar", route: .stats),
        ]
        // The subtitle (how many are saved) is filled in by `DownloadsRow`.
        if Platform.supportsDownloads {
            items.append(Entry(title: "Downloads", subtitle: "Watch offline", symbol: "arrow.down.circle", route: .downloads))
        }
        return items
    }

    /// Counts titles, which is what the History list holds; before anything is known it says what the page is.
    private static func historySubtitle(_ count: Int) -> String {
        count == 0 ? "Watched titles" : count == 1 ? "1 title" : "\(count.formatted()) titles"
    }

    /// The pages behind the Library: each a symbol in a tinted square, its name and what is in it.
    private var index: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            LazyVGrid(columns: SearchView.listColumns, alignment: .leading, spacing: 0) {
                ForEach(entries) { entry in
                    if entry.route == .downloads {
                        DownloadsRow(symbol: entry.symbol)
                    } else {
                        IndexLink(symbol: entry.symbol, title: entry.title, subtitle: entry.subtitle, route: entry.route)
                    }
                }
            }
            .padding(.horizontal, Theme.Space.gutter)
            #if !os(tvOS)
            // Refresh sits under the rows it refreshes instead of in a row of its own.
            refreshButton
                .padding(.horizontal, Theme.Space.gutter)
                .padding(.top, Theme.Space.xs)
            #endif
        }
    }
}

/// A row that opens one of the Library's pages.
private struct IndexLink: View {
    let symbol: String
    let title: String
    let subtitle: String
    let route: Route

    var body: some View {
        NavigationLink(value: route) {
            HStack(spacing: Theme.Space.s) {
                RowIcon(systemName: symbol)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(Theme.Typeface.rowTitle).lineLimit(1)
                    Text(subtitle).font(Theme.Typeface.caption).rowInk(Theme.Palette.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
                RowChevron()
            }
            .frame(minHeight: 44 * Theme.scale)
        }
        .buttonStyle(BrowseRowStyle())
        .accessibilityLabel("\(title), \(subtitle)")
    }
}

/// The Downloads row. The manager reports progress many times a second while something downloads,
/// so only this small view watches it, not the whole Library page.
private struct DownloadsRow: View {
    let symbol: String

    var body: some View {
        let saved = DownloadManager.shared.items.filter { $0.state == .finished }.count
        IndexLink(symbol: symbol, title: "Downloads", subtitle: saved > 0 ? "\(saved) saved" : "Watch offline", route: .downloads)
    }
}

/// Shown only when there is genuinely nothing to show: no resume points, lists, history, saved downloads or media server
/// (whose libraries are listed further down the page).
private struct LibraryEmptyState: View {
    @Environment(AppModel.self) private var model

    private var isEmpty: Bool {
        guard model.continueWatching.isEmpty, model.watchlistKeys.isEmpty, model.favouriteKeys.isEmpty,
              model.watchedKeys.isEmpty, model.mediaServers.isEmpty, !model.isSyncing else { return false }
        return !Platform.supportsDownloads || DownloadManager.shared.items.isEmpty
    }

    var body: some View {
        if isEmpty {
            BrowseEmpty(title: "Your Library Is Empty",
                        message: "Add titles to your watchlist, or connect Trakt, Simkl or MDBList in Settings → Account.")
        }
    }
}

/// A row of titles from tracker keys (watchlist, history, favourites).
struct LibraryKeysShelf: View {
    let title: String
    let keys: [MediaKey]
    let route: Route
    @Environment(AppModel.self) private var model
    @State private var items: [MediaItem] = []

    var body: some View {
        // Not a bare Group: a Group with no children never appears, so its task would never run.
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            if !items.isEmpty {
                SectionHeader(title, route: route, note: keys.count.formatted(), linkOnTV: false)
                PosterRow(items: items, context: "library-\(title)", showAll: route, title: title)
            }
        }
        .task(id: keys) {
            let loaded = await model.hydrate(Array(keys.prefix(20)))
            // Cancelled (the keys changed or the tab went away): the result is partial, and a newer task is coming.
            guard !Task.isCancelled, loaded != items else { return }
            withAnimation(Theme.Motion.state) { items = loaded }
        }
    }
}

/// Full list for a library section. History is dated rows, as on the website; the others are poster grids.
struct LibraryListView: View {
    let list: LibraryList
    @Environment(AppModel.self) private var model
    @State private var items: [MediaItem] = []
    @State private var loading = true
    @State private var filter: MediaType?

    var body: some View {
        let visibleItems = filtered
        return ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                BrowseHead(list.title, note: loading ? nil : "\(visibleItems.count.formatted()) \(visibleItems.count == 1 ? "title" : "titles")")
                BrowseToolbar {
                    HStack {
                        SegmentedTabs(options: [(value: MediaType?.none, title: "All"),
                                                (value: MediaType?.some(.movie), title: "Movies"),
                                                (value: MediaType?.some(.show), title: "Shows")],
                                      selection: $filter)
                        Spacer(minLength: 0)
                    }
                }
                if loading {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
                } else if visibleItems.isEmpty {
                    BrowseEmpty(title: "Nothing Here Yet", message: "Titles you add to \(list.title) appear in this list.")
                } else if list == .history, !model.history.isEmpty {
                    HistoryRows(entries: model.history, items: visibleItems)
                } else {
                    grid(visibleItems)
                }
            }
            .padding(.bottom, Theme.Space.l)
        }
        .browsePage(list.title)
        .task(id: model.contentVersion) {
            let keys = self.keys
            // The first screenful appears as soon as it's ready; the rest fills in behind it. Waiting for
            // all 300 meant one slow lookup held up the whole page.
            if items.isEmpty {
                let first = await model.hydrate(Array(keys.prefix(Self.firstBatch)), limit: Self.firstBatch)
                guard !Task.isCancelled else { return }
                items = first
                loading = false
            }
            let loaded = await model.hydrate(keys, limit: 300)
            guard !Task.isCancelled else { return }
            if loaded != items { items = loaded }
            loading = false
        }
    }

    private static let firstBatch = 24

    /// The watchlist can be rearranged on iOS 27 (drag a poster); every other list, and earlier systems, are a plain grid.
    @ViewBuilder
    private func grid(_ visibleItems: [MediaItem]) -> some View {
        #if os(iOS) && compiler(>=6.4)
        if #available(iOS 27.0, *), list == .watchlist, filter == nil {
            ReorderableWatchlistGrid(items: $items) { moving, target in
                let current = items.compactMap(\.key)
                let arranged = WatchlistOrder.moving(moving, before: target, in: current)
                model.watchlistOrder = arranged
                let byKey = Dictionary(items.compactMap { item in item.key.map { ($0, item) } }, uniquingKeysWith: { first, _ in first })
                withAnimation(Theme.Motion.state) { items = arranged.compactMap { byKey[$0] } }
            }
        } else {
            PosterGrid(items: visibleItems)
        }
        #else
        PosterGrid(items: visibleItems)
        #endif
    }

    private var filtered: [MediaItem] { filter.map { t in items.filter { $0.type == t } } ?? items }

    private var keys: [MediaKey] {
        switch list {
        case .watchlist: return WatchlistOrder.applying(model.watchlistOrder, to: model.watchlistKeys)
        case .favourites: return model.favouriteKeys
        case .continueWatching: return model.continueWatching.map(\.key)
        case .history: return model.watchedKeys
        }
    }
}

/// Everything watched, newest first, under day headings: when (mono), a small still, what it was and its line.
private struct HistoryRows: View {
    let entries: [HistoryEntry]
    let items: [MediaItem]
    /// Enough to scroll for a long while without laying out a whole Trakt account.
    private static let limit = 400

    var body: some View {
        let byKey = Dictionary(items.compactMap { item in item.key.map { ($0, item) } }, uniquingKeysWith: { first, _ in first })
        let shown = entries.sorted { $0.watchedAt > $1.watchedAt }.filter { byKey[$0.key] != nil }.prefix(Self.limit)
        let days = Dictionary(grouping: shown) { Calendar.current.startOfDay(for: $0.watchedAt) }
        LazyVStack(alignment: .leading, spacing: Theme.Space.m) {
            ForEach(days.keys.sorted(by: >), id: \.self) { day in
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    SectionHead(Self.dayTitle(day))
                    LazyVStack(spacing: 0) {
                        ForEach(days[day] ?? []) { entry in
                            if let item = byKey[entry.key] { HistoryRow(entry: entry, item: item) }
                        }
                    }
                    .padding(.horizontal, Theme.Space.gutter)
                }
            }
        }
    }

    private static func dayTitle(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }
}

private struct HistoryRow: View {
    let entry: HistoryEntry
    let item: MediaItem

    var body: some View {
        NavigationLink(value: Route.detail(item)) {
            HStack(spacing: Theme.Space.m) {
                Text(entry.watchedAt.formatted(date: .omitted, time: .shortened))
                    .font(Theme.Typeface.facts)
                    .rowInk(Theme.Palette.muted)
                    .lineLimit(1)
                    .frame(width: 70 * Theme.scale, alignment: .leading)
                RowThumb(url: item.smallBackdropURL ?? item.tmdbPosterURL, title: item.title, width: 96 * Theme.scale, height: 54 * Theme.scale)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).font(Theme.Typeface.rowTitle).lineLimit(1)
                    Text(meta).font(Theme.Typeface.facts).rowInk(Theme.Palette.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
                RowChevron()
            }
        }
        .buttonStyle(BrowseRowStyle())
        .accessibilityLabel(Reel.spokenListing(title: item.title, episode: entry.episode, extra: []))
    }

    /// An episode's code, or a film's year.
    private var meta: String {
        if let episode = entry.episode { return episode.shortCode }
        return [item.year.map(String.init), item.type == .movie ? "Film" : "Series"].compactMap { $0 }.joined(separator: " · ")
    }
}

/// A collection, as the website sets it: the giant name with its film count and years under a 2px rule, the framed
/// still, then every film in release order under a ruled label.
struct CollectionView: View {
    let collectionID: Int
    let name: String
    @Environment(AppModel.self) private var model
    @State private var collection: MediaCollection?
    @State private var failed = false
    @State private var width: CGFloat = Platform.isPhone ? 0 : 1200

    /// "3 films", "2001 – 2003".
    private var factParts: [String] {
        guard let collection else { return [] }
        var parts = [collection.parts.count == 1 ? "1 film" : "\(collection.parts.count) films"]
        let years = collection.parts.compactMap(\.year)
        if let first = years.min(), let last = years.max() { parts.append(first == last ? String(first) : "\(first) – \(last)") }
        return parts
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xl) {
                PageHead(title: collection?.name ?? name, facts: factParts, width: width)
                    .padding(.top, Theme.Space.l)
                if let collection {
                    if collection.backdropPath != nil {
                        Color.clear
                            .aspectRatio(16.0 / 9.0, contentMode: .fit)
                            .overlay(RemoteImage(url: TMDBImage.url(collection.backdropPath, size: .backdropLarge), fallbackTitle: collection.name))
                            .artworkShape()
                            .frame(maxWidth: 560 * Theme.scale, alignment: .leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, Theme.Space.gutter)
                            .accessibilityHidden(true)
                    }
                    RuledSection(title: "Films", paddedContent: false) {
                        PosterGrid(items: collection.parts.sorted { ($0.releaseDate ?? .distantFuture) < ($1.releaseDate ?? .distantFuture) },
                                   context: "collection-\(collectionID)", alwaysYear: true)
                    }
                } else if failed {
                    Text("Couldn't load this collection.")
                        .font(Theme.Typeface.body)
                        .foregroundStyle(Theme.Palette.muted)
                        .padding(.horizontal, Theme.Space.gutter)
                        .padding(.top, Theme.Space.xl)
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, Theme.Space.xxl)
                }
            }
            .padding(.bottom, Theme.Space.xxl)
        }
        .scrollIndicators(.hidden)
        .background(AmbientBackground(url: nil))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { new in
            if abs(new - width) > 0.5 { width = new }
        }
        #if !os(tvOS)
        // The head already shows the name, so the bar stays empty rather than repeat it a few points above.
        .navigationTitle("")
        .inlineNavigationTitle()
        #endif
        .task {
            failed = false
            collection = try? await model.catalog?.collection(collectionID)
            failed = collection == nil && !Task.isCancelled
        }
    }
}

extension AppModel {
    /// The order the viewer arranged their watchlist in, kept on this device and laid over the tracker's list.
    var watchlistOrder: [MediaKey] {
        get { (UserDefaults.standard.stringArray(forKey: "flow.watchlistOrder") ?? []).compactMap(MediaKey.init(string:)) }
        set {
            UserDefaults.standard.set(newValue.map(\.description), forKey: "flow.watchlistOrder")
            // When it was arranged is what a Marquee Account merges by: the later arrangement wins whole.
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "flow.watchlistOrderUpdatedAt")
            scheduleAccountPush()
        }
    }
}

#if os(iOS) && compiler(>=6.4)
/// iOS 27: the watchlist's posters can be lifted and dropped into a new place.
@available(iOS 27.0, *)
private struct ReorderableWatchlistGrid: View {
    @Binding var items: [MediaItem]
    /// The keys being moved, and the one they land before (nil for the end).
    let onMove: ([MediaKey], MediaKey?) -> Void

    var body: some View {
        LazyVGrid(columns: PosterGrid.columns, spacing: Theme.Space.cardRow) {
            ForEach(items) { item in
                PosterFilmCard(item: item, context: "watchlist", width: nil)
            }
            .reorderable()
        }
        .padding(.horizontal, Theme.Space.gutter)
        .reorderContainer(for: MediaItem.self) { difference in
            let moving = difference.sources.compactMap(MediaKey.init(string:))
            switch difference.destination.position {
            case .before(let id): onMove(moving, MediaKey(string: id))
            case .end: onMove(moving, nil)
            }
        }
    }
}
#endif
