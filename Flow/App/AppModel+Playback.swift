import SwiftUI
import FlowKit
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

extension AppModel {
    // MARK: Providers

    /// Every enabled source provider, in no particular order (the ranker orders results).
    func sourceProviders() -> [SourceProvider] {
        var providers: [SourceProvider] = mediaServers.map { $0 as SourceProvider }
        providers += settings.webDAV.filter(\.enabled).map { WebDAVClient(config: $0, http: http) as SourceProvider }
        for config in settings.liveTV.providers where config.enabled && config.useForVOD {
            if let cached = vodProviderCache[config.id] {
                providers.append(cached)
            } else {
                let provider = IPTVVODProvider(config: config, http: http)
                vodProviderCache[config.id] = provider
                providers.append(provider)
            }
        }
        #if !APP_STORE
        providers += settings.sources.addons.filter(\.enabled).map { AddonClient(config: $0, http: http, timeout: settings.sources.timeoutSeconds) as SourceProvider }
        #endif
        return providers
    }

    /// Settings → Sources as this build applies them: the App Store build leaves out the add-on category, its sort rules
    /// and filters, without deleting them from what is saved and synced.
    var sourceSettings: SourceSettings { Distribution.app.sourceSettings(settings.sources) }

    /// Providers grouped for Settings → Sources, keyed by category.
    func providerEntries(for category: SourceCategory) -> [(id: String, name: String)] {
        let all: [(String, String)]
        switch category {
        case .mediaServers: all = settings.mediaServers.servers.map { ($0.id, $0.name) }
        case .webDAV: all = settings.webDAV.map { ($0.id, $0.name) }
        case .iptv: all = settings.liveTV.providers.map { ($0.id, $0.name) }
        case .addons: all = Distribution.app.offersAddons ? settings.sources.addons.map { ($0.id, $0.name) } : []
        }
        let order = settings.sources.providerOrder[category.rawValue] ?? []
        return all.sorted { (order.firstIndex(of: $0.0) ?? Int.max) < (order.firstIndex(of: $1.0) ?? Int.max) }.map { (id: $0.0, name: $0.1) }
    }

    func subtitleProviders() -> [SubtitleProvider] {
        let enabled = Set(settings.subtitles.enabledProviders)
        var providers: [SubtitleProvider] = []
        if enabled.contains("opensubtitles"), let key = credentials.openSubtitlesAPIKey?.nonEmpty {
            providers.append(OpenSubtitlesProvider(apiKey: key, username: credentials.openSubtitlesUsername, password: credentials.openSubtitlesPassword, http: http))
        }
        if enabled.contains("subdl"), let key = credentials.subdlAPIKey?.nonEmpty { providers.append(SubDLProvider(apiKey: key, http: http)) }
        if enabled.contains("subsource"), let key = credentials.subSourceAPIKey?.nonEmpty { providers.append(SubSourceProvider(apiKey: key, http: http)) }
        if enabled.contains("wyzie"), let key = credentials.wyzieAPIKey?.nonEmpty { providers.append(WyzieProvider(apiKey: key, http: http)) }
        return providers
    }

    func skipProviders() -> [SkipSegmentProvider] {
        var providers: [SkipSegmentProvider] = []
        // IntroDB can be read without a key, so it's asked whenever a skip button or automatic skip is on. A key is sent when there is one.
        let playback = settings.playback
        if [playback.skipIntro, playback.skipRecap, playback.skipCredits].contains(where: { $0 != .off }) {
            providers.append(KeyedSegmentsClient.introDB(baseURL: settings.account.introDBBaseURL, apiKey: credentials.introDBAPIKey?.nonEmpty ?? ""))
        }
        if let key = credentials.publicMetaDBAPIKey?.nonEmpty { providers.append(KeyedSegmentsClient.publicMetaDB(baseURL: settings.account.publicMetaDBBaseURL, apiKey: key)) }
        return providers
    }

    var episodeProvider: EpisodeProvider? {
        guard let catalog else { return nil }
        return EpisodeProvider(source: settings.metadata.episodeSource, tmdb: catalog.tmdb, tvdb: tvdbKey.map { TVDBClient(apiKey: $0, http: http) }, trakt: trakt)
    }

    /// The resolution cap in force: Resolution on Cellular on metered connections, Preferred Resolution otherwise.
    var resolutionCap: VideoResolution {
        NetworkConditions.isExpensive ? settings.playback.cellularResolutionCap : settings.playback.preferredResolutionCap
    }

    // MARK: Starting playback

