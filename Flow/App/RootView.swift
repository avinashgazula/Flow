import SwiftUI
import FlowKit
#if os(iOS)
import UIKit
#endif

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// What opens as a sheet, or a screen of its own on Apple TV: the choices. Elsewhere something that starts at once has the
    /// opening instead.
    private var resumeSheet: Binding<ResumeRequest?> {
        Binding(get: {
            #if os(tvOS)
            model.resumeRequest
            #else
            model.resumeRequest.flatMap { $0.startsAtOnce ? nil : $0 }
            #endif
        }, set: { model.resumeRequest = $0 })
    }

    #if !APP_STORE
    /// A new version waits until nothing else is open: it never comes over a film or something being chosen.
    private var announcesUpdate: Bool {
        model.updates.isAnnounced && model.updates.available != nil && !model.needsOnboarding && !model.previewOnboarding && !model.showSettings
            && model.activePlayback == nil && model.resumeRequest == nil && model.sourcePickerRequest == nil
            && model.pendingImport == nil && model.pendingSyncLink == nil && model.pendingAccountLink == nil
    }
    #endif

    private struct Opening {
        let item: MediaItem
        let episode: EpisodeRef?
        let progress: PlaybackProgress?
        var session: PlaybackSession?
    }

    /// What is being opened: something resumed, while its source is looked for, then the player until its first picture.
    private var nowOpening: Opening? {
        if let request = model.resumeRequest, request.startsAtOnce {
            return Opening(item: request.item, episode: request.entry.episode, progress: request.entry.progress)
        }
        if let session = model.activePlayback, case .connecting = session.phase {
            let request = session.request
            return Opening(item: request.item, episode: request.episodeRef, progress: model.progress(for: request.item, episode: request.episodeRef), session: session)
        }
        return nil
    }

    #if !os(tvOS)
    /// Goes by what is there when it is pressed. A source found a moment before had already become the player, with the screen
    /// yet to say so: the press ended a search that was over, and the film played on.
    private func closeOpening(_ item: MediaItem) {
        model.resumeRequest = nil
        if let session = model.activePlayback, session.request.item.id == item.id { session.stop() }
    }

    /// Always the same view for the same title, so what it is showing carries on when the search ends and the player begins.
    private func opening(_ item: MediaItem, _ episode: EpisodeRef?, _ progress: PlaybackProgress?, _ session: PlaybackSession?, close: @escaping () -> Void) -> some View {
        PlayerOpening(item: item, episode: episode, progress: progress, session: session, close: close)
            .id("\(item.id)-\(episode?.code ?? "")")
            // The film is already playing underneath: this only has to get out of its way.
            .transition(.asymmetric(insertion: .identity, removal: .opacity.animation(.easeOut(duration: 0.3))))
            .zIndex(21)
    }
    #endif

    var body: some View {
        @Bindable var model = model
        ZStack(alignment: .top) {
            if model.needsOnboarding || model.previewOnboarding {
                OnboardingView()
            } else {
                shell
                    .disabled(model.activePlayback != nil)
                    .accessibilityHidden(model.activePlayback != nil)
            }
            if let session = model.activePlayback {
                // The player is a layer, not a modal, so it never races sheet dismissals.
                PlayerView(session: session)
                    .darkScope()
                    #if os(iOS)
                    // The picture runs edge to edge on its own; the controls keep clear of the Dynamic Island and home indicator.
                    .ignoresSafeArea(.keyboard)
                    #else
                    .ignoresSafeArea()
                    #endif
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 1.02)))
                    .zIndex(20)
            }
            #if !os(tvOS)
            // One screen from the tap to the film. It used to be a sheet that found a source and then the player's own loading
            // screen: an iPhone turned for the player, back for the sheet still leaving, and then for the player again.
            if let request = model.resumeRequest, request.startsAtOnce {
                ResumeView(request: request, isUnderOpening: true)
                    .id(request.id)
                    .opacity(0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .zIndex(20)
            }
            // The same view for the search and for the player's loading: as two, the logo went out and came in between them.
            if let now = nowOpening {
                opening(now.item, now.episode, now.progress, now.session) { closeOpening(now.item) }
            }
            #endif
            Group {
                if let toast = model.toast {
                    ToastView(message: toast).padding(.top, 8)
                }
            }
            .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.35), value: model.toast)
            .zIndex(30)
        }
        .animation(Theme.Motion.gentle, value: model.activePlayback?.id)
        #if os(iOS)
        // The phone turned for the opening. Closed before there was a player to turn it back, or handed to another app's, it
        // left Home lying on its side.
        .onChange(of: model.resumeRequest == nil && model.activePlayback == nil) { _, nothingOpen in
            if nothingOpen { OrientationLock.restore() }
        }
        // The player listens for a keyboard's shortcuts. Let go here, while it is still on the screen: asked once it had gone, iOS
        // kept its place, and brought up the on-screen keyboard for it when a menu next opened.
        .onChange(of: model.activePlayback == nil) { _, closed in
            guard closed else { return }
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
        #endif
        #if os(macOS)
        // From the click on, not from when there is a player: the toolbar lay over the opening while a source was looked for.
        .toolbar(model.activePlayback == nil && nowOpening == nil ? .automatic : .hidden, for: .windowToolbar)
        #endif
        .flowModal(isPresented: Binding(get: { model.pendingImport != nil }, set: { if !$0 { model.pendingImport = nil } })) {
            NavigationStack { ImportSetupView() }
                .switchTint()
                .environment(model)
        }
        .flowModal(isPresented: Binding(get: { model.pendingSyncLink != nil }, set: { if !$0 { model.pendingSyncLink = nil } })) {
            NavigationStack { SyncJoinView(initialLink: model.pendingSyncLink, isSheet: true) }
                .switchTint()
                .environment(model)
        }
        .flowModal(isPresented: Binding(get: { model.pendingAccountLink != nil }, set: { if !$0 { model.pendingAccountLink = nil } })) {
            if let pending = model.pendingAccountLink {
                NavigationStack { AccountLinkView(pending: pending) }
                    .switchTint()
                    .environment(model)
            }
        }
        #if !APP_STORE
        .flowModal(isPresented: Binding(get: { announcesUpdate }, set: { if !$0 { model.updates.isAnnounced = false } })) {
            if let update = model.updates.available {
                UpdateView(update: update).environment(model).largeSheetOnPad()
            }
        }
        #endif
        .flowModal(item: resumeSheet) { request in
            ResumeView(request: request)
                .id(request.id)
                .environment(model)
                .largeSheetOnPad()
        }
        .flowModal(item: $model.sourcePickerRequest) { request in
            SourcePickerView(request: request, start: model.sourcePickerStart, waits: model.sourcePickerWaits)
                .environment(model)
                .largeSheetOnPad()
        }
        #if !os(macOS)
        .flowModal(isPresented: Binding(get: { model.showSettings && !model.settingsInTab }, set: { model.showSettings = $0 })) {
            NavigationStack(path: $model.settingsPath) {
                SettingsRootView()
                    .flowDestinations()
                    .toolbar {
                        #if !os(tvOS)
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { model.showSettings = false }.tint(Theme.Palette.text) }
                        #endif
                    }
            }
            #if os(tvOS)
            .background(Theme.Palette.canvas.ignoresSafeArea())
            #endif
            // Styles set at the app's root don't reach into sheets.
            .switchTint()
            .environment(model)
            .largeSheetOnPad()
        }
        #endif
    }

    @ViewBuilder
    private var shell: some View {
        shellContent.background(Theme.Palette.canvas.ignoresSafeArea())
    }

    @ViewBuilder
    private var shellContent: some View {
        #if os(macOS)
        MacShell()
        #elseif os(iOS)
        TabShell()
            // "/" for Search with a hardware keyboard, as on the website and the Mac's Go menu. UIKit leaves an
            // unmodified key alone while a text field is being typed in.
            .background {
                Button("Search") { model.focusSearch() }
                    .keyboardShortcut("/", modifiers: [])
                    .opacity(0)
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true)
            }
        #else
        TabShell()
        #endif
    }
}

