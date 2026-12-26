import SwiftUI
import FlowKit

/// A shelf's head: its name in bold system type, title case, and when it opens something a chevron after it, the whole
/// title being the See All link. No rule: the page's even spacing (`Theme.Space.section`) separates the shelves. VoiceOver
/// reads the link as "See All <title>".
struct SectionHeader<Destination: Hashable>: View {
    let title: String
    var destination: Destination?
    /// Where the data comes from, when its owner asks to be named (JustWatch).
    var note: String?
    /// False for a row that ends in a Show All poster: on Apple TV its title is then only a title, so Down and Up go from
    /// row to row without stopping on it, and the poster at the end opens the whole list.
    var linkOnTV = true

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
            if let destination, linkOnTV || !Platform.isTV {
                NavigationLink(value: destination) { label(chevron: true) }
                    .buttonStyle(ShelfTitleStyle())
                    .accessibilityLabel("See All \(title)")
            } else {
                label(chevron: false)
                    .foregroundStyle(Theme.Palette.fg)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 0)
            if let note {
                Text(note)
                    .font(Theme.Typeface.facts)
                    .foregroundStyle(Theme.Palette.muted)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, Theme.Space.gutter)
    }

    private func label(chevron: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6 * Theme.scale) {
            Text(title)
                .font(Theme.Typeface.shelfTitle)
                .lineLimit(1)
                .truncationMode(.tail)
            if chevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: (Platform.isPhone ? 15 : 17) * Theme.scale, weight: .semibold))
                    // The secondary level of whatever ink the title is in: muted at rest, on-blue when lit.
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// A shelf title that is a link: plain ink at rest; under the pointer or in focus it inverts to the action colour, as every
/// control does, with the fill reaching a little past the words so they keep their place on the gutter.
private struct ShelfTitleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        ShelfTitleBody(configuration: configuration)
    }
}

private struct ShelfTitleBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.isFocused) private var focused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        let lit = focused || hovering
        let pad = (Platform.isTV ? 12 : 6) * Theme.scale
        configuration.label
            .foregroundStyle(lit ? Theme.Palette.onHighlight : Theme.Palette.fg)
            .padding(.horizontal, pad)
            .padding(.vertical, Platform.isTV ? pad / 2 : 2)
            .background(lit ? Theme.Palette.highlight : Color.clear, in: Theme.controlShape)
            .padding(.horizontal, -pad)
            .padding(.vertical, Platform.isTV ? -pad / 2 : -2)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.8 : 1)
            .modifier(PressFeedback(pressed: configuration.isPressed, scale: 0.98))
            .scaleEffect(focused && !reduceMotion ? 1.04 : 1, anchor: .leading)
            .animation(reduceMotion ? .easeOut(duration: 0.12) : (Platform.isTV ? Theme.Motion.snappySpring : Theme.Motion.hover), value: lit)
            #if !os(tvOS)
            .onHover { hovering = $0 }
            #endif
    }
}

extension SectionHeader where Destination == Route {
    init(_ title: String, route: Route? = nil, note: String? = nil, linkOnTV: Bool = true) {
        self.title = title
        self.destination = route
        self.note = note
        self.linkOnTV = linkOnTV
    }
}

/// A row of posters, each a frame with its print-only strip, snapping to cards. On Apple TV a row with `showAll` ends in a
/// Show All poster that opens the whole list (its header then isn't a link: `SectionHeader(linkOnTV:)`). How many posters
/// come before it is Settings → General → Content Shelf Length.
struct PosterRow: View {
    let items: [MediaItem]
    var context: String = "row"
    var libraryProviderID: String?
    var showAll: Route?
    /// The row's name, for the Show All poster's spoken label.
    var title: String = ""
    var alwaysYear = false
    @Environment(AppModel.self) private var model

    var body: some View {
        // A row where nothing has been watched keeps no blank line for it, which only pushed the next row away.
        let hasFacts = items.contains { !model.posterPrint(for: $0).segments().isEmpty }
        FilmScroller(ids: items.map(\.id), itemWidth: Platform.posterWidth) {
            ForEach(items) { item in
                PosterFilmCard(item: item, context: context, libraryProviderID: libraryProviderID, alwaysYear: alwaysYear, showsFacts: hasFacts)
            }
            #if os(tvOS)
            if let showAll { ShowAllPoster(route: showAll, title: title) }
            #endif
        }
    }
}