    /// Opens the source picker for a movie or episode. Shows resolve to their Next Up episode.
    func play(_ item: MediaItem, episode: Episode? = nil, library: String? = nil, start: StartChoice? = nil) async {
        // On this device already: nothing to look up, so it plays with no connection too.
        if item.type == .movie || episode != nil, playSaved(item, episode?.ref, start: start) { return }
        async let resolved = playbackRequest(for: item, episode: episode, library: library)
        // The App Store build doesn't search for a film that isn't out at home yet: its page says where it is instead.
        if library == nil, let notice = await notOutAtHome(item) {
            guard !Task.isCancelled else { return }
            let onItsPage: Bool = { if case .detail(let shown, _, _) = paths[selectedTab]?.last { return shown.key == item.key }; return false }()
            if !onItsPage { navigate(to: .detail(item)) }
            showToast(notice)
            return
        }
        let request = await resolved
        guard !Task.isCancelled else { return }
        guard let request else {
            showToast("No episodes available yet.")
            return
        }
        if playSaved(item, request.episodeRef, start: start) { return }
        sourcePickerStart = start
        sourcePickerRequest = request
    }

    /// Plays the downloaded copy of a film or episode. False when there is none.
    func playSaved(_ item: MediaItem, _ episode: EpisodeRef?, start: StartChoice?, progress: PlaybackProgress? = nil) -> Bool {
        guard Platform.supportsDownloads, let saved = DownloadManager.shared.saved(item, episode) else { return false }
        startPlayback(DownloadManager.shared.localSource(for: saved), request: saved.request, start: start, selectedProgress: progress)
        return true
    }

    /// The source list for something that would otherwise play its downloaded copy.
    func showSources(for item: MediaItem, episode: Episode?, library: String? = nil, start: StartChoice? = nil) async {
        guard let request = await playbackRequest(for: item, episode: episode, library: library) else { return }
        sourcePickerWaits = true
        sourcePickerStart = start
        sourcePickerRequest = request
    }

    /// The downloaded copy as a source, for the source list and the next episode.
    func savedSource(for request: PlaybackRequest) -> StreamSource? {
        guard Platform.supportsDownloads else { return nil }
        return DownloadManager.shared.saved(request.item, request.episodeRef).map(DownloadManager.shared.localSource)
    }

    /// Why Play won't search for `item` in this build, or nil when it will: only the App Store build holds back, and
    /// only for a film still in cinemas or not out yet. A failed lookup searches as usual.
    func notOutAtHome(_ item: MediaItem) async -> String? {
        guard item.type == .movie, let id = item.ids.tmdb, let catalog else { return nil }
        guard !Distribution.app.searchesSources(for: .inCinemas(since: Date(), digitalOn: nil)) else { return nil }
        let status = HomeRelease.status(releases: await catalog.releaseDates(movieID: id), region: catalog.tmdb.region, now: Date())
        guard !Distribution.app.searchesSources(for: status) else { return nil }
        switch status {
        case .inCinemas(_, let digitalOn):
            return "\(item.title) is in cinemas. " + (digitalOn.map { "It comes out at home on \(Self.releaseDay($0))." } ?? "It isn't out at home yet.")
        case .upcoming(let on):
            return "\(item.title) isn't out yet." + (on.map { " It comes to cinemas on \(Self.releaseDay($0))." } ?? "")
        case .available, .unknown:
            return nil
        }
    }

    /// "October 16", with the year when it isn't this one. TMDb's days carry no time zone, so they're read as written (UTC).
    static func releaseDay(_ date: Date) -> String {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        var style = Date.FormatStyle(timeZone: utc.timeZone).month(.wide).day()
        if utc.component(.year, from: date) != Calendar.current.component(.year, from: Date()) { style = style.year() }
        return date.formatted(style)
    }

    /// The request Play would open the picker with, nil for a show with nothing aired to play.
    /// `library` limits the picker to that provider (Play From This Library Only).
    func playbackRequest(for item: MediaItem, episode: Episode?, library: String? = nil, continuing ref: EpisodeRef? = nil) async -> PlaybackRequest? {
        var resolved = item
        let tmdbID = item.ids.tmdb
        let needsDetails = (resolved.originalLanguage == nil || (item.type == .movie && resolved.runtimeMinutes == nil)) && tmdbID != nil && catalog != nil
        async let detailTask: MediaDetail? = needsDetails ? (try? await catalog?.details(item.type, id: tmdbID!)) : nil
        async let targetTask: Episode? = (item.type == .show && episode == nil) ? await nextEpisodeToPlay(for: item, continuing: ref) : episode
        if let detail = await detailTask {
            resolved.originalLanguage = resolved.originalLanguage ?? detail.item.originalLanguage
            resolved.ids = resolved.ids.merged(with: detail.item.ids)
            // The source list works out a file's speed from it.
            resolved.runtimeMinutes = resolved.runtimeMinutes ?? detail.item.runtimeMinutes
        }
        // A failed details lookup must not prevent add-ons from receiving the external ID.
        if (resolved.ids.imdb == nil || (item.type == .show && resolved.ids.tvdb == nil)), let tmdbID,
           let ids = try? await catalog?.externalIDs(item.type, id: tmdbID) {
            resolved.ids = resolved.ids.merged(with: ids)
        }
        let target = await targetTask
        guard item.type == .movie || target != nil else { return nil }
        return PlaybackRequest(item: resolved, episode: target, libraryProviderID: library)
    }

    // MARK: Prefetch

