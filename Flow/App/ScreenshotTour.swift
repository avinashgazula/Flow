import SwiftUI
import FlowKit

/// Drives the app through its main screens for automated screenshots (`-FlowTour YES`).
/// Each step writes "index:name" to `FLOW_TOUR_FILE`, so CI knows when to capture.
@MainActor
enum ScreenshotTour {
    static var isRequested: Bool { UserDefaults.standard.bool(forKey: "FlowTour") }

    struct Step {
        let name: String
        let action: (AppModel) async -> Void
    }

    /// The pages are of whatever the library that is signed in holds: a film and a show from its server.
    static func titles(_ model: AppModel) async -> (film: MediaItem, show: MediaItem)? {
        for server in model.mediaServers {
            var all: [MediaServerItem] = []
            do { all = try await server.catalogue() } catch { log("the server's list of titles: \(error)") }
            func first(_ type: MediaType) async -> MediaItem? {
                guard let entry = all.first(where: { $0.type == type && $0.ids.tmdb != nil }) else { return nil }
                let item = MediaItem(type: type, ids: entry.ids, title: entry.title)
                guard let key = item.key else { return item }
                return await model.hydrate([key]).first ?? item
            }
            if let film = await first(.movie), let show = await first(.show) { return (film, show) }
        }
        return nil
    }

    private static func files(_ item: MediaItem, _ m: AppModel, episode: Episode? = nil) async -> [StreamSource] {
        let found = await SourceAggregator.collect(m.sourceProviders(), request: PlaybackRequest(item: item, episode: episode), timeout: 20, distribution: .app)
        return m.rankSources(found, for: item).filter(\.isPlayable)
    }

