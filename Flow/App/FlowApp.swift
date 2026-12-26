import SwiftUI
import Combine
import FlowKit

@main
struct FlowApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor(FlowAppDelegate.self) private var appDelegate
    #endif
    /// Before the model, which reads everything the app has saved: a crash in there is one worth hearing about.
    private let launchedAt = Diagnostics.begin()
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        #if DEBUG && !os(macOS)
        BrowseCheck.begin()
        #endif
        Theme.Typeface.register()
        NotificationScheduler.install()
        #if os(iOS)
        FilmAppearance.install()
        TabBarStyle.install()
        #endif
        #if canImport(UIKit)
        if UITestMode.isActive { UIView.setAnimationsEnabled(false) }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(\.font, Theme.Typeface.ambient)
                .tint(Theme.Palette.spot)
                .switchTint()
                .appearance(model.settings.general.appearance)
                .onOpenURL { url in model.handle(url: url) }
                .onChange(of: model.diagnosticScreen, initial: true) { _, screen in Diagnostics.shared.moved(to: screen) }
                .task(id: ObjectIdentifier(model)) {
                    model.applyDiagnostics(launchedAt: launchedAt)
                    Diagnostics.shared.moved(to: model.diagnosticScreen)
                    await model.start()
                    IntentInbox.drain(into: model)
                    model.scheduleNotificationRefresh(force: true)
                    #if os(iOS) || os(tvOS)
                    await AppIconSwitcher.sync(model.settings.general.appIcon)
                    #endif
                }
                .onChange(of: scenePhase) { _, phase in
                    model.appIsActive = phase == .active
                    if phase != .inactive { Diagnostics.shared.appChanged(isInFront: phase == .active) }
                    if phase == .active {
                        model.scheduleNotificationRefresh()
                        model.syncNow()
                        Task { await model.catchUpWithTracker() }
                        #if !os(tvOS)
                        // Not among the first things a launch does.
                        Task { try? await Task.sleep(for: .seconds(4)); DownloadManager.shared.noticeDeletedFiles() }
                        #endif
                        #if !APP_STORE
                        Task { await model.updates.lookIfDue() }
                        #endif
                    }
                    // Leaving mid-film must tell Trakt and Simkl where it stopped; coming back says it plays again.
                    if phase == .active { model.activePlayback?.appReturned() }
                    if phase == .background {
                        let left = model.activePlayback?.appLeft()
                        model.flushSettings(waits: true)
                        model.flushAccount(after: left)
                        model.sendDiagnosticsOnLeaving()
                    }
                }
                #if os(macOS)
                .opensSettingsOnRequest(model)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    model.activePlayback?.appWillTerminate()
                    Diagnostics.shared.quitting()
                    model.flushSettings(waits: true)
                }
                #endif
                // Back online: what was done without a connection goes up now, and what other devices did comes down.
                .onChange(of: Connection.shared.isOffline) { _, offline in
                    guard !offline, model.appIsActive else { return }
                    model.syncNow()
                    Task { await model.catchUpWithTracker() }
                }
                // Results land while Flow is open, so look for new ones every few minutes.
                .task(id: model.settings.general.matchResultNotifications) {
                    guard model.settings.general.matchResultNotifications else { return }
                    while !Task.isCancelled {
                        try? await Task.sleep(nanoseconds: 300_000_000_000)
                        await model.refreshMatchResults()
                    }
                }
                // Another device's changes arrive while Flow is open, so look every five minutes.
                .task(id: model.syncPairing?.keyText) {
                    guard model.syncPairing != nil else { return }
                    while !Task.isCancelled {
                        try? await Task.sleep(nanoseconds: 300_000_000_000)
                        if model.appIsActive { await model.runSync() }
                    }
                }
                // The same for a Marquee Account, which also carries the library.
                .task(id: model.account?.number) {
                    guard model.account != nil else { return }
                    while !Task.isCancelled {
                        try? await Task.sleep(nanoseconds: 300_000_000_000)
                        if model.appIsActive { await model.runAccountSync() }
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: IntentInbox.arrived)) { _ in IntentInbox.drain(into: model) }
                .task(id: ObjectIdentifier(model)) {
                    if ScreenshotTour.isRequested { await ScreenshotTour.run(model) }
                    #if DEBUG
                    if PlayerCheck.isRequested { await PlayerCheck.run(model) }
                    #if !os(macOS)
                    FrameLog.start(model)
                    if BrowseCheck.isRequested { await BrowseCheck.run(model) }
                    #endif
                    #endif
                }
                .onContinueUserActivity(SystemIntegration.titleActivity) { activity in
                    if let key = SystemIntegration.key(from: activity) { model.open(key) }
                }
                #if !os(tvOS)
                .onContinueUserActivity("com.apple.corespotlightitem") { activity in
                    if let key = SystemIntegration.key(from: activity) { model.open(key) }
                }
                #endif
        }
        #if os(macOS)
        .defaultSize(width: 1280, height: 820)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Sync Now") { Task { await model.refreshLibrary(force: true) } }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
            }
            CommandMenu("Go") {
                ForEach(Array(model.settings.general.orderedTabs.enumerated()), id: \.element) { index, tab in
                    Button(tab.title) { model.go(to: tab) }
                        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
                }
                Divider()
                Button("Search") { model.go(to: .search) }
                    .keyboardShortcut("f", modifiers: .command)
                // AppKit leaves an unmodified key alone while a text field is being typed in, so "/" still types a slash there.
                Button("Search Titles") { model.focusSearch() }
                    .keyboardShortcut("/", modifiers: [])
                Button("Upcoming") { model.handle(url: IntentInbox.link("upcoming")) }
                    .keyboardShortcut("u", modifiers: .command)
                Button("Continue Watching") { Task { await model.resumeLatest() } }
                    .keyboardShortcut("p", modifiers: [.command, .option])
            }
        }
        #endif

        #if os(macOS)
        Settings {
            MacSettingsView()
                .environment(model)
                .frame(minWidth: 740, minHeight: 560)
                .appearance(model.settings.general.appearance)
        }
        // Title and toolbar share one bar; the default stacks them into a tall strip around a lone back button.
        .windowToolbarStyle(.unifiedCompact)
        #endif
    }
}

