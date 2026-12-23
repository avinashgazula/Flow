import SwiftUI
import FlowKit

/// Gathers sources from every provider in parallel and lists them in ranked order.
struct SourcePickerView: View {
    private struct SectionRun: Identifiable {
        let id: String
        let title: String
        let sources: [StreamSource]
    }

    private struct SourceFilterCache {
        var resolutions: [VideoResolution] = []
        var providers: [SourceQuickFilter.ProviderChip] = []
        var hasCachedChoice = false
        var hasChoices = false
    }

    let request: PlaybackRequest
    var continuation: ResumeRequest? = nil
    var start: AppModel.StartChoice? = nil
    var forDownload = false
    var waits = false
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var raw: [StreamSource] = []
    @State private var ranked: [StreamSource] = []
    @State private var sections: [SectionRun] = []
    @State private var filterCache = SourceFilterCache()
    @State private var pending: [String: String] = [:]
    @State private var failures: [String: String] = [:]
    @State private var finished = false
    /// Why a search that found nothing found nothing, for a film that isn't out at home yet.
    @State private var releaseStatus: HomeRelease.Status = .unknown
    @State private var reloadToken = 0
    @State private var autoPlayed = false
    /// Resume on a title's page looked for the source it last played from, and that one isn't offered any more.
    @State private var lastSourceIsGone = false
    /// The providers the search under way is asking.
    @State private var asking: [SourceProvider] = []
    /// Which chip is on. Only what the rows show changes: auto-play and the fallbacks still use the whole ranked list.
    @State private var quickFilter: SourceQuickFilter = .all

    private static let utcCalendar: Calendar = {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return utc
    }()

    #if os(tvOS)
    @State private var openedAt = ContinuousClock.now
    #endif
    /// A new search or a dismissed cover invalidates a pending start.
    @State private var delayedStart: Task<Void, Never>?
    @State private var searchID = UUID()

    private func setRaw(_ next: [StreamSource]) async {
        let ranking = model.sourceRanking
        let result: [StreamSource]
        if next.count >= 100 {
            result = await Task.detached(priority: .userInitiated) { ranking.rank(next) }.value
            guard !Task.isCancelled else { return }
        } else {
            result = ranking.rank(next)
        }
        raw = next
        ranked = ranking == model.sourceRanking ? result : model.rankSources(next)
        rebuildDisplayCache()
    }

    private func rebuildDisplayCache() {
        let list = ranked
        filterCache = SourceFilterCache(
            resolutions: SourceQuickFilter.resolutions(in: list),
            providers: SourceQuickFilter.providers(in: list),
            hasCachedChoice: SourceQuickFilter.hasCachedChoice(in: list),
            hasChoices: SourceQuickFilter.hasChoices(in: list)
        )
        let saved = forDownload ? nil : model.savedSource(for: request)
        let filtered = quickFilter.apply(to: list)
        let shown = filtered.isEmpty ? list : filtered

        let order = model.sourceSettings.categoryOrder
        let byCategory = Dictionary(grouping: shown, by: \.category)
        let groupedCategories = order.compactMap { cat in byCategory[cat].map { (cat, $0) } }
        // First, and whatever the chips say: it is here, and needs no connection.
        var runs = saved.map { [SectionRun(id: "downloads", title: "Downloaded", sources: [$0])] } ?? []
        var seenRunCounts: [String: Int] = [:]
        for (category, sources) in groupedCategories {
            if providerHeaders {
                for run in Self.byProvider(sources) {
                    let providerID = run.first?.providerID ?? ""
                    let baseKey = "\(category.rawValue)|\(providerID)"
                    let occurrence = (seenRunCounts[baseKey] ?? 0) + 1
                    seenRunCounts[baseKey] = occurrence
                    runs.append(SectionRun(
                        id: "\(baseKey)#\(occurrence)",
                        title: run.first?.providerName ?? category.displayName,
                        sources: run
                    ))
                }
            } else {
                runs.append(SectionRun(
                    id: category.rawValue,
                    title: category.displayName,
                    sources: sources
                ))
            }
        }
        sections = runs
    }

    /// The source auto-play would start: the one this title was last played from when it's still
    /// offered, else the first playable one in the providers' order. Its row carries the Play.
    private func preferred(in list: [StreamSource]) -> StreamSource? {
        onlyLastSource ? model.lastSource(for: request, in: list) : model.autoPickSource(for: request, in: list)
    }

    private var onlyLastSource: Bool { continuation?.action == .lastSource }

    private var shouldAutoPlay: Bool {
        guard !forDownload, !waits, !autoPlayed else { return false }
        if let continuation { return continuation.action != .sources && !lastSourceIsGone }
        return model.settings.sources.autoPlayFirstSource
    }

    var body: some View {
        ZStack {
            if let continuation, continuation.action != .sources, !lastSourceIsGone, !finished || autoPlayed {
                ResumeLoading(request: continuation)
            } else {
                sourceList
            }
        }
        .task(id: [reloadToken, model.sourceProviderRevision]) { await gather() }
        .onDisappear { delayedStart?.cancel() }
    }