    func sourceUpdates(for request: PlaybackRequest, providers: [SourceProvider], fresh: Bool = false) -> AsyncStream<SourceUpdate> {
        sourceResolver.updates(for: request, providers: providers, timeout: settings.sources.timeoutSeconds,
                               distribution: .app, fresh: fresh)
    }

    /// A recent picker result can be used immediately. For an old link, re-resolve
    /// the selected file only, never the nearest quality or a different cut.
    func resolveSwitch(_ source: StreamSource, for request: PlaybackRequest) async throws -> StreamSource {
        try Task.checkCancellation()
        guard PlayedFiles.canKeep(source) else { return source }
        return try await sourceResolver.resolveSwitch(source, for: request, providers: sourceProviders(),
                                                      timeout: settings.sources.timeoutSeconds, distribution: .app)
    }

    /// The same file with a link that works, for a download whose own has run out.
    func newLink(for download: DownloadItem) async -> StreamSource? {
        guard let source = download.source else { return nil }
        return try? await sourceResolver.resolveSwitch(source, for: download.request, providers: sourceProviders(),
                                                       timeout: settings.sources.timeoutSeconds, distribution: .app, listingLifetime: .zero)
    }

    /// With Prefetch on Detail View on, starts collecting sources for what Play would open (the film, or the show's
    /// next episode) when a detail page opens, so the picker starts with results. Returns once the search is under way.
    func prefetchSources(for item: MediaItem) async {
        guard settings.metadata.prefetchOnDetail, !sourceProviders().isEmpty else { return }
        let revision = sourceProviderRevision
        async let availability = notOutAtHome(item)
        guard let request = await playbackRequest(for: item, episode: nil), await availability == nil,
              !Task.isCancelled, activePlayback == nil,
              revision == sourceProviderRevision, settings.metadata.prefetchOnDetail,
              prefetchedSources.sources(for: request) == nil else { return }
        startPrefetch(request)
    }

    /// The file Play would start, or that heads the source list, is opened from the title's page: with Auto-Play on there is no
    /// list to look through meanwhile, and without it a quick press in the list comes before the file there was found. Over mobile
    /// data only Auto-Play is worth it, as the list opens the same file itself. Ends early when the page is left.
    func openAhead(for item: MediaItem) async {
        guard settings.sources.autoPlayFirstSource || !NetworkConditions.isExpensive, settings.metadata.prefetchOnDetail,
              resumeEntry(for: item) == nil,
              let request = await playbackRequest(for: item, episode: nil) else { return }
        await prefetchTasks[request.id]?.value
        guard !Task.isCancelled, activePlayback == nil, sourcePickerRequest == nil, resumeRequest == nil, let found = prefetchedSources.sources(for: request),
              let first = autoPickSource(for: request, in: rankSources(found, for: request.item)), SourceQuickFilter.isInstant(first) else { return }
        openAhead(first)
    }

    /// Finds and opens a file before Play is pressed, for the player to go on with. Finding it is most of the wait with a server
    /// made of links. Over mobile data that is as far as it goes, and with Low Data Mode it isn't done.
    /// A file that would have to be fetched by a debrid service first is left alone: opening it is asking for that.
    @discardableResult
    func openAhead(_ source: StreamSource, resumeAt: Double? = nil, indexOnly: Bool = false, pieces: Int = 2) -> Task<Void, Never>? {
        guard settings.playback.playerEngine != .builtIn, settings.playback.matroskaPlayback == .remux, source.isPlayable,
              source.traits.isCached != false, !NetworkConditions.isConstrained, !ScreenshotTour.isRequested else { return nil }
        return PlaybackSession.prepareFocusedSource(source, resumeAt: resumeAt, indexOnly: indexOnly || NetworkConditions.isExpensive, pieces: pieces)
    }

    func startPrefetch(_ request: PlaybackRequest) {
        guard prefetchTasks[request.id] == nil else { return }
        let revision = sourceProviderRevision
        let providers = sourceProviders()
        guard !providers.isEmpty else { return }
        // Nobody is waiting for this search yet, so each server answers it after whatever the viewer asks for, one at a time.
        let updates = RequestPriority.background { sourceUpdates(for: request, providers: providers) }
        let task = Task { [weak self] in
            var found: [StreamSource] = []
            var failures = Set<String>()
            for await update in updates {
                guard let self, !Task.isCancelled, self.sourceProviderRevision == revision else { return }
                self.sourceHealth.note(update, timed: false)
                switch update {
                case .loaded(let id, let sources):
                    failures.remove(id)
                    found += sources
                    // Surface fast provider results right away instead of waiting for the slowest addon.
                    if !found.isEmpty { self.prefetchedSources.store(found, for: request, complete: false) }
                case .failed(let id, _, _):
                    failures.insert(id)
                default: break
                }
            }
            guard let self, !Task.isCancelled, self.sourceProviderRevision == revision else { return }
            // An empty result isn't worth showing as "ready"; the picker searches itself.
            if !found.isEmpty { self.prefetchedSources.store(found, for: request, complete: failures.isEmpty) }
            self.prefetchTasks[request.id] = nil
        }
        prefetchTasks[request.id] = task
    }

