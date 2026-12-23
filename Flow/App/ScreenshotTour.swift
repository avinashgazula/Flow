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

    static func steps() -> [Step] {
        let dune = DemoCatalog.title(693134)!
        let breakingBad = DemoCatalog.title(1396)!
        let duneItem = item(dune)
        let jokerItem = item(DemoCatalog.title(DemoTransport.inCinemasOnlyID)!)
        let bbItem = item(breakingBad)
        let filmsForDownloads = [duneItem, bbItem, jokerItem, duneItem]
        if UserDefaults.standard.bool(forKey: "FlowDemoNoTMDB") { return noKeySteps(dune: duneItem, show: bbItem) }
        var steps: [Step] = [
            Step(name: "welcome") { m in m.previewOnboarding = true },
        ] + signInSteps + [
            Step(name: "home") { m in m.welcomeTour = nil; m.previewOnboarding = false; m.selectedTab = .home; m.paths[.home] = [] },
            // The same page in light (Apple TV follows the system and ignores the setting); the next step puts it back.
            Step(name: "home-light") { m in m.settings.general.appearance = .light },
            // The other themes on Home, light then dark (Apple TV follows the system, so there both are its own), ending on
            // Matinee, the default.
            Step(name: "home-sherbet-light") { m in m.settings.general.theme = .sherbet },
            Step(name: "home-drive-in-light") { m in m.settings.general.theme = .driveIn },
            Step(name: "home-pistachio-light") { m in m.settings.general.theme = .pistachio },
            Step(name: "home-pistachio") { m in m.settings.general.appearance = .system },
            Step(name: "home-drive-in") { m in m.settings.general.theme = .driveIn },
            Step(name: "home-sherbet") { m in m.settings.general.theme = .sherbet },
            Step(name: "home-matinee") { m in m.settings.general.theme = .matinee },
            Step(name: "home-matinee-light") { m in m.settings.general.appearance = .light },
            Step(name: "detail-movie") { m in m.settings.general.appearance = .system; m.paths[.home] = [.detail(duneItem)] },
            // The title page in light too: its ruled cells, ratings and list actions are all colour-dependent.
            Step(name: "detail-movie-light") { m in m.settings.general.appearance = .light },
            Step(name: "detail-show") { m in m.settings.general.appearance = .system; m.paths[.home] = [.detail(bbItem)] },
            // The episodes: a row of equal cards under the season picker, opened at the episode to watch next.
            Step(name: "detail-show-episodes") { m in m.pageScrollTarget = "detail-episodes" },
            // With spoilers hidden the unwatched episodes have no still to show: each is the show's art, dimmed, with its number.
            Step(name: "detail-show-no-stills") { m in m.settings.general.showEpisodeSpoilers = false },
            Step(name: "sources") { m in m.settings.general.showEpisodeSpoilers = true; await m.play(duneItem) },
            // A film that is only in cinemas: the empty picker says why instead of "No Sources". The App Store build doesn't
            // search for it at all: Play shows the film's page and says when it comes out at home.
            Step(name: "sources-in-cinemas") { m in
                m.sourcePickerRequest = nil
                try? await Task.sleep(nanoseconds: 800_000_000)
                await m.play(jokerItem)
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            },
            // What a Continue Watching item opens: resume, start again or another source, for a film and an episode.
            Step(name: "resume") { m in
                m.sourcePickerRequest = nil
                try? await Task.sleep(nanoseconds: 800_000_000)
                if let entry = m.continueWatching.first(where: { $0.key == duneItem.key }) { m.offerResume(duneItem, entry: entry) }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            },
            Step(name: "resume-episode") { m in
                m.resumeRequest = nil
                try? await Task.sleep(nanoseconds: 800_000_000)
                if let entry = m.continueWatching.first(where: { $0.key == bbItem.key }) { m.offerResume(bbItem, entry: entry) }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            },
            Step(name: "player") { m in
                m.resumeRequest = nil
                if let source = try? await DemoSourceProvider().sources(for: PlaybackRequest(item: duneItem)).first {
                    m.startPlayback(source, request: PlaybackRequest(item: duneItem))
                    Task {
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                        m.activePlayback?.showsInfo = true
                    }
                }
            },
            Step(name: "player-mkv") { m in
                m.activePlayback?.stop()
                try? await Task.sleep(nanoseconds: 600_000_000)
                if let source = try? await DemoSourceProvider().sources(for: PlaybackRequest(item: duneItem)).first(where: { $0.id == DemoSourceProvider.matroskaSampleID }) {
                    m.startPlayback(source, request: PlaybackRequest(item: duneItem))
                    Task {
                        try? await Task.sleep(nanoseconds: 2_500_000_000)
                        // The info panel shows the DTS track being decoded to FLAC.
                        m.activePlayback?.showsInfo = true
                        if let info = m.activePlayback?.infoRows() { log("info: " + info.map { "\($0.label)=\($0.value)" }.joined(separator: "; ")) }
                        #if os(iOS)
                        // A scrubbing preview, as if a finger were on the scrubber.
                        m.activePlayback?.tourScrubPreview = 7
                        #endif
                    }
                } else {
                    log("no bundled MKV sample")
                }
            },
            Step(name: "player-still-watching") { m in
                m.activePlayback?.tourPanel = nil
                m.activePlayback?.tourAskStillWatching(true)
            },
            Step(name: "player-suggestions") { m in
                m.activePlayback?.tourAskStillWatching(false)
                // Where the film ends: "Because You Watched".
                log("suggestions: \(m.activePlayback?.suggestions.count ?? -1) phase=\(String(describing: m.activePlayback?.phase))")
                m.activePlayback?.endWithSuggestions()
            },
            // What the player offers as it goes, over the bare picture and with the controls up.
            Step(name: "nudge-skip-intro") { m in await nudge(m, controls: false, .intro) },
            Step(name: "nudge-skip-intro-controls") { m in await nudge(m, controls: true, .intro) },
            Step(name: "nudge-skip-recap-controls") { m in await nudge(m, controls: true, .recap) },
            Step(name: "nudge-skip-credits-scene") { m in
                await nudge(m, controls: true, .credits)
                m.activePlayback?.tourNotice(CreditsScenes(duringCredits: true, afterCredits: false).alert ?? "")
            },
            Step(name: "nudge-up-next") { m in await nudge(m, controls: false, nil) },
            Step(name: "nudge-up-next-controls") { m in await nudge(m, controls: true, nil) },
            // Audio Apple can't play (Opus, Vorbis, PCM) decoded on the device: each track of the bundled clip is chosen in turn and
            // must play on (the log says so), and the screenshot is the picture with its controls.
            Step(name: "player-mkv-audio") { m in
                m.activePlayback?.stop()
                try? await Task.sleep(nanoseconds: 600_000_000)
                guard let source = try? await DemoSourceProvider().sources(for: PlaybackRequest(item: duneItem)).first(where: { $0.id == DemoSourceProvider.audioSampleID }) else {
                    log("no bundled audio sample")
                    return
                }
                m.startPlayback(source, request: PlaybackRequest(item: duneItem))
                guard let session = m.activePlayback else { return }
                // The first picture can take a while on a busy simulator.
                for second in 0..<40 {
                    if case .playing = session.phase { break }
                    if second % 4 == 0, let item = session.player.currentItem {
                        log("audio sample waiting: phase=\(session.phase) status=\(item.status.rawValue) error=\(item.error?.localizedDescription ?? "-")")
                    }
                    try? await Task.sleep(nanoseconds: 500_000_000)
                }
                log("audio sample: remux=\(session.usesRemux) phase=\(session.phase) time=\(String(format: "%.1f", session.currentTime))")
                log("info: " + session.infoRows().map { "\($0.label)=\($0.value)" }.joined(separator: "; "))
                guard let item = session.player.currentItem, let group = try? await item.asset.loadMediaSelectionGroup(for: .audible) else {
                    log("audio sample: no audio group")
                    return
                }
                for option in group.options {
                    item.select(option, in: group)
                    session.seek(to: 1)
                    session.player.play()
                    // A switch re-seeks and rebuilds buffers, and the player can pause for a moment at any point while it does.
                    // So let the seek land (the old track plays on, seconds ahead, for a moment), then give the new track
                    // time to carry playback two seconds on: a track that can't be decoded never gets there.
                    var waited = 0.0
                    while waited < 5, session.currentTime >= 2 {
                        try? await Task.sleep(nanoseconds: 250_000_000)
                        waited += 0.25
                    }
                    let landed = session.currentTime
                    while waited < 20, session.currentTime < landed + 2 {
                        try? await Task.sleep(nanoseconds: 250_000_000)
                        waited += 0.25
                    }
                    let moved = session.currentTime - landed
                    let why = session.player.reasonForWaitingToPlay?.rawValue ?? "-"
                    log("audio track \(option.displayName): moved \(String(format: "%.1f", moved)) s from \(String(format: "%.1f", landed)) within \(String(format: "%.1f", waited)) s waiting=\(why) \(moved >= 2 ? "PLAYING" : "STALLED")")
                }
                // Back on the first track, paused, so the screenshot is the picture with its controls.
                item.select(group.options[0], in: group)
                session.seek(to: 1)
                session.player.play()
                var waited = 0.0
                while waited < 15, !(session.player.timeControlStatus == .playing && session.currentTime >= 1.2) {
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    waited += 0.25
                }
                session.player.pause()
                for event in item.accessLog()?.events ?? [] {
                    log("access: \(event.uri ?? "-") segments=\(event.numberOfMediaRequests) stalls=\(event.numberOfStalls) bitrate=\(Int(event.observedBitrate))")
                }
                for event in item.errorLog()?.events ?? [] {
                    log("error log: \(event.errorStatusCode) \(event.errorComment ?? "-") \(event.uri ?? "-")")
                }
            },
            Step(name: "person") { m in m.activePlayback?.stop(); m.paths[.home] = [.detail(duneItem), .person(id: 1190668, name: "Timothée Chalamet")] },
            // Home once more after the player has saved a new resume point: it must agree with the Library's row.
            Step(name: "home-after-playback") { m in m.paths[.home] = []; m.selectedTab = .home },
            // Home's shelves: titles at one size in even rows, each under its own title.
            Step(name: "home-shelves") { m in m.pageScrollTarget = "home-shelves" },
            Step(name: "explore") { m in m.paths[.home] = []; m.selectedTab = .explore },
            Step(name: "library") { m in m.selectedTab = .library },
            Step(name: "library-watchlist") { m in m.paths[.library] = [.library(.watchlist)] },
            // One download under way, one paused, one finished and one that needs room. Apple TV has none.
            Step(name: "downloads") { m in
                guard Platform.supportsDownloads else { return }
                DownloadManager.shared.fillForTour(filmsForDownloads)
                m.selectedTab = .library
                m.paths[.library] = [.downloads]
            },
            Step(name: "calendar") { m in m.paths[.library] = [.calendar] },
            Step(name: "library-history") { m in m.paths[.library] = [.library(.history)] },
            Step(name: "stats") { m in m.paths[.library] = [.stats] },
            Step(name: "sports") { m in m.paths[.library] = [.sports] },
            Step(name: "search") { m in m.paths[.library] = []; m.selectedTab = .search; m.searchText = "the" },
            // A confident match, so the top result's poster shows beside the rows.
            Step(name: "search-top") { m in m.searchText = "dune" },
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
        // The player's options panel and Advanced Options, over the MKV sample.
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
                    // Held still: the sample is short, and would otherwise end under the panels.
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
                    // Held still: the sample is short, and would otherwise end under the panel.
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
        // The bundled MKV through the built-in decoder (libmpv), with the controls up; on Apple TV also with the panel open.
        if let index = steps.firstIndex(where: { $0.name == "player-still-watching" }) {
            var universal: [Step] = [
                Step(name: "player-universal") { m in
                    m.activePlayback?.stop()
                    try? await Task.sleep(nanoseconds: 800_000_000)
                    PlaybackSession.forcedUniversal = true
                    if let source = try? await DemoSourceProvider().sources(for: PlaybackRequest(item: duneItem)).first(where: { $0.id == DemoSourceProvider.matroskaSampleID }) {
                        m.startPlayback(source, request: PlaybackRequest(item: duneItem))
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
            // An Xvid AVI: nothing on the Apple path opens it, and it must play without anyone asking.
            universal.append(Step(name: "player-avi") { m in
                m.activePlayback?.stop()
                try? await Task.sleep(nanoseconds: 800_000_000)
                PlaybackSession.forcedUniversal = false
                if let source = try? await DemoSourceProvider().sources(for: PlaybackRequest(item: duneItem)).first(where: { $0.id == DemoSourceProvider.aviSampleID }) {
                    m.startPlayback(source, request: PlaybackRequest(item: duneItem))
                    for _ in 0..<80 {
                        guard let phase = m.activePlayback?.phase, case .connecting = phase else { break }
                        try? await Task.sleep(nanoseconds: 250_000_000)
                    }
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    m.activePlayback?.pausePlayback()
                    m.activePlayback?.tourPanel = "controls"
                    log("avi: universal=\(m.activePlayback?.universal != nil) phase=\(String(describing: m.activePlayback?.phase))")
                }
            })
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
            Step(name: "settings-servers") { m in m.settingsPath = [.settings(.mediaServers)] },
            Step(name: "settings-webdav") { m in m.settingsPath = [.settings(.webDAV)] },
            // Fields that are filled in still say what they are.
            Step(name: "settings-keys") { m in m.settingsPath = [.settings(.account), .settings(.apiKeys)] },
            Step(name: "settings-livetv") { m in m.settingsPath = [.settings(.liveTV)] },
            // Sync turned on with a made-up key and server. Demo mode never sends anything, so it is only a picture.
            Step(name: "settings-sync") { m in m.showDemoSync(); m.settingsPath = [.settings(.sync)] },
            Step(name: "settings-sync-off") { m in m.hideDemoSync(); m.settingsPath = [.settings(.sync)] },
            Step(name: "settings-sync-join") { m in m.settingsPath = [.settings(.sync), .settings(.syncJoin)] },
            // A Marquee Account made with a fixed, made-up number. Demo mode never sends anything, so it is only a picture.
            Step(name: "settings-account-number") { m in m.showDemoAccount(writeDown: true); m.settingsPath = [.settings(.account), .settings(.accountNumber)] },
            Step(name: "settings-account-on") { m in m.showDemoAccount(writeDown: false); m.settingsPath = [.settings(.account)] },
            Step(name: "settings-account-login") { m in m.hideDemoAccount(); m.settingsPath = [.settings(.account), .settings(.accountLogIn)] },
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
            Step(name: "settings-sync") { m in m.showDemoSync(); m.settingsPath = [.settings(.sync)] },
            Step(name: "settings-sync-pairing") { m in m.settingsPath = [.settings(.sync), .settings(.syncPairing)] },
            Step(name: "settings-sync-off") { m in m.hideDemoSync(); m.settingsPath = [.settings(.sync)] },
            Step(name: "settings-sync-join") { m in m.settingsPath = [.settings(.sync), .settings(.syncJoin)] },
            Step(name: "settings-account-number") { m in m.showDemoAccount(writeDown: true); m.settingsPath = [.settings(.account), .settings(.accountNumber)] },
            Step(name: "settings-account-on") { m in m.showDemoAccount(writeDown: false); m.settingsPath = [.settings(.account)] },
            Step(name: "settings-account-login") { m in m.hideDemoAccount(); m.settingsPath = [.settings(.account), .settings(.accountLogIn)] },
        ]
        #endif
        #if os(iOS)
        if let index = steps.firstIndex(where: { $0.name == "settings-sync" }) {
            steps.insert(Step(name: "settings-sync-pairing") { m in m.settingsPath = [.settings(.sync), .settings(.syncPairing)] }, at: index + 1)
        }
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
    private static func nudge(_ m: AppModel, controls: Bool, _ kind: SkipSegmentKind?) async {
        guard let breakingBad = DemoCatalog.title(1396) else { return }
        let show = PlaybackRequest(item: item(breakingBad), episode: Episode(showTMDB: breakingBad.id, season: 3, number: 7, title: "One Minute"))
        let next = PlaybackRequest(item: item(breakingBad), episode: Episode(showTMDB: breakingBad.id, season: 3, number: 8, title: "I See You"))
        if m.activePlayback?.request.episode?.number != 7 {
            m.activePlayback?.stop()
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard let source = try? await DemoSourceProvider().sources(for: show).first else { return }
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

    /// Sample data as a server with no TMDB key (`-FlowDemoNoTMDB YES`): what a new viewer sees having signed in to their
    /// server and nothing else, and how the screens only TMDB can fill step aside.
    static func noKeySteps(dune: MediaItem, show: MediaItem) -> [Step] {
        // What the server knows of a title is all these pages have to start from: its name and ids.
        let serverDune = MediaItem(type: .movie, ids: dune.ids, title: dune.title)
        let serverShow = MediaItem(type: .show, ids: show.ids, title: show.title)
        var steps: [Step] = [
            Step(name: "nokey-welcome") { m in m.previewOnboarding = true },
        ] + signInSteps + [
            Step(name: "nokey-home") { m in m.welcomeTour = nil; m.previewOnboarding = false; m.selectedTab = .home; m.paths[.home] = [] },
            Step(name: "nokey-home-shelves") { m in m.pageScrollTarget = "home-shelves" },
            Step(name: "nokey-detail-movie") { m in m.paths[.home] = [.detail(serverDune)] },
            Step(name: "nokey-detail-show") { m in m.paths[.home] = [.detail(serverShow)] },
            Step(name: "nokey-detail-show-episodes") { m in m.pageScrollTarget = "detail-episodes" },
            Step(name: "nokey-explore") { m in m.paths[.home] = []; m.selectedTab = .explore },
            Step(name: "nokey-search") { m in m.selectedTab = .search; m.searchText = "the" },
            Step(name: "nokey-calendar") { m in m.searchText = ""; m.selectedTab = .library; m.paths[.library] = [.calendar] },
            Step(name: "nokey-person") { m in m.paths[.library] = [.person(id: 2037, name: "Cillian Murphy")] },
            // Play finds the server's own copy. Last but one: Apple TV's list is a full-screen cover, which a tab change under
            // it would leave in place.
            Step(name: "nokey-sources") { m in m.paths[.library] = []; m.selectedTab = .home; m.paths[.home] = [.detail(serverDune)]; await m.play(serverDune) },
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

    static func item(_ t: DemoCatalog.Title) -> MediaItem {
        MediaItem(type: t.type, ids: ExternalIDs(tmdb: t.id, imdb: t.imdb), title: t.title, overview: t.overview, posterPath: t.poster, backdropPath: t.backdrop,
                  releaseDate: FlowDate.parse("\(t.year)-06-15"), runtimeMinutes: t.runtime, voteAverage: t.rating)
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
        for (index, step) in steps().filter({ only.isEmpty || only.contains($0.name) }).enumerated() {
            await step.action(model)
            log("step \(step.name) active=\(model.activePlayback != nil) picker=\(model.sourcePickerRequest != nil) tab=\(model.selectedTab)")
            try? "\(index):\(step.name)".write(to: file, atomically: true, encoding: .utf8)
            try? await Task.sleep(nanoseconds: UInt64(dwell * 1_000_000_000))
            // Simulator screenshots can be slow; hold the screen until the capture script confirms it.
            let ack = file.appendingPathExtension("ack")
            for _ in 0..<60 {
                if (try? String(contentsOf: ack, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) == "\(index)" { break }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
        try? "done".write(to: file, atomically: true, encoding: .utf8)
    }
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
