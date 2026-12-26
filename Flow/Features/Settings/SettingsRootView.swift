import SwiftUI
import FlowKit

enum SettingsPage: String, Hashable, CaseIterable, Identifiable {
    case general, account, shelves, mediaServers, webDAV, liveTV, sources, dataStorage, shareSetup, importSetup
    case playback, subtitles, metadata, about
    case sourceAppearance, apiKeys, addons
    case sync, syncPairing, syncJoin
    case accountCreate, accountLogIn, accountNumber

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .account: return "Account"
        case .shelves: return "Shelves"
        case .mediaServers: return "Media Servers"
        case .webDAV: return "WebDAV"
        case .liveTV: return "Live TV"
        case .sources: return "Sources"
        case .dataStorage: return "Data & Storage"
        case .shareSetup: return "Share Setup"
        case .importSetup: return "Import Setup"
        case .playback: return "Playback"
        case .subtitles: return "Subtitles"
        case .metadata: return "Metadata"
        case .about: return "About"
        case .sourceAppearance: return "Source Appearance"
        case .apiKeys: return "API Keys"
        case .addons: return "Stream Add-ons"
        case .sync: return "Sync"
        case .syncPairing: return "Pairing Link"
        case .syncJoin: return "Join a Sync"
        case .accountCreate: return "Create Account"
        case .accountLogIn: return "Log In"
        case .accountNumber: return "Account Number"
        }
    }

    /// Whether this build has the page: the App Store build has no stream add-ons.
    var isOffered: Bool { self != .addons || Distribution.app.offersAddons }

    /// Words that make a page show up in Search Settings. The App Store build's leave out add-ons and debrid.
    var keywords: String {
        guard Distribution.app.offersAddons else {
            switch self {
            case .sources: return "order sort filter result cap source limit resolution hdr sdr dolby vision audio language timeout library only size prefetch autoplay auto play highest best quality remember last source best match"
            case .sync: return "marquee flow sync devices share keys api keys sideload sideloaded iphone ipad mac apple tv website cloudflare worker kv pairing link qr code key encrypted end-to-end trakt simkl servers subtitles languages without icloud move to an account marquee account"
            case .addons: return ""
            default: return fullKeywords
            }
        }
        return fullKeywords
    }

    private var fullKeywords: String {
        switch self {
        case .general: return "appearance theme themes colour color palette matinee black white leather marble brass silver rose brown sherbet lavender pistachio peach drive-in drive in pastel pink lilac purple violet sage linen boucle terrazzo pearl blue yellow green orange tangerine cherry accent system light dark start tab opening tab tab order app icon notifications episodes matches poster titles hero top pick lead haptics specials season spoilers blur episodes left remaining"
        case .account: return "marquee flow account number 16 digit create account log in login log out delete account sync now library watchlist history progress resume ratings settings devices trakt simkl mdblist publicmetadb tracking scrobble while watching share watch progress sync interval favourites sign in account server qr code pairing link key encrypted end-to-end"
        case .shelves: return "home rows discover lists reorder top pick language foreign lead hero rotate rotation automatic carousel turn slideshow auto advance"
        case .mediaServers: return "jellyfin emby plex server badge artwork rename name webdav nas share files"
        case .webDAV: return "webdav nas share files"
        case .liveTV: return "iptv m3u xtream epg channels guide sports spoilers scores channel thesportsdb"
        case .sources: return "addons aiostreams order sort filter result cap source limit resolution hdr sdr dolby vision audio language timeout library only debrid quality size prefetch autoplay auto play highest best quality remember last source best match"
        case .dataStorage: return "icloud sync push pull cache storage clear downloads download on cellular mobile data wi-fi wifi hotspot location files size limit automatic delete watched next episode smart export tracking share qr backup import restore diagnostics crash reports analytics"
        case .shareSetup: return "export qr share backup"
        case .importSetup: return "import restore qr"
        case .playback: return "resolution autoplay skip intro credits resume audio external player infuse vlc pip volume boost loud dialogue dts truehd lossless opus vorbis pcm flac decode codec wma alac wavpack mp2 dolby vision hdr speed sleep timer seek up next rotate player engine built-in decoder mpv vlc libmpv avi xvid divx mpeg-2 mpeg2 vc-1 wmv vp9 vp8 flv ogg vob hi10p av1"
        case .subtitles: return "subtitles captions language size color colour sync offset subtitle delay font edge outline background position ass styling auto-sync forced sdh weight opacity"
        case .metadata: return "tvdb tmdb themoviedb key optional trending explore calendar cast episode source time zone unreleased language api key ratings imdb rotten tomatoes metacritic letterboxd rpdb rating posters reviews comments region adult find sources early prefetch on detail view"
        case .about:
            #if APP_STORE
            return "version licenses licences open source ffmpeg"
            #else
            return "version licenses licences open source ffmpeg update updates new beta altstore sidestore flarestore"
            #endif
        case .sourceAppearance: return "badges formatting title"
        case .apiKeys: return "keys opensubtitles subdl subsource wyzie introdb"
        case .addons: return "stremio manifest addon"
        case .sync: return "marquee flow sync devices share keys api keys sideload sideloaded iphone ipad mac apple tv website cloudflare worker kv pairing link qr code key encrypted end-to-end trakt simkl add-ons servers subtitles languages without icloud move to an account marquee account"
        case .syncPairing: return "qr code pairing link share copy sync key join another device"
        case .syncJoin: return "join sync pairing link paste key server token"
        case .accountCreate: return "marquee account create new account number 16 digit write down"
        case .accountLogIn: return "marquee account log in login sign in account number 16 digit"
        // Opened from the account pages, with nothing of its own to search for.
        case .accountNumber: return ""
        }
    }

    static let appSection: [SettingsPage] = [.general, .shelves, .playback, .subtitles]
    static let contentSection: [SettingsPage] = [.sources, .mediaServers, .liveTV, .metadata]
    static let accountDataSection: [SettingsPage] = [.account, .dataStorage]

    #if os(macOS)
    static let macSidebarSections: [SettingsPage] = appSection + contentSection + accountDataSection + [.about]
    #endif
}