    /// Let a pending lookup finish when Select moves focus into the player.
    /// Media bytes are warmed for the file Select would start: the one the viewer played before, or for an episode they
    /// haven't begun, the one that would be picked for them. On Apple TV that is the card in focus and then the ones after it;
    /// elsewhere the first few in Up Next, and the title whose page is open.
    func prepareResume(_ places: [(item: MediaItem, episode: EpisodeRef?, position: Double?)]) async {
        // Long enough for the remote to be passing over a card, or for Home to have drawn.
        do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
        PlaybackStartup.note("getting ready to resume")
        // Over mobile data only the likeliest is worth it.
        for (index, place) in places.prefix(NetworkConditions.isExpensive ? 1 : PlaybackSession.Ahead.resume.limit).enumerated() {
            guard !Task.isCancelled else { return }
            // Only warming up: what the viewer does press goes to the server first.
            await RequestPriority.background {
                await warmResume(for: place.item, episode: place.episode, position: place.position, pieces: index == 0 ? 2 : 1)
            }
        }
    }

    private func warmResume(for item: MediaItem, episode: EpisodeRef?, position: Double?, pieces: Int) async {
        // Mobile data is worth the few kilobytes that finding the file and reading its index take, not the film itself.
        let metered = NetworkConditions.isExpensive
        guard Platform.isTV ? !metered : !NetworkConditions.isConstrained, !ScreenshotTour.isRequested,
              activePlayback == nil, resumeRequest == nil, sourcePickerRequest == nil,
              settings.metadata.prefetchOnDetail, settings.sources.rememberLastSource,
              let key = item.key else { return }
        let last = settings.sources.lastSources[key.description]
        let revision = sourceProviderRevision
        guard let request = await playbackRequest(for: item, episode: nil, continuing: episode),
              !Task.isCancelled, revision == sourceProviderRevision else { return }
        var exact = last.flatMap { last in prefetchedSources.sources(for: request)?.first(where: last.isSameFile) }
        PlaybackStartup.note("resume: request known")
        if exact == nil, let file = keptFile(for: request) {
            // Opened while its link is being checked: with a server made of links each of the two takes a second or more. If the
            // link turns out to have run out, what was opened is never asked for.
            PlaybackSession.prepareFocusedSource(file, for: .resume, resumeAt: position, indexOnly: metered, pieces: pieces)
            exact = await playedFile(for: request)
        }
        PlaybackStartup.note("resume: \(exact == nil ? "searching" : "file known")")
        guard !Task.isCancelled else { return }
        if exact == nil {
            startPrefetch(request)
            // Its own provider's answer is all this needs: the others can take as long as they like.
            var found: [StreamSource] = []
            for await update in sourceUpdates(for: request, providers: sourceProviders()) {
                guard !Task.isCancelled, revision == sourceProviderRevision else { return }
                guard case .loaded(_, let sources) = update else { continue }
                found += sources
                if let last, let same = sources.first(where: last.isSameFile) { exact = same; break }
            }
            // The next episode has no file of its own yet, and it is most of what Continue Watching holds.
            if exact == nil { exact = autoPickSource(for: request, in: rankSources(found, for: request.item)) }
        }
        guard !Task.isCancelled, revision == sourceProviderRevision, let exact,
              activePlayback == nil, resumeRequest == nil, sourcePickerRequest == nil,
              settings.metadata.prefetchOnDetail, settings.sources.rememberLastSource else { return }
        readyResumes.removeAll { $0.key == key && $0.episode == episode }
        readyResumes = readyResumes.suffix(PlaybackSession.Ahead.resume.limit) + [ReadyResume(key: key, episode: episode, request: request, source: exact, revision: revision,
                                  remembered: rememberedSource(for: request))]
        PlaybackStartup.note("resume: file ready to open")
        await PlaybackSession.prepareFocusedSource(exact, for: .resume, resumeAt: position, indexOnly: metered, pieces: pieces)?.value
        PlaybackStartup.note("resume: opened ahead")
    }

    /// The details, picture and logo of a title about to be opened, asked for as the finger lands on its card.
    func readyTitle(_ item: MediaItem) {
        Task {
            guard let catalog, item.ids.tmdb != nil else { return }
            async let details = titleDetail(for: item)
            if let logo = await catalog.logo(for: item), let url = TMDBImage.url(logo, size: .logo) {
                await ImagePipeline.shared.prefetch([url], maxPixel: Platform.isTV ? 1200 : 800, computeLogoTone: true)
            }
            _ = try? await details
        }
    }

    func clearPrefetchedSources() {
        sourceProviderRevision += 1
        for task in prefetchTasks.values { task.cancel() }
        prefetchTasks.removeAll()
        sourceResolver.reset()
        readyResumes = []
        prefetchedSources = SourcePrefetchCache()
        sourceHealth = SourceHealth()
    }

    func shufflePlay(_ show: MediaItem) async {
        guard let episode = await shuffleEpisode(for: show) else { showToast("Nothing to shuffle yet."); return }
        await play(show, episode: episode)
    }