/// iOS / iPadOS / tvOS tab bar. iOS 18+ uses the Tab API (search role, iPad sidebar);
/// iOS 26 adds the Liquid Glass tab bar that minimises while scrolling.
struct TabShell: View {
    @Environment(AppModel.self) private var model
    #if os(tvOS)
    @State private var onSettings = false
    #endif

    var body: some View {
        @Bindable var model = model
        if #available(iOS 18.0, tvOS 18.0, macOS 15.0, *) {
            #if os(tvOS)
            // Settings is a tab on Apple TV, last in the row, as in Apple's own apps.
            TabView(selection: tvSelection) {
                ForEach(model.settings.general.orderedTabs) { tab in
                    Tab(tab.title, systemImage: tab.systemImage, value: ShellTab.app(tab), role: tab == .search ? .search : nil) {
                        stack(for: tab)
                    }
                }
                Tab("Settings", systemImage: "gearshape.fill", value: ShellTab.settings) {
                    NavigationStack(path: $model.settingsPath) {
                        SettingsRootView().flowDestinations()
                    }
                }
            }
            .onAppear { model.settingsInTab = true }
            .background {
                TVTabPresses(pageIsOpen: { !(onSettings ? model.settingsPath.isEmpty : model.paths[model.selectedTab, default: []].isEmpty) },
                             back: { if onSettings { model.settingsPath.removeLast() } else { model.paths[model.selectedTab]?.removeLast() } },
                             pressed: { if onSettings { model.settingsPath = [] } else { model.select(model.selectedTab) } })
            }
            // Anything that asks for Settings ("Open Settings" buttons) lands on the tab.
            .onChange(of: model.showSettings) { _, show in
                guard show else { return }
                onSettings = true
                model.showSettings = false
            }
            #else
            TabView(selection: $model.selectedTab) {
                ForEach(model.settings.general.orderedTabs) { tab in
                    Tab(tab.title, systemImage: tab.systemImage, value: tab, role: tab == .search ? .search : nil) {
                        stack(for: tab)
                    }
                }
            }
            .modifier(ModernTabChrome())
            #endif
        } else {
            TabView(selection: $model.selectedTab) {
                ForEach(model.settings.general.orderedTabs) { tab in
                    stack(for: tab)
                        .tabItem { Label(tab.title, systemImage: tab.systemImage) }
                        .tag(tab)
                }
            }
        }
    }

    #if os(tvOS)
    private enum ShellTab: Hashable { case app(AppTab), settings }

    private var tvSelection: Binding<ShellTab> {
        Binding(get: { onSettings ? .settings : .app(model.selectedTab) },
                set: { selection in
                    switch selection {
                    case .app(let tab):
                        if onSettings { onSettings = false; model.selectedTab = tab } else { model.select(tab) }
                    case .settings:
                        if onSettings { model.settingsPath = [] }
                        onSettings = true
                    }
                })
    }
    #endif

    func stack(for tab: AppTab) -> some View {
        // The namespace wraps the stack, not its root: pages pushed onto a stack take its environment,
        // so a namespace set inside never reached the detail page and the zoom had nothing to grow from.
        ZoomNamespaceProvider {
            NavigationStack(path: model.path(for: tab)) {
                screen(for: tab)
                    .flowDestinations()
                    .background(PageGround())
            }
        }
    }

    @ViewBuilder
    func screen(for tab: AppTab) -> some View {
        switch tab {
        case .home: HomeView()
        case .explore: ExploreView()
        case .library: LibraryView()
        case .liveTV: LiveTVView()
        case .search: SearchView()
        }
    }
}