extension EnvironmentValues {
    /// The space above each shelf on a page that stacks them. The shelf keeps it, not the stack: one that turned out to have nothing
    /// to show stays on the page to look again later, and a stack's own spacing went round it all the same, so two shelves with a
    /// hidden one between them stood twice as far apart.
    @Entry var shelfGap: CGFloat = 0
}

extension View {
    /// Goes around what a shelf shows, never around the shelf that may show nothing.
    func shelfGap() -> some View { modifier(ShelfGap()) }
}

private struct ShelfGap: ViewModifier {
    @Environment(\.shelfGap) private var gap
    func body(content: Content) -> some View { content.padding(.top, gap) }
}

/// The last card in an Apple TV row: the quiet surface in the row's own shape (a poster, or a still for rows of stills), an
/// arrow and Show All, opening the row's page.
struct ShowAllPoster: View {
    let route: Route
    let title: String
    /// A still's shape, for rows of stills (Up Next, Upcoming).
    var landscape = false

    private var size: CGSize {
        landscape ? CGSize(width: Platform.landscapeWidth, height: Platform.landscapeWidth * 9 / 16)
            : CGSize(width: Platform.posterWidth, height: Platform.posterWidth * 1.5)
    }

    var body: some View {
        NavigationLink(value: route) {
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                Text("Show All")
                .font(Theme.Typeface.headline)
                .foregroundStyle(Theme.Palette.fg)
                .frame(width: size.width, height: size.height)
                .background(Theme.Palette.tint1)
                .artworkShape(interactive: true)
            }
        }
        .buttonStyle(CardButtonStyle(lift: 1.04))
        .accessibilityLabel(title.isEmpty ? "Show All" : "Show All \(title)")
    }
}

extension View {
    /// On the Mac, round chevrons appear at a row's edges on hover and page it sideways,
    /// so a mouse without a horizontal wheel can still browse. Elsewhere this does nothing.
    @ViewBuilder
    func pagingArrows<ID: Hashable>(ids: [ID], itemWidth: CGFloat) -> some View {
        #if os(macOS)
        modifier(PagingArrows(ids: ids, itemWidth: itemWidth))
        #else
        self
        #endif
    }
}

#if os(macOS)
private struct PagingArrows<ID: Hashable>: ViewModifier {
    let ids: [ID]
    let itemWidth: CGFloat
    @State private var position: ID?
    @State private var hovering = false
    @State private var width: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var index: Int { position.flatMap { ids.firstIndex(of: $0) } ?? 0 }
    private var pageSize: Int { max(1, Int(width / max(itemWidth, 1)) - 1) }
    private var fitsOnScreen: Bool { CGFloat(ids.count) * itemWidth <= width }

    func body(content: Content) -> some View {
        content
            .scrollPosition(id: $position, anchor: .leading)
            .background(GeometryReader { proxy in
                Color.clear
                    .onAppear { width = proxy.size.width }
                    .onChange(of: proxy.size.width) { _, new in width = new }
            })
            .overlay(alignment: .leading) {
                if hovering && index > 0 { arrow("chevron.left") { page(-1) }.padding(.leading, 10) }
            }
            .overlay(alignment: .trailing) {
                if hovering && !fitsOnScreen && index + pageSize < ids.count { arrow("chevron.right") { page(1) }.padding(.trailing, 10) }
            }
            .onHover { inside in withAnimation(Theme.Motion.fade) { hovering = inside } }
    }