    static func steps(film: MediaItem, show: MediaItem, hasKey: Bool) -> [Step] {
        if !hasKey { return noKeySteps(film: film, show: show) }
        var steps: [Step] = [
            Step(name: "welcome") { m in m.previewOnboarding = true },
        ] + signInSteps + [
            Step(name: "home") { m in m.welcomeTour = nil; m.previewOnboarding = false; m.selectedTab = .home; m.paths[.home] = [] },
            // The same page in light (Apple TV follows the system and ignores the setting); the next step puts it back.
            Step(name: "home-light") { m in m.settings.general.appearance = .light },
            // The other themes on Home, light then dark (Apple TV follows the system, so there both are its own), ending on
            // Black Leather, the default.
            Step(name: "home-black-leather-light") { m in m.settings.general.themeChoice = .blackLeather },
            Step(name: "home-white-leather-light") { m in m.settings.general.themeChoice = .whiteLeather },
            Step(name: "home-black-marble-light") { m in m.settings.general.themeChoice = .blackMarble },
            Step(name: "home-white-marble-light") { m in m.settings.general.themeChoice = .whiteMarble },
            Step(name: "home-sherbet-light") { m in m.settings.general.themeChoice = .sherbet },
            Step(name: "home-lavender-light") { m in m.settings.general.themeChoice = .lavender },
            Step(name: "home-peach-light") { m in m.settings.general.themeChoice = .peach },
            Step(name: "home-drive-in-light") { m in m.settings.general.themeChoice = .driveIn },
            Step(name: "home-pistachio-light") { m in m.settings.general.themeChoice = .pistachio },
            Step(name: "home-pistachio") { m in m.settings.general.appearance = .system },
            Step(name: "home-drive-in") { m in m.settings.general.themeChoice = .driveIn },
            Step(name: "home-peach") { m in m.settings.general.themeChoice = .peach },
            Step(name: "home-lavender") { m in m.settings.general.themeChoice = .lavender },
            Step(name: "home-sherbet") { m in m.settings.general.themeChoice = .sherbet },
            Step(name: "home-white-leather") { m in m.settings.general.themeChoice = .whiteLeather },
            Step(name: "home-black-marble") { m in m.settings.general.themeChoice = .blackMarble },
            Step(name: "home-white-marble") { m in m.settings.general.themeChoice = .whiteMarble },
            Step(name: "home-matinee") { m in m.settings.general.themeChoice = .matinee },
            Step(name: "home-matinee-light") { m in m.settings.general.appearance = .light },
            Step(name: "home-black-leather") { m in m.settings.general.appearance = .system; m.settings.general.themeChoice = .blackLeather },
            Step(name: "detail-movie") { m in m.paths[.home] = [.detail(film)] },
            // The title page in light too: its ruled cells, ratings and list actions are all colour-dependent.
            Step(name: "detail-movie-light") { m in m.settings.general.appearance = .light },
            Step(name: "detail-show") { m in m.settings.general.appearance = .system; m.paths[.home] = [.detail(show)] },
            // The episodes: a row of equal cards under the season picker, opened at the episode to watch next.
            Step(name: "detail-show-episodes") { m in m.pageScrollTarget = "detail-episodes" },
            // With spoilers hidden the unwatched episodes have no still to show: each is the show's art, dimmed, with its number.
            Step(name: "detail-show-no-stills") { m in m.settings.general.showEpisodeSpoilers = false },
            Step(name: "sources") { m in m.settings.general.showEpisodeSpoilers = true; await m.play(film) },
            // What a Continue Watching item opens: resume, start again or another source, for a film and an episode.
            Step(name: "resume") { m in
                m.sourcePickerRequest = nil
                try? await Task.sleep(nanoseconds: 800_000_000)
                if let entry = m.continueWatching.first(where: { $0.key == film.key }) { m.offerResume(film, entry: entry) }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            },
            Step(name: "resume-episode") { m in
                m.resumeRequest = nil
                try? await Task.sleep(nanoseconds: 800_000_000)
                if let entry = m.continueWatching.first(where: { $0.key == show.key }) { m.offerResume(show, entry: entry) }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            },
            // The opening, held: the file is asked for at an address kept for documentation, where nothing ever answers.
            Step(name: "player-opening") { m in
                m.resumeRequest = nil
                if var source = await files(film, m).first, let nowhere = URL(string: "http://192.0.2.1/film.mp4") {
                    source.location = .url(nowhere, headers: [:])
                    m.startPlayback(source, request: PlaybackRequest(item: film))
                }
            },
            Step(name: "player") { m in
                m.activePlayback?.stop()
                m.resumeRequest = nil
                if let source = await files(film, m).first {
                    m.startPlayback(source, request: PlaybackRequest(item: film))
                    Task {
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                        m.activePlayback?.showsInfo = true
                    }
                }
            },
            Step(name: "player-mkv") { m in
                m.activePlayback?.stop()
                try? await Task.sleep(nanoseconds: 600_000_000)
                if let source = await files(film, m).first(where: { ($0.filename ?? "").lowercased().hasSuffix(".mkv") }) {
                    m.startPlayback(source, request: PlaybackRequest(item: film))
                    Task {
                        try? await Task.sleep(nanoseconds: 2_500_000_000)
                        // The info panel says how the sound is decoded.
                        m.activePlayback?.showsInfo = true
                        if let info = m.activePlayback?.infoRows() { log("info: " + info.map { "\($0.label)=\($0.value)" }.joined(separator: "; ")) }
                        #if os(iOS)
                        // A scrubbing preview, as if a finger were on the scrubber.
                        m.activePlayback?.tourScrubPreview = 7
                        #endif
                    }
                } else {
                    log("this library has no MKV of \(film.title)")
                }
            },
            Step(name: "player-still-watching") { m in
                m.activePlayback?.tourPanel = nil
                m.activePlayback?.tourAskStillWatching(true)
            },
            Step(name: "player-suggestions") { m in
                m.activePlayback?.tourAskStillWatching(false)
                // Where the film ends: "Because You Watched".
                // The films come from TMDB and the picture from a server, and either can take longer than the step before this one.
                for second in 0..<40 {
                    if let player = m.activePlayback, !player.suggestions.isEmpty, player.phase == .playing {
                        log("suggestions ready after \(second) s")
                        break
                    }
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                }
                log("suggestions: \(m.activePlayback?.suggestions.count ?? -1) phase=\(String(describing: m.activePlayback?.phase))")
                m.activePlayback?.endWithSuggestions()
            },
            // What the player offers as it goes, over the bare picture and with the controls up.
            Step(name: "nudge-skip-intro") { m in await nudge(m, show, controls: false, .intro) },
            Step(name: "nudge-skip-intro-controls") { m in await nudge(m, show, controls: true, .intro) },
            Step(name: "nudge-skip-recap-controls") { m in await nudge(m, show, controls: true, .recap) },
            Step(name: "nudge-skip-credits-scene") { m in
                await nudge(m, show, controls: true, .credits)
                m.activePlayback?.tourNotice(CreditsScenes(duringCredits: true, afterCredits: false).alert ?? "")
            },
            Step(name: "nudge-up-next") { m in await nudge(m, show, controls: false, nil) },
            Step(name: "nudge-up-next-controls") { m in await nudge(m, show, controls: true, nil) },
            Step(name: "person") { m in m.activePlayback?.stop(); m.paths[.home] = [.detail(film), .person(id: 1190668, name: "Timothée Chalamet")] },
            // Home once more after the player has saved a new resume point: it must agree with the Library's row.
            Step(name: "home-after-playback") { m in m.paths[.home] = []; m.selectedTab = .home },
            // Home's shelves: titles at one size in even rows, each under its own title.
            Step(name: "home-shelves") { m in m.pageScrollTarget = "home-shelves" },
            Step(name: "explore") { m in m.paths[.home] = []; m.selectedTab = .explore },
            Step(name: "library") { m in m.selectedTab = .library },
            Step(name: "library-watchlist") { m in m.paths[.library] = [.library(.watchlist)] },
            // The film, really on its way down. Apple TV has no downloads.
            Step(name: "downloads") { m in
                guard Platform.supportsDownloads else { return }
                _ = await m.downloadAutomatically(PlaybackRequest(item: film))
                m.selectedTab = .library
                m.paths[.library] = [.downloads]
            },
            Step(name: "calendar") { m in m.paths[.library] = [.calendar] },
            Step(name: "library-history") { m in m.paths[.library] = [.library(.history)] },
            Step(name: "stats") { m in m.paths[.library] = [.stats] },
            Step(name: "sports") { m in m.paths[.library] = [.sports] },
            Step(name: "search") { m in m.paths[.library] = []; m.selectedTab = .search; m.searchText = "the" },
            // A confident match, so the top result's poster shows beside the rows.
            Step(name: "search-top") { m in m.searchText = film.title },
            Step(name: "livetv") { m in m.searchText = ""; m.selectedTab = .liveTV },
        ]
        #if !os(tvOS)
        // Skip Intro with the controls up, to check it sits clear of the buttons under it.
        if let index = steps.firstIndex(where: { $0.name == "player-still-watching" }) {
            steps.insert(Step(name: "player-skip-intro") { m in
                for _ in 0..<60 {
                    guard let phase = m.activePlayback?.phase, case .connecting = phase else { break }
                    try? await Task.sleep(nanoseconds: 250_000_000)
                }
                // Paused, so the time observer leaves the segment alone and the controls stay up.
                m.activePlayback?.pausePlayback()
                m.activePlayback?.showsInfo = false
                let intro = SkipSegment(kind: .intro, start: 0, end: 90)
                m.activePlayback?.segments = [intro]
                m.activePlayback?.activeSegment = intro
                m.activePlayback?.tourPanel = "controls"
            }, at: index)
        }
        #endif
        #if os(iOS)
        // The player's options panel and Advanced Options, over the MKV.
        if let index = steps.firstIndex(where: { $0.name == "player-still-watching" }) {
            steps.insert(contentsOf: [
                Step(name: "player-options") { m in
                    m.activePlayback?.tourScrubPreview = nil
                    // A slow runner can still be remuxing; pausing before the picture starts would
                    // leave the panels over the connecting screen.
                    for _ in 0..<60 {
                        guard let phase = m.activePlayback?.phase, case .connecting = phase else { break }
                        try? await Task.sleep(nanoseconds: 250_000_000)
                    }
                    // Held still, so the picture doesn't change under the panels.
                    m.activePlayback?.pausePlayback()
                    m.activePlayback?.tourPanel = "options"
                },
                Step(name: "player-advanced") { m in m.activePlayback?.tourPanel = "advanced" },
                Step(name: "player-panels-closed") { m in m.activePlayback?.tourPanel = nil },
            ], at: index)
        }
        #endif
        #if os(tvOS)
        // Marquee's tabs of the info panel. The tour can't open the system panel, so it draws each tab over the
        // picture; the second step changes the look to show the Subtitle Style preview following it.
        if let index = steps.firstIndex(where: { $0.name == "player-still-watching" }) {
            steps.insert(contentsOf: [
                Step(name: "player-subtitle-style") { m in
                    for _ in 0..<60 {
                        guard let phase = m.activePlayback?.phase, case .connecting = phase else { break }
                        try? await Task.sleep(nanoseconds: 250_000_000)
                    }
                    // Held still, so the picture doesn't change under the panel.
                    m.activePlayback?.pausePlayback()
                    m.settings.subtitles.resetAppearance()
                    m.activePlayback?.tourPanel = "subtitle-style"
                },
                Step(name: "player-subtitle-style-changed") { m in
                    m.settings.subtitles.fontScale = 1.5
                    m.settings.subtitles.color = .yellow
                    m.settings.subtitles.edgeStyle = .outline
                    m.settings.subtitles.background = .translucent
                    m.settings.subtitles.verticalPosition = 0.1
                },
                Step(name: "player-subtitle-style-closed") { m in
                    m.settings.subtitles.resetAppearance()
                    m.activePlayback?.tourPanel = nil
                },
                // The other tabs Marquee adds to the info panel, then the card over a paused picture.
                Step(name: "player-tv-info") { m in m.activePlayback?.tourPanel = "tv-info" },
                Step(name: "player-tv-details") { m in m.activePlayback?.tourPanel = "tv-details" },
                Step(name: "player-tv-paused") { m in
                    m.activePlayback?.tourPanel = nil
                    // The card waits two seconds into a pause, and until AVKit's controls have faded.
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                },
            ], at: index)
        }
        #endif
        #if DEBUG
        // An MKV through the built-in decoder (libmpv), with the controls up; on Apple TV also with the panel open.
        if let index = steps.firstIndex(where: { $0.name == "player-still-watching" }) {
            var universal: [Step] = [
                Step(name: "player-universal") { m in
                    m.activePlayback?.stop()
                    try? await Task.sleep(nanoseconds: 800_000_000)
                    PlaybackSession.forcedUniversal = true
                    if let source = await files(film, m).first(where: { ($0.filename ?? "").lowercased().hasSuffix(".mkv") }) {
                        m.startPlayback(source, request: PlaybackRequest(item: film))
                        for _ in 0..<80 {
                            guard let phase = m.activePlayback?.phase, case .connecting = phase else { break }
                            try? await Task.sleep(nanoseconds: 250_000_000)
                        }
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        m.activePlayback?.pausePlayback()
                        m.activePlayback?.tourPanel = "controls"
                        log("universal: \(m.activePlayback?.universal != nil) info: " + (m.activePlayback?.infoRows().map { "\($0.label)=\($0.value)" }.joined(separator: "; ") ?? ""))
                    }
                },
            ]
            #if os(tvOS)
            universal.append(Step(name: "player-universal-panel") { m in m.activePlayback?.tourPanel = "universal-audio" })
            universal.append(Step(name: "player-universal-subtitles") { m in m.activePlayback?.tourPanel = "universal-subtitles" })
            #endif
            universal.append(Step(name: "player-universal-done") { m in
                m.activePlayback?.tourPanel = "controls"
                PlaybackSession.forcedUniversal = false
            })
            steps.insert(contentsOf: universal, at: index)
        }
        #endif
        #if !os(macOS)
        steps += [
            Step(name: "settings") { m in
                // A tour run with only some steps (FLOW_TOUR_ONLY) can arrive with a source list still open over Home.
                if m.sourcePickerRequest != nil {
                    m.sourcePickerRequest = nil
                    try? await Task.sleep(nanoseconds: 800_000_000)
                }
                // Apple TV's Settings is a tab: switching to Home in the same moment leaves it blank.
                #if !os(tvOS)
                m.selectedTab = .home
                #endif
                m.showSettings = true
            },
            Step(name: "settings-metadata") { m in m.settingsPath = [.settings(.metadata)] },
            Step(name: "settings-sources") { m in m.settingsPath = [.settings(.sources)] },
            Step(name: "settings-general") { m in m.settingsPath = [.settings(.general)] },
            // The Theme choices, each with its four colours.
            Step(name: "settings-theme") { m in m.settingsScrollTarget = "theme-driveIn" },
            Step(name: "settings-playback") { m in m.settingsPath = [.settings(.playback)] },
            Step(name: "settings-data") { m in m.settingsPath = [.settings(.dataStorage)] },
            Step(name: "settings-subtitles") { m in m.settingsPath = [.settings(.subtitles)] },
            Step(name: "settings-account") { m in m.settingsPath = [.settings(.account)] },
            Step(name: "settings-shelves") { m in m.settingsPath = [.settings(.shelves)] },
            Step(name: "settings-about") { m in m.settingsPath = [.settings(.about)] },
            Step(name: "settings-servers") { m in m.settingsPath = [.settings(.mediaServers)] },
            Step(name: "settings-webdav") { m in m.settingsPath = [.settings(.webDAV)] },
            // Fields that are filled in still say what they are.
            Step(name: "settings-keys") { m in m.settingsPath = [.settings(.account), .settings(.apiKeys)] },
            Step(name: "settings-livetv") { m in m.settingsPath = [.settings(.liveTV)] },
            Step(name: "settings-sync") { m in m.settingsPath = [.settings(.sync)] },
            Step(name: "settings-sync-join") { m in m.settingsPath = [.settings(.sync), .settings(.syncJoin)] },
            Step(name: "settings-account-login") { m in m.settingsPath = [.settings(.account), .settings(.accountLogIn)] },
        ]
        #else
        // The Mac's Settings is its own window; the pages open inside it.
        steps += [
            Step(name: "settings") { m in m.settingsWindowRequest += 1 },
            Step(name: "settings-general") { m in m.settingsPath = [.settings(.general)] },
            // The Theme choices, each with its four colours.
            Step(name: "settings-theme") { m in m.settingsScrollTarget = "theme-driveIn" },
            Step(name: "settings-account") { m in m.settingsPath = [.settings(.account)] },
            Step(name: "settings-shelves") { m in m.settingsPath = [.settings(.shelves)] },
            Step(name: "settings-about") { m in m.settingsPath = [.settings(.about)] },
            Step(name: "settings-servers") { m in m.settingsPath = [.settings(.mediaServers)] },
            Step(name: "settings-webdav") { m in m.settingsPath = [.settings(.webDAV)] },
            // Fields that are filled in still say what they are.
            Step(name: "settings-keys") { m in m.settingsPath = [.settings(.account), .settings(.apiKeys)] },
            Step(name: "settings-livetv") { m in m.settingsPath = [.settings(.liveTV)] },
            Step(name: "settings-sources") { m in m.settingsPath = [.settings(.sources)] },
            Step(name: "settings-data") { m in m.settingsPath = [.settings(.dataStorage)] },
            Step(name: "settings-playback") { m in m.settingsPath = [.settings(.playback)] },
            Step(name: "settings-subtitles") { m in m.settingsPath = [.settings(.subtitles)] },
            Step(name: "settings-metadata") { m in m.settingsPath = [.settings(.metadata)] },
            Step(name: "settings-sync") { m in m.settingsPath = [.settings(.sync)] },
            Step(name: "settings-sync-join") { m in m.settingsPath = [.settings(.sync), .settings(.syncJoin)] },
            Step(name: "settings-account-login") { m in m.settingsPath = [.settings(.account), .settings(.accountLogIn)] },
        ]
        #endif
        return steps
    }

