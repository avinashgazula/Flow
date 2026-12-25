import SwiftUI
import AVKit
import Observation
import FlowKit

/// Loads channels and EPG from every enabled IPTV provider; caches the guide on disk.
@MainActor
@Observable
final class LiveTVStore {
    static let shared = LiveTVStore()

    private(set) var lineup = LiveLineup()
    var channels: [Channel] { lineup.channels }
    @ObservationIgnored private var lineupDate: Date?
    private(set) var guideRevision = 0
    var epg = EPG() { didSet { guideRevision &+= 1 } }
    var loading = false
    var error: String?
    @ObservationIgnored private var loadedFor: [IPTVProviderConfig] = []
    @ObservationIgnored private var loadGeneration = 0
    private struct Request: Equatable {
        let providers: [IPTVProviderConfig]
        let refreshHours: Int
    }
    @ObservationIgnored private var underWay: (request: Request, task: Task<Void, Never>)?
    @ObservationIgnored private var languageTask: Task<Void, Never>?
    @ObservationIgnored private var guideDate: Date?
    /// The guide on screen is missing a provider, or broke off, so it is asked for again next time.
    @ObservationIgnored private var guideIsIncomplete = false
    @ObservationIgnored private let cache = JSONFileStore.caches("FlowLiveTV")

    /// iptv-org's languages, after the channels are on screen: downloaded and indexed off the main actor, and applied only
    /// if the lineup they were looked up for is still the one showing.
    private func nameLanguages(of shown: LiveLineup, http: HTTPClient) {
        languageTask?.cancel()
        let cache = self.cache
        languageTask = Task { [weak self] in
            // Detached so indexing a large lineup stays off the main actor; cancelling this task cancels that one too.
            let work = Task.detached(priority: .utility) { await shown.withLanguages(http: http, cache: cache) }
            let named = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard let self, let named, !Task.isCancelled, self.lineup === shown else { return }
            self.lineup = named
        }
    }

    /// The download belongs to the store, not to the page that asked: leaving the tab used to drop it, and coming back began a guide
    /// that takes half a minute from nothing, however often the viewer looked in. A film starting stops it (`stopLoading`).
    func load(providers: [IPTVProviderConfig], refreshHours: Int, http: HTTPClient, force: Bool = false) async {
        guard !Task.isCancelled else { return }
        let request = Request(providers: providers, refreshHours: refreshHours)
        if !force, let underWay, underWay.request == request { return await underWay.task.value }
        underWay?.task.cancel()
        let task = Task { await fetch(providers: providers, refreshHours: refreshHours, http: http, force: force) }
        underWay = (request, task)
        await task.value
        if underWay?.task == task { underWay = nil }
    }

    /// A film needs the network and the processor more than a guide nobody is looking at, which is asked for again on the tab.
    func stopLoading() {
        underWay?.task.cancel()
        underWay = nil
    }

    private func fetch(providers: [IPTVProviderConfig], refreshHours: Int, http: HTTPClient, force: Bool) async {
        let enabled = providers.filter(\.enabled)
        guard !Task.isCancelled else { return }
        let interval = Double(refreshHours) * 3600
        let fresh = guideDate.map { Date().timeIntervalSince($0) < interval } ?? false
        guard force || enabled != loadedFor || !fresh || lineupDate == nil || channels.isEmpty else { return }

        // A settings change or manual refresh can supersede a request while its guide is downloading.
        loadGeneration += 1
        let generation = loadGeneration
        loading = true
        defer { if generation == loadGeneration { loading = false } }
        error = nil
        if enabled != loadedFor {
            lineup = LiveLineup()
            lineupDate = nil
            epg = EPG()
            guideDate = nil
            guideIsIncomplete = false
            loadedFor = enabled
        }
        guard !enabled.isEmpty else { return }
        // Returning to the tab during guide loading should not download the channel list again.
        let lineupFresh = lineupDate.map { Date().timeIntervalSince($0) < interval } ?? false
        if force || !lineupFresh || channels.isEmpty {
            let result = await LiveLineup.load(enabled, http: http)
            guard !Task.isCancelled, generation == loadGeneration else { return }
            error = result.error
            guard !result.lineup.channels.isEmpty || result.error == nil else { return }
            lineup = result.lineup
            lineupDate = result.error == nil ? Date() : nil
            nameLanguages(of: result.lineup, http: http)
        }

        let cacheKey = enabled.map { [$0.id, $0.url.absoluteString, $0.epgURL?.absoluteString ?? ""].joined(separator: "|") }
        let cacheName = "epg-" + StableHash.hex(cacheKey.joined(separator: "\n"))
        let cacheStore = self.cache
        if !force {
            // A guide reaches a day and a half ahead, so one past its refresh still names what is on while the new one
            // downloads, which can take half a minute on Apple TV.
            let cached: (EPG, Date)? = await Task.detached(priority: .userInitiated) {
                guard let date = cacheStore.modificationDate(cacheName),
                      Date().timeIntervalSince(date) < max(interval, 30 * 3600),
                      let guide = cacheStore.load(EPG.self, cacheName) else { return nil }
                return (guide, date)
            }.value
            guard !Task.isCancelled, generation == loadGeneration else { return }
            if let (guide, date) = cached {
                if epg.programmes.isEmpty { epg = guide }
                // After a refresh that only half arrived, what is on screen is newer than what was saved, and still needs the rest.
                if !guideIsIncomplete, Date().timeIntervalSince(date) < interval {
                    guideDate = date
                    epg = guide
                    return
                }
            }
        }
        let window = Date().addingTimeInterval(-3 * 3600)...Date().addingTimeInterval(max(36 * 3600, interval + 6 * 3600))
        let (merged, allResponded) = await lineup.guide(window: window, http: http)
        guard !Task.isCancelled, generation == loadGeneration else { return }
        guard !merged.programmes.isEmpty else {
            // Playlists without a guide need no further requests until refresh. Failed downloads can retry.
            if allResponded && epg.programmes.isEmpty { guideDate = Date() }
            return
        }
        // A guide that broke off, or is missing a provider, adds to the one on screen instead of emptying rows that had times.
        if allResponded {
            epg = merged
        } else {
            let shown = epg
            let filled = await Task.detached(priority: .userInitiated) { merged.filled(from: shown, since: window.lowerBound) }.value
            guard !Task.isCancelled, generation == loadGeneration else { return }
            epg = filled
        }
        guideIsIncomplete = !allResponded
        guard allResponded, lineupDate != nil else { guideDate = nil; return }
        guideDate = Date()
        let snapshot = merged
        Task.detached(priority: .utility) { cacheStore.save(snapshot, cacheName) }
    }
}