    private func arrow(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(Theme.Palette.fg)
                .frame(width: 36, height: 36)
                .background(Theme.Palette.tint2, in: Theme.controlShape)
                .contentShape(Theme.controlShape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(symbol == "chevron.left" ? "Previous Page" : "Next Page")
        .transition(.opacity)
    }

    private func page(_ direction: Int) {
        guard !ids.isEmpty else { return }
        let target = min(max(0, index + direction * pageSize), ids.count - 1)
        withAnimation(reduceMotion ? nil : Theme.Motion.gentle) { position = ids[target] }
    }
}
#endif

/// A configured home/library shelf that loads its own content.
struct ShelfView: View {
    let shelf: ShelfConfig
    /// True in the Library tab, where a media server library's titles remember the server they were opened from.
    var inLibraryTab = false
    @Environment(AppModel.self) private var model
    @State private var items: [MediaItem] = []
    @State private var loaded = false
    /// Replaces the configured title when the row names its seed ("Because You Watched Dune").
    @State private var title: String?

    var body: some View {
        Group {
            if case .builtIn(let b) = shelf.source, b == .continueWatching || b == .nextUp {
                ContinueWatchingShelf(title: shelf.title, nextUpOnly: b == .nextUp).shelfGap()
            } else if case .builtIn(.upcomingEpisodes) = shelf.source {
                UpcomingRow(shelf: shelf)
            } else if case .builtIn(.streamingServices) = shelf.source {
                StreamingServicesShelf(shelf: shelf)
            } else if case .builtIn(.genres) = shelf.source {
                GenresShelf(shelf: shelf)
            } else if !items.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    SectionHeader(title ?? shelf.title, route: .shelf(shelf), linkOnTV: false)
                    PosterRow(items: items, context: shelf.id, libraryProviderID: libraryProviderID, showAll: .shelf(shelf), title: title ?? shelf.title)
                }
                .shelfGap()
                .transition(.opacity)
            } else if !loaded {
                ShelfPlaceholder(title: shelf.title).shelfGap()
            }
        }
        .arrivalFade(while: items.isEmpty)
        .task(id: "\(shelf.id)-\(reloadKey)") { await load() }
    }

    /// What this row's contents depend on. Catalogue rows (trending, popular, Discover) don't change
    /// when you mark something watched, so they don't reload with every library change.
    private var reloadKey: String {
        // Language and region change what TMDb returns, so they reload catalogue rows too.
        var filters = "\(model.settings.general.contentShelfLength)-\(model.settings.metadata.showUnreleasedTitles)-\(model.settings.metadata.language)-\(model.settings.metadata.region)"
        // Filtering to your servers depends on their index, which refreshes with the library.
        if model.settings.mediaServers.onlyShowServerContent { filters += "-\(model.contentVersion)" }
        switch shelf.source {
        case .builtIn(let builtIn) where builtIn.isContentShelf && builtIn != .recommendedForYou && builtIn != .becauseYouWatched:
            return filters
        case .discover:
            return filters
        default:
            return "\(filters)-\(model.contentVersion)"
        }
    }

    private var libraryProviderID: String? {
        if inLibraryTab, case .mediaServerLibrary(let serverID, _) = shelf.source { return serverID }
        return nil
    }

    private func load() async {
        // Upcoming loads its own dated entries, and folder rows their own tiles.
        if case .builtIn(.upcomingEpisodes) = shelf.source { return }
        if case .builtIn(let builtIn) = shelf.source, builtIn.isFolder { return }
        if case .builtIn(.becauseYouWatched) = shelf.source, let seed = model.becauseYouWatchedSeed,
           let source = await model.hydrate([seed]).first {
            title = "Because You Watched \(source.title)"
        }
        // Last time's row at once, while today's is asked for.
        if items.isEmpty, shelf.source.isKeptBetweenLaunches, let kept = try? await ResponseCache.savedFirst({ try await model.shelfItems(for: shelf) }) {
            guard !Task.isCancelled else { return }
            items = kept.value
            if !kept.isOld { loaded = true; return }
        }
        // Unchanged contents leave the row alone, so a reload never re-renders it.
        if let loadedItems = try? await model.shelfItems(for: shelf), loadedItems != items { items = loadedItems }
        loaded = true
    }
}

/// One server's libraries as cards with the server's own cover art, titled with the server's name.
struct ServerLibrariesShelf: View {
    let server: MediaServerConfig
    @Environment(AppModel.self) private var model
    @State private var libraries: [AppModel.ServerLibrary] = []