#if os(tvOS)
/// Hears Select on the tab bar. The tab bar changes section as focus moves along it, so by the time a tab is pressed it is
/// already the current one, and SwiftUI says nothing about that: pressing Home on a film's page left the film there.
/// Back on the tab bar closes the app, even with a page open under it. Here it goes back a page while there is one, and is
/// left to the system on a tab's first page.
private struct TVTabPresses: UIViewRepresentable {
    let pageIsOpen: () -> Bool
    let back: () -> Void
    let pressed: () -> Void

    func makeUIView(context: Context) -> Listener { Listener() }
    func updateUIView(_ view: Listener, context: Context) {
        view.pageIsOpen = pageIsOpen
        view.back = back
        view.pressed = pressed
    }
    static func dismantleUIView(_ view: Listener, coordinator: ()) { view.stop() }

    final class Listener: UIView, UIGestureRecognizerDelegate {
        var pageIsOpen: () -> Bool = { false }
        var back: () -> Void = {}
        var pressed: () -> Void = {}
        private lazy var press: UITapGestureRecognizer = {
            let press = UITapGestureRecognizer(target: self, action: #selector(tabPressed))
            press.allowedPressTypes = [NSNumber(value: UIPress.PressType.select.rawValue)]
            press.cancelsTouchesInView = false
            press.delegate = self
            return press
        }()
        private lazy var backPress: UITapGestureRecognizer = {
            let press = UITapGestureRecognizer(target: self, action: #selector(backPressed))
            press.allowedPressTypes = [NSNumber(value: UIPress.PressType.menu.rawValue)]
            press.delegate = self
            return press
        }()

        override func didMoveToWindow() {
            super.didMoveToWindow()
            stop()
            window?.addGestureRecognizer(press)
            window?.addGestureRecognizer(backPress)
        }

        func stop() {
            press.view?.removeGestureRecognizer(press)
            backPress.view?.removeGestureRecognizer(backPress)
        }

        private static func tabs(under controller: UIViewController) -> UITabBarController? {
            if let tabs = controller as? UITabBarController { return tabs }
            for child in controller.children { if let tabs = tabs(under: child) { return tabs } }
            return nil
        }

        @objc private func tabPressed() { pressed() }
        @objc private func backPressed() { if pageIsOpen() { back() } }

        /// Only with the remote on the bar itself, never on the page under it.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive press: UIPress) -> Bool {
            if recognizer === backPress, !pageIsOpen() { return false }
            // Looked up now: the bar isn't on screen yet when this view arrives.
            guard let root = window?.rootViewController, let tabs = Self.tabs(under: root), tabs.presentedViewController == nil, let focused = UIFocusSystem.focusSystem(for: tabs.view)?.focusedItem as? UIView,
                  focused.isDescendant(of: tabs.view) else { return false }
            return tabs.selectedViewController.map { !focused.isDescendant(of: $0.view) } ?? false
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { recognizer === press }
    }
}
#endif

@available(iOS 18.0, tvOS 18.0, macOS 15.0, *)
private struct ModernTabChrome: ViewModifier {
    func body(content: Content) -> some View {
        #if os(iOS)
        minimize(content.tabViewStyle(.sidebarAdaptable))
        #else
        content
        #endif
    }

