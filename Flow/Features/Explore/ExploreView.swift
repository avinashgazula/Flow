import SwiftUI
import FlowKit

/// Movies / TV Shows browser: trending by default, TMDb Discover when filters are set.
struct ExploreView: View {
    @Environment(\.arrivalAnimation) private var arrivalAnimation
    @Environment(AppModel.self) private var model
    @State private var type: MediaType = .movie
    @State private var query = DiscoverQuery(type: .movie)
    @State private var items: [MediaItem] = []
    @State private var page = 0
    @State private var hasMore = true
    @State private var loading = false
    /// Bumped by every reload, so a page still in flight for the previous filters is dropped when it lands.
    @State private var generation = 0
    @State private var error: String?
    /// The titles on the page belong to the filters before these, which are still loading.
    @State private var stale = false
    /// One for each set of filters whose titles have come.
    @State private var gridID = 0
    /// The filters the page was last filled for.
    @State private var loadedKey: String?
    @State private var loadedAt = Date.distantPast
    @State private var showFilters = false

    private var isFiltered: Bool { !query.isDefault }

    /// The genre whose chip was tapped, when that is all that was asked for.
    private var tappedGenre: Int? {
        var plain = query
        plain.genres = []
        return query.genres.count == 1 && plain.isDefault ? query.genres.first : nil
    }

    /// Something set on the Filters sheet, which the button and Reset are about. A genre chip already shows itself.
    private var hasOwnFilters: Bool { isFiltered && tappedGenre == nil }

    private var gridTitle: String {
        if let tappedGenre { return TMDBGenres.name(for: tappedGenre, type: type) }
        return isFiltered ? "Filtered · \(query.sort.title)" : "Trending Now"
    }
    /// Everything that decides which titles belong here: the filters, and the settings that hide or translate titles.
    private var reloadKey: String {
        let metadata = model.settings.metadata
        return "\(query.hashValue)-\(filtersFollowLibrary ? model.contentVersion : 0)-\(filtersFollowLibrary)-\(metadata.showUnreleasedTitles)"
            + "-\(metadata.language)-\(metadata.region)-\(model.metadataSource.hasDiscovery)"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                #if os(tvOS)
                TabRootHead(title: "Explore") {
                    if model.metadataSource.hasDiscovery {
                        typeSwitch
                        filtersButton
                    }
                }
                #else
                BrowseHead("Explore")
                #endif

                if !model.metadataSource.hasDiscovery {
                    // Trending and discovery are TMDB's: without a key, one calm line instead of empty filters.
                    NeedsTMDBView(title: "Explore Needs TMDB",
                                  line: "Trending titles and discovery by genre come from TMDB. Add a free key in Settings → Metadata to explore beyond your library.")
                        .padding(.top, Theme.Space.xl)
                } else {
                #if !os(tvOS)
                BrowseToolbar {
                    // Side by side while both fit; at the largest text sizes Filters drops under the switch.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: Theme.Space.s) {
                            typeSwitch
                            Spacer(minLength: 0)
                            filtersButton
                        }
                        VStack(alignment: .leading, spacing: Theme.Space.s) {
                            typeSwitch
                            filtersButton
                        }
                    }
                }
                #endif

                ChipRow {
                    genreChip(nil, title: "All")
                    ForEach(Self.quickGenres(type), id: \.self) { id in
                        genreChip(id, title: TMDBGenres.name(for: id, type: type))
                    }
                }

                // The grid's title in the shelves' own style, so Explore reads like Home and Library.
                HStack(alignment: .center, spacing: 0) {
                    SectionHeader<Route>(gridTitle)
                    if hasOwnFilters {
                        Button("Reset") { query = DiscoverQuery(type: type) }
                            .buttonStyle(QuietButtonStyle())
                            // The word's right edge lines up with the page's margin, not with the button's own padding.
                            .padding(.trailing, Theme.Space.gutter - (Theme.Space.m + 2))
                    }
                }
                .padding(.top, Theme.Space.s)