    /// Resume point if one exists, otherwise Next Up, otherwise S01E01.
    func nextEpisodeToPlay(for show: MediaItem, continuing selected: EpisodeRef? = nil) async -> Episode? {
        guard let key = show.key else { return nil }
        var ref = selected ?? continueWatching.first(where: { $0.key == key })?.episode
        if ref == nil, let detail = try? await titleDetail(for: show) {
            let aired = Self.airedEpisodes(detail)
            let rewatch = await local.rewatch(for: key)
            let state = rewatch.map { ShowWatchState(key: key, watched: $0.watched) } ?? showStates[key] ?? ShowWatchState(key: key)
            ref = state.nextUp(aired: aired) ?? aired.first
        }
        guard let ref else { return nil }
        let season = await seasonEpisodes(of: show, season: ref.season)
        return season.first { $0.number == ref.episode } ?? Episode(showTMDB: key.tmdbID, season: ref.season, number: ref.episode, title: "Episode \(ref.episode)")
    }

    /// What Resume on a title's own page carries on with, when it has a source to go back to. Nil shows the source list.
    func resumeEntry(for item: MediaItem) -> ContinueWatchingBuilder.Entry? {
        guard let key = item.key, settings.sources.rememberLastSource, settings.sources.lastSources[key.description] != nil else { return nil }
        if let entry = continueWatching.first(where: { $0.key == key }) { return entry.progress == nil ? nil : entry }
        // A film taken off Continue Watching still has its place.
        guard item.type == .movie, let place = progress(for: item) else { return nil }
        return .init(key: key, episode: nil, progress: place, updatedAt: place.updatedAt, isNextUp: false)
    }

    /// Resume on a title's page. The source it last played from starts at once, as it does from Home; when that one is
    /// gone the list opens, unless the best source is meant to play by itself.
    func resume(_ item: MediaItem, library: String? = nil) async {
        guard let entry = resumeEntry(for: item) else { return await play(item, library: library, start: .resume) }
        offerResume(item, entry: entry, action: settings.sources.autoPlayFirstSource ? .resume : .lastSource, library: library)
    }

    /// A selection stays tied to the exact episode and progress displayed on the card.
    func offerResume(_ item: MediaItem, entry: ContinueWatchingBuilder.Entry, action: ResumeRequest.Action = .options, fromCard: Bool = false,
                     library: String? = nil) {
        let startsAtOnce = ResumeRequest(item: item, entry: entry, action: action).startsAtOnce
        #if os(tvOS)
        playedCard = fromCard ? entry.key : nil
        #endif
        if startsAtOnce,
           playSaved(item, entry.episode, start: action == .beginning || entry.isNextUp ? .beginning : .resume, progress: entry.progress) { return }
        // Already found while the remote rested on the card: the player opens straight away. The "Finding a Source" screen used to
        // open and close within a tenth of a second here, and tvOS never moved the remote out of Home after that: the player
        // didn't answer it, and Back left Marquee.
        if startsAtOnce, let ready = readyResumes.last(where: { $0.key == entry.key && $0.episode == entry.episode }),
           ready.revision == sourceProviderRevision, stillWanted(ready), action != .lastSource || ready.remembered?.match(in: [ready.source]) != nil, Date().timeIntervalSince(ready.date) < 5 * 60,
           rankSources([ready.source], for: ready.request.item).contains(where: \.isPlayable) {
            let others = rankSources(prefetchedSources.sources(for: ready.request) ?? [], for: ready.request.item).filter { $0.isPlayable && $0.id != ready.source.id }
            startPlayback(ready.source, request: ready.request, alternatives: others,
                          start: action == .beginning || entry.isNextUp ? .beginning : .resume, selectedProgress: entry.progress,
                          stillSearching: sourceUpdates(for: ready.request, providers: sourceProviders()))
            return
        }
        resumeRequest = ResumeRequest(item: item, entry: entry, action: action, library: library)
    }

    /// Capture preferences on the main actor before sorting a large batch on a worker.
    struct SourceRanking: Sendable, Equatable {
        let settings: SourceSettings
        let cap: VideoResolution
        let av1: Bool
        let lossless: Bool
        let hdr: Bool
        let language: String?

        nonisolated func rank(_ sources: [StreamSource]) -> [StreamSource] {
            SourceRanker.rank(sources, settings: settings, resolutionCap: cap, decodesAV1: av1,
                              decodesLosslessAudio: lossless, prefersHDR: hdr, preferredAudioLanguage: language)
        }
    }

    /// `item` is the title the sources are for: "original" as an audio language means its own.
    func sourceRanking(for item: MediaItem?) -> SourceRanking {
        SourceRanking(settings: sourceSettings, cap: resolutionCap, av1: Platform.decodesAV1,
                      lossless: MatroskaRemuxer.audioDecoders != nil, hdr: settings.playback.preferHDR,
                      language: TrackSelection.wantedLanguage(settings.playback.preferredAudioLanguage, original: item?.originalLanguage))
    }