struct LiveTVView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var started = false
    @State private var filteredLineup: ObjectIdentifier?
    private struct GuideRequest: Equatable {
        let providers: [IPTVProviderConfig]
        let refreshHours: Int
    }
    @State private var store = LiveTVStore.shared
    @State private var group: String?
    /// The language chosen, by name, kept between visits. One no channel is in any more counts as none.
    @AppStorage("flow.liveTV.language") private var languageChoice = ""
    @State private var search = ""
    @State private var playing: Channel?
    @State private var pagerRequest: ChannelPager.Direction?
    @State private var pageIndex = 0
    @State private var focusRequest: Channel.ID?
    #if os(tvOS)
    @State private var played: Channel.ID?
    @FocusState private var focusedRow: Channel.ID?
    #endif
    @State private var showGuide = !Platform.isPhone
    #if !os(tvOS)
    @FocusState private var searchFocused: Bool
    #endif
    /// The Live TV tab itself, rather than a channel group pushed from it.
    var isTabRoot = true
    /// The group a pushed page was opened for; it names the page.
    private let openedGroup: String?

    init(isTabRoot: Bool = true, group: String? = nil) {
        self.isTabRoot = isTabRoot
        self.openedGroup = group
        _group = State(initialValue: group)
    }

    private static let favouritesGroup = "★ Favourites"

    @State private var cachedFavIDs: Set<String> = []
    @State private var hasSavedChannels = false
    private struct FilterRequest: Equatable {
        let lineup: ObjectIdentifier
        let group: String?
        let language: String?
        let favourites: [String]
        let search: String
    }
    @State private var cachedVisible: [Channel] = []
    private enum FilterKind: String, Identifiable { case category, language; var id: String { rawValue } }
    @State private var choosing: FilterKind?
    /// The categories chosen lately, newest first, one to a line.
    @AppStorage("flow.liveTV.recentGroups") private var recentGroups = ""
    #if os(tvOS)
    @State private var searching = false
    #endif

    /// The whole list needs no filtering, so channels that have arrived are on screen at once.
    private var visibleChannels: [Channel] {
        let isWhole = shownGroup == nil && language == nil && search.isEmpty
        return isWhole && filteredLineup != ObjectIdentifier(store.lineup) ? store.channels : cachedVisible
    }

    private var title: String { isTabRoot ? "Live TV" : (openedGroup ?? "Live TV") }

    // The playlist and its first filter finish separately. Neither gap means “No Channels”.
    private var waitingForChannels: Bool {
        if store.channels.isEmpty { return !started || store.loading }
        return visibleChannels.isEmpty && filteredLineup != ObjectIdentifier(store.lineup)
    }

    private var waitingForGuide: Bool { store.loading && store.epg.programmes.isEmpty }

    private var language: String? { store.lineup.languages.contains(languageChoice) ? languageChoice : nil }
    /// The group chosen, while the language still has channels in it.
    private var shownGroup: String? {
        guard let group, group != Self.favouritesGroup, language != nil else { return group }
        return store.lineup.groups(in: language).contains(group) ? group : nil
    }

    var body: some View {
        let favIDs = cachedFavIDs
        let request = FilterRequest(lineup: ObjectIdentifier(store.lineup), group: shownGroup, language: language,
                                    favourites: model.settings.liveTV.favouriteChannelIDs, search: search)
        let currentVisible = visibleChannels
        Group {
            if model.settings.liveTV.providers.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    BrowseHead(title)
                    BrowseEmpty(title: "No IPTV Providers", message: "Add an M3U or W3U playlist, or an Xtream Codes login, to watch live channels.") {
                        NavigationLink("Add Provider", value: Route.settings(.liveTV)).buttonStyle(PrimaryButtonStyle())
                    }
                    Spacer(minLength: 0)
                }
            } else {
                contentView(visible: currentVisible, hasFavourites: hasSavedChannels, favouriteIDs: favIDs)
            }
        }
        .refreshable { await refresh() }
        .browsePage(title, root: isTabRoot)
        .task(id: request) {
            do {
                if !request.search.isEmpty { try await Task.sleep(for: .milliseconds(150)) }
                let ids = Set(request.favourites)
                let result = try await store.lineup.filtered(group: request.group, favourites: ids,
                                                            favouritesOnly: request.group == Self.favouritesGroup,
                                                            search: request.search, language: request.language)
                try Task.checkCancellation()
                cachedFavIDs = ids
                hasSavedChannels = result.hasFavourites
                cachedVisible = result.visible
                filteredLineup = request.lineup
            } catch { /* A newer search or group superseded this one. */ }
        }
        .onChange(of: [shownGroup, language, search]) { _, _ in pageIndex = 0 }
        .onChange(of: ObjectIdentifier(store.lineup), initial: true) { _, _ in keepSavedChannels() }
        .task(id: GuideRequest(providers: model.settings.liveTV.providers, refreshHours: model.settings.liveTV.epgRefreshHours)) {
            started = true
            await store.load(providers: model.settings.liveTV.providers, refreshHours: model.settings.liveTV.epgRefreshHours, http: model.http)
        }
        #if os(tvOS)
        .fullScreenCover(item: $choosing) { filterPicker($0) }
        .fullScreenCover(isPresented: $searching) {
            ChannelSearchView(store: store, suggested: ownChannels, onTune: recordRecent)
        }
        #else
        .sheet(item: $choosing) { filterPicker($0) }
        #endif
        #if os(macOS)
        .sheet(item: $playing) { channel in LivePlayerView(channel: channel, epg: store.epg, lineup: currentVisible, onTune: recordRecent).darkScope().frame(minWidth: 800, minHeight: 450) }
        #elseif os(iOS)
        // Turns to landscape like films and episodes do (Settings → Playback → Auto Rotate).
        .rotatingCover(item: $playing, startsInLandscape: model.settings.playback.autoRotate && playing?.link != .page) { channel, close in
            LivePlayerView(channel: channel, epg: store.epg, lineup: currentVisible, onTune: recordRecent, onClose: close).darkScope()
        }
        #else
        .fullScreenCover(item: $playing, onDismiss: { focusRequest = played }) { channel in
            LivePlayerView(channel: channel, epg: store.epg, lineup: currentVisible, onTune: recordRecent).darkScope()
        }
        // Coming back from another tab, the remote stays where the viewer put it.
        .onDisappear { focusRequest = nil }
        #endif
    }

    // MARK: Content

    @ViewBuilder
    private func contentView(visible: [Channel], hasFavourites: Bool, favouriteIDs: Set<String>) -> some View {
        let head = headerView(hasFavourites: hasFavourites)
        if showGuide {
            GuideView(channels: visible, epg: store.epg, guideRevision: store.guideRevision, loadingChannels: waitingForChannels,
                      loadingGuide: waitingForGuide, onPlay: { play($0) }, pageIndex: $pageIndex, focusRequest: $focusRequest) { head }
                .transition(.opacity)
        } else {
            // Moving down a lazy stack, tvOS goes through every row in it first: half a minute for ten thousand channels.
            let logos = visible.contains { $0.logoURL != nil }
            let page = LiveGuidePage(count: visible.count, index: pageIndex, paged: Platform.isTV)
            ChannelPageScroll(request: pagerRequest) {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    head
                    if page.last > 0 { ChannelPager(page: page, count: visible.count, request: $pagerRequest) { turn(to: $0) } }
                    if waitingForChannels {
                        VStack(spacing: 0) {
                            ForEach(0..<10, id: \.self) { index in
                                VStack(alignment: .leading, spacing: 2) {
                                    GhostWords(font: Theme.Typeface.rowTitle, share: index.isMultiple(of: 2) ? 0.34 : 0.46)
                                    GhostWords(font: Theme.Typeface.body, share: 0.6)
                                }
                                .padding(.vertical, Theme.Space.s)
                            }
                        }
                        .padding(.horizontal, Theme.Space.gutter)
                        .shimmering()
                        .loadingLabel("Loading channels")
                    } else if visible.isEmpty {
                        BrowseEmpty(title: "No Channels", message: search.isEmpty ? "Nothing is in this group." : "No channel is called that. Try a shorter name.")
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(visible[page.range]) { channel in
                                let fav = favouriteIDs.contains(channel.id)
                                Button { play(channel) } label: {
                                    ChannelRow(channel: channel, epg: store.epg, showsLogo: logos, loadingGuide: waitingForGuide)
                                }
                                .buttonStyle(BrowseRowStyle())
                                #if os(tvOS)
                                .focused($focusedRow, equals: channel.id)
                                #endif
                                .accessibilityIdentifier("channel-\(channel.name)")
                                .accessibilityValue(fav ? "Favourite" : "")
                                .contextMenu {
                                    Button {
                                        toggleFavourite(channel)
                                    } label: {
                                        Label(fav ? "Remove Favourite" : "Favourite", systemImage: fav ? "star.slash" : "star")
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, Theme.Space.rowGutter)
                    }
                    if page.last > 0 { ChannelPager(page: page, count: visible.count, request: $pagerRequest, bottom: true) { turn(to: $0) } }
                }
                .padding(.bottom, Theme.Space.xl)
                .animation(reduceMotion ? nil : Theme.Motion.fade, value: waitingForChannels)
            }
            .scrollIndicators(.hidden)
            #if os(tvOS)
            .task(id: focusRequest) {
                guard let wanted = focusRequest else { return }
                await returnFocus { focusedRow == wanted } ask: { focusedRow = wanted }
                if !Task.isCancelled, focusRequest == wanted { focusRequest = nil }
            }
            #endif
            .transition(.opacity)
        }
    }

    private func turn(to index: Int) {
        pageIndex = index
        #if os(tvOS)
        focusRequest = nil
        #endif
    }

    /// The page head, the List and Guide tabs, the channel search and the group chips: everything above the channels.
    private func headerView(hasFavourites: Bool) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            #if os(tvOS)
            // On TV a search field is a full on-screen keyboard parked above the content, so it has a page of its own.
            TabRootHead(title: title) {
                viewSwitch
                Button { searching = true } label: { Label("Find a Channel", systemImage: "magnifyingglass") }
                    .buttonStyle(GlassButtonStyle(compact: true))
                refreshButton
            }
            // The group under the tab may have no control directly above it.
            // Keep List, Guide and Find a Channel reachable from every group.
            .focusSection()
            #else
            BrowseHead(title)
            BrowseToolbar {
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    HStack(spacing: Theme.Space.s) {
                        viewSwitch
                        Spacer(minLength: 0)
                        #if os(macOS)
                        refreshButton
                        #endif
                    }
                    searchField
                }
            }
            #endif
            filterRow(hasFavourites: hasFavourites)
                #if os(tvOS)
                // The row is short and on the left, so Down from the buttons on the right went past it to the pager.
                .focusSection()
                #endif
            if let error = store.error {
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    Text(error)
                        .font(Theme.Typeface.caption)
                        .foregroundStyle(Theme.Palette.warn)
                    if !store.loading {
                        Button("Try Again") { Task { await refresh() } }.buttonStyle(GlassButtonStyle(compact: true))
                    }
                }
                .padding(.horizontal, Theme.Space.gutter)
            }
        }
    }

    /// The pages of categories and languages, then the few choices worth a press each.
    private func filterRow(hasFavourites: Bool) -> some View {
        let groups = store.lineup.groups(in: language)
        var shortcuts = LiveLineup.shortcuts(groups: groups, recent: recents)
        // A page opened for a group, or a choice made before this was kept, still shows what it is showing.
        if let shownGroup, shownGroup != Self.favouritesGroup, !shortcuts.contains(shownGroup) { shortcuts.insert(shownGroup, at: 0) }
        // A choice made on the page of categories is a chip past the edge of a phone, so the row goes to it.
        return ScrollViewReader { proxy in
            chips(groups: groups, shortcuts: shortcuts, hasFavourites: hasFavourites)
                .onChange(of: shownGroup) { _, chosen in
                    withAnimation(reduceMotion ? nil : Theme.Motion.snappySpring) { proxy.scrollTo(chosen ?? "All") }
                }
                // The guide and the list each draw the row afresh.
                .onAppear { if let shownGroup { proxy.scrollTo(shownGroup) } }
        }
    }

    private func chips(groups: [String], shortcuts: [String], hasFavourites: Bool) -> some View {
        ChipRow {
            if groups.count > shortcuts.count {
                Button { choosing = .category } label: { Label("Categories", systemImage: "square.grid.2x2") }
                    .buttonStyle(FilterChipStyle())
            }
            if store.lineup.languages.count > 1 {
                Button { choosing = .language } label: { Label(language ?? "Languages", systemImage: "globe") }
                    .buttonStyle(FilterChipStyle(current: language != nil))
                    .accessibilityLabel("Language, \(language ?? "All Languages")")
            }
            chip("All", selected: shownGroup == nil) { group = nil }.id("All")
            if hasFavourites { chip("Favourites", selected: shownGroup == Self.favouritesGroup) { group = Self.favouritesGroup }.id(Self.favouritesGroup) }
            ForEach(shortcuts, id: \.self) { g in chip(g, selected: shownGroup == g) { group = g } }
        }
    }

    private var recents: [String] { recentGroups.split(separator: "\n").map(String.init) }

    private func filterPicker(_ kind: FilterKind) -> some View {
        let lineup = store.lineup
        switch kind {
        case .category:
            let counts = lineup.groupCounts(in: language)
            return LiveFilterPicker(title: "Categories", everything: "All Categories",
                                    suggested: Array(recents.filter { counts[$0] != nil }.prefix(4)),
                                    options: counts.map { .init(name: $0.key, count: $0.value) }
                                        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending },
                                    selected: shownGroup == Self.favouritesGroup ? nil : shownGroup) { name in
                group = name
                if let name { recentGroups = LiveLineup.remembering(name, in: recents).joined(separator: "\n") }
            }
        case .language:
            return LiveFilterPicker(title: "Languages", everything: "All Languages", suggested: suggestedLanguages,
                                    options: lineup.languages.map { .init(name: $0, count: lineup.channelCount(in: $0)) },
                                    selected: language) { languageChoice = $0 ?? "" }
        }
    }

    #if os(tvOS)
    /// Favourites, then what was watched last, for the search page before anything is typed.
    private var ownChannels: [Channel] {
        let live = model.settings.liveTV
        let wanted = live.favouriteChannelIDs + live.recentChannelIDs
        let byID = Dictionary(store.channels.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        return Array(wanted.filter { seen.insert($0).inserted }.compactMap { byID[$0] }.prefix(12))
    }
    #endif

    /// Above the full list: the languages of favourite and recent channels, then the device's own.
    private var suggestedLanguages: [String] {
        let live = model.settings.liveTV
        let device = Locale.preferredLanguages.compactMap { Locale(identifier: $0).language.languageCode.flatMap { LiveLanguages.name($0.identifier) } }
        return store.lineup.suggestedLanguages(channelIDs: live.favouriteChannelIDs + live.recentChannelIDs, preferred: device)
    }

    private var viewSwitch: some View {
        SegmentedTabs(options: [(value: false, title: "List"), (value: true, title: "Guide")], selection: guideBinding)
    }

    #if !os(iOS)
    /// Pulling down refreshes on iPhone and iPad; a mouse and a remote can't pull.
    private var refreshButton: some View {
        Button("Refresh") { Task { await refresh() } }
            .buttonStyle(GlassButtonStyle(compact: true))
    }
    #endif

    private var guideBinding: Binding<Bool> {
        Binding(get: { showGuide }, set: { value in withAnimation(reduceMotion ? nil : Theme.Motion.state) { showGuide = value } })
    }

    #if !os(tvOS)
    /// A rounded field on the quiet surface, outlined in the action colour while it has the cursor.
    private var searchField: some View {
        HStack(spacing: Theme.Space.xs) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Theme.Palette.muted)
                .accessibilityHidden(true)
            TextField("Find a Channel", text: $search, prompt: Text("Find a channel").foregroundStyle(Theme.Palette.muted))
                .font(Theme.Typeface.input)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
            if !search.isEmpty {
                Button { search = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Theme.Palette.muted)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear Search")
            }
        }
        .frame(minHeight: 48)
        .quietField(focused: searchFocused)
    }
    #endif

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(FilterChipStyle(current: selected))
    }

    private func refresh() async {
        await store.load(providers: model.settings.liveTV.providers, refreshHours: model.settings.liveTV.epgRefreshHours, http: model.http, force: true)
    }

    private func play(_ channel: Channel) {
        recordRecent(channel)
        #if os(tvOS)
        played = channel.id
        focusRequest = nil
        #endif
        playing = channel
    }

    private func recordRecent(_ channel: Channel) {
        var recents = model.settings.liveTV.recentChannelIDs.filter { $0 != channel.id }
        recents.insert(channel.id, at: 0)
        model.settings.liveTV.recentChannelIDs = Array(recents.prefix(20))
    }

    /// Favourites and recents saved under an id the playlist no longer gives are moved to the channel they meant.
    private func keepSavedChannels() {
        guard !store.channels.isEmpty else { return }
        let live = model.settings.liveTV
        let favourites = ChannelIDs.current(live.favouriteChannelIDs, in: store.channels)
        let recents = ChannelIDs.current(live.recentChannelIDs, in: store.channels)
        if favourites != live.favouriteChannelIDs { model.settings.liveTV.favouriteChannelIDs = favourites }
        if recents != live.recentChannelIDs { model.settings.liveTV.recentChannelIDs = recents }
    }

    private func toggleFavourite(_ channel: Channel) {
        if let i = model.settings.liveTV.favouriteChannelIDs.firstIndex(of: channel.id) {
            model.settings.liveTV.favouriteChannelIDs.remove(at: i)
        } else {
            model.settings.liveTV.favouriteChannelIDs.append(channel.id)
        }
    }
}