    @ViewBuilder private var sourceList: some View {
        let list = ranked
        let lastPlayedID = model.lastSource(for: request, in: list)?.id
        let bestID = sections.first(where: { $0.id == "downloads" })?.sources.first?.id ?? lastPlayedID ?? list.first(where: \.isPlayable)?.id
        let hidden = SourceQuickFilter.hiddenCount(found: raw, shown: list)
        NavigationStack {
            VStack(spacing: 0) {
                header(hidden: hidden)
                if finished || !list.isEmpty { filterChips }
                ScrollView {
                    SourcePickerRows(
                        sections: sections,
                        listIsEmpty: list.isEmpty && sections.isEmpty,
                        finished: finished,
                        emptyTitle: emptyNotice(hidden: hidden)?.title ?? "No Sources",
                        emptyText: emptyNotice(hidden: hidden)?.text ?? (model.sourceProviders().isEmpty
                            ? (Distribution.app.offersAddons ? "Add a media server, WebDAV share, IPTV provider or stream add-on in Settings."
                               : "Add a media server, WebDAV share or IPTV provider in Settings.")
                            : "None of your sources have this title yet."),
                        failures: failures.sorted { $0.key < $1.key }.map { (id: $0.key, name: providerName($0.key), error: $0.value) },
                        appearance: model.sourceSettings.appearance,
                        providerHeaders: providerHeaders,
                        lastPlayedID: lastPlayedID,
                        bestID: bestID,
                        forDownload: forDownload,
                        isBuiltInEngine: model.settings.playback.playerEngine == .builtIn,
                        usesRemux: model.settings.playback.matroskaPlayback == .remux,
                        activePlaybackLocation: model.activePlayback?.source.location,
                        choose: choose,
                        sourceMenu: sourceMenu
                    )
                }
            }
            .background(Theme.Palette.bg)
            #if !os(macOS)
            .toolbar(.hidden, for: .navigationBar)
            #endif
            .onChange(of: model.sourceSettings) { _, _ in
                ranked = model.rankSources(raw)
                rebuildDisplayCache()
            }
            .onChange(of: quickFilter) { _, _ in rebuildDisplayCache() }
        }
        #if os(macOS)
        .frame(minWidth: 560, minHeight: 640)
        #endif
    }