    func rankSources(_ sources: [StreamSource], for item: MediaItem?) -> [StreamSource] {
        sourceRanking(for: item).rank(sources)
    }

    /// The source to start without showing the list: the one this title was last played from when it's still offered,
    /// else the first playable one (`SourceRanker.autoPick`), or the best there is with Auto-Play on Highest Quality.
    func autoPickSource(for request: PlaybackRequest, in ranked: [StreamSource]) -> StreamSource? {
        if sourceSettings.autoPlay == .highestQuality, lastSource(for: request, in: ranked) == nil {
            let ranking = sourceRanking(for: request.item)
            return SourceRanker.highestQuality(ranked, prefersHDR: ranking.hdr, decodesAV1: ranking.av1, decodesLosslessAudio: ranking.lossless,
                                               preferredAudioLanguage: ranking.language)
        }
        return SourceRanker.autoPick(ranked, remembered: rememberedSource(for: request))
    }

    /// Whether what was found is still what the viewer would go back to: another source may have been chosen since, here or
    /// on another device.
    private func stillWanted(_ ready: ReadyResume) -> Bool {
        let now = rememberedSource(for: ready.request)
        return now == ready.remembered || now?.isSameFile(as: ready.source) == true
    }

    /// What this title was last played from, when Remember Last Source is on.
    func rememberedSource(for request: PlaybackRequest) -> LastSource? {
        settings.sources.rememberLastSource ? request.item.key.flatMap { settings.sources.lastSources[$0.description] } : nil
    }

    /// Where a new viewing starts when the viewer has already said: from their place, or from the beginning. Either way
    /// the player doesn't ask again.
    enum StartChoice {
        case resume
        case beginning
    }

    /// Starts the player with a chosen source (or hands it to an external player). With `start` the viewer has already
    /// answered "resume or start again?", so the player plays without asking.
    func startPlayback(_ source: StreamSource, request: PlaybackRequest, alternatives: [StreamSource] = [], start: StartChoice? = nil, selectedProgress: PlaybackProgress? = nil,
                       stillSearching: AsyncStream<SourceUpdate>? = nil) {
        #if DEBUG
        // -FlowBrokenSource YES: every stream is a file that isn't there, which is how the tests reach the error screen.
        // With no alternatives either, or the player would quietly move on to one that works.
        var source = source
        var alternatives = alternatives
        if UserDefaults.standard.bool(forKey: "FlowBrokenSource") {
            source.location = .url(URL(fileURLWithPath: "/nonexistent/missing.mkv"), headers: [:])
            alternatives = []
        }
        #endif
        ScreenshotTour.log("startPlayback \(source.id) url=\(source.location.playableURL.map(StreamAuth.redacted) ?? "nil")")
        sourcePickerRequest = nil
        resumeRequest = nil
        if case .external(let url) = source.location {
            openExternally(url)
            return
        }
        guard let url = source.location.playableURL else {
            showToast(Distribution.app.offersAddons ? "This source needs a debrid-enabled add-on to play." : "This source can't be played.")
            return
        }
        let saved = selectedProgress ?? progress(for: request.item, episode: request.episodeRef)
        let runtime = Double((request.episode?.runtimeMinutes ?? request.item.runtimeMinutes) ?? 0) * 60
        // The server's own resume point is ignored when progress comes only from the tracking service.
        let serverResume = settings.mediaServers.trackOnlyWithTracker ? nil : ResumeDecision.serverPosition(source.serverResumeSeconds)
        let offer = ResumeOffer(progress: start == .beginning ? nil : saved,
                                runtimeMinutes: request.episode?.runtimeMinutes ?? request.item.runtimeMinutes)
        // Someone who pressed "Resume from 35:44" goes to 35:44, even if the server remembers an older place.
        let promised = start == .resume ? offer.position : nil
        let place = ResumeDecision.saved(saved, runtimeSeconds: runtime)
        var resume = promised ?? serverResume ?? place?.position
        if let r = resume, !r.isFinite || r < ResumeOffer.minimumPosition { resume = nil }
        if start == .beginning { resume = nil }
        // Another app can't read a file inside this one, so what is saved here plays here.
        if !url.isFileURL, Platform.externalPlayers.contains(settings.playback.externalPlayer),
           // It can't be told a share of a length nobody knows.
           let launch = settings.playback.externalPlayer.launchURL(for: url, position: serverResume != nil || saved?.positionSeconds != nil || offer.position != nil ? resume : nil, filename: source.filename) {
            openExternally(launch)
            // An external player can't say how far you got, so this is the only word the service hears from it.
            if settings.account.scrobble { Task { try? await tracker.scrobble(.start, request: request, percent: 0) } }
            return
        }
        // A new title (from Siri, a link, or Handoff) replaces one already playing: save its place and let it go.
        activePlayback?.stop()
        LiveTVStore.shared.stopLoading()
        activePlayback = PlaybackSession(model: self, request: request, source: source, resumeAt: resume, alternatives: alternatives,
                                         asksToResume: start == nil)
        activePlayback?.openingOffer = offer
        if let stillSearching { activePlayback?.addSources(from: stillSearching) }
        if resume != nil, promised != nil || serverResume == nil {
            if let listed = place?.estimatedOver {
                activePlayback?.resumeEstimatedOver = listed
            } else {
                activePlayback?.previousDuration = saved?.durationSeconds
            }
        }
        ScreenshotTour.log("activePlayback set: \(activePlayback != nil)")
    }