struct SettingsRootView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    #if os(tvOS)
    /// The page last opened, so Menu brings focus back to its row: the list otherwise handed it to its first button
    /// (the account card), as if Settings had been opened afresh.
    @State private var openedPage: SettingsPage?
    @FocusState private var focusedPage: SettingsPage?
    @State private var restoring: Task<Void, Never>?
    #endif

    var body: some View {
        FilmList {
            if query.isEmpty {
                if let profile = model.profile, model.settings.account.tracker != .local {
                    Section {
                        NavigationLink(value: Route.settings(.account)) {
                            HStack(spacing: 12) {
                                RemoteImage(url: profile.avatarURL)
                                    .overlay { if profile.avatarURL == nil { Image(systemName: "person.fill") } }
                                    .frame(width: 44, height: 44)
                                    .background(Theme.Palette.tint2)
                                    .clipShape(Circle())
                                VStack(alignment: .leading) {
                                    Text(profile.displayName ?? profile.username).font(Theme.Typeface.rowTitle)
                                    // The service actually in use: a chosen tracker this build or device can't sign in to
                                    // (no client ID, no sign-in) falls back to this device, and the card said otherwise.
                                    let chosen = model.settings.account.tracker
                                    if model.tracker.kind == chosen {
                                        Text("Tracking with \(chosen.displayName)").font(Theme.Typeface.caption).foregroundStyle(Theme.Palette.muted)
                                    } else {
                                        Text("\(chosen.displayName) isn't set up here, so this device keeps track")
                                            .font(Theme.Typeface.caption).foregroundStyle(Theme.Palette.mark)
                                    }
                                }
                            }
                        }
                    }
                }
                Section { ForEach(SettingsPage.appSection) { row($0) } }
                Section { ForEach(SettingsPage.contentSection) { row($0) } }
                Section { ForEach(SettingsPage.accountDataSection) { row($0) } }
                Section {
                    row(.about)
                    #if os(tvOS)
                    TVSettingsWebLink(title: "Source Code & Issues", url: URL(string: "https://github.com/avinashgazula/flow")!)
                    #else
                    Link(destination: URL(string: "https://github.com/avinashgazula/flow")!) {
                        Text("Source Code & Issues")
                    }
                    #endif
                }
            } else {
                let matches = SettingsPage.allCases.filter(\.isOffered).filter {
                    $0.title.localizedCaseInsensitiveContains(query) || $0.keywords.localizedCaseInsensitiveContains(query)
                }
                if matches.isEmpty { Text("No settings match “\(query)”").foregroundStyle(Theme.Palette.muted) }
                ForEach(matches) { row($0) }
            }
        }
        #if os(tvOS)
        .tint(.primary)
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: model.settingsPath) { _, path in
            if case .settings(let page) = path.first {
                openedPage = page
            } else if path.isEmpty, let page = openedPage {
                // Once the list is back on screen: set while the page is still leaving, focus has nowhere to go, and tvOS
                // then gives it to the first button. The page can take a while to leave on a slow device, so the row
                // asks again until it has it, for up to a second and a half.
                restoring?.cancel()
                restoring = Task { @MainActor in
                    for delay in [150, 300, 450, 600] {
                        try? await Task.sleep(for: .milliseconds(delay))
                        guard !Task.isCancelled, model.settingsPath.isEmpty else { return }
                        if focusedPage == page { return }
                        focusedPage = page
                    }
                }
            }
        }
        // Once it has landed the remote is the viewer's: asking again pulled them back to the row they had just left.
        .onChange(of: focusedPage) { _, now in if now != nil, now == openedPage { restoring?.cancel() } }
        // Where focus starts when it comes back to the list without a row asking: the page just left (none before one has
        // been opened, so arriving from the tab bar is unchanged).
        .defaultFocus($focusedPage, openedPage)
        #else
        .navigationTitle("Settings")
        .inlineNavigationTitle()
        #endif
        #if !os(tvOS)
        // On TV a search field is a full on-screen keyboard parked above the content.
        .searchable(text: $query, prompt: "Search Settings")
        #endif
    }

    private func row(_ page: SettingsPage) -> some View {
        NavigationLink(value: Route.settings(page)) {
            Text(page.title).foregroundStyle(.primary)
        }
        .accessibilityIdentifier("settings-row-\(page.rawValue)")
        #if os(tvOS)
        .focused($focusedPage, equals: page)
        #endif
    }
}