/// A channel as a row: its logo, its name and what's on now. The Guide has the times and what's next, and a press and hold
/// the favourite. It sits in a `BrowseRowStyle` button, which lights it.
struct ChannelRow: View {
    let channel: Channel
    let epg: EPG
    /// False when no channel in the list has a logo, so the names take the edge instead of a column of blanks.
    let showsLogo: Bool
    var loadingGuide = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var logoSize: CGFloat { (Platform.isTV ? 120 : 56) / 1.6 }

    var body: some View {
        HStack(alignment: .center, spacing: Theme.Space.m) {
            if showsLogo { ChannelLogo(channel: channel, size: logoSize) }
            VStack(alignment: .leading, spacing: 2) {
                Text(channel.name).font(Theme.Typeface.rowTitle).lineLimit(2)
                // The lookup stays in the clock, so the programme changes when it ends.
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    if let now = epg.nowAndNext(for: channel.epgID, at: context.date).now {
                        Text(now.title).font(Theme.Typeface.body).rowInk(Theme.Palette.muted).lineLimit(1)
                    } else if channel.link == .page {
                        Text("Web Channel").font(Theme.Typeface.body).rowInk(Theme.Palette.muted).lineLimit(1)
                    } else if loadingGuide {
                        GhostWords(font: Theme.Typeface.body, share: 0.6).accessibilityHidden(true)
                    }
                }
                .animation(reduceMotion ? nil : Theme.Motion.fade, value: loadingGuide)
            }
        }
    }
}

