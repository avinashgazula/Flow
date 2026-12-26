import SwiftUI
import FlowKit

/// What Home leads with: a title, the episode if it is one, and how far in.
struct HomeLead: Equatable, Identifiable {
    enum Kind: Equatable { case resume, nextUp, pick }

    var item: MediaItem
    var episode: EpisodeRef?
    var progress: PlaybackProgress?
    var kind: Kind = .pick
    /// The Continue Watching entry it came from, so Up Next doesn't list it twice.
    var entryID: String?

    var id: String { entryID ?? item.id }

    /// Minutes still to watch, when the app knows (a resume point, or a runtime).
    var minutes: Int? { Reel.minutesLeft(progress: progress, runtimeMinutes: item.runtimeMinutes) }
}

/// Home, as a streaming app's hero: the title's artwork runs edge to edge and up under the top bar, fading at its foot into
/// the page, and over the fade sit the title's logo (its name in bold system type when TMDb has no logo art), one line of
/// facts, a solid Resume (or Play) pill and a round Watchlist button (Apple TV: More Info). The lead turns through the top picks (Settings →
/// Shelves → Top Pick) and never what is in progress, which is Up Next's; it turns by itself every few seconds with a cross-fade (`HomeRotation`) unless the viewer is touching,
/// pointing at or focused on it. A swipe follows the finger. Under it come Up Next and the shelves, each under its title in
/// bold system type (the title is the See All link), one even gap between them and no rules. A title's page opens the same way
/// (`TitleHero`). The pills and round buttons here are the language every screen speaks (web/DESIGN.md, Home Lead).
struct HomeView: View {
    @Environment(AppModel.self) private var model
    /// What the lead turns through: the top picks, ten at most. Never Continue Watching; a pick that was started still shows its progress.
    @State private var leads: [HomeLead] = []
    @State private var leadIndex = 0
    /// Whether the leads have been asked for yet, so the picture's place is held (and not a bare header) while they load.
    @State private var loadedLeadKey: String?
    @State private var refreshGeneration = 0
    /// Logo art by title (an empty path is "none", no entry is "not asked yet") and what the list endpoints don't carry: the
    /// runtime and the rating. Both are asked for lazily, never ahead of the first paint.
    @State private var logos: [String: String] = [:]
    @State private var extras: [String: LeadExtras] = [:]
    /// Coordinates carousel auto-rotation in an isolated observer so focus/scroll state changes never re-evaluate HomeView.body.
    @State private var rotationController = LeadRotationController()
    /// Whether Home is the page on screen; a pushed page or another tab holds the turn.
    @State private var onScreen = false
    /// Where the bar ends and how much a notch takes at each side: the picture runs under the bar and to both edges, so the
    /// words keep clear of them (a phone on its side).
    @State private var barBottom: CGFloat = 0
    /// The lead's picture has scrolled up under the bar: the page then fades out under the clock (`topFade`).
    @State private var pastLead = false
    @State private var sideLeading: CGFloat = 0
    @State private var sideTrailing: CGFloat = 0
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    private var general: GeneralSettings { model.settings.general }

    /// The enabled shelves, minus the ones their General switches turn off.
    private var shelves: [ShelfConfig] {
        // Without TMDB, the rows a server can fill, led by its Recently Added.
        model.metadataSource.homeShelves(model.settings.shelves).filter { shelf in
            guard shelf.enabled else { return false }
            switch shelf.source {
            case .builtIn(.continueWatching): return general.showContinueWatching
            case .builtIn(.upcomingEpisodes): return general.showUpcoming
            default: return true
            }
        }
    }

    /// Continue Watching and Next Up are one section on Home, "Up Next", under the lead; the other shelves are rows below.
    private var rowShelves: [ShelfConfig] {
        shelves.filter { shelf in
            if case .builtIn(let builtIn) = shelf.source, builtIn == .continueWatching || builtIn == .nextUp { return false }
            return true
        }
    }

    private var showsUpNext: Bool {
        shelves.contains { shelf in
            if case .builtIn(let builtIn) = shelf.source { return builtIn == .continueWatching || builtIn == .nextUp }
            return false
        }
    }

    private var servers: [MediaServerConfig] {
        model.mediaServers.map(\.config).filter { model.settings.mediaServers.showsHomeRow(for: $0.id) }
    }

    /// Whether the lead can turn by itself at all. The screenshot tour and the UI tests need a lead that holds still, and
    /// VoiceOver users a lead that doesn't change under them.
    private var rotates: Bool {
        HomeRotation.advancesByItself(setting: general.heroAutoAdvance, titles: leads.count, reduceMotion: reduceMotion)
            && !voiceOver && !Self.automated
    }

    private static let automated: Bool = {
        let defaults = UserDefaults.standard
        // The iPhone and iPad UI tests keep the player's controls up, so that key tells them apart; Apple TV's pass the other.
        return ScreenshotTour.isRequested || defaults.bool(forKey: "FlowNoRotation") || defaults.bool(forKey: "FlowKeepPlayerControls")
    }()

    /// What decides the lead: the top picks' sources, and what is in progress (a pick that was started shows its progress).
    private var leadKey: String {
        "\(model.contentVersion)-\(model.metadataSource.hasTMDB)-\(general.showContinueWatching)-\(model.continueWatching.first?.id ?? "none")-\(general.heroSource.rawValue)-\(general.heroSecondarySource?.rawValue ?? "")-\(general.heroOnlyMyLanguages)"
    }

    private var isActive: Bool {
        onScreen && scenePhase == .active && model.selectedTab == .home && model.activePlayback == nil
    }

    private var activeLead: HomeLead? {
        guard isActive, leads.indices.contains(leadIndex) else { return nil }
        return leads[leadIndex]
    }

