import SwiftUI
import FlowKit

struct SearchView: View {
    @Environment(\.arrivalAnimation) private var arrivalAnimation
    @Environment(AppModel.self) private var model
    @State private var results: [SearchResult] = []
    @State private var completedQuery: String?
    @State private var error: String?
    @State private var recents: [String] = []
    #if !os(tvOS)
    @FocusState private var fieldFocused: Bool
    #endif

    /// The rows leave out the top result, which the card above already shows.
    private var movies: [MediaItem] { media(.movie) }
    private var shows: [MediaItem] { media(.show) }

    private func media(_ type: MediaType) -> [MediaItem] {
        let top = topResult?.id
        return results.compactMap { if case .media(let m) = $0, m.type == type, m.id != top { return m }; return nil }
    }
    private var people: [Person] { results.compactMap { if case .person(let p) = $0 { return p }; return nil } }

    private var text: String { model.searchText }
    private var query: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The first title when it's a confident match: its name starts with what was typed.
    private var topResult: MediaItem? {
        let query = text.trimmingCharacters(in: .whitespaces).lowercased()
        let first = results.lazy.compactMap { if case .media(let m) = $0 { return m }; return nil }.first
        guard let first, query.count >= 3, first.posterPath != nil,
              first.title.lowercased().hasPrefix(query) || first.title.lowercased().contains(" \(query)") else { return nil }
        return first
    }