struct ChannelGroupView: View {
    let group: String
    var body: some View {
        LiveTVView(isTabRoot: false, group: group)
    }
}

/// Live player with system controls for AVKit streams and a built-in decoder for other feeds.
struct LivePlayerView: View {
    let channel: Channel
    let epg: EPG
    /// The channels around this one, for flipping up and down without leaving the player.
    var lineup: [Channel] = []
    /// Told about each channel tuned to, so Recents follow zapping too.
    var onTune: (Channel) -> Void = { _ in }
    /// How a cover presented by UIKit (`rotatingCover`) closes; SwiftUI's dismiss can't reach it.
    var onClose: (() -> Void)?
    @Environment(\.dismiss) private var dismissEnvironment
    #if os(iOS)
    @Environment(AppModel.self) private var model
    @State private var pip: AVPictureInPictureController?
    @State private var tracks = LiveTracks()
    @State private var fills = false
    @State private var isPaused = false
    #endif
    @State private var player = AVPlayer()
    @State private var decoder: UniversalPlayer?
    @State private var state: LoadState = .connecting
    @State private var attempt = 0
    @State private var tuned: Channel?
    /// The channel's web page, when that is all it has.
    @State private var page: URL?
    /// Until it is known where the channel can be watched.
    @State private var isFinding = true
    @State private var showsInfo = true
    @State private var hideTask: Task<Void, Never>?
    /// Only read by the debug switch `-FlowHideControlsOnce` (see `scheduleHide`).
    @State private var hasAutoHidden = false
    #if os(tvOS)
    private enum LiveControl: Hashable { case picture, playPause, next }
    @FocusState private var control: LiveControl?
    #endif