    var body: some View {
        Group {
            if !libraries.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    SectionHeader<Route>(server.name)
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: Theme.Space.card) {
                            ForEach(libraries) { entry in
                                ServerLibraryCard(entry: entry)
                            }
                        }
                        .padding(.horizontal, Theme.Space.gutter)
                        .padding(.vertical, Platform.isTV ? 36 : 6)
                        .scrollTargetLayout()
                    }
                    .scrollTargetBehavior(.viewAligned)
                    .scrollClipDisabled()
                    .pagingArrows(ids: libraries.map(\.id), itemWidth: Platform.landscapeWidth + Theme.Space.card)
                }
                .transition(.opacity)
            }
        }
        .arrivalFade(while: libraries.isEmpty)
        .task(id: "\(server.id)-\(model.contentVersion)") {
            libraries = await model.serverLibraries(for: server.id)
        }
    }
}

private struct ServerLibraryCard: View {
    let entry: AppModel.ServerLibrary

    private var width: CGFloat { Platform.landscapeWidth }

    var body: some View {
        NavigationLink(value: Route.shelf(entry.shelf)) {
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                RemoteImage(url: entry.library.imageURL, maxPixel: Platform.isTV ? 1000 : 700, fallbackTitle: entry.library.name)
                    .frame(width: width, height: width * 9 / 16)
                    .artworkShape(interactive: true)
                Text(entry.library.name)
                    .font(Theme.Typeface.cardTitle)
                    .foregroundStyle(Theme.Palette.fg)
                    .lineLimit(1)
                    .frame(width: width, alignment: .leading)
            }
        }
        .buttonStyle(CardButtonStyle(lift: 1.04))
        .accessibilityLabel("\(entry.library.name), \(entry.server.name)")
    }
}

/// The room a landscape `FilmCard` takes: its still, its title and the line under it.
struct LandscapeCardGhost: View {
    let width: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            RoundedRectangle(cornerRadius: Theme.Radius.artwork, style: .continuous)
                .fill(Theme.Palette.tint2)
                .frame(width: width, height: width * 9 / 16)
            VStack(alignment: .leading, spacing: 2) {
                GhostWords(font: Theme.Typeface.cardTitle, share: 0.6)
                GhostWords(font: Theme.Typeface.facts, share: 0.35)
            }
            .frame(width: width)
        }
        .accessibilityHidden(true)
    }
}

struct ContinueWatchingShelf: View {
    let title: String
    var nextUpOnly = false
    @Environment(AppModel.self) private var model
    @State private var items: [MediaKey: MediaItem] = [:]
    @State private var loaded = false

    /// Most recent first, so a limit keeps the latest.
    private var entries: [ContinueWatchingBuilder.Entry] {
        let all = nextUpOnly ? model.continueWatching.filter(\.isNextUp) : model.continueWatching
        guard let limit = model.settings.general.continueWatchingLimit else { return all }
        return Array(all.prefix(limit))
    }

    /// Only a limit, or the row being next episodes alone, leaves anything out of it.
    private var hasMore: Bool { entries.count < model.continueWatching.count }

    var body: some View {
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                SectionHeader(title, route: hasMore ? .library(.continueWatching) : nil, linkOnTV: false)
                FilmScroller(ids: entries.map(\.id), itemWidth: Platform.landscapeWidth) {
                    ForEach(entries) { entry in
                        if let item = items[entry.key] {
                            UpNextCell(entry: entry, item: item, width: Platform.landscapeWidth)
                        } else if !loaded {
                            // The card's whole size from the start: a row that opened up when its titles arrived pushed
                            // the page down under a finger already on its way to the Library's list.
                            LandscapeCardGhost(width: Platform.landscapeWidth)
                        }
                    }
                    #if os(tvOS)
                    if hasMore { ShowAllPoster(route: .library(.continueWatching), title: title, landscape: true) }
                    #endif
                }
                .flowSwipeActionsContainer()
            }
            .task(id: entries.map(\.id)) {
                let hydrated = await model.hydrate(entries.map(\.key))
                var map = items
                for item in hydrated { if let key = item.key { map[key] = item } }
                guard !Task.isCancelled else { return }
                // Coming back to the page re-runs this; unchanged titles shouldn't redraw the row.
                guard map != items || !loaded else { return }
                withAnimation(Theme.Motion.fade) {
                    items = map
                    loaded = true
                }
            }
        }
    }
}