#if os(tvOS)
/// Apple TV has no web browser. The address remains available even if a phone cannot scan the code.
struct TVSettingsWebLink: View {
    let title: String
    let url: URL

    var body: some View {
        NavigationLink {
            FilmList {
                VStack(spacing: Theme.Space.m) {
                    if let qr = QRCode.image(for: url.absoluteString) {
                        Text("Scan with your phone to open this page.")
                        qr.interpolation(.none).resizable().scaledToFit()
                            .frame(width: 280, height: 280)
                            .padding(Theme.Space.s)
                            .background(.white)
                            .accessibilityHidden(true)
                    }
                    Text(url.absoluteString).font(Theme.Typeface.caption)
                }
                .focusableOnTV()
            }
            .flowPageTitle(title)
        } label: {
            Text(title).foregroundStyle(.primary)
        }
    }
}
#endif

struct SettingsPageView: View {
    let page: SettingsPage

    var body: some View {
        Group {
            switch page {
            case .general: GeneralSettingsView()
            case .account: AccountSettingsView()
            case .shelves: ShelvesSettingsView()
            case .mediaServers: MediaServersSettingsView()
            case .webDAV: WebDAVSettingsView()
            case .liveTV: LiveTVSettingsView()
            case .sources: SourcesSettingsView()
            case .dataStorage: DataStorageView()
            case .shareSetup: ShareSetupView()
            case .importSetup: ImportSetupView()
            case .playback: PlaybackSettingsView()
            case .subtitles: SubtitleSettingsView()
            case .metadata: MetadataSettingsView()
            case .about: AboutView()
            case .sourceAppearance: SourceAppearanceView()
            case .apiKeys: APIKeysView()
            case .addons:
                #if APP_STORE
                SourcesSettingsView()
                #else
                AddonsSettingsView()
                #endif
            case .sync: SyncSettingsView()
            case .syncPairing: SyncPairingView()
            case .syncJoin: SyncJoinView()
            case .accountCreate: AccountCreateView()
            case .accountLogIn: AccountLogInView()
            case .accountNumber: AccountNumberView()
            }
        }
        #if os(tvOS)
        // Keep short choices on this screen. The automatic style can push an empty picker
        // from a form in a tab's navigation stack. Long lists have their own remote-friendly rows.
        .pickerStyle(.menu)
        .tint(.primary)
        #endif
        .flowPageTitle(page.title)
        .inlineNavigationTitle()
    }
}

/// A text field bound to an optional string, with a label above on tvOS-friendly layouts.
/// A text field that still says what it is once it is filled in. A field's own name is only its placeholder: with an answer in
/// it, a page of keys was a page of unnamed strings, and a hidden one was a blank row. The name moves up over the answer.
struct NamedField<Field: View>: View {
    let title: String
    let filled: Bool
    let shown: Binding<Bool>?
    let field: Field

    /// `shown` is for keys and passwords, which are dots until the eye beside them is pressed.
    init(_ title: String, filled: Bool, shown: Binding<Bool>? = nil, @ViewBuilder field: () -> Field) {
        self.title = title
        self.filled = filled
        self.shown = shown
        self.field = field()
    }

    var body: some View {
        #if os(tvOS)
        // Apple TV's fields are capsules of their own, so the name stands beside one.
        if filled { LabeledContent(name) { field } } else { field }
        #else
        // One field in both cases: swapped for another, it would lose the keyboard at the first letter.
        HStack(spacing: Theme.Space.s) {
            VStack(alignment: .leading, spacing: 2) {
                if filled {
                    Text(name).font(Theme.Typeface.caption).foregroundStyle(Theme.Palette.muted).accessibilityHidden(true)
                }
                field
            }
            if let shown, filled {
                Button { shown.wrappedValue.toggle() } label: {
                    Image(systemName: shown.wrappedValue ? "eye.slash" : "eye")
                        .foregroundStyle(Theme.Palette.muted)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                // Without a style of its own, the whole row would press it.
                .buttonStyle(.borderless)
                .accessibilityLabel((shown.wrappedValue ? "Hide " : "Show ") + name)
            }
        }
        #endif
    }

    /// "OpenSubtitles Username (optional)" was a hint for the empty field.
    private var name: String {
        title.replacingOccurrences(of: " (optional)", with: "").replacingOccurrences(of: " — optional", with: "")
    }
}

struct OptionalTextField: View {
    let title: String
    @Binding var text: String?
    var secure = false
    var prompt: String = ""
    @State private var shown = false
    @FocusState private var typing: Bool