    enum LoadState: Equatable {
        case connecting, playing
        case failed(String)
    }

    private var current: Channel { tuned ?? channel }

    private func dismiss() {
        if let onClose { onClose() } else { dismissEnvironment() }
    }

    var body: some View {
        Group {
            // A web channel goes straight to its own screen, without the player's coming up first.
            if page != nil || (isFinding && current.link == .page) {
                WebChannelView(channel: current, page: page, canZap: lineup.count > 1, previous: { zap(by: -1) }, next: { zap(by: 1) }, close: { dismiss() })
            } else {
                picture
            }
        }
        .task(id: "\(current.id)-\(attempt)") { await start() }
        .onDisappear {
            hideTask?.cancel()
            releasePlayback()
        }
    }

    private var picture: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            if let decoder {
                compatibilitySurface(decoder)
            } else {
                #if os(tvOS)
                LiveTransportPlayer(player: player, lineup: lineup, current: current, tune: tune(_:), zap: zap(by:))
                    .ignoresSafeArea()
                #elseif os(iOS)
                PlayerLayerView(player: player, gravity: fills ? .resizeAspectFill : .resizeAspect) { layer in
                    guard AVPictureInPictureController.isPictureInPictureSupported(), pip?.playerLayer !== layer else { return }
                    let controller = AVPictureInPictureController(playerLayer: layer)
                    controller?.canStartPictureInPictureAutomaticallyFromInline = model.settings.playback.pictureInPicture
                    DispatchQueue.main.async { pip = controller }
                }
                .ignoresSafeArea()
                #else
                VideoPlayer(player: player)
                    .ignoresSafeArea()
                #endif
            }
            #if os(iOS)
            // Only the picture shows and hides the controls. Heard over the whole player, a tap on Close hid the controls
            // first, Close with them, and the button never got to act.
            Color.clear
                .contentShape(Rectangle())
                .ignoresSafeArea()
                .onTapGesture { showsInfo.toggle(); if showsInfo { scheduleHide() } }
                .gesture(MagnifyGesture().onEnded { fills = $0.magnification > 1 })
                .accessibilityElement()
                .accessibilityLabel(showsInfo ? "Hide Controls" : "Show Controls")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { showsInfo.toggle(); if showsInfo { scheduleHide() } }
            #endif
            if state == .connecting {
                VStack(spacing: Theme.Space.s) {
                    ProgressView()
                        .controlSize(.large)
                        .tint(Theme.Palette.spot)
                    #if os(tvOS)
                    // Apple's controls show no name until something plays, and flipping through channels needs one at once.
                    if decoder == nil { Text(current.name).font(Theme.Typeface.headline).foregroundStyle(Theme.Palette.fg).lineLimit(1) }
                    #endif
                }
                    .padding(22)
                    .playerPanel()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .allowsHitTesting(false)
            }
            #if os(iOS)
            if showsInfo {
                LiveControls(channel: current, epg: epg, canZap: lineup.count > 1, isPaused: decoder?.isPaused ?? isPaused, canPause: state == .playing,
                             pip: decoder == nil ? pip : nil, airPlays: decoder == nil, tracks: decoder == nil ? tracks : nil,
                             close: { dismiss() }, toggle: { togglePlayback(); scheduleHide() }, previous: { zap(by: -1) }, next: { zap(by: 1) })
                    .transition(.opacity)
            }
            #elseif os(macOS)
            if showsInfo {
                // Clear of the system player's own controls: its AirPlay and volume along the top and its
                // scrubber along the bottom. Close sits under the top row, the card over the scrubber.
                VStack(alignment: .leading) {
                    CircleButton(systemImage: "xmark", label: "Close") { dismiss() }
                        .padding(.top, 52)
                    Spacer()
                    LiveInfoCard(channel: current, epg: epg, canZap: lineup.count > 1,
                                 previous: { zap(by: -1) }, next: { zap(by: 1) })
                        .padding(.bottom, 64)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
                .transition(.opacity)
            }
            #endif
            if case .failed(let message) = state {
                PlaybackErrorView(message: message, canTryAnother: lineup.count > 1, tryAnotherTitle: "Next Channel", retry: { attempt += 1 },
                                  tryAnother: { zap(by: 1) }, close: { dismiss() })
            }
        }
        .animation(Theme.Motion.fade, value: showsInfo)
        #if os(iOS)
        // Swipe up for the next channel, down for the one before, like a remote's channel buttons.
        .gesture(DragGesture(minimumDistance: 40).onEnded { value in
            guard abs(value.translation.height) > abs(value.translation.width) * 1.5 else { return }
            zap(by: value.translation.height < 0 ? 1 : -1)
        })
        .statusBarHidden(!showsInfo)
        #endif
        #if os(macOS)
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.upArrow) { zap(by: -1); return .handled }
        .onKeyPress(.downArrow) { zap(by: 1); return .handled }
        .onKeyPress(.escape) { dismiss(); return .handled }
        #endif
        .onAppear { scheduleHide() }
    }

    /// Tunes to the channel `offset` places along the lineup, wrapping at either end.
    private func zap(by offset: Int) {
        guard lineup.count > 1, let index = lineup.firstIndex(where: { $0.id == current.id }) else { return }
        tune(lineup[(index + offset + lineup.count) % lineup.count])
    }

    private func tune(_ next: Channel) {
        guard next.id != current.id else { return }
        tuned = next
        attempt = 0
        onTune(next)
        showsInfo = true
        scheduleHide()
    }

    private func scheduleHide() {
        hideTask?.cancel()
        #if DEBUG
        // UI tests (`-FlowKeepPlayerControls YES`) find a button and then press it; an overlay that hides in between
        // makes the press a race with the timer.
        if UserDefaults.standard.bool(forKey: "FlowKeepPlayerControls") { return }
        // The test of the overlay coming back needs it to hide once, on its own, and then to stay once a tap has
        // brought it back: XCUITest waits for the app to go idle before it looks, and a live picture keeps the app
        // busy, so on a slow runner the look can come after the five seconds are up and find it hidden again.
        if UserDefaults.standard.bool(forKey: "FlowHideControlsOnce"), hasAutoHidden { return }
        #endif
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if !Task.isCancelled, state == .playing {
                showsInfo = false
                hasAutoHidden = true
            }
        }
    }

    private func compatibilitySurface(_ decoder: UniversalPlayer) -> some View {
        UniversalSurface(player: decoder)
            .ignoresSafeArea()
            #if os(tvOS)
            // While the buttons are away the picture has the remote, and any press brings them back.
            .overlay {
                if !controlsShown(decoder) {
                    Button { reveal() } label: { Color.clear.contentShape(Rectangle()) }
                        .buttonStyle(TVCaptureStyle())
                        .focused($control, equals: .picture)
                        .onMoveCommand { _ in reveal() }
                        .accessibilityLabel("Show Controls")
                        .ignoresSafeArea()
                }
            }
            #endif
            .overlay(alignment: .bottom) {
                #if os(tvOS)
                if controlsShown(decoder) {
                    VStack(spacing: Theme.Space.s) {
                        Text(current.name)
                            .font(Theme.Typeface.headline)
                            .foregroundStyle(Theme.Palette.fg)
                            .lineLimit(1)
                        HStack(spacing: 14) {
                            if lineup.count > 1 { Button("Previous Channel") { zap(by: -1) } }
                            // Nothing to pause until there is a picture.
                            if state == .playing || lineup.count < 2 {
                                Button(decoder.isPaused ? "Play" : "Pause") { toggle(decoder); scheduleHide() }
                                    .focused($control, equals: .playPause)
                            }
                            if lineup.count > 1 { Button("Next Channel") { zap(by: 1) }.focused($control, equals: .next) }
                        }
                        .buttonStyle(PlayerActionStyle(compact: true))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                        .playerCapsule()
                    }
                    .onMoveCommand { _ in scheduleHide() }
                    .defaultFocus($control, state == .playing || lineup.count < 2 ? .playPause : .next)
                    .padding(.bottom, 55)
                    .transition(.opacity)
                }
                #elseif os(macOS)
                Button(decoder.isPaused ? "Play" : "Pause") { toggle(decoder) }
                    .buttonStyle(PlayerActionStyle())
                    .padding(.bottom, 20)
                #endif
            }
            #if os(tvOS)
            .onPlayPauseCommand { toggle(decoder) }
            // As in Apple's player: the first Back puts the controls away once there is a picture, the next leaves.
            .onExitCommand {
                if state == .playing, !decoder.isPaused, controlsShown(decoder) { hideTask?.cancel(); showsInfo = false } else { dismiss() }
            }
            .onChange(of: controlsShown(decoder)) { _, shown in control = shown ? .playPause : .picture }
            #endif
    }

    #if os(tvOS)
    private func controlsShown(_ decoder: UniversalPlayer) -> Bool { showsInfo || decoder.isPaused || state != .playing }

    private func reveal() {
        showsInfo = true
        scheduleHide()
    }
    #endif

    private func toggle(_ decoder: UniversalPlayer) {
        if decoder.isPaused { decoder.play() } else { decoder.pause() }
    }

    #if os(iOS)
    private func togglePlayback() {
        if let decoder { toggle(decoder); return }
        isPaused.toggle()
        if isPaused { player.pause() } else { player.play() }
    }
    #endif

    private func releasePlayback() {
        #if os(iOS)
        tracks.clear()
        isPaused = false
        #endif
        player.pause()
        player.replaceCurrentItem(with: nil)
        decoder?.shutdown()
        decoder = nil
    }

    /// Where the channel's stream is, once anything before it is stopped. nil when it is a page, which is shown instead, or when
    /// it can't be had, which is said.
    private func address(of channel: Channel) async -> URL? {
        releasePlayback()
        state = .connecting
        isFinding = true
        defer { if !Task.isCancelled { isFinding = false } }
        // Flipping through channels opens only the one it stops on.
        if tuned != nil, attempt == 0 {
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return nil }
        }
        do {
            let found = try await ChannelResolver().resolve(channel)
            guard !Task.isCancelled else { return nil }
            switch found {
            case .stream(let url):
                page = nil
                PlaybackAudio.begin()
                return url
            case .page(let url):
                page = url
            }
        } catch {
            guard !Task.isCancelled else { return nil }
            page = nil
            state = .failed(error.localizedDescription)
        }
        return nil
    }

    private func start() async {
        guard !Task.isCancelled else { return }
        let channel = current
        guard let address = await address(of: channel) else { return }
        var candidates = LiveStreamURL.playbackCandidates(for: address)
        if Self.hiddenPictures.contains(channel.streamURL) {
            candidates.removeAll { if case .native = $0 { true } else { false } }
        }
        var lastWorking: LiveStreamURL.PlaybackCandidate?
        var reconnect = LiveReconnect()
        while true {
            let ordered = lastWorking.map { candidate in [candidate] + candidates.filter { $0 != candidate } } ?? candidates
            var lasted: TimeInterval?
            for candidate in ordered {
                guard !Task.isCancelled else { return }
                state = .connecting
                let played = await play(candidate, channel: channel)
                guard !Task.isCancelled else { return }
                releasePlayback()
                if let played {
                    lasted = played
                    lastWorking = candidate
                    break
                }
            }
            guard reconnect.shouldTryAgain(afterPlaying: lasted) else { break }
            // Off the air for a moment: asking again at once would only be told the same.
            if lasted == nil {
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
            }
        }
        state = .failed(lastWorking == nil ? "\(channel.name) isn't sending a picture. It may be off the air. Try again, or try another channel."
                                           : "\(channel.name) keeps stopping. It may be off the air or the connection may be slow. Try again, or try another channel.")
    }

    private func play(_ candidate: LiveStreamURL.PlaybackCandidate, channel: Channel) async -> TimeInterval? {
        switch candidate {
        case .native(let url):
            let options: [String: Any] = channel.userAgent.map { [AVURLAssetHTTPUserAgentKey: $0] } ?? [:]
            let item = AVPlayerItem(asset: AVURLAsset.signedIn(url: url, options: options))
            #if os(tvOS)
            item.externalMetadata = LiveTransportPlayer.metadata(for: channel, epg: epg)
            #endif
            var ended = false
            let center = NotificationCenter.default
            let observers = [AVPlayerItem.didPlayToEndTimeNotification, AVPlayerItem.failedToPlayToEndTimeNotification].map { name in
                center.addObserver(forName: name, object: item, queue: .main) { _ in
                    MainActor.assumeIsolated { ended = true }
                }
            }
            defer { for observer in observers { center.removeObserver(observer) } }
            player.replaceCurrentItem(with: item)
            player.play()
            #if os(iOS)
            let reading = Task { await tracks.load(from: item) }
            defer { reading.cancel() }
            #endif
            var hidesPicture = false
            let looking = Task { hidesPicture = await playsWithoutPicture(item, url: url, channel: channel) }
            defer { looking.cancel() }
            let played = await monitor(buffered: { item.loadedTimeRanges.reduce(0) { $0 + $1.timeRangeValue.duration.seconds } },
                                 position: { player.currentTime().seconds }) {
                if ended || hidesPicture || item.status == .failed { return .ended }
                if player.timeControlStatus == .playing { return .playing }
                return player.timeControlStatus == .paused && item.status == .readyToPlay ? .paused : .waiting
            }
            // Sound alone doesn't count as playing: the built-in decoder gets its turn, now and the next time this channel is on.
            guard hidesPicture else { return played }
            Self.hiddenPictures.insert(channel.streamURL)
            return nil
        case .builtIn(let url):
            await UniversalPlayer.waitForTeardown()
            guard !Task.isCancelled else { return nil }
            let headers = channel.userAgent.map { ["User-Agent": $0] } ?? [:]
            guard let engine = UniversalPlayer(url: url, headers: headers, audioLanguages: [],
                                               subtitleLanguages: [], subtitles: SubtitleSettings(), boostDB: 0) else { return nil }
            var ended = false
            engine.onLoaded = { [weak engine] in engine?.play() }
            engine.onEnded = { ended = true }
            engine.onFailed = { _ in ended = true }
            decoder = engine
            return await monitor(position: { engine.timePosition }) {
                if ended { return .ended }
                if engine.hasRestarted, engine.isPaused { return .paused }
                return engine.hasRestarted && !engine.isBuffering && !engine.isCoreIdle ? .playing : .waiting
            }
        }
    }

    /// Channels whose picture Apple's player leaves out, since the app was opened.
    private static var hiddenPictures: Set<URL> = []

    /// Whether Apple's player runs on with a channel's sound and no picture, though the channel sends one.
    private func playsWithoutPicture(_ item: AVPlayerItem, url: URL, channel: Channel) async -> Bool {
        while !Task.isCancelled {
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return false }
            if item.tracks.contains(where: { $0.assetTrack?.mediaType == .video }) { return false }
            guard player.currentItem === item, player.timeControlStatus == .playing, !item.tracks.isEmpty else { continue }
            let headers = channel.userAgent.map { ["User-Agent": $0] } ?? [:]
            let sendsPicture = await HiddenPicture.exists(in: url, headers: headers) != false
            // The picture's track can follow the sound's a moment later.
            return !Task.isCancelled && sendsPicture && !item.tracks.contains { $0.assetTrack?.mediaType == .video }
        }
        return false
    }

    private enum StreamState { case playing, paused, waiting, ended }

    /// A ready manifest may still have no packets. Wait for playback and give transient stalls time to recover. Before
    /// the first picture, `LiveStartPatience` decides how long: a stream sending nothing goes on to the next way to play
    /// it after a few seconds, one still arriving is given longer. `buffered` is how much the player holds, when it says.
    /// `position` is the player's clock: one that says it is playing with its clock standing still has frozen. Returns how
    /// long the channel played, nil if its picture never moved, so the next way to play it gets its turn.
    private func monitor(buffered: (() -> Double)? = nil, position: () -> Double, _ status: () -> StreamState) async -> TimeInterval? {
        var played = false
        var firstPicture: TimeInterval = 0
        var head = LivePlayhead()
        let began = ContinuousClock.now
        var patience = LiveStartPatience(measured: buffered != nil)
        var deadline = ContinuousClock.now + .seconds(18)
        var lasted: TimeInterval? { head.hasMoved ? ProcessInfo.processInfo.systemUptime - firstPicture : nil }
        while !Task.isCancelled {
            let now = ProcessInfo.processInfo.systemUptime
            switch status() {
            case .playing:
                if !played {
                    played = true
                    firstPicture = now
                    head.rest(at: now)
                    state = .playing
                    scheduleHide()
                }
                if head.note(position: position(), at: now) { deadline = ContinuousClock.now + .seconds(18) }
                if head.isFrozen(at: now) { return lasted }
            case .paused where played:
                head.rest(at: now)
                deadline = ContinuousClock.now + .seconds(18)
            case .ended:
                return lasted
            case .paused, .waiting:
                if played {
                    head.rest(at: now)
                    if ContinuousClock.now >= deadline { return lasted }
                } else {
                    let elapsed = began.duration(to: .now)
                    let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
                    if patience.shouldGiveUp(after: seconds, buffered: buffered?()) { return nil }
                }
            }
            do { try await Task.sleep(for: .milliseconds(250)) } catch { break }
        }
        return lasted
    }
}