    private var textBinding: Binding<String> {
        Binding(get: { model.searchText }, set: { model.searchText = $0 })
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Theme.Space.l) {
                BrowseHead("Search", spokenOnTV: true)
                #if !os(tvOS)
                field
                #endif
                if query.count < 2 {
                    idleContent
                } else if completedQuery != query, results.isEmpty {
                    ShelfPlaceholder(title: "Movies")
                    ShelfPlaceholder(title: "TV Shows")
                } else if completedQuery == query, let error {
                    ContentUnavailableView("Search Failed", systemImage: "exclamationmark.triangle", description: Text(error))
                } else if results.isEmpty {
                    ContentUnavailableView.search(text: text)
                } else {
                    // Typing on keeps the last results in place until the new ones arrive.
                    resultSections
                }
            }
            .padding(.bottom, Theme.Space.l)
        }
        #if os(tvOS)
        .ignoresSafeArea(.container, edges: .horizontal)
        // On TV the field is the system's keyboard page, parked above the content in the navigation bar,
        // which therefore stays.
        .searchable(text: textBinding, prompt: model.metadataSource.hasDiscovery ? "Movies, shows, and people" : "Your library")
        .onSubmit(of: .search) { model.rememberSearch(text); recents = model.recentSearches }
        #else
        .browsePage("Search", root: true)
        #endif
        .task(id: query) { await runSearch(query) }
        .onAppear { recents = model.recentSearches; takeFocusRequest() }
        .onChange(of: model.searchFocusPending) { takeFocusRequest() }
    }

    // MARK: Field

    #if !os(tvOS)
    /// A rounded field across the width, on the quiet surface, outlined in the action colour while it has the cursor.
    private var field: some View {
        HStack(spacing: Theme.Space.xs) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.Palette.muted)
                .accessibilityHidden(true)
            TextField("Search", text: textBinding,
                      prompt: Text(model.metadataSource.hasDiscovery ? "Movies, shows and people" : "Your library").foregroundStyle(Theme.Palette.muted))
                .font(Theme.Typeface.input)
                .textFieldStyle(.plain)
                .focused($fieldFocused)
                .accessibilityIdentifier("search-field")
                .submitLabel(.search)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .onSubmit { model.rememberSearch(text); recents = model.recentSearches }
            if !text.isEmpty {
                Button { model.searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 17))
                        .foregroundStyle(Theme.Palette.muted)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear Search")
            }
        }
        .frame(minHeight: 48)
        .quietField(focused: fieldFocused)
        .padding(.horizontal, Theme.Space.gutter)
    }
    #endif

    /// The "/" shortcut asked for the cursor. The field is brought up a moment after the tab settles, or it is ignored.
    private func takeFocusRequest() {
        guard model.searchFocusPending else { return }
        model.searchFocusPending = false
        #if !os(tvOS)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(200))
            fieldFocused = true
        }
        #endif
    }

    // MARK: Results

    @ViewBuilder
    private var resultSections: some View {
        if let top = topResult {
            SectionHead("Top Result")
            TopResultCard(item: top).padding(.horizontal, Theme.Space.gutter)
        }
        if !movies.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                SectionHeader<Route>("Movies")
                PosterRow(items: movies)
            }
        }
        if !shows.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                SectionHeader<Route>("TV Shows")
                PosterRow(items: shows)
            }
        }
        if !people.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                SectionHead("People")
                LazyVGrid(columns: Self.listColumns, alignment: .leading, spacing: 0) {
                    ForEach(people) { person in PersonRow(person: person) }
                }
                .padding(.horizontal, Theme.Space.rowGutter)
            }
        }
    }

    /// Lists run two across where there is room, one on a phone.
    static var listColumns: [GridItem] {
        let count = Platform.isPhone ? 1 : 2
        return Array(repeating: GridItem(.flexible(), spacing: Theme.Space.xxl, alignment: .top), count: count)
    }

    // MARK: Idle

    @ViewBuilder
    private var idleContent: some View {
        if !recents.isEmpty {
            recentSearches
        }
        if model.metadataSource.hasDiscovery {
            #if os(tvOS)
            BrowseGrid()
            #else
            GenresShelf(shelf: ShelfConfig(id: "browse-genres", title: "Browse by Genre", source: .builtIn(.genres)))
            #endif
            ShelfView(shelf: .builtIn(.trendingMovies))
            ShelfView(shelf: .builtIn(.trendingShows))
        } else if model.metadataSource.hasServers {
            // Without TMDB, Search looks through the servers: their newest titles stand where trending would.
            ShelfView(shelf: .builtIn(.mediaServerRecent))
        } else {
            MissingKeyView()
        }
    }

    /// What was searched for lately, as chips: tap one to search it again. Each has its own small remove button beside it.
    private var recentSearches: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            SectionHead("Recent") {
                Button("Clear") { withAnimation(Theme.Motion.state) { model.recentSearches = []; recents = [] } }
                    .buttonStyle(QuietButtonStyle())
            }
            WrappingRow(spacing: Theme.Space.xs, lineSpacing: Theme.Space.xs) {
                ForEach(recents, id: \.self) { term in
                    HStack(spacing: 0) {
                        Button { model.searchText = term } label: { Text(term) }
                            .buttonStyle(FilterChipStyle())
                        #if !os(tvOS)
                        Button { forget(term) } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)) }
                            .buttonStyle(QuietButtonStyle(square: true))
                            .accessibilityLabel("Remove \(term) from Recent")
                        #endif
                    }
                    #if os(tvOS)
                    .contextMenu {
                        Button(role: .destructive) { forget(term) } label: { Label("Remove", systemImage: "trash") }
                    }
                    #endif
                }
            }
            .padding(.horizontal, Theme.Space.gutter)
        }
    }

    private func forget(_ term: String) {
        withAnimation(Theme.Motion.state) {
            model.recentSearches.removeAll { $0 == term }
            recents = model.recentSearches
        }
    }

    private func runSearch(_ term: String) async {
        guard term.count >= 2 else {
            results = []
            error = nil
            completedQuery = nil
            return
        }
        // Coming back to the tab re-runs this; an answered search stays as it is.
        guard completedQuery != term || error != nil else { return }
        // Only a completed search for this exact query may show an error or “No Results”.
        do {
            try await Task.sleep(for: .milliseconds(350))
            let found = try await model.search(term)
            guard !Task.isCancelled, query == term else { return }
            model.rememberSearch(term)
            withAnimation(arrivalAnimation) {
                results = found
                error = nil
                completedQuery = term
            }
        } catch {
            guard !Task.isCancelled, query == term else { return }
            withAnimation(arrivalAnimation) {
                results = []
                self.error = error.localizedDescription
                completedQuery = term
            }
        }
    }
}

/// A person in the results: a round photo, the name and what they are known for, as a row.
private struct PersonRow: View {
    let person: Person