                if let error, items.isEmpty {
                    ContentUnavailableView("Couldn't Load", systemImage: "exclamationmark.triangle", description: Text(error))
                } else if items.isEmpty, loading || loadedKey != reloadKey {
                    PosterGridPlaceholder()
                } else if items.isEmpty {
                    BrowseEmpty(title: "No Titles Match", message: hasMore ? "Nothing in the first pages fits these filters and your settings." : "Nothing fits these filters and your settings.") {
                        HStack(spacing: Theme.Space.s) {
                            if hasMore { Button("Look Further") { Task { await loadMore() } } }
                            if isFiltered { Button("Reset") { query = DiscoverQuery(type: type) } }
                        }
                        .buttonStyle(GlassButtonStyle(compact: true))
                    }
                } else {
                    PosterGrid(items: items) { Task { await loadMore() } }
                        // New filters bring a new grid, faded in over the old. As one grid, a title in both lists flew to its
                        // new place across the others, and their names were drawn over each other.
                        .id(gridID)
                        .transition(.opacity)
                        // The last filters' titles hold the page, set back, until the new ones replace them.
                        .opacity(stale ? 0.4 : 1)
                    // Its place is kept while there is more to come, so the page is the same length with it and without.
                    if hasMore { ProgressView().frame(maxWidth: .infinity).padding().opacity(loading && !stale ? 1 : 0) }
                }
                }
            }
            .padding(.bottom, Theme.Space.l)
        }
        .browsePage("Explore", root: true)
        .sheet(isPresented: $showFilters) {
            DiscoverFilterView(query: $query)
                .environment(model)
        }
        .onChange(of: type) { _, newType in query = DiscoverQuery(type: newType) }
        .task(id: reloadKey) {
            // Coming back to the tab, or from a title, re-runs this: the same filters keep their titles and their place.
            // Trending moves on, so a page left open for hours is asked for again.
            let fresh = Date().timeIntervalSince(loadedAt) < 3 * 3600
            guard loadedKey != reloadKey || !fresh || (items.isEmpty && error != nil) else { return }
            await reload()
        }
    }

    private var typeSwitch: some View {
        SegmentedTabs(options: [(value: MediaType.movie, title: "Movies"), (value: MediaType.show, title: "TV Shows")], selection: $type)
    }

    private var filtersButton: some View {
        Button { showFilters = true } label: {
            Text(hasOwnFilters ? "Filters · On" : "Filters")
        }
        .buttonStyle(GlassButtonStyle(compact: true))
        .accessibilityLabel(hasOwnFilters ? "Filters, On" : "Filters")
    }

    /// Only filtering to your servers' titles depends on the library; otherwise a watch-state change
    /// mustn't send the grid back to the top.
    private var filtersFollowLibrary: Bool {
        model.settings.mediaServers.onlyShowServerContent && !model.settings.mediaServers.servers.isEmpty
    }

    static func quickGenres(_ type: MediaType) -> [Int] {
        type == .movie ? [28, 35, 18, 878, 27, 53, 16, 10749, 99, 14, 80, 12] : [18, 35, 80, 10765, 10759, 16, 9648, 99, 10764, 10751]
    }

    private func genreChip(_ id: Int?, title: String) -> some View {
        let selected = id.map { query.genres == [$0] } ?? query.genres.isEmpty
        return Button(title) {
            withAnimation(Theme.Motion.state) {
                if let id { query.genres = [id] } else { query.genres = [] }
            }
        }
        .buttonStyle(FilterChipStyle(current: selected))
    }

    private func reload() async {
        generation += 1
        let key = reloadKey
        // Until this load lands the page is nobody's: going back to the filters before it must load them again.
        loadedKey = nil
        withAnimation(arrivalAnimation) { stale = !items.isEmpty }
        page = 0
        hasMore = true
        error = nil
        // A page still loading for the old filters is abandoned, not waited for.
        loading = false
        let started = generation
        await loadMore()
        // Filters can leave a page empty, and an empty grid never reaches its end to ask for the next one.
        var extra = 0
        while items.isEmpty, hasMore, error == nil, extra < 4, started == generation, !Task.isCancelled {
            extra += 1
            await loadMore()
        }
        // Cut short, by leaving the tab, it starts again next time.
        if started == generation, !Task.isCancelled {
            loadedKey = key
            loadedAt = Date()
        }
    }

    private func loadMore() async {
        guard hasMore, !loading, let catalog = model.catalog else { return }
        let started = generation
        loading = true
        defer { if started == generation { loading = false } }
        do {
            let (type, query, filtering) = (type, query, isFiltered)
            let next = try await Page.run(from: page + 1, count: page == 0 ? 1 : PosterGrid.pagesAtOnce) {
                filtering ? try await catalog.discover(query, page: $0) : try await catalog.trending(type, page: $0)
            }
            let filtered = await catalog.apply(model.catalogFilters, to: next.items, exemptFromRelease: query.targetsFuture)
            guard started == generation, !Task.isCancelled else { return }
            let kept = stale ? [] : items
            var seen = Set(kept.map(\.id))
            let arrived = kept + filtered.filter { seen.insert($0.id).inserted }
            // A first page fades in; the pages after it join below the screen.
            withAnimation(kept.isEmpty ? arrivalAnimation : nil) {
                if kept.isEmpty { gridID += 1 }
                items = arrived
                stale = false
            }
            page = next.page
            hasMore = next.hasMore && page < 50
        } catch {
            // Leaving the tab cancels the load, which is no error; coming back asks again.
            guard started == generation, !Task.isCancelled else { return }
            withAnimation(arrivalAnimation) {
                if stale { items = [] }
                stale = false
                self.error = error.localizedDescription
            }
            hasMore = false
        }
    }
}