#if os(macOS)
/// What's on, over the Mac's system player: the channel, the programme with how far through it is, and what's next.
struct LiveInfoCard: View {
    let channel: Channel
    let epg: EPG
    var canZap = false
    let previous: () -> Void
    let next: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let (now, upcoming) = epg.nowAndNext(for: channel.epgID, at: context.date)
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(channel.name).font(Theme.Typeface.headline).foregroundStyle(Theme.Palette.fg).lineLimit(1)
                    if let now {
                        Text(now.title).font(Theme.Typeface.heading).foregroundStyle(Theme.Palette.fg).lineLimit(1)
                        HStack(spacing: 8) {
                            Text(now.start, style: .time)
                            ProgressCapsule(value: min(1, max(0, context.date.timeIntervalSince(now.start) / max(1, now.end.timeIntervalSince(now.start)))), height: 3, tint: Theme.Palette.red)
                                .frame(width: 140)
                            Text(now.end, style: .time)
                        }
                        .font(Theme.Typeface.facts)
                        .foregroundStyle(Theme.Palette.muted)
                    }
                    if let upcoming {
                        (Text("Next ") + Text(upcoming.start, style: .time) + Text(" · \(upcoming.title)"))
                            .font(Theme.Typeface.caption)
                            .foregroundStyle(Theme.Palette.faint)
                            .lineLimit(1)
                    }
                }
                if canZap {
                    VStack(spacing: 8) {
                        CircleButton(systemImage: "chevron.up", label: "Previous Channel", action: previous)
                            .accessibilityLabel("Previous Channel")
                        CircleButton(systemImage: "chevron.down", label: "Next Channel", action: next)
                            .accessibilityLabel("Next Channel")
                    }
                }
            }
            .padding(16)
            // As wide as what it says, up to a limit, so it doesn't spread over the system's play buttons.
            .frame(maxWidth: 440, alignment: .leading)
            .fixedSize(horizontal: true, vertical: false)
            .playerPanel()
        }
    }
}
#endif

