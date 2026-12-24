import SwiftUI
import FlowKit

struct LibraryView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            // Each part brings the space above it (`shelfGap`), so that one with nothing to show leaves none.
            VStack(alignment: .leading, spacing: 0) {
                #if os(tvOS)
                TabRootHead(title: "Library") { refreshButton }
                #else
                BrowseHead("Library")
                #endif
                // First on a phone and on Apple TV, where everything above it is a scroll or a press of the remote away.
                if Platform.isPhone || Platform.isTV { ContinueWatchingShelf(title: "Continue Watching").shelfGap() }
                index.shelfGap()
                // Reads the downloads and the lists itself, so this page doesn't redraw with every download tick.
                LibraryEmptyState().shelfGap()

                if !Platform.isPhone && !Platform.isTV { ContinueWatchingShelf(title: "Continue Watching").shelfGap() }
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
            .environment(\.shelfGap, Theme.Space.section)
            .padding(.bottom, Theme.Space.l)
        }
        .browsePage("Library", root: true)
        .refreshable { await model.refreshLibrary(force: true) }
    }

    #if !os(iOS)
    /// Pulling down refreshes on iPhone and iPad; a mouse and a remote can't pull.
    private var refreshButton: some View {
        Button { Task { await model.refreshLibrary(force: true) } } label: {
            Text(model.isSyncing ? "Syncing…" : "Refresh Library")
        }
        .buttonStyle(GlassButtonStyle(compact: true))
        .disabled(model.isSyncing)
    }
    #endif

    private struct Entry: Identifiable {
        let title: String
        let route: Route
        var id: String { title }
    }

    /// Watch History has its own row below, whose title opens the whole of it.
    private var entries: [Entry] {
        var items = [Entry(title: "Upcoming", route: .calendar), Entry(title: "Sports", route: .sports), Entry(title: "Stats", route: .stats)]
        if Platform.supportsDownloads { items.append(Entry(title: "Downloads", route: .downloads)) }
        return items
    }

    /// One line on Apple TV, where there are three pages: in two columns the third sat on a line of its own.
    private var indexColumns: [GridItem] {
        guard Platform.isTV else { return SearchView.listColumns }
        return Array(repeating: GridItem(.flexible(), spacing: Theme.Space.l), count: entries.count)
    }

    /// The pages behind the Library, by name.
    private var index: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            #if !os(tvOS)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: Theme.Space.s)], spacing: Theme.Space.s) {
                ForEach(entries) { entry in LibraryPageCard(title: entry.title, route: entry.route) }
            }
            .padding(.horizontal, Theme.Space.gutter)
            #else
            LazyVGrid(columns: indexColumns, alignment: .leading, spacing: 0) {
                ForEach(entries) { entry in
                    NavigationLink(value: entry.route) { Text(entry.title).font(Theme.Typeface.rowTitle).lineLimit(1) }
                        .buttonStyle(BrowseRowStyle())
                }
            }
            .padding(.horizontal, Theme.Space.rowGutter)
            #endif
            #if os(macOS)
            refreshButton.padding(.horizontal, Theme.Space.gutter)
            #endif
        }
    }
}

#if !os(tvOS)
/// One of the Library's pages: its sign, its name and what is in it now.
private struct LibraryPageCard: View {
    let title: String
    let route: Route
    @Environment(AppModel.self) private var model
    @State private var coming: Int?

    private var symbol: String {
        switch route {
        case .calendar: "calendar"
        case .sports: "trophy"
        case .stats: "chart.bar"
        default: "arrow.down.circle"
        }
    }