// MARK: - Browse pieces
//
// What Explore, Search, Library, Upcoming, Sports, Stats, Downloads and Live TV share: the page title, a row of
// controls, section headers and list rows, so every browse page speaks as Home and title pages do.

/// A browse page's head: the page title. Search on Apple TV opens on the system's keyboard,
/// which leaves no place for a title, so there it is only spoken (`spokenOnTV`).
struct BrowseHead: View {
    let title: String
    var spokenOnTV: Bool

    init(_ title: String, spokenOnTV: Bool = false) {
        self.title = title
        self.spokenOnTV = spokenOnTV
    }

    var body: some View {
        #if os(tvOS)
        if spokenOnTV {
            // Takes no room, but stays in the accessibility tree (an invisible view would leave it).
            Color.clear.frame(height: 1)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(title)
                .accessibilityAddTraits(.isHeader)
        } else {
            head
        }
        #else
        head
        #endif
    }

    private var head: some View {
        PageTitle(title)
            .padding(.horizontal, Theme.Space.gutter)
            .padding(.top, Theme.Space.m)
    }
}

#if os(tvOS)
/// A tab's first page on Apple TV: its name, with the page's controls at the end of the same row, so the
/// title costs the page no height.
/// The row is no focus section on purpose: Down from the tab bar goes past the controls to what the page is for, and Up from
/// its right-hand side reaches them.
struct TabRootHead<Controls: View>: View {
    let title: String
    @ViewBuilder var controls: Controls

    var body: some View {
        HStack(alignment: .center, spacing: Theme.Space.m) {
            PageTitle(title)
            HStack(spacing: Theme.Space.s) { controls }
                .fixedSize()
        }
        .padding(.horizontal, Theme.Space.gutter)
    }
}
#endif

extension View {
    /// A browse page draws its own head (`BrowseHead`), so the system's title goes. A tab's root page also loses
    /// the bar (its actions sit in the page's toolbar); a pushed page keeps it for Back, with a blank title.
    /// The Mac keeps the window title, which is not a second heading.
    @ViewBuilder
    func browsePage(_ title: String, root: Bool = false) -> some View {
        #if os(tvOS)
        // The page's own gutter is the television's margin, as on Home: kept inside the safe area too, it was twice as wide.
        toolbar(.hidden, for: .navigationBar)
            .ignoresSafeArea(.container, edges: .horizontal)
        #elseif os(iOS)
        if root {
            navigationTitle(title).toolbar(.hidden, for: .navigationBar)
        } else {
            navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) } }
        }
        #else
        navigationTitle(title)
        #endif
    }
}