    var body: some View {
        activePage
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false }
        // The page names itself in its own red label, so the bar carries no title.
        #if os(iOS)
        .navigationTitle("")
        .inlineNavigationTitle()
        #elseif os(macOS)
        .navigationTitle("Home")
        #endif
        #if os(iOS)
        .toolbar { SettingsToolbarItem { model.showSettings = true } }
        .flowMinimizingToolbar()
        // The Mac's Settings is always at the foot of the sidebar.
        #elseif os(tvOS)
        .toolbar {
            // tvOS 17 has no Settings tab.
            if !model.settingsInTab {
                ToolbarItem(placement: .automatic) {
                    Button { model.showSettings = true } label: { Image(systemName: "gearshape.fill") }
                        .accessibilityLabel("Settings")
                        .tint(Theme.Palette.text)
                }
            }
        }
        #endif
    }

    private var activePage: some View {
        // A new shelf can have the same count and selected index but entirely different titles.
        let key = isActive ? "\(refreshGeneration)-\(leadKey)" : nil
        let current = activeLead
        let neighbours: [MediaItem] = current == nil ? [] : adjacentItems
        let visibleIDs: [String] = current == nil ? [] : leads.map(\.item.id)
        let extrasKey = visibleIDs + [current?.item.id ?? ""]
        let artworkKey: [String] = neighbours.flatMap { item in
            [item.id, item.backdropPath ?? "", logos[item.id] ?? ""]
        }
        return homeContent
        .environment(\.homeShelfRefresh, isActive ? refreshGeneration : nil)
        .task(id: key) {
            guard let key, key != loadedLeadKey || leads.isEmpty else { return }
            await loadLeads(key: key)
        }
        .task(id: visibleIDs) {
            if !visibleIDs.isEmpty { await loadLogos() }
        }
        .task(id: extrasKey) {
            if current != nil { await loadExtras() }
        }
        .task(id: artworkKey) {
            if !neighbours.isEmpty { await prefetchAdjacentLeads(neighbours) }
        }
        .background {
            LeadRotationDriver(
                controller: rotationController,
                leadIDs: leads.map(\.id),
                canRun: rotates && current != nil
            ) {
                guard leads.count > 1 else { return }
                withAnimation(Theme.Motion.enter) { leadIndex = HeroLead.wrapped(leadIndex, by: 1, count: leads.count) }
            }
        }
    }

    private var homeContent: some View {
        Group {
            if !model.metadataSource.hasTMDB && !model.metadataSource.hasServers {
                MissingKeyView()
            } else {
                GeometryReader { proxy in
                    ScrollViewReader { reader in
                    ScrollView {
                        page(size: proxy.size)
                    }
                    // The screenshot tour scrolls down to the shelves; nothing else sets this.
                    .onChange(of: model.pageScrollTarget) { _, target in
                        guard target == "home-shelves" else { return }
                        if let first = rowShelves.first { reader.scrollTo(first.id, anchor: .top) }
                        model.pageScrollTarget = nil
                    }
                    .scrollIndicators(.hidden)
                    .onScrollPhaseChangeIfAvailable { rotationController.scrolling = $0 }
                    .refreshable {
                        await model.refreshLibrary(force: true)
                        if !Task.isCancelled { refreshGeneration &+= 1 }
                    }
                    // The lead's picture runs under the navigation bar (iPhone and iPad) and under the tab bar (Apple TV), as
                    // a title's page does.
                    #if os(iOS)
                    .ignoresSafeArea(edges: .top)
                    .background { insetsProbe }
                    .overlay(alignment: .top) { topFade }
                    .modifier(PastLeadReader(threshold: leadHeight(size: proxy.size) - barBottom - 48, past: $pastLead))
                    #elseif os(tvOS)
                    .ignoresSafeArea(edges: [.top, .horizontal])
                    .background { insetsProbe }
                    #endif
                    }
                }
            }
        }
        .background(PageGround())
    }

    // MARK: Layout

    #if os(iOS) || os(tvOS)
    #if os(iOS)
    /// Once the lead's picture has scrolled away, the page fades into its own colour under the clock and the Settings
    /// button, so posters and section titles never run straight under them. The page runs under the bar (it ignores the
    /// top safe area for the picture), so the system's scroll edge has nowhere to draw: this is that edge, drawn here.
    private var topFade: some View {
        // From the very top of the screen, behind the clock.
        PageGroundFade(height: max(barBottom, 44) + 20)
            .opacity(pastLead ? 1 : 0)
            .animation(Theme.Motion.state, value: pastLead)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
    #endif

    /// Reads the bar's height and the notch's width from behind the scroll view, which ignores the safe area to run under them.
    private var insetsProbe: some View {
        Color.clear
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { new in
                if new > 0, abs(new - barBottom) > 0.5 { barBottom = new }
            }
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.leading } action: { new in
                if abs(new - sideLeading) > 0.5 { sideLeading = new }
            }
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.trailing } action: { new in
                if abs(new - sideTrailing) > 0.5 { sideTrailing = new }
            }
    }
    #endif

    /// How far the picture runs up above the page's own top: under the navigation bar on iPhone and iPad, the tab bar on
    /// Apple TV, nothing on a Mac (its toolbar is the window's).
    private var topExtra: CGFloat {
        #if os(iOS)
        return barBottom
        #elseif os(tvOS)
        // The safe area already clears the tab bar; this is what it measures, with a floor in case it hasn't yet.
        return max(barBottom, 110)
        #else
        return 0
        #endif
    }

    /// The room the words keep from each side: the page's gutter, plus a notch's safe area on a phone on its side. Apple TV's
    /// page ignores its safe area and the gutter alone is its margin.
    private var leadingInset: CGFloat { Theme.Space.gutter + (Platform.isTV ? 0 : sideLeading) }
    private var trailingInset: CGFloat { Theme.Space.gutter + (Platform.isTV ? 0 : sideTrailing) }

    /// How tall the lead's picture is on a page of this size.
    private func leadHeight(size: CGSize) -> CGFloat {
        let shape = HeroLead.shape(width: Double(size.width), isTV: Platform.isTV)
        return CGFloat(HeroLead.height(shape: shape, width: Double(size.width), viewport: Double(size.height + topExtra)))
    }

    private func page(size: CGSize) -> some View {
        let shape = HeroLead.shape(width: Double(size.width), isTV: Platform.isTV)
        let height = leadHeight(size: size)
        // Each shelf brings the space above it (`shelfGap`).
        return VStack(alignment: .leading, spacing: 0) {
            LazyVStack(alignment: .leading, spacing: 0) {
                Group {
                    if !leads.isEmpty {
                        LeadCarousel(leads: leads, index: $leadIndex, logos: logos, extras: extras, shape: shape, height: height,
                                     leadingInset: leadingInset, trailingInset: trailingInset, topInset: topExtra,
                                     chose: { rotationController.chose() },
                                     touching: { rotationController.touching = $0 },
                                     engaged: { rotationController.focusInside = $0 })
                            #if os(iOS)
                            .sensoryFeedback(.selection, trigger: rotationController.manualTurnTick)
                            #endif
                            #if os(iOS)
                            .ignoresSafeArea(edges: .horizontal)
                            #elseif os(macOS)
                            .ignoresSafeArea(edges: .top)
                            #endif
                            #if !os(tvOS)
                            .onHover { rotationController.pointerOver = $0 }
                            #endif
                            .transition(.opacity)
                    } else if loadedLeadKey == nil {
                        // Held while the picks load, so the page doesn't jump when the picture arrives.
                        // It fades into the page at its foot, as the picture will.
                        Rectangle().fill(LinearGradient(stops: [.init(color: Theme.Palette.tint2, location: 0), .init(color: Theme.Palette.tint2, location: 0.45),
                                                                .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
                            .frame(height: height)
                            .shimmering()
                            .accessibilityHidden(true)
                            #if os(iOS)
                            .ignoresSafeArea(edges: .horizontal)
                            #endif
                    } else {
                        // No picks at all: the first shelf starts clear of the bar it would otherwise run under.
                        Color.clear.frame(height: max(0, plainTop - Theme.Space.section)).accessibilityHidden(true)
                    }
                }
                .arrivalFade(while: leads.isEmpty)
                #if !os(tvOS)
                SavedShelf()
                #endif
                if showsUpNext {
                    UpNextSection(leadEntryID: nil)
                }
                ForEach(rowShelves) { shelf in
                    HomeRow(shelf: shelf)
                }
                if shelves.isEmpty {
                    ContentUnavailableView("No Shelves", systemImage: "square.grid.2x2", description: Text("Turn shelves on in Settings → Shelves."))
                }
            }
            // Below the lazy stack, not its last row: there SwiftUI loaded and dropped it for ever once the page was scrolled a
            // little, and the app froze (iOS 26, a Home of only a server's rows).
            ServerLibrariesIndex(servers: servers)
        }
        .environment(\.shelfGap, Theme.Space.section)
        .padding(.bottom, Theme.Space.xxl)
    }

    /// Where the page's first shelf starts when there is no picture: clear of the bar it would otherwise run under.
    private var plainTop: CGFloat {
        #if os(iOS)
        return barBottom + Theme.Space.s
        #elseif os(tvOS)
        return topExtra
        #else
        return Theme.Space.xxs
        #endif
    }

    // MARK: Loading

    private func loadLeads(key: String) async {
        #if DEBUG && !os(macOS)
        BrowseCheck.mark("asked")
        #endif
        // Last time's titles at once, and today's as they come: the charts are kept half an hour, so all but a quick return to
        // the app opened on an empty picture until the network had answered.
        let old = key + "-kept"
        if leads.isEmpty {
            let kept = await ResponseCache.savedFirst { await model.heroItems() }
            guard !Task.isCancelled else { return }
            if !kept.value.isEmpty {
                // Not under the key itself while today's are to come, so a page left before they do asks for them on its return.
                show(kept.value, key: kept.isOld ? old : key)
                guard kept.isOld else { return }
            }
        }
        let keepsPlace = loadedLeadKey == old
        var chart = await model.heroItems()
        // The settings changed while this was loading, and another load is on its way with the new ones.
        guard !Task.isCancelled else { return }
        // Nothing came. If the connection dropped just as Marquee opened, Home would go without its picture until the page was
        // next pulled down, so it asks a few times more. The page doesn't wait for that.
        for pause in [2, 5, 15] where chart.isEmpty {
            if leads.isEmpty { loadedLeadKey = key }
            do { try await Task.sleep(for: .seconds(pause)) } catch { return }
            chart = await model.heroItems()
            guard !Task.isCancelled else { return }
        }
        show(chart, key: key, keepsPlace: keepsPlace)
    }

    /// Puts the picks up as the lead's slides. `keepsPlace` leaves the title on show where it is.
    private func show(_ chart: [MediaItem], key: String, keepsPlace: Bool = false) {
        // The tests always open on the same one.
        let picks = Self.automated ? chart : model.opened(chart, choosing: !keepsPlace)
        // A pick that was started keeps its resume point, so it shows its progress and Resume; nothing in progress is added.
        let started: [MediaKey: ContinueWatchingBuilder.Entry] = general.showContinueWatching ? Dictionary(model.continueWatching.filter { !$0.isNextUp }.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first }) : [:]
        let out = HeroLead.slides(picks: picks, key: { $0.key }, started: started).map { slide in
            slide.started.map { HomeLead(item: slide.pick, episode: $0.episode, progress: $0.progress, kind: .resume) } ?? HomeLead(item: slide.pick)
        }
        // Nothing new came, after all the asking: last time's stay.
        if keepsPlace, out.isEmpty { return }
        loadedLeadKey = key
        guard out != leads else { return }
        if keepsPlace, leads.indices.contains(leadIndex) {
            let kept = HeroLead.keeping(leads[leadIndex], at: leadIndex, in: out, id: \.item.id)
            leads = kept.items
            leadIndex = kept.index
        } else {
            leads = out
            leadIndex = min(leadIndex, max(0, out.count - 1))
        }
        #if DEBUG && !os(macOS)
        BrowseCheck.mark("leads")
        #endif
    }

    private var adjacentItems: [MediaItem] {
        let snapshot = leads
        guard snapshot.count > 1 else { return [] }
        let current = min(max(leadIndex, 0), snapshot.count - 1)
        let candidateIndices = [
            HeroLead.wrapped(current, by: 1, count: snapshot.count),
            HeroLead.wrapped(current, by: -1, count: snapshot.count),
        ]
        var seenIndices = Set<Int>()
        return candidateIndices.compactMap { idx -> MediaItem? in
            guard idx != current, seenIndices.insert(idx).inserted else { return nil }
            return snapshot[idx].item
        }
    }

    private func prefetchAdjacentLeads(_ adjacentItems: [MediaItem]) async {
        let backdropSize: TMDBImageSize = Platform.isPhone ? .backdropLarge : .original
        let backdropMaxPixel = Platform.isTV ? 1920 : (Platform.isPhone ? 1280 : 2400)
        let backdropURLs = adjacentItems.compactMap { TMDBImage.url($0.backdropPath, size: backdropSize) }
        let logoURLs = adjacentItems.compactMap { item -> URL? in
            guard let path = logos[item.id], !path.isEmpty else { return nil }
            return TMDBImage.url(path, size: .logo)
        }
        await ImagePipeline.shared.prefetch(backdropURLs, maxPixel: backdropMaxPixel)
        guard !Task.isCancelled else { return }
        await ImagePipeline.shared.prefetch(logoURLs, maxPixel: Platform.isTV ? 1200 : 800, computeLogoTone: true)
    }

    /// The titles' logo art, a request each (the lists a lead is picked from carry none), cached by the catalogue. They arrive
    /// as they answer, and a title with none is recorded as none so its name is set instead. One whose request failed shows
    /// its name too and is asked about again: one dropped request at launch left a film without its logo until the next one.
    private func loadLogos() async {
        guard let catalog = model.catalog else {
            // A server's titles carry their logo, or none: the name is set instead.
            for item in leads.map(\.item) where logos[item.id] == nil { logos[item.id] = item.logoPath ?? "" }
            return
        }
        let wanted = leads.map(\.item).filter { logos[$0.id] == nil }
        await withTaskGroup(of: Void.self) { group in
            for item in wanted {
                group.addTask { @MainActor in
                    // Kept a month for this: a film's lettering hardly ever changes, and the picture shouldn't stand there without it.
                    if let kept = try? await ResponseCache.savedFirst(upTo: 30 * 86400, { try await catalog.findLogo(for: item) }), let path = kept.value {
                        if !Task.isCancelled { logos[item.id] = path }
                        return
                    }
                    guard !Task.isCancelled else { return }
                    for wait in [3, 15, nil] as [Double?] {
                        do {
                            let path = try await catalog.findLogo(for: item) ?? ""
                            if !Task.isCancelled { logos[item.id] = path }
                            return
                        } catch {
                            guard !Task.isCancelled else { return }
                            logos[item.id] = ""
                            guard let wait else { return }
                            try? await Task.sleep(for: .seconds(wait))
                            guard !Task.isCancelled else { return }
                        }
                    }
                }
            }
        }
    }

    /// The runtime and rating of the title on show and the one after it, from the catalogue's cached details, so the line of
    /// facts is whole by the time the next title fades in.
    private func loadExtras() async {
        let snapshot = leads
        guard let catalog = model.catalog, !snapshot.isEmpty else { return }
        let current = min(max(leadIndex, 0), snapshot.count - 1)
        let next = HeroLead.wrapped(current, by: 1, count: snapshot.count)
        let targets = (next == current ? [snapshot[current]] : [snapshot[current], snapshot[next]])
            .filter { extras[$0.item.id] == nil && $0.item.ids.tmdb != nil }
        guard !targets.isEmpty else { return }
        await withTaskGroup(of: (String, LeadExtras)?.self) { group in
            for lead in targets {
                guard let id = lead.item.ids.tmdb else { continue }
                group.addTask {
                    guard let detail = try? await ResponseCache.savedFirst(upTo: 30 * 86400, { try await catalog.details(lead.item.type, id: id) }).value else { return nil }
                    return (lead.item.id, LeadExtras(minutes: detail.item.runtimeMinutes.flatMap { $0 > 0 ? $0 : nil }, certification: detail.item.certification))
                }
            }
            for await result in group {
                guard !Task.isCancelled, let (id, extra) = result else { continue }
                extras[id] = extra
            }
        }
    }
}

// MARK: - The lead

/// What the lists leave out and a title's details have: how long it runs and its rating.
struct LeadExtras: Equatable {
    var minutes: Int?
    var certification: String?
}

/// What can hold focus in the lead on Apple TV: Resume and More Info.
/// Left on Resume and Right on More Info step the hero carousel without adding a vertical focus stop.
enum LeadFocus: Hashable { case resume, details }

private extension HomeLead.Kind {
    var hero: HeroLead.Kind {
        switch self {
        case .resume: return .resume
        case .nextUp: return .nextUp
        case .pick: return .pick
        }
    }
}

/// The lead's slides, one on show: cross-fading when it turns by itself or from the remote, following the finger on a swipe
/// (the neighbour slides in beside it). The dots sit over the foot of the picture, centred on a phone and at the right on a
/// wide screen (under the buttons on Apple TV, where focus has to be able to step down to them).
struct LeadCarousel: View {
    #if os(tvOS)
    @Environment(AppModel.self) private var model
    private var focusedResume: HomeLead? {
        guard focus == .resume, leads.indices.contains(index), leads[index].kind == .resume else { return nil }
        return leads[index]
    }
    #endif
    let leads: [HomeLead]
    @Binding var index: Int
    let logos: [String: String]
    let extras: [String: LeadExtras]
    let shape: HeroLead.Shape
    let height: CGFloat
    /// The room the words keep from each edge.
    let leadingInset: CGFloat
    let trailingInset: CGFloat
    /// How far the picture runs up under the bar, so the scrim behind the bar's buttons covers it.
    let topInset: CGFloat
    /// A person (not the clock) chose a title, so it stays where they put it.
    let chose: () -> Void
    /// A finger is on the lead (iOS), so it isn't turned out from under it.
    var touching: (Bool) -> Void = { _ in }
    /// Focus is inside the lead (Apple TV), so the title isn't turned out from under a focused button.
    var engaged: (Bool) -> Void = { _ in }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Where focus is inside the lead. Apple TV starts it on Resume, so one press of Select carries on watching.
    @FocusState private var focus: LeadFocus?
    #if os(tvOS)
    /// Home went away (a title's page opened) with focus in the lead, so focus coming back is a return, not an arrival.
    @State private var returning = false
    /// Where focus was when it last left the lead.
    @State private var leftFrom: LeadFocus?
    #endif
    @State private var width: CGFloat = 0
    /// A swipe: how far the finger has moved, which neighbour is showing (1 the next, -1 the previous), and whether the
    /// slides are finishing the move.
    @State private var drag = LeadDrag()
    @State private var peekSide = 0
    @State private var settling = false
    #if os(iOS)
    @State private var axis: Axis?
    @GestureState private var fingerDown = false
    #endif

    private var wide: Bool { shape != .phone }

    private struct Entry: Identifiable {
        let lead: HomeLead
        let offset: CGFloat
        let current: Bool
        var id: String { lead.id }
    }

    /// The slide on show and, mid-swipe, the neighbour beside it.
    private var entries: [Entry] {
        guard leads.indices.contains(index) else { return [] }
        var out = [Entry(lead: leads[index], offset: 0, current: true)]
        if peekSide != 0, leads.count > 1 {
            let neighbour = leads[HeroLead.wrapped(index, by: peekSide, count: leads.count)]
            if neighbour.id != leads[index].id { out.append(Entry(lead: neighbour, offset: CGFloat(peekSide) * width, current: false)) }
        }
        return out
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            ZStack {
                #if os(tvOS)
                if leads.indices.contains(index) {
                    let lead = leads[index]
                    LeadSlide(lead: lead, logo: logos[lead.item.id], extras: extras[lead.item.id] ?? LeadExtras(),
                              shape: shape, height: height, leadingInset: leadingInset, trailingInset: trailingInset, topInset: topInset,
                              interactive: true, focus: $focus, onStep: go)
                }
                #else
                ForEach(entries) { entry in
                    LeadSlide(lead: entry.lead, logo: logos[entry.lead.item.id], extras: extras[entry.lead.item.id] ?? LeadExtras(),
                              shape: shape, height: height, leadingInset: leadingInset, trailingInset: trailingInset, topInset: topInset,
                              interactive: entry.current && peekSide == 0, focus: $focus, onStep: go)
                        .offset(x: entry.offset)
                        .transition(.opacity)
                }
                #endif
            }
            .modifier(FollowsDrag(drag: drag))
            #if os(macOS)
            // A mouse has no swipe, so a Mac gets the one control the picture needs.
            if leads.count > 1 {
                CircleButton(systemImage: "chevron.right", label: "Next Title", onPage: true) { go(1) }
                    .padding(.trailing, trailingInset)
                    .padding(.bottom, Theme.Space.xl)
            }
            #endif
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .clipped()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        #if os(iOS)
        .modifier(LeadSwipe(fallback: swipe, changed: follow, ended: { finish(translation: $0, velocity: $1) }))
        .onChange(of: fingerDown) { _, down in
            // A drag the system took away (the page began to scroll) never ends: settle back rather than stay mid-swipe.
            if !down, axis == .horizontal, !settling { finish(translation: drag.x, velocity: 0) }
        }
        #endif
        #if os(tvOS)
        .defaultFocus($focus, LeadFocus?.some(.resume))
        .task(id: focusedResume?.id) {
            if let lead = focusedResume { await model.prepareResume([(lead.item, lead.episode, lead.progress?.positionSeconds)]) }
        }
        .onChange(of: focus) { old, now in
            engaged(now != nil)
            // Down from the tab bar goes to the nearest button, which is More Info when it sits under the Home tab. Arriving
            // from outside the lead lands on Resume, so one press of Select carries on watching; coming back from a page
            // keeps focus where it was.
            if old == nil, now == .details, !returning { focus = .resume }
            if now != nil { returning = false }
            leftFrom = now == nil ? old : nil
        }
        .onDisappear {
            // Focus may already have gone to the new page when the lead disappears.
            returning = (focus ?? leftFrom) != nil
            engaged(false)
        }
        #endif
        .accessibilityElement(children: .contain)
        // Nothing on screen counts the titles; VoiceOver still says which one this is.
        .accessibilityLabel(leads.count > 1 ? "Title \(index + 1) of \(leads.count)" : "")
        .accessibilityAction(named: "Next Title") { go(1) }
        .accessibilityAction(named: "Previous Title") { go(-1) }
    }

    /// A choice: the Mac's next button, the remote's Left and Right, VoiceOver's actions. It cross-fades, and the lead stays where it was put.
    private func go(_ delta: Int) {
        guard leads.count > 1, !settling else { return }
        withAnimation(reduceMotion ? nil : Theme.Motion.spring) { index = HeroLead.wrapped(index, by: delta, count: leads.count) }
        chose()
    }

    #if os(iOS)
    /// A swipe, touch and pen only. The slide follows the finger one to one (no animation: this is the hand), then finishes
    /// the move or settles back. Only a mostly sideways drag is the lead's: the page scrolls up and down under the finger.
    private var swipe: some Gesture {
        DragGesture(minimumDistance: 14)
            .updating($fingerDown) { _, state, _ in state = true }
            .onChanged { value in
                guard leads.count > 1, !settling else { return }
                if axis == nil { axis = abs(value.translation.width) > abs(value.translation.height) ? .horizontal : .vertical }
                guard axis == .horizontal else { return }
                follow(value.translation.width)
            }
            .onEnded { value in
                defer { axis = nil }
                guard axis == .horizontal, !settling else { return }
                finish(translation: value.translation.width, velocity: value.velocity.width)
            }
    }

    /// The slide under the finger, one to one.
    private func follow(_ translation: CGFloat) {
        guard leads.count > 1, !settling, !reduceMotion else { return }
        if drag.x == 0 && peekSide == 0 { touching(true) }
        drag.x = translation
        // Only when it changes sides: setting it draws both slides again.
        let side = translation < 0 ? 1 : -1
        if translation != 0, side != peekSide { peekSide = side }
    }

    private func finish(translation: CGFloat, velocity: CGFloat) {
        guard !settling else { return }
        axis = nil
        touching(false)
        let turn = HeroLead.swipe(translation: Double(translation), velocity: Double(velocity), width: Double(width))
        settling = true
        let target: CGFloat = turn == 0 ? 0 : -CGFloat(turn) * width
        // The neighbour is the new current slide, at the same place on screen, so handing over changes nothing the eye can see.
        let handOver = {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                if turn != 0 {
                    index = HeroLead.wrapped(index, by: turn, count: leads.count)
                    chose()
                }
                drag.x = 0
                peekSide = 0
                settling = false
            }
        }
        if reduceMotion {
            handOver()
        } else {
            withAnimation(turn == 0 ? Theme.Motion.snappySpring : Theme.Motion.momentumSpring) { drag.x = target } completion: { handOver() }
        }
    }
    #endif
}