    var body: some View {
        let binding = Binding<String>(get: { text ?? "" }, set: { text = $0.isEmpty ? nil : $0 })
        let filled = !(text ?? "").isEmpty
        NamedField(title, filled: filled, shown: secure ? $shown : nil) {
            if secure, !shown {
                SecureField(title, text: binding, prompt: Text(prompt.isEmpty ? title : prompt))
                    .font(filled ? Theme.Typeface.mask : Theme.Typeface.body)
                    #if !os(tvOS)
                    .focused($typing)
                    .foregroundStyle(filled && !typing ? Color.clear : Theme.Palette.fg)
                    // The system leaves a password's dots out of a screenshot, where the row then looks empty. As many for every
                    // key, so they don't say how long it is.
                    .overlay(alignment: .leading) {
                        if filled, !typing {
                            Text(verbatim: "••••••••••••").font(Theme.Typeface.mask).foregroundStyle(Theme.Palette.fg)
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
                    #endif
            } else {
                TextField(title, text: binding, prompt: Text(prompt.isEmpty ? title : prompt))
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
            }
        }
    }
}

struct AboutView: View {
    /// "Beta 59 · Version 1.0.0 (74)". The version stays the same through all the betas, and the build number, which reports carry, isn't the beta's.
    private static let version: String = {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = "Version \(info["CFBundleShortVersionString"] as? String ?? "1.0") (\(info["CFBundleVersion"] as? String ?? "1"))"
        guard let name = info["FlowReleaseName"] as? String, !name.isEmpty else { return version }
        return "\(name) · \(version)"
    }()

    var body: some View {
        FilmList {
            Section {
                VStack(spacing: 8) {
                    Wordmark(size: 34)
                        .padding(.horizontal, Theme.Space.l)
                        .padding(.vertical, Theme.Space.m)
                        .padding(.bottom, 4)
                    Text(Self.version)
                        .font(Theme.Typeface.caption)
                        .foregroundStyle(Theme.Palette.muted)
                }
                .frame(maxWidth: .infinity)
                .padding()
                // Where the page opens. Without it the remote went to the first link below, which scrolled the name off.
                .focusableOnTV()
            }
            #if !APP_STORE
            UpdateSettingsSection()
            #endif
            Section(film: "Data Providers") {
                Text("Metadata and images from TMDB. This product uses the TMDB API but is not endorsed or certified by TMDB.")
                Text("Episode data from TheTVDB. Ratings via MDBList. Sports data from TheSportsDB.")
            }
            .font(Theme.Typeface.reading)
            Section(film: "Privacy") {
                NavigationLink("Privacy Policy") { MarqueePrivacyView() }
            }
            Section(film: "Licences") {
                NavigationLink("Open Source Licences") { LicencesView() }
            }
            Section(film: "Content") {
                Text("Marquee does not host or provide any content. It plays media from servers, shares\(Distribution.app.offersAddons ? ", providers and add-ons" : " and providers") that you configure and are responsible for.")
                    .font(Theme.Typeface.reading)
                    // The last thing on the page: with nothing here to move to, the remote couldn't scroll it into view.
                    .focusableOnTV()
            }
        }
    }
}

#if os(macOS)
/// macOS Settings window: sidebar list of consolidated sections beside the active page.
struct MacSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var selection: SettingsPage? = .general

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(selection: $selection) {
                Section("App") {
                    ForEach(SettingsPage.appSection) { sidebarRow($0) }
                }
                Section("Content & Sources") {
                    ForEach(SettingsPage.contentSection) { sidebarRow($0) }
                }
                Section("Account & Data") {
                    ForEach(SettingsPage.accountDataSection) { sidebarRow($0) }
                }
                Section("About") {
                    sidebarRow(.about)
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 250)
        } detail: {
            NavigationStack(path: $model.settingsPath) {
                SettingsPageView(page: selection ?? .general)
                    .flowDestinations()
            }
        }
        .onChange(of: selection) { _, _ in
            model.settingsPath = []
        }
    }

    private func sidebarRow(_ page: SettingsPage) -> some View {
        Text(page.title)
            .tag(page)
            .accessibilityIdentifier("settings-row-\(page.rawValue)")
    }
}
#endif