    #if os(iOS)
    @ViewBuilder
    private func minimize(_ view: some View) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            view.tabBarMinimizeBehavior(.onScrollDown)
        } else {
            view
        }
        #else
        view
        #endif
    }
    #endif
}

#if os(macOS)
/// macOS: a fixed sidebar beside the content. (A floating split-view sidebar lets content
/// slide underneath it, which breaks full-bleed heroes and grids.) The wordmark ticket, then a row per section with its
/// symbol and its name in sentence case; the current one sits on a rounded tint, the one under the pointer a fainter one.
struct MacShell: View {
    @Environment(AppModel.self) private var model
    @State private var visited: Set<AppTab> = []

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 210)
                .background(PageGround())
                .overlay(alignment: .trailing) { Rectangle().fill(Theme.Palette.separator).frame(width: Theme.Rule.thin) }
            ZStack {
                // SwiftUI takes its window title from the first navigation stack. Keep stable
                // identities when changing that order so tab-local filters and scroll positions survive.
                ForEach(visibleStacks) { tab in
                    let isSelected = tab == model.selectedTab
                    NavigationStack(path: model.path(for: tab)) {
                        ZoomNamespaceProvider {
                            TabShell().screen(for: tab)
                                .flowDestinations()
                                .background(PageGround())
                        }
                    }
                    .opacity(isSelected ? 1 : 0)
                    .disabled(!isSelected)
                    .allowsHitTesting(isSelected)
                    .accessibilityHidden(!isSelected)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear { visited.insert(model.selectedTab) }
        .onChange(of: model.selectedTab) { _, tab in visited.insert(tab) }
        // Shelves scroll sideways with a trackpad or the Shift-wheel; a legacy scroller under every row is clutter.
        .scrollIndicators(.never, axes: .horizontal)
    }

    private var visibleStacks: [AppTab] {
        let selected = model.selectedTab
        return [selected] + model.settings.general.orderedTabs.filter { $0 != selected && visited.contains($0) }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            Wordmark(size: 20)
                // Its mark on the rows' symbols.
                .padding(.horizontal, 22)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 28)
                .padding(.bottom, 14)
            VStack(spacing: 2) {
                ForEach(model.settings.general.orderedTabs) { tab in
                    MacSidebarRow(tab: tab, selected: model.selectedTab == tab) {
                        // A click fades the section in; the keyboard's shortcuts switch at once.
                        withAnimation(Theme.Motion.fade) { model.select(tab) }
                    }
                }
            }
            .padding(.horizontal, 10)
            Spacer()
            SettingsLink {
                MacSidebarActionLabel(title: "Settings", systemImage: "gearshape")
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 10)
            .padding(.bottom, 6)
            if let profile = model.profile {
                Label(profile.displayName ?? profile.username, systemImage: "person.crop.circle")
                    .font(Theme.Typeface.caption)
                    .foregroundStyle(Theme.Palette.muted)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 14)
            }
        }
    }
}