extension View {
    /// For a page that shows nothing focusable until its data arrives. On Apple TV a page with nothing to focus hands
    /// focus to the tab bar, and it doesn't come back when the content appears, so Menu then does nothing. While
    /// `loading`, a tiny inert stop holds focus inside the page; when the content replaces it, focus moves to the
    /// page's first item, unless the viewer already moved it elsewhere. Other platforms are unchanged.
    @ViewBuilder
    func holdsFocusWhileLoading(_ loading: Bool) -> some View {
        #if os(tvOS)
        modifier(LoadingFocusStop(loading: loading))
        #else
        self
        #endif
    }
}

#if os(tvOS)
private struct LoadingFocusStop: ViewModifier {
    let loading: Bool
    @Namespace private var scope
    @Environment(\.resetFocus) private var resetFocus
    @FocusState private var onStop: Bool

    func body(content: Content) -> some View {
        content
            .focusScope(scope)
            .overlay(alignment: .topLeading) {
                if loading {
                    Color.clear
                        .frame(width: 1, height: 1)
                        .focusable()
                        .focusEffectDisabled()
                        .focused($onStop)
                        .accessibilityLabel("Loading")
                }
            }
            // The stop only loses focus for good when the content replaces it (a viewer who pressed away while
            // loading is still `loading`), so this never pulls focus back from somewhere they chose.
            .onChange(of: onStop) { was, has in
                if was, !has, !loading { resetFocus(in: scope) }
            }
    }
}
#endif

/// The row of controls under a page head (a segmented control, Filters), on the gutter. No rule closes it.
struct BrowseToolbar<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(.horizontal, Theme.Space.gutter)
    }
}

/// A sideways row of filter chips. It scrolls clear of the page's edge, and room above and below is left for the
/// tvOS lift.
struct ChipRow<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Theme.Space.xs) { content }
                .padding(.horizontal, Theme.Space.gutter)
                .padding(.vertical, Platform.isTV ? Theme.Space.xs : 0)
        }
        .scrollClipDisabled()
    }
}

/// A section's opening, as a shelf's: its name in title case, and an action at the end when it has one.
struct SectionHead<Trailing: View>: View {
    let title: String
    let trailing: Trailing

    init(_ title: String, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
            SectionLabel(title)
            Spacer(minLength: Theme.Space.s)
            trailing
        }
        .padding(.horizontal, Theme.Space.gutter)
        .accessibilityElement(children: .contain)
    }
}

extension SectionHead where Trailing == EmptyView {
    init(_ title: String) {
        self.init(title) { EmptyView() }
    }
}

private struct RowLitKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// The row around this content is lit (filled under the pointer, while pressed, or focused), so its marks switch to
    /// `onHighlight`. `BrowseRowStyle` and `ProgrammeRowButtonStyle` both set it.
    var rowLit: Bool {
        get { self[RowLitKey.self] }
        set { self[RowLitKey.self] = newValue }
    }
}

/// A list row: nothing drawn at rest, and the whole row lights in the action colour while hovered, focused or pressed.
/// Space keeps one row from the next. Marks inside that are not ink (muted facts, the mark colour) take `.rowInk(_:)` so they read on it.
struct BrowseRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        BrowseRowBody(configuration: configuration)
    }
}

private struct BrowseRowBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.isFocused) private var focused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        let lit = focused || hovering || configuration.isPressed
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.icon + Theme.Space.xs, style: .continuous)
        configuration.label
            .environment(\.rowLit, lit)
            .foregroundStyle(lit ? Theme.Palette.onHighlight : Theme.Palette.fg)
            .padding(.vertical, Theme.Space.s)
            .padding(.horizontal, Theme.Space.xs)
            .frame(maxWidth: .infinity, minHeight: Platform.isPhone || Platform.isPad ? 44 : nil, alignment: .leading)
            .background(lit ? Theme.Palette.highlight : Color.clear, in: shape)
            .contentShape(shape)
            .animation(reduceMotion ? .easeOut(duration: 0.12) : (Platform.isTV ? Theme.Motion.snappySpring : Theme.Motion.hover), value: lit)
            #if !os(tvOS)
            .onHover { hovering = $0 }
            #endif
    }
}

