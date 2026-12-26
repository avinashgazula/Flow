import SwiftUI
import Observation
import FlowKit
import FlowDecoders

/// Navigation targets shared by every NavigationStack in the app.
enum Route: Hashable {
    /// `zoom` identifies the card the detail page zooms out of (iOS 18+); `library` is the provider of the
    /// library the title was opened from, for Play From This Library Only.
    case detail(MediaItem, zoom: String? = nil, library: String? = nil)
    case person(id: Int, name: String)
    case shelf(ShelfConfig)
    case library(LibraryList)
    case collection(id: Int, name: String)
    case settings(SettingsPage)
    case sports
    case downloads
    case calendar
    case stats
    case channelGroup(String)
}

enum LibraryList: String, Hashable, CaseIterable, Identifiable {
    case watchlist, history, favourites, continueWatching
    var id: String { rawValue }
    var title: String {
        switch self {
        case .watchlist: return "Watchlist"
        case .history: return "Watch History"
        case .favourites: return "Favourites"
        case .continueWatching: return "Continue Watching"
        }
    }
}

/// The app's single source of truth: settings, credentials, services and library state.
@MainActor
@Observable
final class AppModel {
    // MARK: Persistence

    @ObservationIgnored let store: JSONFileStore
    @ObservationIgnored let secretStore: SecretStore
    @ObservationIgnored let cache: ResponseCache
    @ObservationIgnored let cloud: CloudSync
    @ObservationIgnored let http: HTTPClient
    #if !APP_STORE
    let updates: AppUpdates
    #endif
    /// The tests run on copies of one simulator, which all have its ID, and a Jellyfin server signs a device out when the same
    /// one signs in again: each copy lost its server whenever another test began.
    @ObservationIgnored let deviceID = AppModel.usesTestServer ? UUID().uuidString : Platform.deviceID
    @ObservationIgnored let serverIndex = MediaServerIndex()
    /// The latest reading of the servers' titles, for what has to wait until they are known.
    @ObservationIgnored var serverIndexing: Task<Void, Never>?
    /// The title whose place `keepPlace` wrote last, until its viewing is recorded.
    @ObservationIgnored var keptPlace: String?
    @ObservationIgnored private var cloudObserver: NSObjectProtocol?
    @ObservationIgnored private var cloudPushTask: Task<Void, Never>?
    /// Set while a pull from iCloud is being put into settings, so that it doesn't go straight back up as a change made here.
    @ObservationIgnored private var applyingCloud = false

    /// Flow Sync's key, server and token. Kept apart from `secretStore` and never in iCloud Keychain: it is
    /// what lets a sideloaded build share keys without iCloud.
    @ObservationIgnored let syncPairingStore: FlowSyncPairingStore
    @ObservationIgnored var syncState = FlowSyncState()
    @ObservationIgnored var syncPushTask: Task<Void, Never>?
    @ObservationIgnored var syncInFlight: Task<Void, Never>?
    @ObservationIgnored var syncAgain = false
    /// Set while a pull is being put into settings, so applying it doesn't count as a local change.
    @ObservationIgnored var applyingSync = false
    @ObservationIgnored var appIsActive = true

    /// The Marquee Account's number and server: in the keychain, never in settings, a backup or a setup file.
    @ObservationIgnored let accountStore: AccountCredentialStore
    @ObservationIgnored var accountState = AccountSyncState()
    @ObservationIgnored var accountKeysCache: (number: String, keys: AccountKeys)?
    @ObservationIgnored var accountPushTask: Task<Void, Never>?
    /// A change that is only a resume point waits up to a minute for the next write, since those tick while something plays.
    @ObservationIgnored var accountProgressTask: Task<Void, Never>?
    @ObservationIgnored var accountInFlight: Task<Void, Never>?
    @ObservationIgnored var accountAgain = false
    /// Set while the account's changes are being put into settings and the library, so they don't count as the person's own.
    @ObservationIgnored var applyingAccount = false
    /// The library as the last pull put it in place, to tell its save from the person's own change.
    @ObservationIgnored var accountAppliedLibrary: LocalLibrary?

    @ObservationIgnored private var settingsSaveTask: Task<Void, Never>?
    /// Settings and library writes, one at a time and in order, so an older copy never lands last.
    static let persistence = DispatchQueue(label: "app.flow.persistence", qos: .utility)

    var settings: AppSettings {
        didSet {
            guard settings != oldValue else { return }
            saveSettings()
            settingsDidChange(from: oldValue)
            if Platform.supportsDownloads, settings.downloads.usesCellular != oldValue.downloads.usesCellular {
                DownloadManager.shared.usesCellular = settings.downloads.usesCellular
            }
        }
    }

    var credentials: Credentials {
        didSet {
            guard credentials != oldValue else { return }
            secretStore.save(credentials)
            clearPrefetchedSources()
            rebuildServices()
            if credentials.signInsChanged(since: oldValue).contains(settings.account.tracker) { trackerAccountChanged() }
            if credentials.tmdbAPIKey != oldValue.tmdbAPIKey {
                // A key added (or taken away) later: every row, page and Up Next is described anew, without a relaunch.
                contentVersion += 1
                Task { await refreshLibrary(force: true) }
            }
            if FlowSyncMapping.changed(from: oldValue, to: credentials) {
                scheduleSyncPush()
                scheduleAccountPush()
            }
        }
    }

    // MARK: Services (rebuilt when settings/credentials change)

    @ObservationIgnored private(set) var catalog: CatalogService?
    @ObservationIgnored private(set) var local: LocalTracker!
    /// Changes Trakt, Simkl or a list service couldn't be told, to send once it can.
    @ObservationIgnored private(set) var outbox = TrackingOutbox(store: nil)
    @ObservationIgnored private(set) var trakt: TraktClient?
    @ObservationIgnored private(set) var simkl: SimklClient?
    @ObservationIgnored private(set) var mdblist: MDBListClient?
    @ObservationIgnored private(set) var mediaServers: [MediaServerClient] = []
    /// IPTV VOD providers keep their downloaded catalogues between lookups.
    @ObservationIgnored var vodProviderCache: [String: IPTVVODProvider] = [:]