private struct MacSidebarActionLabel: View {
    let title: String
    let systemImage: String
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.Palette.muted)
                .frame(width: 20)
            Text(title)
                .font(Theme.Typeface.control)
                .foregroundStyle(Theme.Palette.fg)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
        .background(hovering ? Theme.Palette.tint1 : Color.clear, in: RoundedRectangle(cornerRadius: Theme.Radius.icon, style: .continuous))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(Theme.Motion.hover, value: hovering)
    }
}

/// One section of the sidebar.
private struct MacSidebarRow: View {
    let tab: AppTab
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let fill = selected ? Theme.Palette.tint2 : hovering ? Theme.Palette.tint1 : Color.clear
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: tab.systemImage)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(selected ? Theme.Palette.red : Theme.Palette.muted)
                    .frame(width: 20)
                Text(tab.title)
                    .font(Theme.Typeface.control)
                    .foregroundStyle(Theme.Palette.fg)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            .background(fill, in: RoundedRectangle(cornerRadius: Theme.Radius.icon, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Theme.Motion.hover, value: hovering)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
#endif

#if os(iOS)
/// The iPhone and iPad tab bar stays the system's (Liquid Glass on iOS 26 is a control, never content) and takes the
/// blue tint from the app; only its labels change, to Marquee's typeface.
enum TabBarStyle {
    @MainActor static func install() {
        let font = UIFont(name: Theme.Typeface.cut(10, .semibold), size: 10) ?? .systemFont(ofSize: 10, weight: .semibold)
        for state in [UIControl.State.normal, .selected] {
            UITabBarItem.appearance().setTitleTextAttributes([.font: font], for: state)
        }
        // The appearance proxy only reaches tab bars made afterwards, so the one on screen is told directly.
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows { restyle(window, font: font) }
        }
    }

    @MainActor private static func restyle(_ view: UIView, font: UIFont) {
        if let bar = view as? UITabBar {
            for item in bar.items ?? [] {
                for state in [UIControl.State.normal, .selected] { item.setTitleTextAttributes([.font: font], for: state) }
            }
        }
        for sub in view.subviews { restyle(sub, font: font) }
    }
}
#endif

extension View {
    /// Registers every Route destination on a NavigationStack.
    func flowDestinations() -> some View {
        navigationDestination(for: Route.self) { route in
            switch route {
            case .detail(let item, let zoom, let library): DetailView(item: item, libraryProviderID: library).zoomDestination(zoom)
            case .person(let id, let name): PersonView(personID: id, name: name)
            case .shelf(let shelf): ShelfGridView(shelf: shelf).onPaper()
            case .library(let list): LibraryListView(list: list).onPaper()
            case .collection(let id, let name): CollectionView(collectionID: id, name: name)
            case .settings(let page): SettingsPageView(page: page)
            case .sports: SportsView().onPaper()
            case .downloads: DownloadsView().onPaper()
            case .calendar: CalendarView().onPaper()
            case .stats: StatsView().onPaper()
            case .channelGroup(let group): ChannelGroupView(group: group).onPaper()
            }
        }
    }

    /// A pushed page starts on the system's black or white, not on the page it came from: the theme's own paper, behind it all.
    private func onPaper() -> some View {
        background(PageGround())
    }
}

extension View {
    /// Sheets on iPhone, iPad and Mac; full screen on Apple TV, where sheets are small cards.
    @ViewBuilder
    func flowModal<Item: Identifiable, Content: View>(item: Binding<Item?>, onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping (Item) -> Content) -> some View {
        #if os(tvOS)
        fullScreenCover(item: item, onDismiss: onDismiss, content: content)
        #else
        sheet(item: item, onDismiss: onDismiss, content: content)
        #endif
    }

    @ViewBuilder
    func flowModal<Content: View>(isPresented: Binding<Bool>, onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping () -> Content) -> some View {
        #if os(tvOS)
        fullScreenCover(isPresented: isPresented, onDismiss: onDismiss, content: content)
        #else
        sheet(isPresented: isPresented, onDismiss: onDismiss, content: content)
        #endif
    }
}