    private struct SourcePickerRows<MenuContent: View>: View {
        let sections: [SectionRun]
        let listIsEmpty: Bool
        let finished: Bool
        let emptyTitle: String
        let emptyText: String
        let failures: [(id: String, name: String, error: String)]
        let appearance: SourceAppearance
        let providerHeaders: Bool
        let lastPlayedID: String?
        let bestID: String?
        let forDownload: Bool
        let isBuiltInEngine: Bool
        let usesRemux: Bool
        let activePlaybackLocation: StreamLocation?
        let choose: (StreamSource) -> Void
        @ViewBuilder let sourceMenu: (StreamSource) -> MenuContent
        #if os(tvOS)
        @FocusState private var focusedID: String?
        private var firstActionableID: String? { sections.lazy.flatMap(\.sources).first(where: \.isActionable)?.id }
        @State private var prefetchController = SourcePrefetchController()
        #endif

        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                if listIsEmpty && !finished {
                    VStack(spacing: 0) {
                        ForEach(0..<3, id: \.self) { _ in SourceRowPlaceholder() }
                    }
                    .shimmering()
                    .transition(.opacity)
                    .accessibilityHidden(true)
                } else if listIsEmpty {
                    VStack(alignment: .leading, spacing: Theme.Space.xs) {
                        Text(emptyTitle)
                            .font(Theme.Typeface.title)
                            .foregroundStyle(Theme.Palette.fg)
                        Text(emptyText)
                            .font(Theme.Typeface.reading)
                            .foregroundStyle(Theme.Palette.fg)
                    }
                    .padding(.horizontal, Theme.Space.gutter)
                    .padding(.vertical, Theme.Space.xl)
                    .transition(.opacity)
                }
                ForEach(sections) { run in
                    sectionView(run)
                }
                if !failures.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(failures, id: \.id) { failure in
                                Text("\(failure.name): \(failure.error)")
                            }
                        }
                        .font(Theme.Typeface.caption)
                        .foregroundStyle(Theme.Palette.muted)
                        .padding(.horizontal, Theme.Space.gutter)
                        .padding(.vertical, Theme.Space.m)
                    }
                }
            }
            .padding(.bottom, Theme.Space.xxl)
            #if os(tvOS)
            // New providers can change the ranking while a viewer browses.
            .task(id: firstActionableID != nil) {
                guard !Task.isCancelled, focusedID == nil else { return }
                focusedID = firstActionableID
            }
            .onDisappear {
                prefetchController.cancel(keeping: activePlaybackLocation)
            }
            #endif
        }

        private func sectionView(_ run: SectionRun) -> some View {
            VStack(alignment: .leading, spacing: 0) {
                SectionLabel(run.title)
                    .padding(.horizontal, Theme.Space.gutter)
                    .padding(.top, Theme.Space.l)
                    .padding(.bottom, Theme.Space.xxs)
                LazyVStack(spacing: 0) {
                    ForEach(run.sources, id: \.id) { source in
                        Button { choose(source) } label: {
                            SourceRow(source: source, appearance: appearance, providerShownAbove: providerHeaders,
                                      lastPlayed: source.id == lastPlayedID, isBest: source.id == bestID)
                        }
                        #if os(tvOS)
                        .buttonStyle(RuledCellStyle { now in
                            guard now else { return }
                            let eligible = !forDownload && !isBuiltInEngine && usesRemux
                            prefetchController.schedule(source: eligible ? source : nil, keeping: activePlaybackLocation)
                        })
                        .focused($focusedID, equals: source.id)
                        #else
                        .buttonStyle(RuledCellStyle())
                        #endif
                        .disabled(!source.isActionable)
                        .accessibilityIdentifier("source-\(source.id)")
                        .contextMenu { sourceMenu(source) }
                    }
                }
            }
        }
    }

    /// The wording for an empty list other than plain "No Sources"; the same words as the website.
    private func emptyNotice(hidden: Int) -> (title: String, text: String)? {
        if hidden > 0 {
            return ("No Sources Shown", "\(hidden) source\(hidden == 1 ? " was" : "s were") found, and your filters hide \(hidden == 1 ? "it" : "them"). Loosen the filters or the result cap in Settings.")
        }
        if !failures.isEmpty {
            return ("Couldn’t Load Sources", "Some sources didn’t respond. Choose Search Again to retry.")
        }
        switch releaseStatus {
        case .inCinemas(let since, let digitalOn):
            let text = "In cinemas since \(Self.releaseDay(since)). It has no digital release yet, so your sources don't have it."
            return ("In Cinemas", digitalOn.map { text + " Digital release on \(Self.releaseDay($0))." } ?? text)
        case .upcoming(let on):
            return ("Not Out Yet", on.map { "Comes to cinemas on \(Self.releaseDay($0))." } ?? "Release date not announced.")
        case .available, .unknown:
            return nil
        }
    }

    /// "October 16", with the year when it isn't this one. TMDb's days carry no time zone, so they're read as written (UTC).
    private static func releaseDay(_ date: Date) -> String {
        var style = Date.FormatStyle(timeZone: utcCalendar.timeZone).month(.wide).day()
        if utcCalendar.component(.year, from: date) != Calendar.current.component(.year, from: Date()) { style = style.year() }
        return date.formatted(style)
    }

    /// Where a film is in its release, asked only when the search came back empty: one cached request, and a failed
    /// one leaves the ordinary wording.
    private func lookUpReleaseStatus() async -> HomeRelease.Status {
        guard request.episode == nil, request.item.type == .movie, let id = request.item.ids.tmdb, let catalog = model.catalog,
              !model.sourceProviders().isEmpty else { return .unknown }
        let releases = await catalog.releaseDates(movieID: id)
        return HomeRelease.status(releases: releases, region: catalog.tmdb.region, now: Date())
    }

    /// The sheet's controls: Search Again and Close, round tinted buttons at the header's trailing edge. tvOS leaves out
    /// Close: the remote's Back button dismisses every sheet.
    private var controls: some View {
        HStack(spacing: Theme.Space.xs) {
            Button { reloadToken += 1 } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(GlassButtonStyle(circle: true, compact: true))
                .disabled(!finished)
                .accessibilityLabel("Search Again")
            #if !os(tvOS)
            Button { dismiss() } label: { Image(systemName: "xmark") }
                .buttonStyle(GlassButtonStyle(circle: true, compact: true))
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel("Close")
            #endif
        }
    }

    /// Resolution and provider chips, when the list has more than one of either: capsules in one horizontal scroll, the
    /// current one solid ink.
    @ViewBuilder
    private var filterChips: some View {
        if filterCache.hasChoices {
            let resolutions = filterCache.resolutions
            let providers = filterCache.providers
            VStack(spacing: 0) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Theme.Space.xs) {
                        chip("All", filter: .all)
                        if filterCache.hasCachedChoice { chip("Cached", filter: .cached) }
                        if resolutions.count > 1 { ForEach(resolutions) { chip($0.label, filter: .resolution($0)) } }
                        if providers.count > 1 { ForEach(providers) { chip($0.name, filter: .provider($0.id)) } }
                    }
                    .padding(.horizontal, Theme.Space.gutter)
                    .padding(.vertical, Theme.Space.s)
                    .padding(.vertical, Platform.isTV ? 12 : 0)
                }
                .scrollClipDisabled()
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Filter Sources")
            }
        }
    }

    private func chip(_ title: String, filter: SourceQuickFilter) -> some View {
        let selected = quickFilter == filter
        return Button { withAnimation(reduceMotion ? nil : Theme.Motion.state) { quickFilter = filter } } label: { Text(title).lineLimit(1) }
            .buttonStyle(FilterChipStyle(current: selected))
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// The title (and episode), what the search is doing while it does it, and the controls.
    private func header(hidden: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: Theme.Space.m) {
                VStack(alignment: .leading, spacing: 4) {
                    // One line where the name fits, a size down where that keeps it on one ("Dune: Part Two" beside the
                    // buttons on iPhone), and two lines only for a long one.
                    ViewThatFits(in: .horizontal) {
                        headTitle(Platform.isPhone ? 26 : 30).lineLimit(1)
                        headTitle(Platform.isPhone ? 22 : 26).lineLimit(1)
                        headTitle(Platform.isPhone ? 26 : 30).lineLimit(2).minimumScaleFactor(0.7)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                    if let ep = request.episode {
                        Text("\(ep.shortCode) · \(ep.title)")
                            .font(Theme.Typeface.body)
                            .foregroundStyle(Theme.Palette.muted)
                            .lineLimit(1)
                    }
                    status(hidden: hidden)
                }
                Spacer(minLength: 0)
                controls
            }
            .padding(.horizontal, Theme.Space.gutter)
            .padding(.top, Theme.Space.m)
            .padding(.bottom, Theme.Space.s)
        }
    }

    private func headTitle(_ size: CGFloat) -> some View {
        Text(request.item.title)
            .font(Theme.Typeface.titleFace(size, .title))
            .foregroundStyle(Theme.Palette.fg)
    }

    /// "Searching AIOStreams…" while providers answer, then nothing unless settings keep some of the list back. Choosing a
    /// file to keep says so, since the rows are the same as for playing.
    @ViewBuilder
    private func status(hidden: Int) -> some View {
        let searching = pending.values.sorted()
        if !finished, !searching.isEmpty {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text("Searching \(ListFormatter.localizedString(byJoining: searching))…").lineLimit(1)
            }
            .font(Theme.Typeface.body)
            .foregroundStyle(Theme.Palette.muted)
        } else {
            let words = [finished ? nil : "Finding sources…", finished && forDownload ? "Choose one to download" : nil,
                         finished && hidden > 0 ? "\(hidden) hidden by your settings" : nil].compactMap { $0 }.joined(separator: " · ")
            if !words.isEmpty {
                Text(words)
                    .font(Theme.Typeface.body.monospacedDigit())
                    .foregroundStyle(Theme.Palette.muted)
            }
        }
    }

    /// Long-press / right-click: the same pick as a tap, and the release's file name, which rows keep out of sight.
    @ViewBuilder
    private func sourceMenu(_ source: StreamSource) -> some View {
        Button { choose(source) } label: {
            Label(forDownload ? "Download" : "Play", systemImage: forDownload ? "arrow.down.to.line" : "play.fill")
        }
        .disabled(!source.isActionable)
        #if !os(tvOS)
        if let filename = source.filename {
            Button { Platform.copyToPasteboard(filename) } label: { Label("Copy File Name", systemImage: "doc.on.doc") }
        }
        #endif
    }

    /// With rows titled by provider (the default), the provider heads its group instead.
    private var providerHeaders: Bool { model.sourceSettings.appearance.titleDisplay == .provider }

    /// Consecutive runs of one provider's sources, in ranked order.
    static func byProvider(_ sources: [StreamSource]) -> [[StreamSource]] {
        var groups: [[StreamSource]] = []
        for source in sources {
            if groups.last?.first?.providerID == source.providerID { groups[groups.count - 1].append(source) } else { groups.append([source]) }
        }
        return groups
    }

    private func providerName(_ id: String) -> String {
        model.sourceProviders().first { $0.providerID == id }?.providerName ?? id
    }

    private func gather() async {
        delayedStart?.cancel()
        autoPlayed = false
        let id = UUID()
        searchID = id
        var checking: Task<Void, Never>?
        let providerRevision = model.sourceProviderRevision
        let providers = model.sourceProviders()
        // A title opened from a library asks that library first, and the rest only if it has nothing (Settings → Sources).
        let library = model.settings.sources.playFromLibraryOnly
            ? request.libraryProviderID.flatMap { id in providers.first { $0.providerID == id } } : nil
        // Search Again always starts clean.
        if reloadToken > 0 {
            model.prefetchTasks.removeValue(forKey: request.id)?.cancel()
        }
        let complete = reloadToken == 0 ? model.prefetchedSources.recentCompleteSources(for: request) : nil
        var prefetched = reloadToken == 0 ? complete ?? model.prefetchedSources.sources(for: request) : nil
        if let library, let own = prefetched?.filter({ $0.providerID == library.providerID }), !own.isEmpty { prefetched = own }
        await setRaw(prefetched ?? [])
        guard !Task.isCancelled else { return }
        pending = [:]
        failures = [:]
        releaseStatus = .unknown
        finished = false
        quickFilter = .all
        if complete != nil, continuation == nil || preferred(in: ranked) != nil {
            finished = true
            maybeAutoPlay(final: true)
            return
        }
        // The very file this title was last played from, found moments ago: start it. The search that found the rest of the
        // list may have been cut short by one provider that didn't answer, which says nothing about this file.
        if shouldAutoPlay, let first = preferred(in: ranked), model.rememberedSource(for: request)?.isSameFile(as: first) == true {
            maybeAutoPlay(final: true)
            return
        }
        // Played on this device before: the search starts as always, and the file starts as soon as its link is seen to work.
        if shouldAutoPlay, reloadToken == 0, library == nil {
            model.startPrefetch(request)
            // The link gets a moment to itself. After that whichever is ready first plays: a link that has gone bad can take
            // eight seconds to say so, with a good source already found.
            var answer: StreamSource??
            let check = Task { answer = .some(await model.playedFile(for: request)) }
            checking = check
            let deadline = ContinuousClock.now + .milliseconds(1500)
            while answer == nil, ContinuousClock.now < deadline {
                do { try await Task.sleep(for: .milliseconds(30)) } catch { check.cancel(); return }
            }
            if let file = answer ?? nil {
                await startPlayed(file, providers: providers, prefetched: prefetched)
                return
            }
            if answer == nil {
                checking = Task {
                    await withTaskCancellationHandler { await check.value } onCancel: { check.cancel() }
                    guard !Task.isCancelled, searchID == id, providerRevision == model.sourceProviderRevision else { return }
                    if let file = answer ?? nil { await startPlayed(file, providers: providers, prefetched: raw.isEmpty ? nil : raw) }
                }
            }
        }
        defer { checking?.cancel() }
        var fresh: [StreamSource]
        if let library {
            fresh = await collect([library], live: true)
            if fresh.isEmpty, !Task.isCancelled, providerRevision == model.sourceProviderRevision {
                fresh = await collect(providers.filter { $0.providerID != library.providerID }, live: true)
            }
        } else {
            fresh = await collect(providers, live: true)
        }
        guard !Task.isCancelled, providerRevision == model.sourceProviderRevision else { return }
        // Keep the prefetched list if the refresh came back empty only because providers failed.
        if prefetched != nil, !fresh.isEmpty || failures.isEmpty, raw != fresh {
            await setRaw(fresh)
            guard !Task.isCancelled else { return }
        }
        // A library-only lookup might never ask the other providers.
        if library == nil, failures.isEmpty {
            if fresh.isEmpty { model.prefetchedSources.remove(for: request) }
            else { model.prefetchedSources.store(fresh, for: request, complete: true) }
        }
        if raw.isEmpty, failures.isEmpty { releaseStatus = await lookUpReleaseStatus() }
        guard !Task.isCancelled else { return }
        // Nothing else to play: the file played before is the last hope, so its link gets the time it needs to answer.
        if shouldAutoPlay, let checking, preferred(in: ranked) == nil {
            await withTaskCancellationHandler { await checking.value } onCancel: { checking.cancel() }
            guard !Task.isCancelled, shouldAutoPlay else { return }
        }
        finished = true
        maybeAutoPlay(final: true)
        if onlyLastSource, !autoPlayed { lastSourceIsGone = true }
    }

    /// Starts the file this title was last played from, with the rest of the search still to come.
    private func startPlayed(_ file: StreamSource, providers: [SourceProvider], prefetched: [StreamSource]?) async {
        guard !Task.isCancelled, shouldAutoPlay else { return }
        asking = providers
        if pending.isEmpty { for provider in providers { pending[provider.providerID] = provider.providerName } }
        await setRaw(prefetched ?? [file])
        guard !Task.isCancelled, shouldAutoPlay else { return }
        choose(file)
    }

    /// Everything the providers found; with `live`, rows appear as each provider answers.
    private func collect(_ providers: [SourceProvider], live: Bool) async -> [StreamSource] {
        var found: [StreamSource] = []
        asking = providers
        for await update in model.sourceUpdates(for: request, providers: providers, fresh: reloadToken > 0) {
            guard !Task.isCancelled else { return found }
            switch update {
            case .loading(let id, let name):
                failures[id] = nil
                pending[id] = name
            case .loaded(let id, let sources):
                pending[id] = nil
                found += sources
                if live {
                    let updatedProviders = Set(sources.map(\.providerID)).union([id])
                    let next = raw.filter { !updatedProviders.contains($0.providerID) } + sources
                    if next != raw { await setRaw(next) }
                    guard !Task.isCancelled else { return found }
                }
                if shouldAutoPlay {
                    maybeAutoPlay(final: canAutoPlayEarly(providers: model.sourceProviders(), pendingIDs: Set(pending.keys)))
                }
                // Its own provider has answered without it, so nobody else will bring it: the list needn't wait for them.
                if onlyLastSource, !autoPlayed, id == model.rememberedSource(for: request)?.providerID { lastSourceIsGone = true }
            case .failed(let id, _, let error):
                pending[id] = nil
                failures[id] = error.localizedDescription
                if shouldAutoPlay {
                    maybeAutoPlay(final: canAutoPlayEarly(providers: model.sourceProviders(), pendingIDs: Set(pending.keys)))
                }
            case .finished: break
            }
        }
        return found
    }

    /// True when no provider still looking could change which source would be started.
    private func canAutoPlayEarly(providers: [SourceProvider], pendingIDs: Set<String>) -> Bool {
        guard !pendingIDs.isEmpty else { return true }
        guard let candidate = preferred(in: ranked) else { return false }
        let waiting = providers.filter { pendingIDs.contains($0.providerID) }
            .map { SourceRanker.PendingProvider(category: $0.category, id: $0.providerID, name: $0.providerName) }
        return SourceRanker.isSettled(candidate, remembered: model.rememberedSource(for: request), pending: waiting, settings: model.sourceSettings)
    }

    /// With "auto-play first source" on, start once no pending provider can outrank the chosen source.
    private func maybeAutoPlay(final: Bool = false) {
        guard final, shouldAutoPlay, !Task.isCancelled,
              let first = preferred(in: ranked) else { return }
        autoPlayed = true
        choose(first)
    }

    private func choose(_ source: StreamSource) {
        // A late answer can arrive while the old cover is being dismissed.
        if let continuation {
            guard model.resumeRequest?.id == continuation.id,
                  request.item.key == continuation.entry.key else { return }
        }
        // A pick made while the search was still running must not be followed by an auto-play when it ends.
        autoPlayed = true
        if forDownload {
            if let error = DownloadManager.shared.start(source: source, request: request, location: model.settings.downloads.location) {
                model.showToast(error)
            } else {
                model.showToast(DownloadManager.shared.begunMessage(for: request))
                dismiss()
            }
        } else {
            // The rest of the list, in order, is where the player turns if this one won't start.
            let fallbacks = ranked.filter { $0.isPlayable && $0.id != source.id }
            let choice: AppModel.StartChoice? = continuation.map {
                $0.action == .beginning || $0.entry.isNextUp ? .beginning : .resume
            } ?? start
            // Started before everyone had answered: the player hears the rest, in case this one won't play.
            let rest = !finished && !pending.isEmpty && reloadToken == 0 ? model.sourceUpdates(for: request, providers: asking) : nil
            let begin = {
                model.startPlayback(source, request: request, alternatives: fallbacks, start: choice,
                                    selectedProgress: continuation?.entry.progress, stillSearching: rest)
            }
            #if os(tvOS)
            // A cover sent away while it is still arriving leaves the remote stuck on the page beneath, where the player can't
            // take it. A found source waits the moment that takes; one the viewer picks has waited already.
            let arrival = openedAt + .milliseconds(700)
            guard ContinuousClock.now >= arrival else {
                let id = searchID
                let revision = model.sourceProviderRevision
                delayedStart = Task {
                    do { try await Task.sleep(until: arrival, clock: .continuous) } catch { return }
                    guard !Task.isCancelled, searchID == id, revision == model.sourceProviderRevision else { return }
                    if let continuation, model.resumeRequest?.id != continuation.id { return }
                    if continuation == nil, model.sourcePickerRequest?.id != request.id { return }
                    begin()
                }
                return
            }
            #endif
            begin()
        }
    }
}