/// How far a finger has moved the slides. On its own, so a frame of a swipe moves them and draws nothing again: kept by the
/// carousel, each of up to 120 a second worked out both slides afresh, their fades, facts and buttons.
@Observable
private final class LeadDrag {
    var x: CGFloat = 0
}

private struct FollowsDrag: ViewModifier {
    let drag: LeadDrag
    func body(content: Content) -> some View { content.offset(x: drag.x) }
}

/// One title: its artwork, the fade into the page, and over the fade its logo, facts and buttons. The picture is a button
/// that opens the title, behind the words.
private struct LeadSlide: View {
    let lead: HomeLead
    /// The logo's path: nil while it is being asked for, empty when the title has none.
    let logo: String?
    let extras: LeadExtras
    let shape: HeroLead.Shape
    let height: CGFloat
    let leadingInset: CGFloat
    let trailingInset: CGFloat
    let topInset: CGFloat
    let interactive: Bool
    var focus: FocusState<LeadFocus?>.Binding
    var onStep: (Int) -> Void = { _ in }
    @Environment(AppModel.self) private var model

    private var item: MediaItem { lead.item }
    private var wide: Bool { shape != .phone }
    private var minutes: Int? { lead.minutes ?? extras.minutes }

    private var facts: [String] {
        HeroLead.facts(kind: lead.kind.hero, episode: lead.episode, year: item.year, genres: item.genres.map(\.name),
                       certification: item.certification ?? extras.certification, minutesLeft: minutes)
    }