    func openExternally(_ url: URL) {
        #if os(iOS) || os(tvOS)
        UIApplication.shared.open(url)
        #elseif os(macOS)
        NSWorkspace.shared.open(url)
        #endif
    }

    /// The episode after `request`, if the show has one aired.
    func nextRequest(after request: PlaybackRequest) async -> PlaybackRequest? {
        guard let episode = request.episode else { return nil }
        let currentSeason = await seasonEpisodes(of: request.item, season: episode.season)
        // With no connection there is no list to look in, but the next one may be saved here.
        if currentSeason.isEmpty, Platform.supportsDownloads, let saved = DownloadManager.shared.saved(after: episode.ref, of: request.item) { return saved.request }
        if let next = currentSeason.first(where: { $0.number == episode.number + 1 }), (next.airDate ?? .distantFuture) <= Date() {
            return PlaybackRequest(item: request.item, episode: next)
        }
        let nextSeason = await seasonEpisodes(of: request.item, season: episode.season + 1)
        if let first = nextSeason.first(where: { $0.number == 1 }), (first.airDate ?? .distantFuture) <= Date() {
            return PlaybackRequest(item: request.item, episode: first)
        }
        return nil
    }

    /// Finds a source for the next episode that matches the current one (same binge group or provider/quality).
    /// The source this title was last played from, as it appears in `list` now; nil with nothing to go on.
    func lastSource(for request: PlaybackRequest, in list: [StreamSource]) -> StreamSource? {
        rememberedSource(for: request)?.match(in: list)
    }

    /// Remembers the source a title started playing from (for a show, the release its episodes come
    /// from). A downloaded file isn't a choice of stream, so it leaves the memory alone.
    func rememberSource(_ source: StreamSource, for request: PlaybackRequest) {
        guard settings.sources.rememberLastSource, source.providerID != "downloads", let key = request.item.key?.description else { return }
        playedFiles.store(source, for: request)
        savePlayedFiles()
        var all = settings.sources.lastSources
        all[key] = LastSource(source)
        settings.sources.lastSources = LastSource.pruned(all)
    }

    /// The very file this device would carry on with, before its link has been checked.
    private func keptFile(for request: PlaybackRequest) -> StreamSource? {
        guard let file = playedFiles.source(for: request, remembered: rememberedSource(for: request)),
              sourceProviders().contains(where: { $0.providerID == file.providerID }),
              // The resolution limit and filters may have changed since it was played.
              rankSources([file], for: request.item).contains(where: \.isPlayable) else { return nil }
        return file
    }

    /// The very file this device would carry on with, once its link has been checked; nil means look for it as usual.
    func playedFile(for request: PlaybackRequest) async -> StreamSource? {
        guard let file = keptFile(for: request) else { return nil }
        let revision = sourceProviderRevision
        do { try await sourceResolver.check(file) } catch { return nil }
        guard !Task.isCancelled, revision == sourceProviderRevision,
              playedFiles.source(for: request, remembered: rememberedSource(for: request)) == file else { return nil }
        return file
    }

    private func savePlayedFiles() {
        let files = playedFiles
        Self.persistence.async { JSONFileStore.caches("FlowPlayedFiles").save(files, "files") }
    }

    func forgetPlayedFiles() {
        playedFiles = PlayedFiles()
        clearPrefetchedSources()
        Self.persistence.async { JSONFileStore.caches("FlowPlayedFiles").removeAll() }
    }

    /// Finds the next episode's file while this one plays, when a slow server has minutes to answer instead of seconds.
    func prepareNextEpisode(_ next: PlaybackRequest, like source: StreamSource) async {
        guard settings.sources.rememberLastSource, source.providerID != "downloads", !NetworkConditions.isExpensive, savedSource(for: next) == nil,
              playedFiles.source(for: next, remembered: LastSource(source)) == nil else { return }
        let revision = sourceProviderRevision
        // The shared search already retries cold providers. Starting another loop
        // here would retry refused credentials and multiply a timeout by three.
        guard !Task.isCancelled, let found = await lookUpMatch(for: next, like: source),
              !Task.isCancelled, revision == sourceProviderRevision else { return }
        playedFiles.store(found, for: next, isUpcoming: true)
        savePlayedFiles()
    }

    func matchingSource(for request: PlaybackRequest, like previous: StreamSource) async -> StreamSource? {
        if let saved = savedSource(for: request) { return saved }
        let revision = sourceProviderRevision
        if let ready = await playedFile(for: request) { return ready }
        guard !Task.isCancelled, revision == sourceProviderRevision else { return nil }
        return await lookUpMatch(for: request, like: previous)
    }