/// One source as a row: its resolution, what the release is, and one muted line of facts. A press on it plays it. Only
/// exceptions are flagged, in words. The row sits inside a `RuledCellStyle` button, which lights the whole row in the
/// action colour while it is hovered, focused or pressed.
struct SourceRow: View {
    let source: StreamSource
    let appearance: SourceAppearance
    /// The provider's name heads the group, so the row leads with what tells its sources apart.
    var providerShownAbove = false
    var lastPlayed = false
    /// The source Play would start; only VoiceOver says so, the order already does.
    var isBest = false

    @Environment(\.cellLit) private var lit
    @Environment(\.dynamicTypeSize) private var typeSize

    private var summary: SourceSummary { SourceSummary(source: source, appearance: appearance, providerShownElsewhere: providerShownAbove) }
    /// At accessibility text sizes the badge would squeeze the title, so the resolution joins the title's words instead.
    private var columnShown: Bool { !typeSize.isAccessibilitySize }
    private var vertical: CGFloat { appearance.compact ? 9 * Theme.scale : Theme.Space.m }

    // The row fills while lit, so its text turns to the one ink that reads on it: neither red nor muted does.
    private var primary: Color { lit ? Theme.Palette.onHighlight : Theme.Palette.fg }
    private var secondary: Color { lit ? Theme.Palette.onHighlight : Theme.Palette.muted }
    private var warning: Color { lit ? Theme.Palette.onHighlight : Theme.Palette.warn }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
            if columnShown {
                Text(Reel.resolutionLabel(source.traits.resolution) ?? "–")
                    .font(Theme.Typeface.rowTitle.monospacedDigit())
                    .foregroundStyle(primary)
                    .lineLimit(1)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .frame(width: Platform.isTV ? 116 : 64, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: 4) {
                sourceTitle
                if appearance.showRawText {
                    let lines = summary.rawLines
                    if !lines.isEmpty {
                        Text(lines.joined(separator: "\n"))
                            .font(Theme.Typeface.facts)
                            .foregroundStyle(secondary)
                            .lineLimit(appearance.compact ? 3 : 8)
                            .multilineTextAlignment(.leading)
                    }
                } else if let factsLine {
                    Text(factsLine)
                        .font(Theme.Typeface.facts.monospacedDigit())
                        .foregroundStyle(secondary)
                        .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                }
                notes
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.Space.gutter)
        .padding(.vertical, vertical)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .opacity(source.isActionable ? 1 : 0.55)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((lastPlayed ? "Last played, " : "") + (isBest ? "Best match, " : "") + summary.accessibilityLabel)
    }