private struct RowInk: ViewModifier {
    let normal: Color
    @Environment(\.rowLit) private var lit

    func body(content: Content) -> some View {
        content.foregroundStyle(lit ? Theme.Palette.onHighlight : normal)
    }
}

extension View {
    /// This colour on paper, `onHighlight` when the row it sits in is lit.
    func rowInk(_ normal: Color) -> some View { modifier(RowInk(normal: normal)) }

    /// A static row (not a button): the same padding.
    func browseRowFrame() -> some View {
        padding(.vertical, Theme.Space.s)
            .padding(.horizontal, Theme.Space.xs)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A small picture inside a row, in artwork's own rounded shape.
struct RowThumb: View {
    let url: URL?
    var fallbackURL: URL?
    var title: String?
    var width: CGFloat
    var height: CGFloat

    var body: some View {
        RemoteImage(url: url, maxPixel: 480, fallbackTitle: title, fallbackURL: fallbackURL)
            .frame(width: width, height: height)
            .artworkShape()
            .accessibilityHidden(true)
    }
}

/// A thin red capsule bar for how far through something is; the track is a quiet tint.
struct RedBar: View {
    let value: Double
    var height: CGFloat = 3 * Theme.scale

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.Palette.tint3)
                Capsule().fill(Theme.Palette.red)
                    .frame(width: max(value > 0 ? height : 0, proxy.size.width * min(1, max(0, value))))
            }
            .clipShape(Capsule())
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// A short line saying nothing is here, in the page's own voice, with an optional action.
struct BrowseEmpty<Actions: View>: View {
    let title: String
    let message: String
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            Text(title).font(Theme.Typeface.heading)
            Text(message).font(Theme.Typeface.reading).foregroundStyle(Theme.Palette.muted)
            actions
        }
        .padding(.horizontal, Theme.Space.gutter)
        .padding(.vertical, Theme.Space.l)
        .frame(maxWidth: 640 * Theme.scale, alignment: .leading)
    }
}

extension BrowseEmpty where Actions == EmptyView {
    init(title: String, message: String) {
        self.init(title: title, message: message) { EmptyView() }
    }
}

/// Editor for a DiscoverQuery, reused by Explore filters and custom Discover shelves.
struct DiscoverFilterView: View {
    @Binding var query: DiscoverQuery
    var title = "Filters"
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var providers: [WatchProvider] = []

    private let currentYear = Calendar.current.component(.year, from: Date())