    private func lookUpMatch(for request: PlaybackRequest, like previous: StreamSource) async -> StreamSource? {
        let providers = sourceProviders().filter { $0.providerID == previous.providerID }
        let revision = sourceProviderRevision
        var found: [StreamSource] = []
        for await update in sourceUpdates(for: request, providers: providers.isEmpty ? sourceProviders() : providers) {
            guard !Task.isCancelled, revision == sourceProviderRevision else { return nil }
            if case .loaded(_, let sources) = update { found += sources }
        }
        guard !Task.isCancelled, revision == sourceProviderRevision else { return nil }
        let ranked = SourceRanker.rank(found, settings: sourceSettings, resolutionCap: resolutionCap, decodesAV1: Platform.decodesAV1,
                                       decodesLosslessAudio: MatroskaRemuxer.audioDecoders != nil, prefersHDR: settings.playback.preferHDR,
                                       preferredAudioLanguage: TrackSelection.wantedLanguage(settings.playback.preferredAudioLanguage,
                                                                                             original: request.item.originalLanguage)).filter(\.isPlayable)
        if let group = previous.bingeGroup, let match = ranked.first(where: { $0.bingeGroup == group }) { return match }
        return ranked.first { $0.providerID == previous.providerID && $0.traits.resolution == previous.traits.resolution } ?? ranked.first
    }

    /// With Download Automatically on, saves the first source within the download limits.
    /// Returns false when nothing fits so the caller opens the source list instead.
    func downloadAutomatically(_ request: PlaybackRequest) async -> Bool {
        showToast("Finding a source to download…")
        let found = await SourceAggregator.collect(sourceProviders(), request: request, timeout: settings.sources.timeoutSeconds, distribution: .app)
        // The download resolution limit decides here, not the playback one: playing still offers every source.
        let ranked = SourceRanker.rank(found, settings: sourceSettings, resolutionCap: .uhd4k, decodesAV1: Platform.decodesAV1, decodesLosslessAudio: MatroskaRemuxer.audioDecoders != nil).filter(\.isPlayable)
        guard let source = DownloadPicker.pick(from: ranked, isMovie: request.episode == nil, settings: settings.downloads),
              DownloadManager.shared.start(source: source, request: request, location: settings.downloads.location) == nil else {
            toast = nil
            return false
        }
        showToast(DownloadManager.shared.begunMessage(for: request))
        return true
    }

    /// Smart Downloads: runs once an episode has been watched to the end. It acts only for episodes with a saved download
    /// (whether the viewing played the file or a stream), so shows that aren't being downloaded are left alone, and the
    /// chain continues because each downloaded next episode qualifies in turn. The player is on screen, so it only toasts.
    /// Delete Watched Episodes removes that download; Download Next Episode saves the next aired one, unless it's
    /// already downloaded or on its way.
    func downloadedEpisodeFinished(_ request: PlaybackRequest) async {
        let downloads = settings.downloads
        guard Platform.supportsDownloads, downloads.deleteWatchedDownloads || downloads.downloadNextEpisode,
              request.episode != nil, let watched = DownloadManager.shared.finished(for: request) else { return }
        var summary: [String] = []
        if downloads.deleteWatchedDownloads {
            DownloadManager.shared.remove(watched)
            summary.append("Downloaded episode removed")
        }
        if downloads.downloadNextEpisode, let next = await nextRequest(after: request) {
            // Already saved or on its way is left alone; a failed attempt is replaced, not duplicated.
            let existing = DownloadManager.shared.items.filter { $0.request.id == next.id }
            if !existing.contains(where: { $0.state != .failed }) {
                existing.forEach(DownloadManager.shared.remove)
                let code = next.episode?.shortCode ?? next.displayTitle
                summary.append(await downloadAutomatically(next) ? "Downloading \(code)" : "No source fits to download \(code)")
            }
        }
        if !summary.isEmpty { showToast(summary.joined(separator: " · ")) }
    }

    /// Called by the player when a viewing ends. While it plays, `keepPlace` has it.
    func recordPlayback(request: PlaybackRequest, position: Double, duration: Double, finished: Bool) async {
        guard let key = request.item.key, duration > 0 else { return }
        switch PlayerProgress.saveOutcome(position: position, duration: duration, finished: finished, watchedThresholdPercent: settings.playback.watchedThresholdPercent) {
        case .watched:
            await setWatched(request.item, episodes: request.episodeRef.map { [$0] }, watched: true)
            if let ref = request.episodeRef { await local.advanceRewatch(key, episode: ref) }
            progress.removeAll { $0.key == key && $0.episode == request.episodeRef }
        case .progress(let percent):
            let entry = PlaybackProgress(key: key, episode: request.episodeRef, percent: percent, positionSeconds: position, durationSeconds: duration)
            await local.recordProgress(entry, item: request.item)
            progress.removeAll { $0.key == key }
            progress.insert(entry, at: 0)
        case .ignore:
            break
        }
        await rebuildContinueWatching()
        contentVersion += 1
        await publishSnapshot()
        forgetPlace(of: request)
    }
}