extension AppModel {
    /// flow://setup?d=… imports a shared setup; flow://account?n=…&s=… logs in to an account; flow://title/movie/603 opens a title.
    func handle(url: URL) {
        switch FlowLink(url: url) {
        case .title(let key): open(key)
        case .play(let key): Task { await playTitle(key) }
        case .resume: Task { await resumeLatest() }
        case .upcoming:
            activePlayback?.stop()
            selectedTab = .library
            paths[.library] = [.calendar]
        case .search(let query):
            selectedTab = .search
            searchText = query
        case .setup(let link): pendingImport = link
        case .sync(let link): pendingSyncLink = link
        case .account(let text):
            do {
                let link = try AccountLink.parse(text)
                pendingAccountLink = .open(link, accountLinkPlan(for: link))
            } catch {
                pendingAccountLink = .unreadable((error as? AccountLinkError)?.errorDescription ?? AccountLinkError.invalidLink.errorDescription!)
            }
        case nil: break
        }
    }

    /// The "/" shortcut, as on the website: open Search with the cursor in its field. Never while something is playing.
    func focusSearch() {
        guard activePlayback == nil else { return }
        selectedTab = .search
        searchFocusPending = true
    }

    /// Switches section, closing the player first so the choice is visible.
    func go(to tab: AppTab) {
        activePlayback?.stop()
        selectedTab = tab
    }

    /// From a widget or the Top Shelf: open the title, then play it (resuming if there's progress).
    func playTitle(_ key: MediaKey) async {
        guard let item = await lookupItem(key) else {
            showToast("Couldn't open that title. Check your connection and try again.")
            return
        }
        // Navigating here, not through open(key), so its own load can't land after play and close the picker.
        open(item)
        // A link can be what opened the app. Before the library has loaded, a film left partway looks like one never started.
        await wait(upTo: 5) { self.continueWatchingIsBuilt }
        if let entry = continueWatching.first(where: { $0.key == key }) {
            offerResume(item, entry: entry, action: .resume)
        } else {
            await play(item)
        }
    }

    func wait(upTo seconds: Double, until ready: () -> Bool) async {
        let deadline = Date().addingTimeInterval(seconds)
        while !ready(), Date() < deadline { try? await Task.sleep(nanoseconds: 100_000_000) }
    }

    /// Picks up the most recent thing in Continue Watching, exactly where it was left.
    func resumeLatest() async {
        // A link can arrive as the app opens (a widget, a shortcut, the Mac menu at launch). Until the library has loaded,
        // Continue Watching is empty and this would say there is nothing to continue; and a sheet asked for while the
        // window is still coming forward never appears. So wait for both, briefly.
        await wait(upTo: 20) { self.continueWatchingIsBuilt }
        if !appIsActive {
            await wait(upTo: 3) { self.appIsActive }
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
        guard let entry = continueWatching.first, let item = await hydrate([entry.key]).first else {
            showToast("Nothing to continue")
            return
        }
        offerResume(item, entry: entry, action: .resume)
    }
}