    var body: some View {
        NavigationStack {
            FilmForm {
                #if os(tvOS)
                // The toolbar's Reset doesn't read on tvOS (white on Flow's white accent), so it lives in the form.
                Section {
                    Button("Reset Filters") { query = DiscoverQuery(type: query.type) }
                }
                #endif
                Section("Sort By") {
                    FilmPicker("Sort", selection: $query.sort) {
                        ForEach(DiscoverSort.allCases) { Text($0.title).tag($0) }
                    }
                }
                Section("Genres") {
                    ForEach(TMDBGenres.all(query.type)) { genre in
                        Button {
                            if let i = query.genres.firstIndex(of: genre.id) { query.genres.remove(at: i) } else { query.genres.append(genre.id) }
                        } label: {
                            HStack {
                                Text(genre.name).foregroundStyle(.primary)
                                Spacer()
                                if query.genres.contains(genre.id) { Image(systemName: "checkmark").foregroundStyle(.tint) }
                            }
                        }
                    }
                }
                Section("Release") {
                    FilmPicker("From", selection: optionalYear(\.yearFrom)) {
                        Text("Any").tag(0)
                        ForEach((1920...(currentYear + 2)).reversed(), id: \.self) { Text(String($0)).tag($0) }
                    }
                    #if os(tvOS)
                    .pickerStyle(.navigationLink)
                    #endif
                    FilmPicker("To", selection: optionalYear(\.yearTo)) {
                        Text("Any").tag(0)
                        ForEach((1920...(currentYear + 2)).reversed(), id: \.self) { Text(String($0)).tag($0) }
                    }
                    #if os(tvOS)
                    .pickerStyle(.navigationLink)
                    #endif
                    FilmPicker("Window", selection: windowBinding) {
                        Text("Any Time").tag(0)
                        Text("Last 30 Days").tag(1)
                        Text("Last 90 Days").tag(2)
                        Text("Next 30 Days").tag(3)
                        Text("Next 6 Months").tag(4)
                    }
                }
                Section("Rating") {
                    FilmPicker("Minimum Rating", selection: Binding(get: { Int(query.minRating ?? 0) }, set: { query.minRating = $0 == 0 ? nil : Double($0) })) {
                        Text("Any").tag(0)
                        ForEach(5...9, id: \.self) { Text("\($0)+").tag($0) }
                    }
                }
                Section("Language") {
                    FilmPicker("Original Language", selection: Binding(get: { query.originalLanguage ?? "" }, set: { query.originalLanguage = $0.isEmpty ? nil : $0 })) {
                        Text("Any").tag("")
                        ForEach(Self.languages, id: \.0) { Text($0.1).tag($0.0) }
                    }
                    #if os(tvOS)
                    .pickerStyle(.navigationLink)
                    #endif
                }
                if !providers.isEmpty {
                    Section("Streaming On (\(model.settings.metadata.region))") {
                        ForEach(providers.prefix(25)) { provider in
                            Button {
                                if let i = query.watchProviders.firstIndex(of: provider.id) { query.watchProviders.remove(at: i) } else { query.watchProviders.append(provider.id) }
                            } label: {
                                HStack {
                                    RemoteImage(url: TMDBImage.url(provider.logoPath, size: .posterSmall), maxPixel: 96)
                                        .frame(width: 28 * Theme.scale, height: 28 * Theme.scale)
                                        .artworkShape(radius: Theme.Radius.icon * 0.75)
                                    Text(provider.providerName).foregroundStyle(.primary)
                                    Spacer()
                                    if query.watchProviders.contains(provider.id) { Image(systemName: "checkmark").foregroundStyle(.tint) }
                                }
                            }
                        }
                    }
                }
            }
            .flowPageTitle(title)
            .inlineNavigationTitle()
            #if !os(tvOS)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Reset") { query = DiscoverQuery(type: query.type) } }
            }
            #endif
            .sheetDoneButton { dismiss() }
            .task { providers = (try? await model.catalog?.watchProviders(query.type)) ?? [] }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 600)
        #endif
    }

    private func optionalYear(_ keyPath: WritableKeyPath<DiscoverQuery, Int?>) -> Binding<Int> {
        Binding(get: { query[keyPath: keyPath] ?? 0 }, set: { query[keyPath: keyPath] = $0 == 0 ? nil : $0 })
    }

    private var windowBinding: Binding<Int> {
        Binding(get: {
            switch (query.releasedFromDays, query.releasedToDays) {
            case (.some(-30), .some(0)): return 1
            case (.some(-90), .some(0)): return 2
            case (.some(0), .some(30)): return 3
            case (.some(0), .some(180)): return 4
            default: return 0
            }
        }, set: { value in
            let windows: [Int: (Int?, Int?)] = [0: (nil, nil), 1: (-30, 0), 2: (-90, 0), 3: (0, 30), 4: (0, 180)]
            let w = windows[value] ?? (nil, nil)
            query.releasedFromDays = w.0
            query.releasedToDays = w.1
        })
    }

    static let languages: [(String, String)] = [
        ("en", "English"), ("es", "Spanish"), ("fr", "French"), ("de", "German"), ("it", "Italian"), ("ja", "Japanese"),
        ("ko", "Korean"), ("zh", "Chinese"), ("hi", "Hindi"), ("ta", "Tamil"), ("te", "Telugu"), ("ml", "Malayalam"),
        ("pt", "Portuguese"), ("ru", "Russian"), ("tr", "Turkish"), ("sv", "Swedish"), ("da", "Danish"), ("no", "Norwegian"),
    ]
}