    var body: some View {
        NavigationLink(value: Route.person(id: person.id, name: person.name)) {
            HStack(spacing: Theme.Space.m) {
                // Without a photo, their initial: an empty place beside a name read as something that hadn't loaded.
                PersonPortrait(path: person.profilePath, side: 52 * Theme.scale)
                    .overlay {
                        if person.profilePath == nil, let initial = person.name.first {
                            Text(String(initial)).font(Theme.Typeface.rowTitle).foregroundStyle(Theme.Palette.muted)
                        }
                    }
                VStack(alignment: .leading, spacing: 2) {
                    Text(person.name)
                        .font(Theme.Typeface.rowTitle)
                        .lineLimit(1)
                    if let role = person.knownFor, !role.isEmpty {
                        Text(role)
                            .font(Theme.Typeface.caption)
                            .rowInk(Theme.Palette.muted)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .buttonStyle(BrowseRowStyle())
        .accessibilityLabel(person.knownFor.map { "\(person.name), \($0)" } ?? person.name)
    }
}

/// Genres by name, each opening a Discover grid: the "browse" half of search.
struct BrowseGrid: View {
    struct Category: Identifiable {
        let title: String
        let type: MediaType
        let genre: Int
        var id: String { "\(type.rawValue)-\(genre)" }
    }

    static let categories: [Category] = [
        Category(title: "Action", type: .movie, genre: 28),
        Category(title: "Comedy", type: .movie, genre: 35),
        Category(title: "Science Fiction", type: .movie, genre: 878),
        Category(title: "Drama", type: .movie, genre: 18),
        Category(title: "Horror", type: .movie, genre: 27),
        Category(title: "Animation", type: .movie, genre: 16),
        Category(title: "Documentary", type: .movie, genre: 99),
        Category(title: "Crime Series", type: .show, genre: 80),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            SectionHead("Browse by Genre")
            LazyVGrid(columns: SearchView.listColumns, alignment: .leading, spacing: 0) {
                ForEach(Self.categories) { category in
                    NavigationLink(value: Route.shelf(shelf(for: category))) {
                        Text(category.title)
                            .font(Theme.Typeface.rowTitle)
                            .lineLimit(1)
                    }
                    .buttonStyle(BrowseRowStyle())
                }
            }
            .padding(.horizontal, Theme.Space.rowGutter)
        }
    }

    private func shelf(for category: Category) -> ShelfConfig {
        var query = DiscoverQuery(type: category.type)
        query.genres = [category.genre]
        query.minVotes = 300
        return ShelfConfig(id: "browse-\(category.id)", title: category.title, source: .discover(query))
    }
}

/// The best match, given room: poster beside the essentials and a way to play, like the Apple TV app's top hit.
struct TopResultCard: View {
    let item: MediaItem
    @Environment(AppModel.self) private var model

    private var zoomID: String { "top-\(item.id)" }

    private var posterWidth: CGFloat {
        #if os(tvOS)
        260
        #elseif os(macOS)
        150
        #else
        Platform.isPhone ? 110 : 150
        #endif
    }

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Space.m) {
            NavigationLink(value: Route.detail(item, zoom: zoomID, library: nil)) {
                // A poster, so square and framed like every other.
                RemoteImage(url: item.posterURL, maxPixel: 480, fallbackTitle: item.title, fallbackURL: item.tmdbPosterURL)
                    .frame(width: posterWidth, height: posterWidth * 1.5)
                    .artworkShape(interactive: true)
                    .accessibilityHidden(true)
                    .zoomSource(zoomID)
            }
            .buttonStyle(CardButtonStyle(lift: 1.04))
            .accessibilityLabel(item.title)
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                text
                actions
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: Platform.isTV ? 1000 : 640, alignment: .leading)
        .contextMenu { MediaContextMenu(item: item) }
    }

    /// Tapping the words opens the detail page too. On tvOS the poster is the one way in: a second
    /// focus stop on the text would only slow the remote down.
    @ViewBuilder
    private var text: some View {
        #if os(tvOS)
        details
        #else
        NavigationLink(value: Route.detail(item, zoom: zoomID, library: nil)) { details }
            .buttonStyle(.plain)
        #endif
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xxs) {
            Text(item.title)
                .font(Theme.Typeface.title)
                .lineLimit(2).multilineTextAlignment(.leading)
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(Theme.Typeface.facts)
                    .foregroundStyle(Theme.Palette.muted)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var actions: some View {
        HStack(spacing: Theme.Space.xs) {
            Button { Task { await model.play(item) } } label: {
                Label("Play", systemImage: "play.fill").labelStyle(.titleAndIcon)
            }
            #if os(tvOS)
            // Solid white is what has focus on Apple TV.
            .buttonStyle(GlassButtonStyle(compact: true))
            #else
            .buttonStyle(PrimaryButtonStyle(compact: true))
            #endif
            Button { Task { await model.toggleWatchlist(item) } } label: {
                Image(systemName: model.isWatchlisted(item) ? "bookmark.fill" : "bookmark")
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(GlassButtonStyle(circle: true, compact: true))
            .accessibilityLabel(model.isWatchlisted(item) ? "Remove from Watchlist" : "Add to Watchlist")
        }
    }

    /// "2024 · Science Fiction · 2h 46m", or "Series" in place of a runtime for shows.
    private var subtitle: String {
        var parts: [String] = []
        if let year = item.year { parts.append(String(year)) }
        if let genre = item.genres.first?.name { parts.append(genre) }
        if item.type == .show { parts.append("Series") }
        else if let runtime = item.runtimeMinutes, runtime > 0 { parts.append(TimeFormat.runtime(runtime)) }
        return parts.joined(separator: " · ")
    }
}