    // MARK: Library state

    var localLibrary = LocalLibrary()
    @ObservationIgnored var rewatchesByKey: [MediaKey: Rewatch] = [:]
    @ObservationIgnored private var librarySaveOrder = SaveOrder()
    @ObservationIgnored private var spotlightTask: Task<Void, Never>?
    @ObservationIgnored private var snapshotTask: Task<Void, Never>?
    @ObservationIgnored private var appliedLibrarySave = 0
    var watchlistKeys: [MediaKey] = [] {
        didSet {
            guard watchlistKeys != oldValue else { return }
            watchlistSet = Set(watchlistKeys)
        }
    }
    var favouriteKeys: [MediaKey] = [] {
        didSet {
            guard favouriteKeys != oldValue else { return }
            favouriteSet = Set(favouriteKeys)
        }
    }
    var watchlistSet: Set<MediaKey> = []
    var favouriteSet: Set<MediaKey> = []
    var watchedMovies: Set<Int> = []
    var showStates: [MediaKey: ShowWatchState] = [:]
    var progress: [PlaybackProgress] = []
    var continueWatching: [ContinueWatchingBuilder.Entry] = []
    /// Continue Watching has been worked out at least once since launch; before that, empty means "not loaded yet".
    var continueWatchingIsBuilt = false
    /// The service whose Up Next is on screen as it was remembered from last time, until everything in it has been looked up
    /// again or the viewer changes something in it.
    @ObservationIgnored var recalledUpNext: UpNextMemory?
    /// Counts the changes of who the library is read from, so an answer still on its way for the last one is recognised.
    @ObservationIgnored var trackerAccount = 0
    /// Whether Home had an Up Next row when it was last worked out. Until it is again, the row's place is kept for it, so
    /// the shelves below don't start high and get pushed down.
    @ObservationIgnored var hadUpNext: Bool {
        get { UserDefaults.standard.bool(forKey: "flow.homeHadUpNext") }
        set { if newValue != hadUpNext { UserDefaults.standard.set(newValue, forKey: "flow.homeHadUpNext") } }
    }
    /// Counts the viewer's own watchlist and favourite changes, so a library refresh that began before one doesn't undo it.
    @ObservationIgnored var listChanges = 0
    var history: [HistoryEntry] = []
    /// Every watched title, newest first, for the History tile and list. Kept here, rebuilt when the
    /// watched state changes, so views never sort thousands of keys while they draw.
    var watchedKeys: [MediaKey] = []
    var serverHoldings = ServerHoldings()
    /// Aired-episode counts per show, learned from detail pages, for the poster "watched" check.
    var completedShowThresholds: [MediaKey: Int] = [:]
    /// The latest aired episode of shows in the library that had one recently, for "New episode" on a poster.
    var latestEpisodes: [MediaKey: Episode] = [:]
    @ObservationIgnored var latestEpisodesTask: Task<Void, Never>?
    var profile: UserProfile?
    var isSyncing = false
    /// A forced refresh asked for while one was running: it runs as soon as that one ends.
    @ObservationIgnored var libraryRefreshQueued = false
    @ObservationIgnored var libraryRetries = 0
    @ObservationIgnored var libraryRetryTask: Task<Void, Never>?
    var lastSyncError: String?
    /// Bumped whenever something shelves depend on changes, so they reload.
    var contentVersion = 0
    var toast: String?
    /// The last upload to iCloud failed, so Data & Storage shows its rows red.
    var cloudWriteFailed = false

    // MARK: Flow Sync

    /// Present while Flow Sync is on.
    var syncPairing: FlowSyncPairing?
    var syncLastSynced: Date?
    /// The last sync's problem, in words; nil after a good one.
    var syncError: String?
    var isSyncingNow = false
    /// A flow://sync link waiting on the Join screen.
    var pendingSyncLink: String?

    // MARK: Marquee Account

    /// Present while this device is logged in to a Marquee Account.
    var account: AccountCredentials?
    var accountLastSynced: Date?
    /// The last account sync's problem, in words; nil after a good one.
    var accountError: String?
    var isSyncingAccount = false
    /// A number just made, waiting for the person to confirm they wrote it down.
    var pendingAccountNumber: String?
    /// A flow://account link from the website, waiting for the person to confirm the login.
    var pendingAccountLink: PendingAccountLink?
    /// An account server typed under Settings, for builds that name none. The build's own always wins.
    var accountServerText = UserDefaults.standard.string(forKey: "flow.accountServer") ?? "" {
        didSet { UserDefaults.standard.set(accountServerText, forKey: "flow.accountServer") }
    }

    // MARK: Presentation