    private var spoken: String {
        Reel.spokenListing(title: item.title, episode: lead.episode, minutesLeft: lead.kind == .resume ? minutes : nil,
                           endsAt: minutes.map { Reel.endDate(from: Date(), minutesLeft: $0) }, extra: model.lastEdgeFormat(for: item))
    }

    /// The facts' type scales a little with the room.
    private var logoMaxHeight: CGFloat {
        switch shape {
        case .phone: return 96
        // A phone on its side is wide but only about 300 points high: there the logo keeps to a fifth of the picture, or
        // it fills the top of it and runs up under the status bar.
        case .wide: return min(112, height * 0.22)
        case .tv: return 190
        }
    }

    private var logoMaxWidth: CGFloat {
        switch shape {
        case .phone: return 320
        case .wide: return 520
        case .tv: return 760
        }
    }

    /// The name in bold system type, for a title with no logo: 52 on a phone, 64 on a tablet or Mac, 96 on Apple TV.
    private var nameSize: CGFloat {
        switch shape {
        case .phone: return 48
        case .wide: return min(Platform.isMac ? 56 : 64, height * 0.15)
        case .tv: return 96
        }
    }

    /// The room under the words.
    private var bottomInset: CGFloat {
        switch shape {
        case .phone: return Theme.Space.l
        case .wide: return Theme.Space.xl
        // The section's own gap follows, and the two together left the first row's cards mostly off the screen.
        case .tv: return Theme.Space.s
        }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            art
                .modifier(HeroMelt(wide: wide))
                .id(Platform.isTV ? item.id : "hero-art")
                .transition(.opacity)
            fade.allowsHitTesting(false)
            scrim.allowsHitTesting(false)
            words
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .clipped()
        .accessibilityElement(children: .contain)
        .accessibilityHidden(!interactive)
        .allowsHitTesting(interactive)
    }

    // MARK: Picture

    private var art: some View {
        #if os(iOS)
        // A tap, not a button: a button fires when the finger lifts inside it, and a swipe across a full-width picture
        // always ends inside it, so turning the carousel opened the title. A tap gesture gives up once the finger moves.
        picture
            .contentShape(Rectangle())
            .onTapGesture { model.navigate(to: .detail(item)) }
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { model.navigate(to: .detail(item)) }
            .accessibilityIdentifier("home-lead-picture")
        #else
        Button { model.navigate(to: .detail(item)) } label: { picture }
            .accessibilityIdentifier("home-lead-picture")
            .buttonStyle(.plain)
            #if os(tvOS)
            // Resume and More Info are the remote's way in; a picture that took focus too would be one stop too many.
            .focusable(false)
            #endif
        #endif
    }

    private var picture: some View {
        // Cropped to fill; iPhone uses backdropLarge (w1280) to cut download bandwidth while filling narrow portrait frames crisply.
        RemoteImage(url: TMDBImage.url(item.backdropPath, size: Platform.isPhone ? .backdropLarge : .original),
                    maxPixel: Platform.isTV ? 1920 : (Platform.isPhone ? 1280 : 2400), fallbackTitle: item.title)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
    }

    private var fade: some View { HeroFade(wide: wide) }

    private var scrim: some View { HeroScrim(topInset: topInset) }

    // MARK: Words

    @ViewBuilder
    private var words: some View {
        if wide {
            HStack(spacing: 0) {
                column(alignment: .leading)
                    .frame(maxWidth: Platform.isTV ? 1100 : 640, alignment: .leading)
                Spacer(minLength: 0)
            }
            .padding(.leading, leadingInset)
            .padding(.trailing, trailingInset)
            .padding(.bottom, bottomInset)
        } else {
            column(alignment: .center)
                .padding(.leading, leadingInset)
                .padding(.trailing, trailingInset)
                .padding(.bottom, bottomInset)
        }
    }

    private func column(alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: Theme.Space.s) {
            HeroLogo(path: logo, title: item.title, maxWidth: logoMaxWidth, maxHeight: logoMaxHeight, nameSize: nameSize,
                     alignment: alignment == .leading ? .leading : .center)
                .id(Platform.isTV ? item.id : "hero-logo")
                .transition(.opacity)
                .allowsHitTesting(false)
                // Inside the swipeable lead, so the system would otherwise take it for something to press (and too small).
                .accessibilityRespondsToUserInteraction(false)
            if !facts.isEmpty {
                Text(HeroLead.line(facts))
                    .font(Theme.Typeface.facts)
                    .foregroundStyle(Theme.Palette.fg)
                    .multilineTextAlignment(alignment == .leading ? .leading : .center)
                    .lineLimit(2)
                    .allowsHitTesting(false)
                    .accessibilityRespondsToUserInteraction(false)
            }
            actions
                .padding(.top, Theme.Space.xxs)
        }
    }

    private var actions: some View {
        HStack(spacing: Theme.Space.s) {
            primaryAction
                #if os(tvOS)
                .onMoveCommand { direction in
                    if direction == .left { onStep(-1) }
                }
                #endif
            #if os(tvOS)
            // The picture takes no focus, so this is the remote's way to the title's page (and its Watchlist button).
            Button("More Info") { model.navigate(to: .detail(item)) }
                .buttonStyle(HeroButtonStyle(kind: .labelled))
                .focused(focus, equals: .details)
                .onMoveCommand { direction in
                    if direction == .right { onStep(1) }
                }
            #else
            // The picture and the logo already open the title; the round button beside Play keeps it for later.
            watchlistButton
            #endif
        }
    }

    private var primaryAction: some View {
        Button {
            if lead.kind == .resume, let entry = model.continueWatching.first(where: { $0.key == item.key && $0.episode == lead.episode }) {
                model.offerResume(item, entry: entry, action: .resume)
            } else {
                Task { await model.play(item) }
            }
        } label: {
            Label(lead.kind == .resume ? "Resume" : "Play", systemImage: "play.fill")
        }
        .buttonStyle(HeroButtonStyle(kind: .pill))
        .accessibilityIdentifier("home-lead-primary")
        .focused(focus, equals: .resume)
    }

    #if !os(tvOS)
    /// The title page's Watchlist action: a bookmark, filled once the title is on the list (a check is Watched's), with the title page's
    /// spoken label.
    private var watchlistButton: some View {
        let listed = model.isWatchlisted(item)
        let label = listed ? "Remove from Watchlist" : "Add to Watchlist"
        return Button { Task { await model.toggleWatchlist(item) } } label: {
            Image(systemName: listed ? "bookmark.fill" : "bookmark")
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(HeroButtonStyle(kind: .circle))
        .accessibilityLabel(label)
        .accessibilityIdentifier("home-lead-watchlist")
        .help(label)
        .sensoryFeedbackIfAvailable(listed)
    }
    #endif
}

/// The page's own colour rising from the foot of a lead picture (Home's, a title's page), a little from the left on a wide
/// screen: eased, so no band shows, and solid at the bottom so what follows begins where the picture ends and nothing seams.
struct HeroFade: View {
    let wide: Bool
    /// A title page sets its whole head (ratings, synopsis, buttons) over the picture on a wide screen, not just a logo and
    /// a line, so the fade from the left is deeper there: small type keeps its contrast over any artwork.
    var column = false