/// FNV-1a — stable across launches, unlike `hashValue`.
enum StableHash {
    static func hex(_ string: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in string.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        return String(hash, radix: 16)
    }
}

#if os(tvOS)
/// The system player with the remote's channel controls: Previous and Next Channel, and the whole
/// lineup, in the transport bar; the info panel names the channel and what's on.
private struct LiveTransportPlayer: UIViewControllerRepresentable {
    let player: AVPlayer
    let lineup: [Channel]
    let current: Channel
    let tune: (Channel) -> Void
    let zap: (Int) -> Void

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        return controller
    }

    final class Coordinator { var shown: [String]? }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        if controller.player !== player { controller.player = player }
        // Every change of state comes through here; the menu is only made again for another channel or list.
        let showing = [current.id, lineup.first?.id ?? "", lineup.last?.id ?? "", String(lineup.count)]
        guard context.coordinator.shown != showing else { return }
        context.coordinator.shown = showing
        guard lineup.count > 1 else { controller.transportBarCustomMenuItems = []; return }
        let previous = UIAction(title: "Previous Channel", image: UIImage(systemName: "chevron.up")) { _ in zap(-1) }
        let next = UIAction(title: "Next Channel", image: UIImage(systemName: "chevron.down")) { _ in zap(1) }
        let channels = UIMenu(title: "Channels", image: UIImage(systemName: "list.bullet"), children: LiveLineup.nearby(lineup, to: current.id).map { channel in
            UIAction(title: channel.name, state: channel.id == current.id ? .on : .off) { _ in tune(channel) }
        })
        controller.transportBarCustomMenuItems = [previous, next, channels]
    }

    /// Title and programme for the info panel and the transport bar.
    static func metadata(for channel: Channel, epg: EPG) -> [AVMetadataItem] {
        let (now, next) = epg.nowAndNext(for: channel.epgID)
        var items = [item(.commonIdentifierTitle, now?.title ?? channel.name)]
        if now != nil { items.append(item(.iTunesMetadataTrackSubTitle, channel.name)) }
        let about = [now?.description, next.map { "Next: \($0.title) at \($0.start.formatted(date: .omitted, time: .shortened))" }]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n\n")
        if !about.isEmpty { items.append(item(.commonIdentifierDescription, about)) }
        return items
    }

    private static func item(_ identifier: AVMetadataIdentifier, _ value: String) -> AVMetadataItem {
        let item = AVMutableMetadataItem()
        item.identifier = identifier
        item.value = value as NSString
        item.extendedLanguageTag = "und"
        return item
    }
}
#endif