    var selectedTab: AppTab
    var sourcePickerRequest: PlaybackRequest? {
        didSet {
            guard sourcePickerRequest == nil else { return }
            sourcePickerStart = nil
            sourcePickerWaits = false
        }
    }
    /// The list was asked for by name, so nothing in it starts by itself.
    var sourcePickerWaits = false
    var sourcePickerStart: StartChoice?
    /// A Continue Watching item and the action selected on the card.
    var resumeRequest: ResumeRequest?
    #if !os(tvOS)
    /// Where the card that was pressed is, for the player to grow out of (`PlayerOpening`).
    @ObservationIgnored var openingCard: CGRect?
    #endif
    /// The top pick Home opened on, and when.
    @ObservationIgnored var heroOpening: (id: String, date: Date)?
    /// Sources found when a detail page opened (Prefetch on Detail View), for the picker to start from.
    @ObservationIgnored var prefetchedSources = SourcePrefetchCache()
    @ObservationIgnored var prefetchTasks: [String: Task<Void, Never>] = [:]
    /// How each source answered last, for Settings → Sources.
    var sourceHealth = SourceHealth()
    /// What this device played, to carry on with at once.
    @ObservationIgnored lazy var playedFiles: PlayedFiles = JSONFileStore.caches("FlowPlayedFiles").load(PlayedFiles.self, "files") ?? PlayedFiles()
    /// What a press would play on the card the remote rests on, or on the first in Up Next, found before the press.
    @ObservationIgnored var readyResumes: [ReadyResume] = []
    struct ReadyResume {
        let key: MediaKey
        let episode: EpisodeRef?
        let request: PlaybackRequest
        let source: StreamSource
        let revision: Int
        /// What the title was last played from when this was found.
        let remembered: LastSource?
        let date = Date()
    }
    @ObservationIgnored let sourceResolver = SourceResolver()
    var sourceProviderRevision = 0
    /// The custom rating icons for `settings.metadata.ratingIconPackURL`, once fetched.
    var ratingIconPack: RatingIconPack?
    var activePlayback: PlaybackSession? {
        didSet {
            #if os(tvOS)
            guard let closed = oldValue, activePlayback == nil else { return }
            // A card that was opened and left again has no say over a film played from somewhere else.
            returnedToCard = playedCard.flatMap { $0 == closed.request.item.key ? $0 : nil }
            playedCard = nil
            // Home takes this up as soon as it is back. If it isn't what's on screen, the card mustn't pull the remote over
            // when it is opened later. The wait starts once the app is free to draw again, so a slow Apple TV, where Home takes
            // seconds to come back, still has its chance.
            returnedToCardExpiry?.cancel()
            returnedToCardExpiry = returnedToCard == nil ? nil : Task { [weak self] in
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                self?.returnedToCard = nil
            }
            returnedToControl = playedControl
            #if DEBUG
            // -FlowSlowClose YES: the app stands still as the player leaves, as it can on an older Apple TV, which is how the
            // tests check that the remote still finds its way back.
            if UserDefaults.standard.bool(forKey: "FlowSlowClose") { Thread.sleep(forTimeInterval: 4) }
            #endif
            #endif
        }
    }
    #if os(tvOS)
    /// The Continue Watching card the film on screen was chosen from, and, once its player has closed, the card the remote goes
    /// back to.
    @ObservationIgnored var playedCard: MediaKey?
    var returnedToCard: MediaKey?
    @ObservationIgnored private var returnedToCardExpiry: Task<Void, Never>?

    /// Home is on it, and lets go of the card itself.
    func keepReturnedCard() { returnedToCardExpiry?.cancel() }
    /// The same for a title's own page: the Play button or episode the remote was last on, and, once the player has closed, the
    /// one it goes back to (`ReturnsFocusAfterPlaying`).
    @ObservationIgnored var playedControl: UUID?
    var returnedToControl: UUID?
    #endif
    var showSettings = false
    /// Apple TV (tvOS 18+) keeps Settings as the last tab instead of a full-screen modal.
    var settingsInTab = false
    /// A flow://setup link waiting for the user to confirm the import.
    var pendingImport: String?
    /// When Search last added to Recent, so a search still being typed replaces its own entry.
    @ObservationIgnored var lastSearchRemembered: Date?
    /// Navigation stacks per tab, so the app (and the screenshot tour) can drive navigation.
    var paths: [AppTab: [Route]] = [:]
    var settingsPath: [Route] = []
    /// Set by the screenshot tour: the General page scrolls to this row id.
    var settingsScrollTarget: String?
    /// Set by the screenshot tour: Home ("home-shelves") or a title's page ("detail-episodes") scrolls to that section.
    var pageScrollTarget: String?
    /// Bumped by the screenshot tour on the Mac, whose Settings is a window that only a view can open.
    var settingsWindowRequest = 0
    var searchText = ""
    /// Set by the "/" shortcut: the Search screen takes it when it appears, then puts the cursor in its field.
    var searchFocusPending = false
    /// Lets the screenshot tour (and `-FlowWelcome YES`, for the UI tests) show the welcome screen over a library that is set up.
    var previewOnboarding = UserDefaults.standard.bool(forKey: "FlowWelcome")
    /// Set by the screenshot tour: the welcome screen opens the server sign-in at this step.
    var welcomeTour: WelcomeTour?

    /// Titles a server described, by key, for rows and pages that have no TMDB details to show them with.
    @ObservationIgnored var serverMediaItems: [MediaKey: MediaItem] = [:]