    /// How much of the page lies over the picture at a place along it. `HeroMelt` takes the same amounts away from the picture.
    typealias Shade = (amount: Double, location: Double)
    static let rising: [Shade] = [(0, 0.28), (0.12, 0.42), (0.40, 0.56), (0.76, 0.72), (0.94, 0.86), (1, 1)]
    static let side: [Shade] = [(0.86, 0), (0.62, 0.25), (0.26, 0.5), (0, 0.72)]
    static let column: [Shade] = [(1, 0), (0.97, 0.45), (0.6, 0.66), (0, 0.86)]
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        ZStack {
            // On a material the picture fades instead.
            if contrast == .increased || ThemeState.shared.choice.material == nil {
                LinearGradient(stops: painted(Self.rising), startPoint: .top, endPoint: .bottom)
                if wide {
                    LinearGradient(stops: painted(column ? Self.column : Self.side), startPoint: .leading, endPoint: .trailing)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func painted(_ shades: [Shade]) -> [Gradient.Stop] {
        shades.map { .init(color: Theme.Palette.bg.opacity($0.amount), location: $0.location) }
    }
}

/// A shade fading out from the top of a lead picture, behind the status bar and the bar's buttons, which are drawn in the
/// page's colours and would otherwise be lost on the artwork: black behind a dark page's white clock, and the page's own
/// paper behind a light page's black one, which black hid altogether. Paper has to be thicker to lift dark artwork.
/// Apple TV has no clock up there, so its shade is always black.
struct HeroScrim: View {
    let topInset: CGFloat
    @Environment(\.colorScheme) private var scheme

    private var shades: [Color] {
        scheme == .light && !Platform.isTV
            ? [Theme.Palette.ground.opacity(0.85), Theme.Palette.ground.opacity(0.5), Theme.Palette.ground.opacity(0)]
            : [.black.opacity(0.5), .black.opacity(0.18), .clear]
    }

    var body: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: shades, startPoint: .top, endPoint: .bottom)
                .frame(height: topInset + 56 * Theme.scale)
            Spacer(minLength: 0)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The title's logo art over the fade. TMDb's logos are made for dark screens (mostly white), so on a page of paper one would
/// vanish: once loaded its tone is measured (`LogoTone`), and a light logo on a light page, or a dark one on a dark page, has
/// its lightness flipped (inverted, with the hue turned back so a coloured logo keeps its colours). With no logo, or one
/// that won't load, the name stands in, in bold system type: never an empty space. While the logo is being asked for, nothing
/// shows (the words are anchored at the bottom, so nothing under them moves when it arrives).
struct HeroLogo: View {
    let path: String?
    let title: String
    let maxWidth: CGFloat
    let maxHeight: CGFloat
    let nameSize: CGFloat
    let alignment: Alignment
    /// The name stands where the logo will be until it is there.
    var showsNameWhileLoading = false
    @Environment(\.colorScheme) private var scheme
    @State private var image: CGImage?
    @State private var loadedURL: URL?
    @State private var tone: LogoTone = .mid
    @State private var failed = false

    private var hasNoLogo: Bool { path == "" || failed }

    private var logoURL: URL? {
        guard let path, !path.isEmpty else { return nil }
        return TMDBImage.url(path, size: .logo)
    }

    var body: some View {
        let url = logoURL
        let maxPx = Platform.isTV ? 1200 : 800
        let loaded = loadedURL == url ? image : nil
        // A cached logo whose tone is still being measured waits for it: drawn before then, a white one flashed on the paper.
        let cachedTone = url.flatMap { ImagePipeline.shared.cachedLogoTone($0) }
        let displayImage = loaded ?? (cachedTone == nil ? nil : url.flatMap { ImagePipeline.shared.cached($0, maxPixel: maxPx) })
        let displayTone = loaded == nil ? (cachedTone ?? .mid) : tone
        Group {
            if let displayImage {
                let needsShadow = scheme == .light && displayTone == .mid
                Image(decorative: displayImage, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .modifier(LogoFlip(active: displayTone.flips(onDarkPage: scheme == .dark)))
                    // A logo left as it is because it is coloured or in between sits over the picture as much as the paper fade,
                    // and its light parts thin out over bright art. A soft shadow holds their edges; on a dark page the art
                    // is already dimmed under it.
                    .shadow(color: needsShadow ? .black.opacity(0.4) : .clear, radius: needsShadow ? 6 * Theme.scale : 0)
                    .frame(maxWidth: maxWidth, maxHeight: maxHeight, alignment: alignment)
                    // Out of focus as it takes over from the name: two sets of letters over each other read as a misprint.
                    .transition(showsNameWhileLoading ? .modifier(active: Unfocused(amount: 1), identity: Unfocused(amount: 0)) : .opacity)
            } else {
                // Asking for the logo, or fetching it: the name's own height, unseen unless it is to stand in.
                name.modifier(Unfocused(amount: hasNoLogo || showsNameWhileLoading ? 0 : 1, blurs: false))
                    .transition(showsNameWhileLoading ? .modifier(active: Unfocused(amount: 1), identity: Unfocused(amount: 0)) : .opacity)
            }
        }
        .task(id: path) { await load() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        // Read and found as the title's text, whether it is drawn as a logo or as letters.
        .accessibilityAddTraits([.isHeader, .isStaticText])
    }

    private var name: some View {
        Text(title)
            // `nameSize` is already Apple TV's own size, which the typeface would enlarge again.
            .font(Theme.Typeface.titleFace(nameSize / Theme.scale, .largeTitle))
            .foregroundStyle(Theme.Palette.fg)
            .multilineTextAlignment(alignment == .leading ? .leading : .center)
            .lineLimit(Platform.isTV || alignment == .leading ? 2 : 3)
            .minimumScaleFactor(0.5)
            .frame(maxWidth: .infinity, alignment: alignment)
    }

    private func load() async {
        guard let url = logoURL else {
            image = nil
            loadedURL = nil
            failed = false
            return
        }
        let maxPx = Platform.isTV ? 1200 : 800
        if let hit = ImagePipeline.shared.cached(url, maxPixel: maxPx) {
            let known = ImagePipeline.shared.cachedLogoTone(url)
            let cachedTone: LogoTone
            if let known {
                cachedTone = known
            } else {
                cachedTone = await ImagePipeline.shared.logoTone(for: url, image: hit)
                guard !Task.isCancelled else { return }
            }
            if image !== hit || loadedURL != url || tone != cachedTone {
                // One already on screen stays put; one that waited for its tone fades in, as a fetched one does.
                withAnimation(known == nil ? Theme.Motion.fade : nil) {
                    image = hit
                    loadedURL = url
                    tone = cachedTone
                    failed = false
                }
            }
            return
        }
        image = nil
        loadedURL = url
        failed = false
        var fetched = await ImagePipeline.shared.image(url, maxPixel: maxPx)
        if fetched == nil, !Task.isCancelled {
            // The name stands in, and the logo is asked for once more.
            failed = true
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            fetched = await ImagePipeline.shared.image(url, maxPixel: maxPx)
        }
        guard let loaded = fetched, !Task.isCancelled else { return }
        let measured = await ImagePipeline.shared.logoTone(for: url, image: loaded)
        guard !Task.isCancelled else { return }
        withAnimation(Theme.Motion.fade) {
            tone = measured
            image = loaded
            loadedURL = url
            failed = false
        }
    }
}

private struct Unfocused: ViewModifier {
    let amount: Double
    var blurs = true

    func body(content: Content) -> some View {
        content.blur(radius: blurs ? amount * 8 : 0).opacity(1 - amount)
    }
}

struct LogoFlip: ViewModifier {
    let active: Bool

    func body(content: Content) -> some View {
        if active {
            content.colorInvert().hueRotation(.degrees(180))
        } else {
            content
        }
    }
}

/// A lead's controls (Home's and a title page's): Resume (or Play) as a solid pill, the rest as round buttons filled with
/// the quiet surface tint, all one height. Hover (Mac, iPad pointer) and focus (Apple TV) invert them to the action colour, as every control in the
/// app does. They are the lead's size of the shared pills and circles (`PrimaryButtonStyle`, `GlassButtonStyle`). `fill` stretches the
/// pill across what its row leaves; `size` is the height, and the width of a circle.
struct HeroButtonStyle: ButtonStyle {
    /// `pill` is the solid one (Play); `circle` and `labelled` are the quiet ones, round with a symbol or a pill with
    /// words, which Apple TV uses because a remote has no tooltip to name a symbol.
    enum Kind { case pill, circle, labelled }
    let kind: Kind
    var size: CGFloat = 52
    var fill = false

    func makeBody(configuration: Configuration) -> some View {
        HeroButtonBody(configuration: configuration, kind: kind, side: size, stretches: fill)
    }
}

private struct HeroButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: HeroButtonStyle.Kind
    let side: CGFloat
    let stretches: Bool
    @Environment(\.isFocused) private var focused
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        let lit = enabled && (focused || hovering)
        let size = side * Theme.scale
        let solid = kind == .pill
        let ink: Color = lit ? Theme.Palette.onHighlight : solid ? Theme.Palette.onSolid : Theme.Palette.fg
        // The pill is solid ink; the round ones are filled with the theme's quiet surface, with no outline, so a row of them
        // reads as one set of equal tiles.
        let fill: Color = lit ? (configuration.isPressed ? Theme.Palette.highlightPressed : Theme.Palette.highlight) : solid ? Theme.Palette.solid : Theme.Palette.tint2
        configuration.label
            .font(kind == .circle ? .system(size: 18 * Theme.scale, weight: .bold) : Theme.Typeface.control)
            .foregroundStyle(ink)
            .lineLimit(1)
            .minimumScaleFactor(kind == .labelled ? 0.6 : 0.75)
            .padding(.horizontal, kind == .pill ? (stretches ? Theme.Space.m : Theme.Space.l) : kind == .labelled ? Theme.Space.s : 0)
            .frame(minWidth: kind == .pill ? (stretches ? nil : 150 * Theme.scale) : kind == .labelled ? nil : size,
                   maxWidth: stretches ? .infinity : nil, minHeight: size)
            .frame(width: kind == .circle ? size : nil)
            .background(fill, in: Theme.controlShape)
            .contentShape(Theme.controlShape)
            .animation(reduceMotion ? .easeOut(duration: 0.12) : (Platform.isTV ? Theme.Motion.snappySpring : Theme.Motion.hover), value: lit)
            .modifier(PressFeedback(pressed: configuration.isPressed))
            .modifier(FocusLift(scale: 1.06, ring: false))
            #if !os(tvOS)
            .onHover { hovering = $0 }
            #endif
    }
}

// MARK: - Up Next

/// What is in progress, and the next episodes, as framed stills with the time left under each and a red bar along the
/// foot of those you have started.
#if !os(tvOS)
/// With no connection, what is saved on the device comes first: most of the page can't load, and this can play.
private struct SavedShelf: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let saved = Connection.shared.isOffline ? DownloadManager.shared.items.filter { $0.state == .finished } : []
        if !saved.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                SectionHeader("Downloads", route: .downloads, note: "You're offline")
                FilmScroller(ids: saved.map(\.id), itemWidth: Platform.landscapeWidth) {
                    ForEach(saved) { item in card(item) }
                }
            }
            .shelfGap()
        }
    }

    private func card(_ saved: DownloadItem) -> some View {
        let title = saved.request.item, episode = saved.request.episodeRef
        let progress = model.progress(for: title, episode: episode)
        let left = Reel.minutesLeft(progress: progress, runtimeMinutes: saved.request.episode?.runtimeMinutes ?? title.runtimeMinutes)
        return Button { _ = model.playSaved(title, episode, start: progress == nil ? .beginning : .resume) } label: {
            FilmCard(art: .still(title),
                     strip: EdgePrint(progress: Reel.watchedFraction(progress), lead: episode.map { ["S\($0.season) E\($0.episode)"] } ?? [],
                                      key: progress == nil ? nil : left.map { Reel.compactLeft(minutes: $0) }),
                     title: title.title, width: Platform.landscapeWidth,
                     spoken: Reel.spokenListing(title: title.title, episode: episode, minutesLeft: progress == nil ? nil : left, extra: ["downloaded"]))
        }
        .buttonStyle(CardButtonStyle(lift: 1.04))
        .accessibilityIdentifier("saved-\(saved.id)")
    }
}
#endif