/// "★ 7.3 · 2026 · Horror, Science Fiction · 18A · Movie"
struct MetadataLine: View {
    let item: MediaItem
    var certification: String?
    var showType = false
    var showRating = true

    var body: some View {
        // Two genres when there's room, then one, then none: never "Science Fiction,…".
        ViewThatFits(in: .horizontal) {
            row(genres: 2)
            row(genres: 1)
            row(genres: 0)
        }
        .font(Theme.Typeface.body)
        .foregroundStyle(Theme.Palette.muted)
        .lineLimit(1)
    }

    /// Plain words in one line: no star, no outlined rating, no type pill.
    private func row(genres count: Int) -> some View {
        var parts: [String] = []
        if showRating, let vote = item.voteAverage, vote > 0 { parts.append("TMDB " + String(format: "%.1f", vote)) }
        if let year = item.year { parts.append(String(year)) }
        if let runtime = item.runtimeMinutes, runtime > 0, !showType { parts.append(Reel.duration(minutes: runtime)) }
        let genres = item.genres.prefix(count).map(\.name).joined(separator: ", ")
        if !genres.isEmpty { parts.append(genres) }
        if let certification, !certification.isEmpty { parts.append(certification) }
        if showType { parts.append(item.type == .movie ? "Movie" : "Series") }
        // Measured at full width so ViewThatFits can tell; the last choice may still truncate if it must.
        return Text(parts.joined(separator: " · "))
            .fixedSize(horizontal: count > 0, vertical: false)
    }
}

/// Grid of posters with optional infinite scrolling. Every column is the same width, so the frames and strips match.
struct PosterGrid: View {
    let items: [MediaItem]
    var context: String = "grid"
    var alwaysYear = false
    var onReachEnd: (() -> Void)?

    var body: some View {
        // The next page is asked for a few rows before the end, so a quick scroll doesn't run into it. A press held on a
        // remote goes by eight rows a second.
        let nearEnd = items.dropLast(min(Platform.isTV ? 40 : 9, max(0, items.count - 1))).last?.id
        LazyVGrid(columns: PosterGrid.columns, spacing: Theme.Space.cardRow) {
            ForEach(items) { item in
                PosterFilmCard(item: item, context: context, width: nil, alwaysYear: alwaysYear)
                    .onAppear { if item.id == nearEnd || item.id == items.last?.id { onReachEnd?() } }
            }
        }
        .padding(.horizontal, Theme.Space.gutter)
        // And its pictures with it: each used to be asked for only once its empty frame was on the screen.
        .task(id: items.count) {
            guard !NetworkConditions.isExpensive else { return }
            await ImagePipeline.shared.prefetch(items.suffix(20).compactMap(\.posterURL), maxPixel: Platform.isTV ? 600 : 420)
        }
    }

    /// How many pages to ask for at once, after the first; see `Page.run`.
    static let pagesAtOnce = Platform.isTV ? 4 : 1

    static var columns: [GridItem] {
        [GridItem(.adaptive(minimum: Platform.posterWidth, maximum: Platform.posterWidth * 1.35), spacing: Theme.Space.card, alignment: .top)]
    }
}

struct ToastView: View {
    let message: String
    var body: some View {
        Text(message)
            .font(Theme.Typeface.control)
            .padding(.horizontal, Platform.isTV ? 28 : 20)
            .padding(.vertical, Platform.isTV ? 14 : 11)
            .foregroundStyle(Theme.Palette.bg)
            .background(Theme.Palette.fg, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 1))
            // A toast only reports; it has nothing to press. Lying over the top of the page for a few seconds, it would
            // otherwise swallow a press meant for whatever is under it, such as the list buttons it is reporting on.
            .allowsHitTesting(false)
            .transition(.move(edge: .top).combined(with: .opacity))
    }
}