    /// `-FlowTestServer YES` (debug builds): a library of its own, empty at every launch, signed in to Jellyfin's public demo
    /// server. The automated tests run on it, through the same code as anyone's library, and never touch the real one.
    /// `-FlowKeepProfile YES` keeps what the last launch left.
    nonisolated static var usesTestServer: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "FlowTestServer")
        #else
        false
        #endif
    }

    init() {
        NetworkConditions.watch()
        if Self.usesTestServer {
            let own = JSONFileStore.applicationSupport("FlowTestServer")
            if !UserDefaults.standard.bool(forKey: "FlowKeepProfile") { own.removeAll() }
            store = own
            secretStore = FileSecretStore(store: own)
            cache = ResponseCache(store: .caches("FlowTestServerResponses"))
            cloud = CloudSync(store: InMemoryKeyValueStore())
            syncPairingStore = InMemoryFlowSyncPairingStore()
            accountStore = InMemoryAccountCredentialStore()
        } else {
            store = JSONFileStore.applicationSupport()
            #if canImport(Security)
            secretStore = KeychainSecretStore()
            syncPairingStore = KeychainFlowSyncPairingStore()
            accountStore = KeychainAccountCredentialStore()
            #else
            secretStore = FileSecretStore(store: .applicationSupport())
            syncPairingStore = FileFlowSyncPairingStore(store: .applicationSupport())
            accountStore = FileAccountCredentialStore(store: .applicationSupport())
            #endif
            #if os(iOS) || os(macOS) || os(tvOS)
            // iCloud is written without a request of ours that could be refused, so a copy that may not write gets none.
            cloud = CloudSync(store: WriteGuard.isOn ? InMemoryKeyValueStore() : UbiquitousKeyValueStore())
            #else
            cloud = CloudSync(store: InMemoryKeyValueStore())
            #endif
            cache = ResponseCache(store: .caches("FlowResponses"))
            // Up to beta 54 the frame each film was left on was kept here for the loading screen.
            Task.detached(priority: .background) {
                try? FileManager.default.removeItem(at: URL.cachesDirectory.appending(path: "FlowLastFrames", directoryHint: .isDirectory))
            }
        }
        #if DEBUG
        http = UserDefaults.standard.bool(forKey: "FlowOffline")
            ? HTTPClient(transport: ScheduledTransport(OfflineTransport()), userAgent: "Marquee/1.0")
            // -FlowOfflineFor 8: offline for the first eight seconds, as when the app opens before the network is back.
            : HTTPClient(transport: MeasuredTransport(ScheduledTransport(OfflineTransport.until(Date().addingTimeInterval(UserDefaults.standard.double(forKey: "FlowOfflineFor")), then: DelayedTransport())),
                                                      tally: Diagnostics.network), userAgent: "Marquee/1.0")
        #else
        http = HTTPClient(transport: MeasuredTransport(ScheduledTransport(), tally: Diagnostics.network), userAgent: "Marquee/1.0")
        #endif
        #if !APP_STORE
        updates = AppUpdates(http: http)
        #endif
        var loaded = SavedSettings.load(from: store)
        loaded.mediaServers.migrateHomeRows()
        settings = loaded
        selectedTab = loaded.general.startTab
        credentials = secretStore.load()
        localLibrary = SavedLibrary.load(from: store)
        syncPairing = syncPairingStore.load()
        syncState = store.loadSyncState(FlowSyncState.self, "sync-state", describing: ["settings"]) ?? FlowSyncState()
        syncLastSynced = syncState.lastSyncedAt
        account = accountStore.load()
        if account != nil {
            accountState = store.loadSyncState(AccountSyncState.self, "account-state", describing: ["settings", "library"]) ?? AccountSyncState()
            accountLastSynced = accountState.lastSyncedAt
        }
        rebuildRewatchIndex()
        rebuildServices()
        configureImageCache()
        ImagePipeline.servers = settings.mediaServers.servers
        applyAudioDecoding()
        applyTheme()
    }

    /// Hands the colour theme to `ThemeState`, which every colour token reads: a change repaints at once. UIKit's segmented
    /// controls are styled through the appearance proxy, which only reaches controls made afterwards, so it is set again.
    /// `-FlowTheme sherbet` at launch shows a theme without saving it, for screenshots and checks on a signed-in device
    /// whose settings sync.
    private func applyTheme() {
        let preview = UserDefaults.standard.string(forKey: "FlowTheme").flatMap(ThemeChoice.init(rawValue:))
        ThemeState.shared.choice = preview ?? settings.general.themeChoice
        #if os(iOS)
        FilmAppearance.install()
        #endif
    }

    /// Audio Apple's player can't play in MKVs (DTS, TrueHD, Opus, Vorbis, PCM…): decoded and handed to AVPlayer as FLAC, unless turned off.
    private func applyAudioDecoding() {
        MatroskaRemuxer.audioDecoders = settings.playback.decodeLosslessAudio ? FFmpegAudioDecoders() : nil
    }

    /// Pushes onto the visible tab's navigation stack.
    func navigate(to route: Route) {
        paths[selectedTab, default: []].append(route)
    }

    func path(for tab: AppTab) -> Binding<[Route]> {
        Binding(get: { self.paths[tab] ?? [] }, set: { self.paths[tab] = $0 })
    }

    /// Chooses a section. The one already showing goes back to its first page, as pressing the tab again does everywhere.
    func select(_ tab: AppTab) {
        if selectedTab == tab { paths[tab] = [] } else { selectedTab = tab }
    }

    // MARK: Lifecycle

    func start() async {
        PlaybackStartup.note("app started")
        #if DEBUG && !os(macOS)
        BrowseCheck.mark("start")
        #endif
        // Picks up what was downloading when the app last closed.
        if Platform.supportsDownloads {
            DownloadManager.shared.usesCellular = settings.downloads.usesCellular
            DownloadManager.shared.newLink = { [weak self] in await self?.newLink(for: $0) }
        }
        #if DEBUG
        if Self.usesTestServer { await signInToTestServer() }
        // -FlowPretendOffline YES: the app is told there is no connection, for what it shows then.
        // -FlowPretendMetered YES: that it is a mobile one, where a download waits for Wi-Fi.
        let offline = UserDefaults.standard.bool(forKey: "FlowPretendOffline"), metered = UserDefaults.standard.bool(forKey: "FlowPretendMetered")
        if offline || metered { Connection.shared.pretend(offline: offline, metered: metered) }
        #endif
        observeCloud()
        // Before the library is read, so Up Next has it from the start.
        let place = await restorePlace()
        await recallUpNext()
        if settings.sync.iCloudEnabled {
            pullFromCloud(silent: true)
            // What was still waiting to go up when the app last closed.
            if settings.sync.cloudChangeWaitingSince != nil { scheduleCloudPush() }
        }
        // Not waited for: a slow Worker shouldn't hold the library back. Keys that arrive reload it.
        syncNow()
        async let libraryTask: Void = refreshLibrary(force: false)
        async let indexTask: Void = refreshServerIndex()
        await libraryTask
        if let place { await reportRestoredPlace(place) }
        await indexTask
    }

    /// A server someone has just signed in to: its row on Home, and its files after those of the servers before it.
    func add(_ config: MediaServerConfig) {
        var changed = settings
        changed.mediaServers.servers.removeAll { $0.baseURL == config.baseURL && $0.userID == config.userID && $0.machineID == config.machineID }
        changed.mediaServers.servers.append(config)
        changed.mediaServers.setHomeRow(true, for: config.id)
        changed.sources.providerOrder[SourceCategory.mediaServers.rawValue, default: []].append(config.id)
        settings = changed
    }

    #if DEBUG
    /// Signs the tests' own library in to Jellyfin's public demo server, whose account is "demo" with no password. A test of
    /// the welcome screen signs in by hand instead.
    private func signInToTestServer() async {
        guard settings.mediaServers.servers.isEmpty, !previewOnboarding, !UserDefaults.standard.bool(forKey: "FlowSignedOut") else { return }
        if let file = ProcessInfo.processInfo.environment["FLOW_TEST_SOURCES"], !file.isEmpty { return await addTestSources(from: URL(fileURLWithPath: file)) }
        guard let address = URL(string: "https://demo.jellyfin.org/stable") else { return }
        do {
            add(try await JellyfinClient.signIn(kind: .jellyfin, baseURL: address, username: "demo", password: "", deviceID: deviceID,
                                                deviceName: "Marquee Tests", http: http))
            // -FlowTestCredits: the countdown leaves a test time to press the button before it moves on by itself.
            if UserDefaults.standard.double(forKey: "FlowTestCredits") > 0 { settings.playback.nextEpisodeCountdownSeconds = 60 }
            // -FlowSecondServer YES: the demo server of Jellyfin's next release as well, which has the same films, so each
            // has two sources.
            if UserDefaults.standard.bool(forKey: "FlowSecondServer"), let second = URL(string: "https://demo.jellyfin.org/unstable") {
                add(try await JellyfinClient.signIn(kind: .jellyfin, baseURL: second, username: "demo", password: "", deviceID: deviceID,
                                                    deviceName: "Marquee Tests", http: http))
            }
            // -FlowTestPlaylist and -FlowTestAddon: the address of a public channel list, and of a public add-on.
            if let playlist = UserDefaults.standard.string(forKey: "FlowTestPlaylist").flatMap(URL.init(string:)) {
                settings.liveTV.providers = [IPTVProviderConfig(name: "Test Channels", kind: .m3u, url: playlist, useForVOD: false)]
            }
            if let addon = UserDefaults.standard.string(forKey: "FlowTestAddon").flatMap(URL.init(string:)) {
                settings.sources.addons = [AddonConfig(manifestURL: addon, name: "Public Domain Movies")]
            }
            if !UserDefaults.standard.bool(forKey: "FlowNoHistory") { try await startTestHistory() }
        } catch {
            print("TEST SERVER: \(error.localizedDescription)")
        }
    }

    /// `FLOW_TEST_SOURCES` names a JSON file with servers of one's own to play from instead, one of each kind a viewer can add:
    /// {"servers": [{"kind", "url", "username", "password"}], "webDAV": [...], "iptv": [...], "addons": ["address"]}.
    /// scripts/source-check.py sets such servers up and writes the file.
    private func addTestSources(from file: URL) async {
        struct Login: Decodable { var kind: String?; var url: URL; var username: String?; var password: String? }
        struct Sources: Decodable { var servers: [Login]?; var webDAV: [Login]?; var iptv: [Login]?; var addons: [URL]? }
        do {
            let sources = try JSONDecoder().decode(Sources.self, from: Data(contentsOf: file))
            for login in sources.servers ?? [] {
                add(try await JellyfinClient.signIn(kind: login.kind.flatMap(MediaServerKind.init(rawValue:)) ?? .jellyfin, baseURL: login.url,
                                                    username: login.username ?? "", password: login.password ?? "", deviceID: deviceID,
                                                    deviceName: "Marquee Tests", http: http))
            }
            settings.webDAV = (sources.webDAV ?? []).map {
                WebDAVConfig(name: "Test WebDAV", baseURL: $0.url, username: $0.username, password: $0.password, showsPath: "/Shows")
            }
            settings.liveTV.providers = (sources.iptv ?? []).map {
                let kind = $0.kind.flatMap(IPTVProviderKind.init(rawValue:)) ?? .m3u
                return IPTVProviderConfig(name: "Test \(kind.displayName)", kind: kind, url: $0.url, username: $0.username, password: $0.password)
            }
            settings.sources.addons = (sources.addons ?? []).map { AddonConfig(manifestURL: $0, name: "Test Add-on") }
        } catch {
            print("TEST SOURCES: \(error.localizedDescription)")
        }
    }

    /// What the tests find in Up Next and in Watch History, whatever others leave on the public server: a film stopped partway,
    /// a show with its first episode watched and a film watched to its end. It is recorded the way playing them would.
    private func startTestHistory() async throws {
        let film = MediaItem(type: .movie, ids: ExternalIDs(tmdb: 10331), title: "Night of the Living Dead")
        let show = MediaItem(type: .show, ids: ExternalIDs(tmdb: 33050), title: "Pioneer One")
        try await tracker.markWatched(show, episodes: [EpisodeRef(season: 1, episode: 1)], at: Date().addingTimeInterval(-3600))
        let watched = MediaItem(type: .movie, ids: ExternalIDs(tmdb: 138), title: "Dracula")
        try await tracker.markWatched(watched, episodes: nil, at: Date().addingTimeInterval(-2 * 86_400))
        try await tracker.scrobble(.pause, request: PlaybackRequest(item: film), percent: 40)
    }
    #endif

    private func configureImageCache() {
        URLCache.shared = URLCache(memoryCapacity: 128 * 1024 * 1024, diskCapacity: 1024 * 1024 * 1024)
    }

    /// Saves a moment after the last change, off the main thread: dragging a slider changes
    /// settings dozens of times a second, and each save encodes and writes the whole file.
    private func saveSettings() {
        settingsSaveTask?.cancel()
        settingsSaveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            self?.flushSettings()
        }
    }

    /// Writes settings now (also when the app moves to the background, so nothing pending is lost).
    /// `waits` writes before returning, for when the app is about to quit.
    func flushSettings(waits: Bool = false) {
        settingsSaveTask?.cancel()
        settingsSaveTask = nil
        let snapshot = settings
        let store = self.store
        let write: @Sendable () -> Void = {
            if let data = try? SettingsCodec.encode(snapshot) { store.saveData(data, "settings") }
        }
        if waits { Self.persistence.sync(execute: write) } else { Self.persistence.async(execute: write) }
    }

    private func settingsDidChange(from old: AppSettings) {
        if old.mediaServers.servers != settings.mediaServers.servers { ImagePipeline.servers = settings.mediaServers.servers }
        if old.sources.addons != settings.sources.addons
            || old.webDAV != settings.webDAV || old.mediaServers.servers != settings.mediaServers.servers
            || old.liveTV.providers != settings.liveTV.providers {
            // The same provider ID can now belong to a different sign-in. Keep the
            // synced release choice, but discard temporary links and their headers.
            forgetPlayedFiles()
        } else if old.sources.timeoutSeconds != settings.sources.timeoutSeconds {
            clearPrefetchedSources()
        }
        if old.playback.decodeLosslessAudio != settings.playback.decodeLosslessAudio { applyAudioDecoding() }
        if old.general.shareDiagnostics != settings.general.shareDiagnostics { applyDiagnostics() }
        if old.general.themeChoice != settings.general.themeChoice { applyTheme() }
        // The widget and the Top Shelf draw in the theme's colours too.
        if old.general.themeChoice != settings.general.themeChoice || old.general.appearance != settings.general.appearance {
            Task { await publishSnapshot() }
        }
        let servicesChanged = old.metadata != settings.metadata
            || old.account != settings.account
            || old.mediaServers.servers != settings.mediaServers.servers
            || old.liveTV.providers != settings.liveTV.providers
        if servicesChanged { rebuildServices() }
        if LiveGuideCache.signInChanged(from: old.liveTV.providers, to: settings.liveTV.providers) { LiveTVStore.shared.forgetGuide() }
        if old.account.tracker != settings.account.tracker {
            trackerAccountChanged()
            Task { await refreshLibrary(force: true) }
        }
        if old.mediaServers.servers != settings.mediaServers.servers {
            Task { await refreshServerIndex() }
        }
        if old.shelves != settings.shelves || old.metadata.showUnreleasedTitles != settings.metadata.showUnreleasedTitles
            || old.mediaServers.onlyShowServerContent != settings.mediaServers.onlyShowServerContent || old.metadata.language != settings.metadata.language {
            contentVersion += 1
        }
        if old.general.episodeNotifications != settings.general.episodeNotifications
            || old.general.matchStartNotifications != settings.general.matchStartNotifications
            || old.general.matchResultNotifications != settings.general.matchResultNotifications
            || old.sports.followedTeams != settings.sports.followedTeams {
            scheduleNotificationRefresh(force: true)
        }
        // Everything iCloud carries, not just shelves, servers and General: a change that never went up would be
        // replaced by the cloud copy on the next pull.
        let needsSync = syncPairing != nil && !applyingSync
        let needsAccount = account != nil && !applyingAccount
        if needsSync || needsAccount {
            let syncChanged = FlowSyncMapping.changed(from: old, to: settings)
            if needsSync && syncChanged { scheduleSyncPush() }
            if needsAccount && (syncChanged || old.sources.lastSources != settings.sources.lastSources) { scheduleAccountPush() }
        }
        if !applyingCloud, old.shelves != settings.shelves || old.mediaServers.servers != settings.mediaServers.servers
            || CloudSync.portableSettings(old) != CloudSync.portableSettings(settings) {
            // With iCloud off too: turned on again, it must know which of the two copies is newer.
            settings.sync.cloudChangeWaitingSince = Date()
            scheduleCloudPush()
        }
    }

    // MARK: Keys

    var tmdbKey: String? {
        #if DEBUG
        // -FlowNoTMDB YES: a build with a key behaves as one without, as someone with only a server has it.
        if UserDefaults.standard.bool(forKey: "FlowNoTMDB") { return nil }
        #endif
        return credentials.tmdbAPIKey?.nonEmpty ?? BundleKeys.tmdb
    }
    var tvdbKey: String? { credentials.tvdbAPIKey?.nonEmpty ?? BundleKeys.tvdb }
    var traktClientID: String? { credentials.traktClientID?.nonEmpty ?? BundleKeys.traktClientID }
    /// Optional: Trakt no longer issues one. Kept so apps and sign-ins made with a secret keep refreshing.
    var traktClientSecret: String? { credentials.traktClientSecret?.nonEmpty ?? BundleKeys.traktClientSecret }
    var simklClientID: String? { credentials.simklClientID?.nonEmpty ?? BundleKeys.simklClientID }
    /// The welcome screen shows until there is something to play or browse: a server, a TMDB key or a Marquee Account.
    var needsOnboarding: Bool { tmdbKey == nil && settings.mediaServers.servers.isEmpty && account == nil }

    /// Whether TMDB or the servers describe titles, and what steps aside without TMDB. Reads observed state, so screens that
    /// ask redraw the moment a key is added or a server connected.
    var metadataSource: MetadataSource {
        MetadataSource(hasTMDB: tmdbKey != nil, hasServers: !settings.mediaServers.servers.filter(\.enabled).isEmpty)
    }

    // MARK: Service construction

    func rebuildServices() {
        // Each change hops to the main actor in a task of its own, and two such tasks aren't promised to run in the order
        // they were made: a quick Add then Remove could land as Remove then Add and leave the title on the list. The
        // tracker numbers its saves in order, and an older one that arrives late is dropped.
        let order = librarySaveOrder
        let saveLibrary: @Sendable (LocalLibrary) -> Void = { [weak self] library in
            let number = order.next()
            Task { @MainActor in
                guard let self, number > self.appliedLibrarySave else { return }
                self.appliedLibrarySave = number
                self.localLibraryDidChange(library)
            }
        }
        if local == nil {
            local = LocalTracker(library: localLibrary, save: saveLibrary)
            outbox = TrackingOutbox(store: store)
        }

        if let key = tmdbKey {
            let tmdb = TMDBClient(credential: key, language: settings.metadata.language, region: settings.metadata.region, includeAdult: settings.metadata.includeAdult, http: http)
            if catalog == nil || catalog?.tmdb.credential != key || catalog?.tmdb.language != tmdb.language || catalog?.tmdb.region != tmdb.region
                || catalog?.tmdb.includeAdult != tmdb.includeAdult {
                catalog = CatalogService(tmdb: tmdb, cache: cache)
            }
        } else {
            catalog = nil
        }

        if let id = traktClientID {
            // A refreshed token goes up at once, since the old refresh token stops working; and before spending one,
            // ask Sync whether another device already did.
            trakt = TraktClient(clientID: id, clientSecret: traktClientSecret, token: credentials.traktToken, http: http, onTokenChange: { [weak self] token in
                Task { @MainActor in
                    self?.credentials.traktToken = token
                    self?.syncNow()
                }
            }, tokenBeforeRefresh: { [weak self] current in
                await self?.traktTokenAfterPull(current)
            })
        } else {
            trakt = nil
        }
        if let id = simklClientID {
            // The library as Simkl last had it is kept, so a sync only asks what changed. On the queue everything else is saved on:
            // a client made right after the last one saved must read what that one wrote.
            let store = self.store
            simkl = SimklClient(clientID: id, token: credentials.simklToken, http: http, onTokenChange: { [weak self] token in
                Task { @MainActor in
                    self?.credentials.simklToken = token
                    self?.syncNow()
                }
            }, version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0", recall: {
                Self.persistence.sync { store.load(SimklLibrary.self, "simkl") }
            }, remember: { library in
                Self.persistence.async { if let library { store.save(library, "simkl") } else { store.remove("simkl") } }
            })
        } else {
            simkl = nil
        }
        mdblist = credentials.mdblistAPIKey?.nonEmpty.map { MDBListClient(apiKey: $0, http: http) }
        PosterEnhancer.rpdbKey = settings.metadata.posterEnhancement == .rpdb ? credentials.rpdbAPIKey?.nonEmpty : nil
        mediaServers = settings.mediaServers.servers.filter(\.enabled).map(makeServerClient)
        vodProviderCache = [:]

        let catalog = self.catalog, mdblist = self.mdblist, trakt = self.trakt
        Task { await catalog?.update(mdblist: mdblist, trakt: trakt) }
    }

    func makeServerClient(_ config: MediaServerConfig) -> MediaServerClient {
        switch config.kind {
        case .jellyfin, .emby: return JellyfinClient(config: config, deviceID: deviceID, deviceName: Platform.deviceName, decodesAV1: Platform.decodesAV1, http: http)
        case .plex: return PlexClient(config: config, clientIdentifier: deviceID, decodesAV1: Platform.decodesAV1, http: http)
        }
    }

    /// Fetches the custom rating icons (kept for a day). Without a URL, or if the file is unusable, the built-in badges stay.
    func loadRatingIconPack() async {
        guard let url = settings.metadata.ratingIconPackURL else { ratingIconPack = nil; return }
        let http = self.http
        let data = try? await cache.cached("rating-icons:\(url.absoluteString)", maxAge: 24 * 3600) { () async throws -> Data in
            let (data, _) = try await http.data(HTTPRequest(url: url))
            _ = try RatingIconPack.decode(data)
            return data
        }
        guard url == settings.metadata.ratingIconPackURL else { return }
        ratingIconPack = data.flatMap { try? RatingIconPack.decode($0) }
    }

    #if DEBUG
    /// Stands in for Trakt in the player check, so losing the connection can be tried without an account.
    @ObservationIgnored var trackerForCheck: TrackingService?
    #endif
    var tracker: TrackingService {
        #if DEBUG
        if let trackerForCheck { return trackerForCheck }
        #endif
        switch settings.account.tracker {
        case .trakt:
            if let trakt, credentials.traktToken != nil { return trakt }
        case .simkl:
            if let simkl, credentials.simklToken != nil { return simkl }
        case .mdblist:
            if let key = credentials.mdblistAPIKey?.nonEmpty { return KeyedSyncClient.mdblist(apiKey: key, http: http) }
        case .publicMetaDB:
            if let key = credentials.publicMetaDBAPIKey?.nonEmpty { return KeyedSyncClient.publicMetaDB(baseURL: settings.account.publicMetaDBBaseURL, apiKey: key, http: http) }
        case .local:
            break
        }
        return local
    }

    func listService(for destination: ListDestination) -> ListService {
        switch destination {
        case .trakt:
            if let trakt, credentials.traktToken != nil { return trakt }
        case .simkl:
            if let simkl, credentials.simklToken != nil { return simkl }
        case .mdblist:
            if let key = credentials.mdblistAPIKey?.nonEmpty { return KeyedSyncClient.mdblist(apiKey: key, http: http) }
        case .publicMetaDB:
            if let key = credentials.publicMetaDBAPIKey?.nonEmpty { return KeyedSyncClient.publicMetaDB(baseURL: settings.account.publicMetaDBBaseURL, apiKey: key, http: http) }
        case .mediaServer, .local:
            break
        }
        return local
    }

    /// Destinations offered in the pickers, based on what's configured.
    var availableListDestinations: [ListDestination] {
        var out: [ListDestination] = [.local]
        if credentials.traktToken != nil { out.append(.trakt) }
        if credentials.simklToken != nil { out.append(.simkl) }
        if credentials.mdblistAPIKey?.nonEmpty != nil { out.append(.mdblist) }
        if credentials.publicMetaDBAPIKey?.nonEmpty != nil { out.append(.publicMetaDB) }
        return out
    }

    func showToast(_ message: String) {
        toast = message
        Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if toast == message { toast = nil }
        }
    }

    // MARK: Local library persistence

    func rebuildRewatchIndex() {
        rewatchesByKey = Dictionary(localLibrary.rewatches.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
    }

    func scheduleSpotlightRefresh() {
        spotlightTask?.cancel()
        spotlightTask = Task(priority: .utility) { [weak self] in
            await self?.refreshSpotlight()
        }
    }

    func scheduleSnapshotPublish() {
        snapshotTask?.cancel()
        snapshotTask = Task(priority: .utility) { [weak self] in
            await self?.publishSnapshot()
        }
    }

    private func localLibraryDidChange(_ library: LocalLibrary) {
        let before = localLibrary
        localLibrary = library
        rebuildRewatchIndex()
        // The library carries every title's details, so encoding it is too slow for the main thread.
        let store = self.store
        Self.persistence.async { store.save(library, "library") }
        if settings.account.tracker == .local || settings.account.watchlistDestination == .local || settings.account.favouritesDestination == .local {
            applyLocalLists()
        }
        scheduleCloudPush()
        noteAccountLibraryChange(from: before, to: library)
    }

    func applyLocalLists() {
        if settings.account.watchlistDestination == .local { watchlistKeys = localLibrary.watchlist.map(\.key) }
        if settings.account.favouritesDestination == .local { favouriteKeys = localLibrary.favourites.map(\.key) }
    }

    // MARK: iCloud

    private func observeCloud() {
        #if os(iOS) || os(macOS) || os(tvOS)
        guard cloudObserver == nil else { return }
        cloudObserver = NotificationCenter.default.addObserver(forName: UbiquitousKeyValueStore.didChangeExternally, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.settings.sync.iCloudEnabled else { return }
                self.pullFromCloud(silent: true)
            }
        }
        #endif
    }

    func scheduleCloudPush() {
        guard settings.sync.iCloudEnabled else { return }
        cloudPushTask?.cancel()
        cloudPushTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled, let self else { return }
            guard self.settings.sync.iCloudEnabled else { return }
            let cloud = self.cloud
            let settingsSnapshot = self.settings
            let librarySnapshot = self.localLibrary
            let changedAt = self.settings.sync.cloudChangeWaitingSince
            let wrote = await withCheckedContinuation { continuation in
                Self.persistence.async {
                    do {
                        try cloud.push(settings: settingsSnapshot, library: librarySnapshot, includeLibrary: true, includeSettings: changedAt != nil)
                        continuation.resume(returning: true)
                    } catch {
                        continuation.resume(returning: false)
                    }
                }
            }
            guard !Task.isCancelled else { return }
            if wrote {
                // Unless something else was changed while it went up.
                if self.settings.sync.cloudChangeWaitingSince == changedAt { self.settings.sync.cloudChangeWaitingSince = nil }
                self.cloudWriteFailed = false
                self.settings.sync.lastCloudSync = Date()
            } else {
                self.cloudWriteFailed = true
            }
        }
    }

    func pushToCloud() {
        cloudPushTask?.cancel()
        do {
            try cloud.push(settings: settings, library: localLibrary, includeLibrary: true)
            settings.sync.cloudChangeWaitingSince = nil
            cloudWriteFailed = false
            settings.sync.lastCloudSync = Date()
            showToast("Pushed to iCloud")
        } catch {
            cloudWriteFailed = true
            showToast("iCloud push failed: \(error.localizedDescription)")
        }
    }

    func pullFromCloud(silent: Bool = false) {
        var snapshot = cloud.pull()
        // An automatic pull must not undo a settings change that is still waiting to go up.
        if silent { snapshot = snapshot.keepingSettings(changedAt: settings.sync.cloudChangeWaitingSince) }
        if snapshot.settings != nil { settings.sync.cloudChangeWaitingSince = nil }
        let (newSettings, _) = CloudSync.apply(snapshot, settings: settings, library: localLibrary)
        applyingCloud = true
        if newSettings != settings { settings = newSettings }
        applyingCloud = false
        // A server only this device had was kept, and the others don't know it yet.
        if let servers = snapshot.mediaServers, Set(newSettings.mediaServers.servers.map(\.id)) != Set(servers.map(\.id)) {
            settings.sync.cloudChangeWaitingSince = Date()
            scheduleCloudPush()
        }
        // Merged where the library lives, so a change made a moment ago isn't lost to a merge of the older mirror.
        let cloudLibrary = CloudSync.cloudLibrary(snapshot)
        Task { await local.merge(cloudLibrary) }
        settings.sync.lastCloudSync = Date()
        if !silent { showToast("Pulled from iCloud") }
    }
}

/// `Result(catching:)` for async work, so `async let` can collect failures without throwing.
func resultOf<T>(_ operation: () async throws -> T) async -> Result<T, Error> {
    do { return .success(try await operation()) } catch { return .failure(error) }
}

extension String {
    var nonEmpty: String? {
        let t = trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }
}

/// Numbers saves in the order they are made, from whichever thread makes them.
final class SaveOrder: @unchecked Sendable {
    private let lock = NSLock()
    private var last = 0
    func next() -> Int { lock.withLock { last += 1; return last } }
}