private struct UpNextSection: View {
    let leadEntryID: String?
    @Environment(AppModel.self) private var model
    @State private var items: [MediaKey: MediaItem] = [:]
    @State private var loaded = false
    @State private var hydratedFor: String?

    private struct Request: Equatable {
        let keys: [MediaKey]
        let source: String
    }
    @Environment(\.homeShelfRefresh) private var refresh
    #if os(tvOS)
    @FocusState private var returnedFocusKey: MediaKey?
    #endif

    /// Most recent first, so a limit keeps the latest; the lead is already on the page.
    private var entries: [ContinueWatchingBuilder.Entry] {
        let all = model.continueWatching
        let limited = model.settings.general.continueWatchingLimit.map { Array(all.prefix($0)) } ?? all
        return limited.filter { $0.id != leadEntryID }
    }

    private func readying(_ entry: ContinueWatchingBuilder.Entry?) -> String {
        guard refresh != nil, model.activePlayback == nil, let entry, items[entry.key] != nil else { return "" }
        return "\(entry.id) \(entry.progress?.positionSeconds ?? 0)"
    }

    /// This card's place and those after it, for getting ready ahead of a press.
    private func places(from key: MediaKey, in entries: [ContinueWatchingBuilder.Entry]) -> [(item: MediaItem, episode: EpisodeRef?, position: Double?)] {
        entries.drop { $0.key != key }.compactMap { entry in
            items[entry.key].map { ($0, entry.episode, entry.progress?.positionSeconds) }
        }
    }

    /// Only a limit leaves anything out of the row; without one, Show All led to the same titles again.
    private var hasMore: Bool { model.settings.general.continueWatchingLimit.map { model.continueWatching.count > $0 } ?? false }

    var body: some View {
        let entries = self.entries
        let request = refresh.map {
            Request(keys: entries.map(\.key), source: "\($0)-\(model.settings.metadata.language)-\(model.metadataSource.hasTMDB)")
        }
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                SectionHeader("Up Next", route: hasMore ? .library(.continueWatching) : nil, linkOnTV: false)
                FilmScroller(ids: entries.map(\.id), itemWidth: Platform.landscapeWidth) {
                    ForEach(entries) { entry in
                        if let item = items[entry.key] {
                            let cell = UpNextCell(entry: entry, item: item, width: Platform.landscapeWidth)
                            #if os(tvOS)
                            cell.focused($returnedFocusKey, equals: entry.key)
                            #else
                            cell
                            #endif
                        } else if !loaded {
                            // The card's whole size from the start, so the rows below stay put when the titles arrive.
                            LandscapeCardGhost(width: Platform.landscapeWidth)
                        }
                    }
                    #if os(tvOS)
                    if hasMore { ShowAllPoster(route: .library(.continueWatching), title: "Up Next", landscape: true) }
                    #endif
                }
                .flowSwipeActionsContainer()
            }
            .shelfGap()
            // The first card is the one most often pressed, then the ones beside it. Asked again after a film closes, and on coming back to Home.
            // On Apple TV the card the remote rests on is made ready too, below, so only the first is done unasked.
            .task(id: readying(entries.first)) {
                guard refresh != nil, model.activePlayback == nil, model.settings.playback.skipDetailsOnContinueWatching,
                      let entry = entries.first, items[entry.key] != nil else { return }
                await model.prepareResume(Array(places(from: entry.key, in: entries).prefix(Platform.isTV ? 1 : .max)))
            }
            #if os(tvOS)
            .task(id: returnedFocusKey) {
                guard let key = returnedFocusKey else { return }
                await model.prepareResume(places(from: key, in: entries))
            }
            // Only once Home is what's on screen. From then on it has the time it needs, however slow the Apple TV.
            .task(id: refresh == nil ? nil : model.returnedToCard) {
                guard refresh != nil, let returned = model.returnedToCard, entries.contains(where: { $0.key == returned }) else { return }
                model.keepReturnedCard()
                await returnFocus { returnedFocusKey == returned } ask: { returnedFocusKey = returned }
                if model.returnedToCard == returned { model.returnedToCard = nil }
            }
            #endif
            .task(id: request) {
                guard let request else { return }
                let keys = request.keys
                let wanted = Set(keys)
                var map = items.filter { wanted.contains($0.key) }
                let missing = hydratedFor == request.source ? keys.filter { map[$0] == nil } : keys
                let hydrated: [MediaItem] = missing.isEmpty ? [] : await model.hydrate(missing)
                for item in hydrated { if let key = item.key { map[key] = item } }
                guard !Task.isCancelled else { return }
                hydratedFor = request.source
                // Coming back to the page re-runs this; unchanged titles shouldn't redraw the row.
                guard map != items || !loaded else { return }
                withAnimation(Theme.Motion.fade) {
                    items = map
                    loaded = true
                }
            }
        } else if !model.continueWatchingIsBuilt, model.hadUpNext {
            ShelfPlaceholder(title: "Up Next", landscape: true)
        }
    }
}

@Observable
private final class LeadRotationController {
    var scrolling = false
    var touching = false
    var pointerOver = false
    var focusInside = false
    var stopped = false
    var manualTurnTick = 0

    var held: Bool { scrolling || touching || pointerOver || focusInside }

    func chose() {
        stopped = true
        manualTurnTick += 1
    }
}

private struct LeadRotationDriver: View {
    let controller: LeadRotationController
    let leadIDs: [String]
    let canRun: Bool
    let advance: () -> Void

    private struct Key: Hashable {
        let ids: [String]
        let running: Bool
        let held: Bool
    }

    private var key: Key {
        Key(ids: leadIDs, running: canRun && !controller.stopped, held: controller.held)
    }

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .task(id: key) {
                guard key.running, !key.held, leadIDs.count > 1 else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: UInt64(HomeRotation.dwell * 1_000_000_000))
                    guard !Task.isCancelled else { return }
                    advance()
                }
            }
    }
}

/// A Continue Watching or Up Next item as a framed still: a red bar for how far in, the facts line for the rest.
struct UpNextCell: View {
    let entry: ContinueWatchingBuilder.Entry
    let item: MediaItem
    let width: CGFloat?
    @Environment(AppModel.self) private var model
    /// iOS 27 asks before a removal; earlier systems remove straight away.
    @State private var removing: ContinueWatchingBuilder.Entry?
    #if !os(tvOS)
    @State private var place = CardPlace()
    #endif

    private var minutes: Int? { Reel.minutesLeft(progress: entry.progress, runtimeMinutes: item.runtimeMinutes) }

    private func requestRemoval() {
        if ItemDialogs.available { removing = entry } else { Task { await model.removeFromContinueWatching(entry) } }
    }

    /// Under the title, one line as the lead says it: the episode and the time left (in red) for something started, the
    /// episode and Up next for the next one. When it would end and the format are on its page and in the player.
    private var strip: EdgePrint {
        let lead = entry.episode.map { ["S\($0.season) E\($0.episode)"] } ?? []
        if entry.isNextUp {
            return EdgePrint(progress: 0, lead: lead, waiting: "Up next")
        }
        return EdgePrint(progress: Reel.watchedFraction(entry.progress), lead: lead, key: minutes.map { Reel.compactLeft(minutes: $0) })
    }