/// Home with nothing to show yet: no server and no TMDB key (a Marquee Account that holds neither, say).
struct MissingKeyView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        ContentUnavailableView {
            Text("Connect Your Server").font(Theme.Typeface.heading)
        } description: {
            Text("Add your Jellyfin, Emby or Plex server in Settings → Media Servers, and its library fills Home.")
                .font(Theme.Typeface.reading)
        } actions: {
            Button("Open Settings") { model.showSettings = true }.buttonStyle(PrimaryButtonStyle())
        }
    }
}

/// What a screen only TMDB can fill shows without a key: calm, one line on what a key adds, and the way to Settings. Never an
/// error, since nothing went wrong.
struct NeedsTMDBView: View {
    let title: String
    let line: String
    @Environment(AppModel.self) private var model

    var body: some View {
        ContentUnavailableView {
            Text(title).font(Theme.Typeface.heading)
        } description: {
            // A reading width, so on a television it isn't one line across the room.
            Text(line).font(Theme.Typeface.reading).frame(maxWidth: 520 * Theme.scale)
        } actions: {
            Button("Open Settings") {
                // Straight to Metadata, where the key goes.
                model.showSettings = true
                model.settingsPath = [.settings(.metadata)]
            }
                .buttonStyle(GlassButtonStyle())
                .accessibilityIdentifier("needs-tmdb-settings")
        }
        // Centred on the page, whatever stack it sits in.
        .frame(maxWidth: .infinity)
        // Its own element around the words and the button, or the button would take this name in place of its own.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("needs-tmdb")
    }
}

extension View {
    /// Reports whether the user is touching a scroll view (iOS 18+), to pause auto-advance.
    @ViewBuilder
    func onScrollPhaseChangeIfAvailable(_ action: @escaping (Bool) -> Void) -> some View {
        if #available(iOS 18.0, macOS 15.0, tvOS 18.0, *) {
            onScrollPhaseChange { _, phase in action(phase != .idle) }
        } else {
            self
        }
    }
}

/// Lays children out left to right, starting a new line when the next one doesn't fit.
/// Lines are centred or leading-aligned.
struct WrappingRow: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6
    var centered = false

    private func lines(_ subviews: Subviews, width: CGFloat) -> [[(index: Int, size: CGSize)]] {
        var lines: [[(index: Int, size: CGSize)]] = [[]]
        var x: CGFloat = 0
        for (i, view) in subviews.enumerated() {
            let size = view.sizeThatFits(.unspecified)
            // The row is given the width it measured, rounded to the screen's pixels: a hair less than that still fits. Without
            // the allowance its last child started a line there was no room for, over whatever came below.
            if !lines[lines.count - 1].isEmpty, x + spacing + size.width > width + 1 {
                lines.append([])
                x = 0
            }
            x += (lines[lines.count - 1].isEmpty ? 0 : spacing) + size.width
            lines[lines.count - 1].append((i, size))
        }
        return lines
    }

    private func width(of line: [(index: Int, size: CGSize)]) -> CGFloat {
        line.reduce(0) { $0 + $1.size.width } + spacing * CGFloat(max(0, line.count - 1))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let available = proposal.width ?? .infinity
        let rows = lines(subviews, width: available)
        let height = rows.reduce(0) { $0 + ($1.map(\.size.height).max() ?? 0) } + lineSpacing * CGFloat(max(0, rows.count - 1))
        let widest = rows.map(width(of:)).max() ?? 0
        return CGSize(width: proposal.width.map { min($0, widest) } ?? widest, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for line in lines(subviews, width: bounds.width) {
            let lineHeight = line.map(\.size.height).max() ?? 0
            var x = centered ? bounds.minX + (bounds.width - width(of: line)) / 2 : bounds.minX
            for item in line {
                subviews[item.index].place(at: CGPoint(x: x, y: y + (lineHeight - item.size.height) / 2), proposal: ProposedViewSize(item.size))
                x += item.size.width + spacing
            }
            y += lineHeight + lineSpacing
        }
    }
}