    /// The welcome screen's server sign-in, a step at a time, with a made-up code and nothing waiting on a server.
    static var signInSteps: [Step] {
        [
            Step(name: "welcome-connect") { m in m.welcomeTour = .kinds },
            Step(name: "welcome-address") { m in m.welcomeTour = nil; try? await Task.sleep(nanoseconds: 900_000_000); m.welcomeTour = .address },
            Step(name: "welcome-quick-connect") { m in m.welcomeTour = nil; try? await Task.sleep(nanoseconds: 900_000_000); m.welcomeTour = .quickConnect },
            Step(name: "welcome-password") { m in m.welcomeTour = nil; try? await Task.sleep(nanoseconds: 900_000_000); m.welcomeTour = .password },
            Step(name: "welcome-plex-code") { m in m.welcomeTour = nil; try? await Task.sleep(nanoseconds: 900_000_000); m.welcomeTour = .plexCode },
        ]
    }

    /// The player at a moment it offers something: `kind`'s skip button, or the next episode's countdown without one. The
    /// controls hide by themselves only while it plays, so for the bare picture it plays on and the step waits them out.
    private static func nudge(_ m: AppModel, _ series: MediaItem, controls: Bool, _ kind: SkipSegmentKind?) async {
        func part(_ number: Int) -> PlaybackRequest {
            PlaybackRequest(item: series, episode: Episode(showTMDB: series.ids.tmdb ?? 0, season: 1, number: number, title: "Episode \(number)"))
        }
        let show = part(1), next = part(2)
        if m.activePlayback?.request.item.key != series.key {
            m.activePlayback?.stop()
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard let source = await files(series, m, episode: show.episode).first else { return }
            m.startPlayback(source, request: show)
            for _ in 0..<80 {
                if m.activePlayback?.phase == .playing { break }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
        guard let session = m.activePlayback else { return }
        session.showsInfo = false
        session.tourPanel = nil
        session.segments = kind.map { [SkipSegment(kind: $0, start: 0, end: 500)] } ?? []
        session.activeSegment = session.segments.first
        if kind == nil { session.tourCountdown(to: next) }
        if controls {
            session.pausePlayback()
            session.tourPanel = "controls"
        } else {
            session.resumePlayback()
            try? await Task.sleep(nanoseconds: 6_000_000_000)
        }
    }

    /// A server and no TMDB key: what a new viewer sees having signed in to their
    /// server and nothing else, and how the screens only TMDB can fill step aside.
    static func noKeySteps(film: MediaItem, show: MediaItem) -> [Step] {
        // What the server knows of a title is all these pages have to start from: its name and ids.
        let serverFilm = MediaItem(type: .movie, ids: film.ids, title: film.title)
        let serverShow = MediaItem(type: .show, ids: show.ids, title: show.title)
        var steps: [Step] = [
            Step(name: "nokey-welcome") { m in m.previewOnboarding = true },
        ] + signInSteps + [
            Step(name: "nokey-home") { m in m.welcomeTour = nil; m.previewOnboarding = false; m.selectedTab = .home; m.paths[.home] = [] },
            Step(name: "nokey-home-shelves") { m in m.pageScrollTarget = "home-shelves" },
            Step(name: "nokey-detail-movie") { m in m.paths[.home] = [.detail(serverFilm)] },
            Step(name: "nokey-detail-show") { m in m.paths[.home] = [.detail(serverShow)] },
            Step(name: "nokey-detail-show-episodes") { m in m.pageScrollTarget = "detail-episodes" },
            Step(name: "nokey-explore") { m in m.paths[.home] = []; m.selectedTab = .explore },
            Step(name: "nokey-search") { m in m.selectedTab = .search; m.searchText = "the" },
            Step(name: "nokey-calendar") { m in m.searchText = ""; m.selectedTab = .library; m.paths[.library] = [.calendar] },
            Step(name: "nokey-person") { m in m.paths[.library] = [.person(id: 2037, name: "Cillian Murphy")] },
            // Play finds the server's own copy. Last but one: Apple TV's list is a full-screen cover, which a tab change under
            // it would leave in place.
            Step(name: "nokey-sources") { m in m.paths[.library] = []; m.selectedTab = .home; m.paths[.home] = [.detail(serverFilm)]; await m.play(serverFilm) },
        ]
        #if !os(macOS)
        // Where the key goes, and what it adds.
        steps.append(Step(name: "nokey-settings-metadata") { m in
            m.sourcePickerRequest = nil
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            #if !os(tvOS)
            m.selectedTab = .home
            #endif
            m.showSettings = true
            try? await Task.sleep(nanoseconds: 800_000_000)
            m.settingsPath = [.settings(.metadata)]
        })
        #endif
        return steps
    }

    static var logURL: URL {
        (ProcessInfo.processInfo.environment["FLOW_TOUR_FILE"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("flow-tour-step")).appendingPathExtension("log")
    }

    /// Appends a diagnostic line while a tour is running; no-op otherwise. Server tokens and share passwords in any
    /// address it mentions (mpv's log lines quote them) are redacted.
    static func log(_ message: String) {
        guard isRequested else { return }
        let line = "\(Date().formatted(.iso8601)) \(StreamAuth.redacting(message))\n"
        if let handle = try? FileHandle(forWritingTo: logURL) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? line.write(to: logURL, atomically: true, encoding: .utf8)
        }
    }

    static func run(_ model: AppModel) async {
        let file = ProcessInfo.processInfo.environment["FLOW_TOUR_FILE"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("flow-tour-step")
        let dwell = Double(ProcessInfo.processInfo.environment["FLOW_TOUR_DWELL"] ?? "") ?? 7
        try? await Task.sleep(nanoseconds: 4_000_000_000)
        // FLOW_TOUR_ONLY=home,settings,settings-sources runs just those steps, in tour order. Later steps can lean on
        // what earlier ones set up (Settings pages need the "settings" step), so name those too.
        let only = Set((ProcessInfo.processInfo.environment["FLOW_TOUR_ONLY"] ?? "").split(separator: ",").map(String.init))
        // The sign-in can take longer than the wait above.
        var found = await titles(model)
        for _ in 0..<10 where found == nil {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            found = await titles(model)
        }
        guard let (film, show) = found else { log("no server with a film and a show is signed in"); return }
        for (index, step) in steps(film: film, show: show, hasKey: model.tmdbKey != nil).filter({ only.isEmpty || only.contains($0.name) }).enumerated() {
            await step.action(model)
            log("step \(step.name) active=\(model.activePlayback != nil) picker=\(model.sourcePickerRequest != nil) tab=\(model.selectedTab)")
            try? "\(index):\(step.name)".write(to: file, atomically: true, encoding: .utf8)
            #if DEBUG && os(macOS)
            try? await Task.sleep(nanoseconds: UInt64(min(dwell, 3) * 1_000_000_000))
            drawWindow(to: file.appendingPathExtension("png"))
            try? await Task.sleep(nanoseconds: UInt64(max(dwell - 3, 0) * 1_000_000_000))
            #else
            try? await Task.sleep(nanoseconds: UInt64(dwell * 1_000_000_000))
            #endif
            // Simulator screenshots can be slow; hold the screen until the capture script confirms it.
            let ack = file.appendingPathExtension("ack")
            for _ in 0..<60 {
                if (try? String(contentsOf: ack, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) == "\(index)" { break }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
        try? "done".write(to: file, atomically: true, encoding: .utf8)
    }

    #if DEBUG && os(macOS)
    /// The app's own drawing of its front window, for a Mac where the script may not take pictures of the screen. Blurred
    /// glass and playing video are left out of it.
    private static func drawWindow(to file: URL) {
        guard let view = NSApp.orderedWindows.first(where: \.isVisible)?.contentView,
              let picture = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: picture)
        try? picture.representation(using: .png, properties: [:])?.write(to: file)
    }
    #endif
}

#if os(macOS)
/// The tour asks for the Settings window through the model, since only a view can open it.
private struct OpensSettingsOnRequest: ViewModifier {
    let model: AppModel
    @Environment(\.openSettings) private var openSettings

    func body(content: Content) -> some View {
        content.onChange(of: model.settingsWindowRequest) { _, _ in openSettings() }
    }
}

extension View {
    func opensSettingsOnRequest(_ model: AppModel) -> some View { modifier(OpensSettingsOnRequest(model: model)) }
}
#endif