    /// The show's backdrop; without one, an episode is its poster dimmed with "S3 E7" over it rather than a bare box.
    private var art: ProgrammeArt {
        guard let episode = entry.episode else { return .still(item) }
        return .episodeStill(url: item.smallBackdropURL, fallback: item.tmdbPosterURL, label: "S\(episode.season) E\(episode.episode)", title: item.title)
    }

    private var spoken: String {
        Reel.spokenListing(title: item.title, episode: entry.episode, minutesLeft: entry.isNextUp ? nil : minutes,
                                endsAt: minutes.map { Reel.endDate(from: Date(), minutesLeft: $0) },
                                extra: (entry.isNextUp ? ["up next"] : []) + model.lastEdgeFormat(for: item))
    }

    var body: some View {
        Button(action: open) {
            FilmCard(art: art, strip: strip, title: item.title, width: width, spoken: spoken)
                #if !os(tvOS)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { place.frame = $0 }
                #endif
        }
        .buttonStyle(CardButtonStyle(lift: 1.04))
        .accessibilityIdentifier("continue-\(entry.key.tmdbID)")
        .contextMenu {
            if entry.progress != nil {
                Button { model.offerResume(item, entry: entry, action: .beginning, fromCard: true) } label: {
                    Label("Start from the Beginning", systemImage: "arrow.counterclockwise")
                }
            }
            Button { model.offerResume(item, entry: entry, action: .sources, fromCard: true) } label: {
                Label("Other Sources", systemImage: "rectangle.stack")
            }
            Button { model.navigate(to: .detail(item)) } label: { Label("Go to Details", systemImage: "info.circle") }
            Button { Task { await model.setWatched(item, episodes: entry.episode.map { [$0] }, watched: true) } } label: {
                Label("Mark as Watched", systemImage: "checkmark.circle")
            }
            Button(role: .destructive) { requestRemoval() } label: { Label("Remove from Continue Watching", systemImage: "xmark.circle") }
        }
        .flowConfirmationDialog("Remove from Continue Watching?", item: $removing) { entry in
            Button("Remove", role: .destructive) { Task { await model.removeFromContinueWatching(entry) } }
        }
        // iOS 27: swipe the card for the same two quick actions.
        .flowSwipeActions {
            Button { Task { await model.setWatched(item, episodes: entry.episode.map { [$0] }, watched: true) } } label: {
                Label("Watched", systemImage: "checkmark.circle")
            }
            .tint(Theme.Palette.blue)
            Button(role: .destructive) { requestRemoval() } label: { Label("Remove", systemImage: "xmark.circle") }
        }
    }

    private func open() {
        if model.settings.playback.skipDetailsOnContinueWatching {
            #if !os(tvOS)
            // The picture is the top of the card; its words stay where they are.
            model.openingCard = CGRect(x: place.frame.minX, y: place.frame.minY, width: place.frame.width, height: place.frame.width * 9 / 16)
            #endif
            model.offerResume(item, entry: entry, action: .resume, fromCard: true)
        } else {
            model.navigate(to: .detail(item))
        }
    }
}

// MARK: - Rows

// Shared rows stay active outside Home, where visibility is managed by their own lazy stack.
extension EnvironmentValues {
    /// Nil pauses work. Pulling to refresh asks even unchanged shelves for fresh content.
    @Entry var homeShelfRefresh: Int? = 0
}

/// One shelf as a ruled section on the page: a red label over posters at one fixed size, each with its facts line.
private struct HomeRow: View {
    let shelf: ShelfConfig

    var body: some View {
        switch shelf.source {
        case .builtIn(.upcomingEpisodes):
            UpcomingRow(shelf: shelf)
        case .builtIn(.streamingServices):
            StreamingServicesShelf(shelf: shelf)
        case .builtIn(.genres):
            GenresShelf(shelf: shelf)
        default:
            PicksRow(shelf: shelf)
        }
    }
}

/// A catalogue shelf: posters, each with the runtime and rating under it in mono (and no bar: nothing is in progress).
private struct PicksRow: View {
    let shelf: ShelfConfig
    @Environment(AppModel.self) private var model
    @State private var items: [MediaItem] = []
    @Environment(\.homeShelfRefresh) private var refresh
    private struct Request: Equatable {
        let source: ShelfSource
        let reloadKey: String
        let generation: Int
    }
    @State private var completed: Request?
    @State private var failed = false
    /// Replaces the configured title when the row names its seed ("Because You Watched Dune").
    @State private var title: String?

    var body: some View {
        let request = refresh.map { Request(source: shelf.source, reloadKey: model.shelfReloadKey(for: shelf), generation: $0) }
        // The task host survives an empty answer, so a later library refresh can populate this shelf.
        VStack(spacing: 0) {
            if !items.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    SectionHeader(title ?? shelf.title, route: .shelf(shelf), linkOnTV: false)
                    PosterRow(items: items, context: shelf.id, showAll: .shelf(shelf), title: title ?? shelf.title)
                }
                .shelfGap()
                .transition(.opacity)
            } else if completed == nil && !failed {
                ShelfPlaceholder(title: shelf.title).shelfGap()
            }
        }
        .arrivalFade(while: items.isEmpty)
        .task(id: request) {
            guard let request, request != completed else { return }
            #if DEBUG && !os(macOS)
            BrowseCheck.mark("row_asked")
            #endif
            var nextTitle: String?
            if case .builtIn(.becauseYouWatched) = shelf.source, let seed = model.becauseYouWatchedSeed,
               let source = await model.hydrate([seed]).first {
                nextTitle = "Because You Watched \(source.title)"
            }
            guard !Task.isCancelled else { return }
            do {
                // Last time's row at once, while today's is asked for.
                if items.isEmpty, shelf.source.isKeptBetweenLaunches {
                    let kept = try await ResponseCache.savedFirst { try await model.shelfItems(for: shelf) }
                    guard !Task.isCancelled else { return }
                    items = kept.value
                    if title != nextTitle { title = nextTitle }
                    #if DEBUG && !os(macOS)
                    BrowseCheck.mark("row")
                    #endif
                    if !kept.isOld { completed = request; failed = false; return }
                }
                let found = try await model.shelfItems(for: shelf)
                guard !Task.isCancelled else { return }
                // Publish the seed and its posters together. A failed refresh leaves both intact.
                if items != found { items = found }
                if title != nextTitle { title = nextTitle }
                completed = request
                failed = false
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }
}

/// What is coming: stills with the air day in red in the facts line.
struct UpcomingRow: View {
    let shelf: ShelfConfig
    @Environment(AppModel.self) private var model
    @State private var entries: [UpcomingEntry] = []
    @Environment(\.homeShelfRefresh) private var refresh
    @State private var completed: String?

    var body: some View {
        let key = refresh.map { "\($0)-\(model.contentVersion)-\(model.settings.general.upcomingWithinDays)-\(model.settings.general.includeWatchlistPremieres)-\(model.settings.general.filmDates.rawValue)" }
        VStack(spacing: 0) {
            if !entries.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    SectionHeader(shelf.title, route: .shelf(shelf), linkOnTV: false)
                    FilmScroller(ids: entries.map(\.id), itemWidth: Platform.landscapeWidth) {
                        ForEach(entries) { entry in
                            UpcomingCell(entry: entry, context: shelf.id)
                        }
                        #if os(tvOS)
                        ShowAllPoster(route: .shelf(shelf), title: shelf.title, landscape: true)
                        #endif
                    }
                }
                .shelfGap()
                .transition(.opacity)
            } else if completed == nil {
                // Something must be here while it loads: a Group with nothing in it never appears, so its task never ran.
                ShelfPlaceholder(title: shelf.title, landscape: true).shelfGap()
            }
        }
        .arrivalFade(while: entries.isEmpty)
        .task(id: key) {
            guard let key, completed != key else { return }
            if entries.isEmpty {
                // Every followed show is asked about, and each answer is kept half a day: the row stood empty each morning.
                let kept = await ResponseCache.savedFirst { await model.upcoming() }
                guard !Task.isCancelled else { return }
                if entries != kept.value { entries = kept.value }
                if !kept.isOld { completed = key; return }
            }
            let upcoming = await model.upcoming()
            // As in a shelf row: a cancelled load's empty answer would take the row, and the newer load, off the page.
            guard !Task.isCancelled else { return }
            if entries != upcoming { entries = upcoming }
            completed = key
        }
    }
}

private struct UpcomingCell: View {
    let entry: UpcomingEntry
    let context: String

    private var zoomID: String { "\(context)-\(entry.id)" }

    /// When first, then what: "Thu 11 · S2 E4", as the website's Upcoming row says it.
    private var strip: EdgePrint {
        let air = Reel.airColumn(for: entry.date)
        return EdgePrint(lead: ["\(air.label) \(air.day)", entry.episode?.shortCode ?? "Film"])
    }

    var body: some View {
        let air = Reel.airColumn(for: entry.date)
        NavigationLink(value: Route.detail(entry.item, zoom: zoomID)) {
            FilmCard(art: .still(entry.item), strip: strip, title: entry.item.title,
                     width: Platform.landscapeWidth,
                     spoken: Reel.spokenListing(title: entry.item.title, episode: entry.episode?.ref, extra: ["\(air.label) \(air.day)"]),
                     zoomID: zoomID)
        }
        .buttonStyle(CardButtonStyle(lift: 1.04))
        .contextMenu { MediaContextMenu(item: entry.item) } preview: { PosterPreview(item: entry.item) }
    }
}

/// A row that scrolls sideways, snapping to cards, with the Mac's paging arrows.
struct FilmScroller<ID: Hashable, Content: View>: View {
    let ids: [ID]
    let itemWidth: CGFloat
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: Theme.Space.card) {
                content
            }
            .padding(.horizontal, Theme.Space.gutter)
            .padding(.vertical, Platform.isTV ? 36 : 6)
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollClipDisabled()
        .pagingArrows(ids: ids, itemWidth: itemWidth + Theme.Space.card)
    }
}

