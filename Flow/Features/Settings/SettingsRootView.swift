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

    var systemImage: String {
        switch self {
        case .general: return "gearshape"
        case .account: return "person.crop.circle"
        case .shelves: return "square.grid.2x2"
        case .mediaServers: return "server.rack"
        case .webDAV: return "externaldrive.connected.to.line.below"
        case .liveTV: return "tv.and.mediabox"
        case .sources: return "list.number"
        case .dataStorage: return "internaldrive"
        case .shareSetup: return "square.and.arrow.up"
        case .importSetup: return "square.and.arrow.down"
        case .playback: return "play.circle"
        case .subtitles: return "captions.bubble"
        case .metadata: return "text.magnifyingglass"
        case .about: return "info.circle"
        case .sourceAppearance: return "textformat"
        case .apiKeys: return "key"
        case .addons: return "puzzlepiece.extension"
        case .sync: return "arrow.triangle.2.circlepath"
        case .syncPairing: return "qrcode"
        case .syncJoin: return "arrow.down.circle"
        case .accountCreate: return "person.crop.circle.badge.plus"
        case .accountLogIn: return "arrow.right.circle"
        case .accountNumber: return "number"
        }
    }

    /// Icon tile colour, iOS Settings–style.
    var tint: Color {
        switch self {
        case .general: return .gray
        case .account: return .blue
        case .shelves: return .indigo
        case .mediaServers: return .purple
        case .webDAV: return .teal
        case .liveTV: return .red
        case .sources: return .orange
        case .dataStorage: return .green
        case .shareSetup: return .cyan
        case .importSetup: return .mint
        case .playback: return .pink
        case .subtitles: return .yellow
        case .metadata: return .brown
        case .about: return .gray
        case .sourceAppearance: return .orange
        case .apiKeys: return .blue
        case .addons: return .purple
        case .sync: return .teal
        case .syncPairing, .syncJoin: return .teal
        case .accountCreate, .accountLogIn, .accountNumber: return .blue
        }
    }

    /// Whether this build has the page: the App Store build has no stream add-ons.
    var isOffered: Bool { self != .addons || Distribution.app.offersAddons }

    /// Words that make a page show up in Search Settings. The App Store build's leave out add-ons and debrid.
    var keywords: String {
        guard Distribution.app.offersAddons else {
            switch self {
            case .sources: return "order sort filter result cap source limit resolution hdr sdr dolby vision audio language timeout library only size prefetch remember last source best match"
            case .sync: return "marquee flow sync devices share keys api keys sideload sideloaded iphone ipad mac apple tv website cloudflare worker kv pairing link qr code key encrypted end-to-end trakt simkl servers subtitles languages without icloud move to an account marquee account"
            case .addons: return ""
            default: return fullKeywords
            }
        }
        return fullKeywords
    }

    private var fullKeywords: String {
        switch self {
        case .general: return "appearance theme themes colour color palette studio admit one index opening night red gold blue ticket accent system light dark start tab opening tab tab order app icon notifications episodes matches poster titles hero top pick lead haptics specials season spoilers blur episodes left remaining"
        case .account: return "marquee flow account number 16 digit create account log in login log out delete account sync now library watchlist history progress resume ratings settings devices trakt simkl mdblist publicmetadb tracking scrobble while watching share watch progress sync interval favourites sign in account server qr code pairing link key encrypted end-to-end"
        case .shelves: return "home rows discover lists reorder top pick lead hero rotate rotation automatic carousel turn slideshow auto advance"
        case .mediaServers: return "jellyfin emby plex server badge artwork rename name webdav nas share files"
        case .webDAV: return "webdav nas share files"
        case .liveTV: return "iptv m3u xtream epg channels guide sports spoilers scores channel thesportsdb"
        case .sources: return "addons aiostreams order sort filter result cap source limit resolution hdr sdr dolby vision audio language timeout library only debrid quality size prefetch remember last source best match"
        case .dataStorage: return "icloud sync push pull cache storage clear downloads export tracking share qr backup import restore"
        case .shareSetup: return "export qr share backup"
        case .importSetup: return "import restore qr"
        case .playback: return "resolution autoplay skip intro credits resume audio external player infuse vlc pip volume boost loud dialogue dts truehd lossless opus vorbis pcm flac decode codec wma alac wavpack mp2 dolby vision hdr speed sleep timer seek up next rotate player engine built-in decoder mpv vlc libmpv avi xvid divx mpeg-2 mpeg2 vc-1 wmv vp9 vp8 flv ogg vob hi10p av1"
        case .subtitles: return "subtitles captions language size color colour sync offset subtitle delay font edge outline background position ass styling auto-sync forced sdh weight opacity"
        case .metadata: return "tvdb tmdb themoviedb key optional trending explore calendar cast episode source time zone unreleased language api key ratings imdb rotten tomatoes metacritic letterboxd rpdb rating posters reviews comments region adult find sources early prefetch on detail view"
        case .about: return "version licenses licences open source ffmpeg"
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
    /// (Leave Demo, or the account card), as if Settings had been opened afresh.
    @State private var openedPage: SettingsPage?
    @FocusState private var focusedPage: SettingsPage?
    #endif

    var body: some View {
        FilmList {
            if query.isEmpty {
                if model.isDemo {
                    Section {
                        VStack(alignment: .leading, spacing: Theme.Space.s) {
                            Text("You're exploring sample data").font(Theme.Typeface.rowTitle)
                            Text("Nothing here touches your accounts. Leave the demo to set Marquee up with your own sources.")
                                .font(Theme.Typeface.caption)
                                .foregroundStyle(Theme.Palette.muted)
                            Button { model.showSettings = false; model.setDemoMode(false) } label: {
                                Label("Leave Demo", systemImage: "rectangle.portrait.and.arrow.right")
                            }
                            .buttonStyle(GlassButtonStyle(compact: true))
                            .accessibilityLabel("Leave Demo")
                        }
                        .padding(.vertical, Theme.Space.xs)
                    }
                }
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
                        Label { Text("Source Code & Issues") } icon: {
                            SettingsIcon(systemImage: "chevron.left.forwardslash.chevron.right", tint: SettingsPage.about.tint)
                        }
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
                Task { @MainActor in
                    for delay in [150, 300, 450, 600] {
                        try? await Task.sleep(for: .milliseconds(delay))
                        guard model.settingsPath.isEmpty else { return }
                        if focusedPage == page { return }
                        focusedPage = page
                    }
                }
            }
        }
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
            #if os(tvOS)
            // tvOS sets a Label's icon right against its title.
            HStack(spacing: 22) {
                SettingsIcon(systemImage: page.systemImage, tint: page.tint)
                Text(page.title).foregroundStyle(.primary)
            }
            #else
            Label {
                Text(page.title)
            } icon: {
                SettingsIcon(systemImage: page.systemImage, tint: page.tint)
            }
            #endif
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
            Label(title, systemImage: "qrcode").foregroundStyle(.primary)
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
struct OptionalTextField: View {
    let title: String
    @Binding var text: String?
    var secure = false
    var prompt: String = ""

    var body: some View {
        let binding = Binding<String>(get: { text ?? "" }, set: { text = $0.isEmpty ? nil : $0 })
        Group {
            if secure {
                SecureField(title, text: binding, prompt: Text(prompt.isEmpty ? title : prompt))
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
    var body: some View {
        FilmList {
            Section {
                VStack(spacing: 8) {
                    Wordmark(size: 34)
                        .padding(.horizontal, Theme.Space.l)
                        .padding(.vertical, Theme.Space.m)
                        .padding(.bottom, 4)
                    Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0")")
                        .font(Theme.Typeface.caption)
                        .foregroundStyle(Theme.Palette.muted)
                }
                .frame(maxWidth: .infinity)
                .padding()
            }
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
        Label {
            Text(page.title)
        } icon: {
            SettingsIcon(systemImage: page.systemImage, tint: page.tint)
        }
        .tag(page)
        .accessibilityIdentifier("settings-row-\(page.rawValue)")
    }
}
#endif

/// A page's symbol in a small rounded square on the quiet surface, as every list row in the app leads. The tint is
/// kept for callers but not drawn: the only colours are the theme's.
struct SettingsIcon: View {
    let systemImage: String
    let tint: Color

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 14 * Theme.scale, weight: .semibold))
            .foregroundStyle(Platform.isTV ? .primary : Theme.Palette.fg)
            .frame(width: 29 * Theme.scale, height: 29 * Theme.scale)
            .background(Theme.Palette.tint2, in: RoundedRectangle(cornerRadius: Theme.Radius.icon * 0.85, style: .continuous))
    }
}