    /// Nil while it isn't known: a card never says something that turns out otherwise.
    private var fact: String? {
        func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }
        switch route {
        case .calendar: return coming.map { $0 == 0 ? "Nothing in the next \(model.settings.general.upcomingWithinDays) days" : count($0, "title", "titles") + " soon" }
        case .sports:
            let teams = model.settings.sports.followedTeams.count
            return teams == 0 ? "Follow a team" : count(teams, "team", "teams")
        case .stats: return model.watchedKeys.isEmpty ? "Nothing watched yet" : count(model.watchedKeys.count, "title", "titles") + " watched"
        default:
            let saved = DownloadManager.shared.items.count
            return saved == 0 ? "None saved" : "\(saved) saved"
        }
    }

    var body: some View {
        NavigationLink(value: route) {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                Image(systemName: symbol)
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(Theme.Palette.spot)
                    .frame(height: 24)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(Theme.Typeface.rowTitle).foregroundStyle(Theme.Palette.fg)
                    // Its line is kept while it is empty, so the cards don't grow when it comes.
                    Text(fact ?? " ").font(Theme.Typeface.caption).foregroundStyle(Theme.Palette.muted)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Theme.Space.m)
            .background(Theme.Palette.tint1, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        }
        .buttonStyle(CardButtonStyle(lift: 1.01))
        .accessibilityElement(children: .combine)
        .task(id: model.contentVersion) {
            guard case .calendar = route else { return }
            let found = await model.upcoming().count
            if !Task.isCancelled { coming = found }
        }
    }
}
#endif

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
    @Environment(\.arrivalAnimation) private var arrivalAnimation
    let title: String
    let keys: [MediaKey]
    let route: Route
    @Environment(AppModel.self) private var model
    @State private var items: [MediaItem] = []
    @State private var loaded = false

    var body: some View {
        // Not a bare Group: a Group with no children never appears, so its task would never run.
        VStack(spacing: 0) {
            if !items.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    SectionHeader(title, route: route, linkOnTV: false)
                    PosterRow(items: items, context: "library-\(title)", showAll: route, title: title)
                }
                .shelfGap()
            } else if !keys.isEmpty, !loaded {
                ShelfPlaceholder(title: title).shelfGap()
            }
        }
        .task(id: keys) {
            let found = await model.hydrate(Array(keys.prefix(20)))
            // Cancelled (the keys changed or the tab went away): the result is partial, and a newer task is coming.
            guard !Task.isCancelled, found != items || !loaded else { return }
            withAnimation(arrivalAnimation) {
                items = found
                // Before the library has loaded there are no keys yet, which says nothing about the row.
                loaded = !keys.isEmpty
            }
        }
    }
}

/// Full list for a library section. History is dated rows, as on the website; the others are poster grids.
struct LibraryListView: View {
    @Environment(\.arrivalAnimation) private var arrivalAnimation
    let list: LibraryList
    @Environment(AppModel.self) private var model
    @State private var items: [MediaItem] = []
    @State private var loading = true
    @State private var filter: MediaType?

    var body: some View {
        let visibleItems = filtered
        return ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                BrowseHead(list.title)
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
                    if list == .history { RowsPlaceholder() } else { PosterGridPlaceholder() }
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
        .holdsFocusWhileLoading(loading)
        .task(id: model.contentVersion) {
            let keys = self.keys
            // The first screenful appears as soon as it's ready; the rest fills in behind it. Waiting for
            // all 300 meant one slow lookup held up the whole page.
            if items.isEmpty {
                let first = await model.hydrate(Array(keys.prefix(Self.firstBatch)), limit: Self.firstBatch)
                guard !Task.isCancelled else { return }
                withAnimation(arrivalAnimation) {
                    items = first
                    loading = false
                }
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

/// Everything watched, newest first, under day headings: a small still, what it was and its line.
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
                    .padding(.horizontal, Theme.Space.rowGutter)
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
                RowThumb(url: item.smallBackdropURL ?? item.tmdbPosterURL, title: item.title, width: 96 * Theme.scale, height: 54 * Theme.scale)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).font(Theme.Typeface.rowTitle).lineLimit(1)
                    Text(meta).font(Theme.Typeface.facts).rowInk(Theme.Palette.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
        }
        .buttonStyle(BrowseRowStyle())
        .accessibilityLabel(Reel.spokenListing(title: item.title, episode: entry.episode, extra: []))
    }

    /// An episode's code, or a film's year.
    private var meta: String {
        if let episode = entry.episode { return episode.shortCode }
        return item.year.map(String.init) ?? ""
    }
}

/// A collection, as the website sets it: the giant name with its film count and years under a 2px rule, the framed
/// still, then every film in release order under a ruled label.
struct CollectionView: View {
    @Environment(\.arrivalAnimation) private var arrivalAnimation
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
                    PosterGridPlaceholder()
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
        .holdsFocusWhileLoading(collection == nil && !failed)
        .task {
            // Coming back from one of its films re-runs this; what is on the page already stays.
            guard collection == nil else { return }
            failed = false
            let found = try? await model.catalog?.collection(collectionID)
            guard !Task.isCancelled else { return }
            withAnimation(arrivalAnimation) {
                collection = found
                failed = found == nil
            }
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