    private var sourceTitle: some View {
        Text(title)
            .font(Theme.Typeface.rowTitle)
            .foregroundStyle(primary)
            .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
            .truncationMode(.middle)
    }

    /// Everything else worth choosing by, on one line: that it was the last one played, the size, the formats, then languages
    /// and group, which are the first to be cut off.
    private var factsLine: String? {
        var parts: [String] = []
        if lastPlayed { parts.append("Last played") }
        if let size = summary.size, !typeSize.isAccessibilitySize { parts.append(size) }
        if let formatLine { parts.append(formatLine) }
        if let detail = summary.detail { parts.append(detail) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The release's own name is the title; the resolution has the column, unless the column is hidden.
    private var title: String {
        let text = summary.title ?? source.filename ?? source.providerName
        guard !columnShown, let resolution = Reel.resolutionLabel(source.traits.resolution) else { return text }
        let withSize = typeSize.isAccessibilitySize ? [summary.size].compactMap { $0 } : []
        return ([resolution, text] + withSize).joined(separator: " · ")
    }

    /// "DV · TRUEHD 7.1": what is different about this one, in capitals. Badges off (Settings → Source Appearance)
    /// leaves it out.
    private var formatLine: String? {
        guard appearance.badgePack != .none else { return nil }
        let parts = Reel.edgeFormat(hdr: source.traits.hdr, audioCodec: source.traits.audioCodec, audioChannels: source.traits.audioChannels)
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Only the exceptions, in plain words: not cached, needs debrid, no decoder for the video.
    @ViewBuilder
    private var notes: some View {
        let notCached = source.traits.isCached == false && source.category == .addons
        let needsDebrid: Bool = { if !source.isPlayable, case .torrent = source.location { return true }; return false }()
        let decoderNote = Reel.versionNote(for: source.traits, decodesAV1: Platform.decodesAV1, convertsLosslessAudio: false)
        if notCached || needsDebrid || decoderNote != nil {
            VStack(alignment: .leading, spacing: 2) {
                if notCached { Text("Not cached").font(Theme.Typeface.caption).foregroundStyle(warning) }
                if needsDebrid { Text("Needs a debrid-enabled add-on").font(Theme.Typeface.caption).foregroundStyle(warning) }
                if let decoderNote { Text(decoderNote.text).font(Theme.Typeface.caption).foregroundStyle(decoderNote.isWarning ? warning : secondary) }
            }
        }
    }

}

// MARK: - Pieces shared by the rows

private extension StreamSource {
    /// Opens outside Flow (a link): nothing to stream, but the row still does something when picked.
    var isExternal: Bool {
        if case .external = location { return true }
        return false
    }

    var isActionable: Bool { isPlayable || isExternal }
    var resolutionLabel: String? { traits.resolution == .unknown ? nil : traits.resolution.label }
    var qualityLabel: String? { Distribution.app.releaseLabel(traits) }
    var sizeLabel: String? { traits.sizeBytes.map { StreamParser.formatBytes($0) } }
}

/// The words a source is shown with, worked out from the user's Source Appearance settings.
private struct SourceSummary {
    let source: StreamSource
    let appearance: SourceAppearance
    /// The provider's name is already on screen (a group heading, the card's subtitle).
    let providerShownElsewhere: Bool

    private var traits: StreamTraits { source.traits }
    /// The resolution has its own block, so a provider-led row's title is the release type ("WEB-DL").
    private var qualityLeads: Bool { appearance.titleDisplay == .provider && providerShownElsewhere }

    var size: String? { appearance.showSize ? source.sizeLabel : nil }

    var title: String? {
        switch appearance.titleDisplay {
        case .provider where providerShownElsewhere:
            return source.qualityLabel ?? (size == nil ? (source.filename ?? source.providerName) : nil)
        case .provider: return source.providerName
        case .filename: return source.filename ?? source.providerName
        case .addonName: return source.title.components(separatedBy: "\n").first ?? source.providerName
        }
    }

    /// Languages first; the release type too when the title isn't it already.
    var detail: String? {
        let languages = traits.languages.isEmpty ? nil : traits.languages.joined(separator: " · ")
        let parts = [qualityLeads ? nil : source.qualityLabel, languages, traits.releaseGroup].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The add-on's own text minus the first line (usually its name).
    var rawLines: [String] {
        var lines = (source.detail ?? source.title).components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if lines.first == title { lines.removeFirst() }
        return lines
    }

    /// "1080p WEB-DL, 3.98 GB, English, Dolby Vision"
    var accessibilityLabel: String {
        var parts: [String] = []
        let release = [source.resolutionLabel, source.qualityLabel].compactMap { $0 }.joined(separator: " ")
        if !release.isEmpty { parts.append(release) }
        if !providerShownElsewhere { parts.append(source.providerName) }
        if let size = source.sizeLabel { parts.append(size) }
        if !traits.languages.isEmpty { parts.append(traits.languages.joined(separator: " and ")) }
        parts += (traits.hdr + [traits.audioCodec].compactMap { $0 }).compactMap { PremiumBadge.spoken($0) }
        if traits.isCached == true && source.category == .addons { parts.append("Cached") }
        if !source.isPlayable, case .torrent = source.location { parts.append("Needs a debrid-enabled add-on") }
        if parts.isEmpty {
            // Nothing in the release was recognised: speak the add-on's own words ("240p, AVI · Xvid and MP2") before a
            // file name, which reads as noise. Its emoji markers are dropped, being pictures rather than words.
            let words = rawLines.prefix(2).map { line in
                String(String.UnicodeScalarView(line.unicodeScalars.filter { $0.value < 0x2000 })).trimmingCharacters(in: .whitespaces)
            }.filter { !$0.isEmpty }
            parts.append(words.isEmpty ? (title ?? source.providerName) : words.joined(separator: ", "))
        }
        return parts.joined(separator: ", ")
    }
}

/// The badges worth a colour: Dolby Vision and HDR, and the object-based or lossless audio formats.
private enum PremiumBadge {
    static let hdr: [String: String] = ["DV": "Dolby Vision", "HDR10+": "HDR10 Plus", "HDR10": "HDR10", "HDR": "HDR", "HLG": "HLG"]
    static let audio: [String: String] = ["Atmos": "Atmos", "TrueHD Atmos": "TrueHD Atmos", "TrueHD": "TrueHD", "DTS-HD MA": "DTS-HD Master Audio", "DTS:X": "DTS X"]

    /// How a badge reads on screen: "DV" is spelled out, the rest are already familiar.
    static func display(_ badge: String) -> String { badge == "DV" ? "Dolby Vision" : badge }
    static func isPremium(_ badge: String) -> Bool { spoken(badge) != nil }
    static func spoken(_ badge: String) -> String? { hdr[badge] ?? audio[badge] }
}

/// A row-shaped stand-in while the first providers answer.
private struct SourceRowPlaceholder: View {
    var body: some View {
        HStack(alignment: .top, spacing: Theme.Space.m) {
            VStack(alignment: .leading, spacing: 8 * Theme.scale) {
                HStack(spacing: Theme.Space.xs) {
                    Capsule().fill(Theme.Palette.tint2).frame(width: 46 * Theme.scale, height: 20 * Theme.scale)
                    Capsule().fill(Theme.Palette.tint2).frame(width: 130 * Theme.scale, height: 16 * Theme.scale)
                }
                Capsule().fill(Theme.Palette.tint2).frame(width: 90 * Theme.scale, height: 10 * Theme.scale)
                Capsule().fill(Theme.Palette.tint1).frame(width: 110 * Theme.scale, height: 10 * Theme.scale)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.Space.gutter)
        .padding(.vertical, Theme.Space.m)
    }
}

#if os(tvOS)
@MainActor
private final class SourcePrefetchController {
    private var task: Task<Void, Never>?

    func schedule(source: StreamSource?, keeping activePlaybackLocation: StreamLocation?) {
        task?.cancel()
        guard let source else {
            PlaybackSession.cancelFocusedSource(keeping: activePlaybackLocation)
            return
        }
        PlaybackSession.cancelFocusedSource(keeping: source.location)
        task = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(120)) }
            catch { return }
            PlaybackSession.prepareFocusedSource(source)
        }
    }

    func cancel(keeping activePlaybackLocation: StreamLocation?) {
        task?.cancel()
        task = nil
        PlaybackSession.cancelFocusedSource(keeping: activePlaybackLocation)
    }
}
#endif