/// Each media server's libraries, named in a plain index per server.
struct ServerLibrariesIndex: View {
    let servers: [MediaServerConfig]

    var body: some View {
        ForEach(servers) { server in
            ServerLibraryRow(server: server)
        }
    }
}

/// Each visible server answers independently, so a slow or unreachable one cannot
/// delay the others or clear a previously loaded row.
private struct ServerLibraryRow: View {
    let server: MediaServerConfig
    @Environment(AppModel.self) private var model
    @Environment(\.homeShelfRefresh) private var refresh
    @State private var libraries: [MediaLibrary] = []
    @State private var completed: Request?
    @State private var failed = false

    private struct Request: Equatable {
        let server: MediaServerConfig
        let version: Int
        let generation: Int
    }

    var body: some View {
        let request = refresh.map { Request(server: server, version: model.contentVersion, generation: $0) }
        VStack(spacing: 0) {
            if !libraries.isEmpty {
                IndexSection(title: server.name, entries: libraries.map { library in
                    let entry = AppModel.ServerLibrary(server: server, library: library)
                    return IndexSection.Entry(id: entry.id, title: library.name, meta: nil, shelf: entry.shelf)
                })
                .shelfGap()
            } else if completed == nil && !failed {
                IndexSection(title: server.name, entries: ["Movies", "Shows"].map { name in
                    IndexSection.Entry(id: name, title: name, meta: nil, shelf: .builtIn(.watchlist))
                })
                .redacted(reason: .placeholder)
                .disabled(true)
                .shimmering()
                .accessibilityHidden(true)
                .shelfGap()
            }
        }
        .arrivalFade(while: libraries.isEmpty)
        .task(id: request) {
            guard let request, completed != request else { return }
            guard let client = model.mediaServers.first(where: { $0.config.id == server.id }) else {
                failed = true
                return
            }
            do {
                let found = try await client.libraries()
                guard !Task.isCancelled else { return }
                if libraries != found { libraries = found }
                completed = request
                failed = false
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }
}

/// Names that open a shelf (genres, services, a server's libraries), set as text in a grid of plain rows.
struct IndexSection: View {
    struct Entry: Identifiable {
        let id: String
        let title: String
        var meta: String?
        let shelf: ShelfConfig
    }

    let title: String
    let entries: [Entry]
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            SectionHeader<Route>(title)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 170 * Theme.scale), spacing: Theme.Space.m, alignment: .top)],
                      alignment: .leading, spacing: 0) {
                ForEach(entries) { entry in
                    ProgrammeRow(title: entry.title, meta: entry.meta, action: { model.navigate(to: .shelf(entry.shelf)) })
                }
            }
            .padding(.horizontal, Theme.Space.gutter - ProgrammeMetrics.inset)
        }
    }
}

/// Listings, one after another, inset so their text lines up with the page's headings.
struct ProgrammeList<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) { content }
            .padding(.horizontal, Theme.Space.gutter - ProgrammeMetrics.inset)
    }
}

extension AppModel {
    /// What a shelf's contents depend on. Catalogue rows (trending, popular, Discover) don't change
    /// when you mark something watched, so they don't reload with every library change.
    func shelfReloadKey(for shelf: ShelfConfig) -> String {
        // Language and region change what TMDb returns, so they reload catalogue rows too.
        var filters = "\(settings.general.contentShelfLength)-\(settings.metadata.showUnreleasedTitles)-\(settings.general.heroOnlyMyLanguages)-\(settings.metadata.language)-\(settings.metadata.region)"
        // Filtering to your servers depends on their index, which refreshes with the library.
        if settings.mediaServers.onlyShowServerContent { filters += "-\(contentVersion)" }
        switch shelf.source {
        case .builtIn(let builtIn) where builtIn.isContentShelf && builtIn != .recommendedForYou && builtIn != .becauseYouWatched:
            return filters
        case .discover:
            return filters
        default:
            return "\(filters)-\(contentVersion)"
        }
    }

    /// ["2160p", "DV"]: what this title last played as, when Remember Last Source is on and it has played.
    func lastEdgeFormat(for item: MediaItem) -> [String] {
        guard settings.sources.rememberLastSource, let key = item.key?.description,
              let last = settings.sources.lastSources[key] else { return [] }
        return last.edgeFormat
    }
}

/// "Show All" for any shelf. A streaming service's page offers Movies or TV Shows.
struct ShelfGridView: View {
    let shelf: ShelfConfig
    @State private var type: MediaType?

    private var providerQuery: DiscoverQuery? {
        if case .discover(let query) = shelf.source, !query.watchProviders.isEmpty { return query }
        return nil
    }

    /// The shelf with the picked type applied.
    private var typed: ShelfConfig {
        guard let type, var query = providerQuery else { return shelf }
        query.type = type
        var copy = shelf
        copy.source = .discover(query)
        return copy
    }

    var body: some View {
        VStack(spacing: 0) {
            if let query = providerQuery {
                SegmentedTabs(options: [(value: MediaType.movie, title: "Movies"), (value: MediaType.show, title: "TV Shows")],
                              selection: Binding(get: { type ?? query.type }, set: { type = $0 }))
                .frame(maxWidth: 360 * Theme.scale)
                .padding(.horizontal, Theme.Space.gutter)
                .padding(.vertical, Theme.Space.xs)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            ShelfGridContent(shelf: typed).id(type)
        }
        .flowPageTitle(shelf.title, inset: Theme.Space.gutter)
    }
}

/// One type's worth of a shelf, with paging where the source supports it.
private struct ShelfGridContent: View {
    let shelf: ShelfConfig
    @Environment(AppModel.self) private var model
    @State private var items: [MediaItem] = []
    @State private var page = 0
    @State private var hasMore = true
    @State private var loading = false
    @State private var error: String?
    /// True once the first load has had its say, so an empty page is known to be empty.
    @State private var settled = false
    @State private var attempt = 0

    var body: some View {
        ScrollView {
            Group {
                if let error, items.isEmpty {
                    ContentUnavailableView("Couldn't Load", systemImage: "exclamationmark.triangle", description: Text(error))
                } else if items.isEmpty, !settled {
                    PosterGridPlaceholder().padding(.vertical)
                } else if items.isEmpty {
                    BrowseEmpty(title: "Nothing to Show", message: "None of these titles match your settings. Change what is hidden in Settings → Metadata, or look again.") {
                        Button("Look Again") {
                            hasMore = true
                            settled = false
                            attempt += 1
                        }
                        .buttonStyle(GlassButtonStyle(compact: true))
                    }
                } else {
                    PosterGrid(items: items) { Task { await loadMore() } }
                        .padding(.vertical)
                    // Its place is kept while there is more to come, so the page is the same length with it and without.
                    if hasMore { ProgressView().padding().opacity(loading ? 1 : 0) }
                }
            }
            .arrivalFade(while: items.isEmpty)
        }
        .holdsFocusWhileLoading(items.isEmpty && !settled)
        .task(id: attempt) {
            guard items.isEmpty else { return }
            await loadMore()
            // Filters can leave a page empty, and an empty grid never reaches its end to ask for the next one.
            var extra = 0
            while items.isEmpty, hasMore, error == nil, extra < 4, !Task.isCancelled {
                extra += 1
                await loadMore()
            }
            if !Task.isCancelled { settled = true }
        }
    }

    private func loadMore() async {
        guard hasMore, !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let next = try await Page.run(from: page + 1, count: page == 0 ? 1 : PosterGrid.pagesAtOnce) { try await model.page(for: shelf, page: $0) }
            var seen = Set(items.map(\.id))
            items += next.items.filter { seen.insert($0.id).inserted }
            page = next.page
            hasMore = next.hasMore
        } catch {
            // Leaving the page cancels the load; coming back asks again.
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
            hasMore = false
        }
    }
}

#if os(iOS)
/// The lead's swipe. From iOS 18 a SwiftUI drag inside a scroll view takes the touch even as a simultaneous gesture, so a
/// page that starts scrolling on the picture didn't move. There a UIKit pan does the work, and it only begins when the
/// finger sets off more sideways than up or down, leaving every other drag to the page. iOS 17 keeps the SwiftUI drag,
/// which shares the touch as it should.
private struct LeadSwipe<Fallback: Gesture>: ViewModifier {
    let fallback: Fallback
    let changed: (CGFloat) -> Void
    let ended: (_ translation: CGFloat, _ velocity: CGFloat) -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.gesture(SidewaysPan(changed: changed, ended: ended))
        } else {
            content.simultaneousGesture(fallback)
        }
    }
}

@available(iOS 18.0, *)
private struct SidewaysPan: UIGestureRecognizerRepresentable {
    let changed: (CGFloat) -> Void
    let ended: (_ translation: CGFloat, _ velocity: CGFloat) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let translation = pan.translation(in: pan.view).x
        switch pan.state {
        case .began, .changed:
            changed(translation)
        case .ended:
            ended(translation, pan.velocity(in: pan.view).x)
        case .cancelled, .failed:
            // Taken away mid-move: settle back rather than stay between two slides.
            ended(0, 0)
        default:
            break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > abs(velocity.y)
        }
    }
}
#endif

#if os(iOS)
/// Whether the page has scrolled the lead's picture up under the bar, read from the scroll view itself (iOS 18 and later):
/// the lead sits in a lazy stack, so a jump or a fast flick takes it off screen before it could say so itself. iOS 17
/// goes without the fade under the clock.
private struct PastLeadReader: ViewModifier {
    let threshold: CGFloat
    @Binding var past: Bool

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top > threshold
            } action: { _, now in
                withAnimation(Theme.Motion.state) { past = now }
            }
        } else {
            content
        }
    }
}
#endif
