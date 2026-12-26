import SwiftUI
import AVKit
import FlowKit

#if os(iOS)
/// Bare video layer for iOS; Flow draws its own controls on top.
final class PlayerLayerUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer
    var gravity: AVLayerVideoGravity
    var onLayer: (AVPlayerLayer) -> Void = { _ in }

    func makeUIView(context: Context) -> PlayerLayerUIView {
        let view = PlayerLayerUIView()
        view.backgroundColor = .black
        view.playerLayer.player = player
        view.playerLayer.videoGravity = gravity
        onLayer(view.playerLayer)
        return view
    }

    func updateUIView(_ view: PlayerLayerUIView, context: Context) {
        view.playerLayer.videoGravity = gravity
        if view.playerLayer.player !== player { view.playerLayer.player = player }
    }
}

/// AirPlay route picker.
struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .white
        view.activeTintColor = .systemBlue
        view.prioritizesVideoDevices = true
        return view
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
#endif

#if os(tvOS)
/// What Flow draws in the system player's content overlay, beneath its transport bar and info
/// panel: subtitles, the paused card, and the still-watching question (answered with the player's own button).
struct TVContentOverlay: View {
    let session: PlaybackSession
    let settings: SubtitleSettings
    let chrome: TVPlayerChrome

    var body: some View {
        ZStack {
            TVPausedCard(session: session, chrome: chrome)
            // The paused card has the foot of the picture to itself.
            if !chrome.pausedCardShown {
                SubtitleLayer(session: session, settings: settings, lifted: chrome.transportVisible && !chrome.panelOpen)
                    .ignoresSafeArea()
            }
            if session.asksStillWatching {
                StillWatchingPrompt(session: session).transition(.opacity)
            }
        }
        .animation(Theme.Motion.gentle, value: session.asksStillWatching)
        .animation(Theme.Motion.state, value: chrome.transportVisible)
    }
}

/// AVKit owns the Apple TV transport, track selection, scrubbing, and Siri Remote interactions. Marquee adds what
/// the system player lacks: Skip Intro and friends as its contextual button, Sources, subtitle search and timing,
/// What Did They Say?, Identify Song, Speed and Sleep Timer in its top bar, Info, Subtitle Style, Chapters and Details as info panel tabs,
/// and a card with the title's logo over a paused picture.
/// The audio picker stays AVKit's own.
struct TVPlayerController: UIViewControllerRepresentable {
    let session: PlaybackSession
    let model: AppModel
    let subtitleSettings: SubtitleSettings
    /// Off while the loading screen covers the player. The remote still reached AVKit beneath it, where a press meant for
    /// nothing in particular skipped ten seconds and threw away the jump to the viewer's place.
    let takesRemote: Bool
    var onSubtitleSearch: () -> Void

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = session.player
        controller.delegate = context.coordinator
        session.tvPlayerController = controller
        controller.appliesPreferredDisplayCriteriaAutomatically = session.usesAutomaticTVDisplayMatching

        // Downloaded and disc captions sit beneath the system playback controls.
        if let overlay = controller.contentOverlayView {
            let host = UIHostingController(rootView: TVContentOverlay(session: session, settings: subtitleSettings, chrome: context.coordinator.chrome))
            // Account for the transport once, without also inheriting AVKit's changing safe area.
            host.safeAreaRegions = []
            host.view.backgroundColor = .clear
            host.view.isUserInteractionEnabled = false
            controller.addChild(host)
            host.view.frame = overlay.bounds
            host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            overlay.addSubview(host.view)
            host.didMove(toParent: controller)
            context.coordinator.subtitleHost = host
        }

        // Marquee's info panel replaces AVKit's, which can only rise from the foot of the screen with nothing behind
        // it: Down on the remote (or a swipe down) brings Marquee's down from the top instead (TVPlayerPanels).
        controller.customInfoViewControllers = []
        controller.playbackControlsIncludeInfoViews = false
        // Use one picker for streamed, downloaded and disc subtitles.
        // "No languages" hides Apple's own from tvOS 26.5; 26.2 takes that for "all of them", but not a language no film has.
        controller.allowedSubtitleOptionLanguages = ["zxx"]
        // Speed is in Playback Options so both playback engines use the session's rate.
        controller.speeds = []
        context.coordinator.installPanelTriggers(on: controller, model: model, onSubtitleSearch: onSubtitleSearch)
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        let coordinator = context.coordinator
        if controller.view.isUserInteractionEnabled != takesRemote { controller.view.isUserInteractionEnabled = takesRemote }
        if coordinator.tookRemote != takesRemote {
            coordinator.tookRemote = takesRemote
            if takesRemote { coordinator.claimRemote() }
        }
        if let host = coordinator.subtitleHost, host.rootView.settings != subtitleSettings {
            host.rootView = TVContentOverlay(session: session, settings: subtitleSettings, chrome: coordinator.chrome)
        }

        let action = contextualAction
        if coordinator.action != action {
            coordinator.action = action
            controller.contextualActions = action.map { [makeAction($0)] } ?? []
        }

        // Rebuilt only when what the bar holds changes: replacing the items closes a menu the viewer has open.
        // (AVKit leaves out a menu whose items are filled in as it opens, so each menu carries its items.)
        let bar = TopBar(session: session)
        if coordinator.bar != bar {
            coordinator.bar = bar
            controller.transportBarCustomMenuItems = topBarItems(bar)
        }
    }

    /// Everything the top bar's items are built from: when any of it changes, the items are rebuilt.
    struct TopBar: Equatable {
        var downloaded: String?
        var streamTracks: [PlayerTrack]
        var streamSelection: Int?
        var showsSubtitles: Bool
        var discTracks: [PlayerTrack]
        var discSelection: Int?
        var sources: [String]
        var currentSource: String
        var delaysSubtitles: Bool
        var delay: Double
        var autoSyncs: Bool
        var autoSyncing: Bool
        var replays: Bool
        var identifiesSongs: Bool
        var speed: Double
        var sleepTimer: SleepTimer?
        /// tvOS takes its own Skip button away while the bar is up, so the bar has one.
        var skips: SkipSegment?
        /// Without its seconds: a bar rebuilt every second would close the menu that is open.
        var playsNext: Bool

        @MainActor init(session: PlaybackSession) {
            downloaded = session.subtitleTrack.map { "\($0.languageName) · \($0.provider)" }
            streamTracks = session.streamSubtitleTracks
            streamSelection = session.selectedStreamSubtitle
            showsSubtitles = session.showsSubtitles
            discTracks = session.bitmapTracks
            discSelection = session.selectedBitmapTrack
            sources = session.sources.map(\.id)
            currentSource = session.source.id
            delaysSubtitles = session.canDelaySubtitles
            delay = session.subtitleOffset
            autoSyncs = session.canAutoSync && !session.isMuxedDolbyVision
            autoSyncing = session.isAutoSyncing
            // The muxed Dolby Vision stream has subtitles to bring back only if the file does.
            replays = !session.isMuxedDolbyVision || session.subtitle != nil || !session.bitmapTracks.isEmpty
            // Apple TV can't listen through a microphone: Shazam needs a soundtrack it can read from the file.
            identifiesSongs = session.usesRemux || session.directSoundtrack != nil
            speed = session.chosenSpeed
            sleepTimer = session.sleepTimer
            switch session.offer {
            case .skip(let segment): (skips, playsNext) = (segment, false)
            case .nextEpisode: (skips, playsNext) = (nil, true)
            case nil: (skips, playsNext) = (nil, false)
            }
        }
    }

    /// A menu inside one of the bar's menus. Earlier releases leave those out, and with them a menu that holds nothing else:
    /// Playback Options was missing on tvOS 26.2. There its choices are listed under its name instead.
    private static func submenu(_ title: String, _ symbol: String, options: UIMenu.Options = [], _ children: [UIMenuElement]) -> UIMenu {
        if #available(tvOS 26.5, *) { return UIMenu(title: title, image: UIImage(systemName: symbol), options: options, children: children) }
        return UIMenu(title: title, options: options.union(.displayInline), children: children)
    }

    private func topBarItems(_ bar: TopBar) -> [UIMenuElement] {
        var items: [UIMenuElement] = []
        if let segment = bar.skips {
            items.append(UIAction(title: segment.kind.buttonTitle, image: UIImage(systemName: "forward.end.fill")) { [session] _ in session.skip(segment) })
        } else if bar.playsNext {
            items.append(UIAction(title: "Next Episode", image: UIImage(systemName: "forward.fill")) { [session] _ in Task { await session.playUpNext() } })
        }
        if bar.sources.count > 1 {
            items.append(UIMenu(title: "Sources", image: UIImage(systemName: "rectangle.stack"), options: .singleSelection,
                                children: Self.sourceActions(session)))
        }
        var captions: [UIMenuElement] = []
        // Every kind in one list, ticked by what is on screen, since this is the one place they are chosen.
        if bar.downloaded != nil || !bar.streamTracks.isEmpty || !bar.discTracks.isEmpty {
            var choices = [UIAction(title: "Off", state: bar.showsSubtitles ? .off : .on) { [session] _ in Task { await session.turnOffSubtitles() } }]
            if let downloaded = bar.downloaded { choices.append(UIAction(title: downloaded, state: .on) { _ in }) }
            choices += bar.streamTracks.map { track in
                UIAction(title: track.title, state: bar.downloaded == nil && track.id == bar.streamSelection ? .on : .off) { [session] _ in
                    Task { await session.chooseStreamSubtitle(track.id) }
                }
            }
            choices += bar.discTracks.map { track in
                UIAction(title: track.title, state: track.id == bar.discSelection ? .on : .off) { [session] _ in
                    Task { await session.chooseDiscSubtitle(track.id) }
                }
            }
            captions.append(UIMenu(options: [.displayInline, .singleSelection], children: choices))
        }
        captions.append(UIAction(title: "Search Subtitles", image: UIImage(systemName: "magnifyingglass")) { [onSubtitleSearch] _ in onSubtitleSearch() })
        if bar.delaysSubtitles {
            captions.append(Self.submenu("Subtitle Sync", "timer", Self.syncActions(session, bar)))
        }
        if bar.replays {
            captions.append(UIAction(title: "What Did They Say?", image: UIImage(systemName: "gobackward.10")) { [session] _ in session.replayWithSubtitles() })
        }
        items.append(UIMenu(title: "Subtitles", image: UIImage(systemName: "captions.bubble"), children: captions))
        var options: [UIMenuElement] = []
        if bar.identifiesSongs {
            options.append(UIAction(title: "Identify Song", image: UIImage(systemName: "shazam.logo")) { [session] _ in session.songs.identify(session) })
        }
        let speedActions = UniversalSpeed.choices.map { rate in
            UIAction(title: UniversalSpeed.label(rate), state: bar.speed == rate ? .on : .off) { [session] _ in
                session.setPlaybackSpeed(rate)
            }
        }
        options.append(Self.submenu("Speed", "gauge.with.dots.needle.67percent", options: .singleSelection, speedActions))
        var sleepActions = [UIAction(title: "Off", state: bar.sleepTimer == nil ? .on : .off) { [session] _ in session.sleepTimer = nil }]
        sleepActions += SleepTimer.choices.map { choice in
            UIAction(title: choice.title, state: bar.sleepTimer == choice ? .on : .off) { [session] _ in session.sleepTimer = choice }
        }
        options.append(Self.submenu("Sleep Timer", bar.sleepTimer == nil ? "moon.zzz" : "moon.zzz.fill", options: .singleSelection, sleepActions))
        items.append(UIMenu(title: "Playback Options", image: UIImage(systemName: "ellipsis.circle"), children: options))
        return items
    }

    /// The same sources, in the same order, as the list Play opened. Switching carries on from the same moment.
    @MainActor private static func sourceActions(_ session: PlaybackSession) -> [UIMenuElement] {
        session.sources.map { source in
            UIAction(title: sourceTitle(source), subtitle: sourceDetail(source), state: source.id == session.source.id ? .on : .off) { _ in
                session.switchSource(to: source)
            }
        }
    }

    /// "AIOStreams · 4K": who it comes from and how sharp, which is what tells two sources apart at a glance.
    static func sourceTitle(_ source: StreamSource) -> String {
        let resolution = source.traits.resolution
        return resolution == .unknown ? source.providerName : "\(source.providerName) · \(resolution.label)"
    }

    /// The release's picture, sound and size on one line, and its file name on the next, where releases differ most.
    static func sourceDetail(_ source: StreamSource) -> String {
        let t = source.traits
        let quality = Distribution.app.releaseLabel(t)
        // The size leads: the menu cuts the line short, and four releases in a row can share everything else.
        let facts = ([t.sizeBytes.map(StreamParser.formatBytes), quality] + t.hdr.map(Optional.some) + [t.audioCodec, t.audioChannels]).compactMap { $0 }
        return [facts.joined(separator: " · "), source.filename].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: "\n")
    }

    /// Moves Marquee's own subtitles against the picture, by hand or by listening to the soundtrack.
    @MainActor private static func syncActions(_ session: PlaybackSession, _ bar: TopBar) -> [UIMenuElement] {
        let delay = bar.delay
        var nudges: [UIMenuElement] = [
            UIAction(title: "Show Earlier", subtitle: "−0.25 s", image: UIImage(systemName: "minus")) { _ in session.subtitleOffset -= 0.25 },
            UIAction(title: "Show Later", subtitle: "+0.25 s", image: UIImage(systemName: "plus")) { _ in session.subtitleOffset += 0.25 },
        ]
        if delay != 0 {
            nudges.append(UIAction(title: "Reset", image: UIImage(systemName: "arrow.counterclockwise")) { _ in session.subtitleOffset = 0 })
        }
        var elements: [UIMenuElement] = [UIMenu(title: String(format: "Delay %+.2f s", delay), options: .displayInline, children: nudges)]
        if bar.autoSyncs {
            elements.append(UIAction(title: bar.autoSyncing ? "Syncing Subtitles…" : "Auto-sync Subtitles (Beta)", image: UIImage(systemName: "waveform"),
                                     attributes: bar.autoSyncing ? .disabled : []) { _ in session.autoSyncSubtitles() })
        }
        return elements
    }

    private var contextualAction: ContextualAction? {
        if session.asksStillWatching { return .keepWatching }
        switch session.offer {
        case .skip(let segment): return .skip(segment)
        // Without its seconds: AVKit drops them from the button and leaves the dot before them.
        case .nextEpisode: return .playNext
        case nil: return nil
        }
    }

    private func makeAction(_ action: ContextualAction) -> UIAction {
        switch action {
        case .keepWatching:
            return UIAction(title: "Keep Watching", image: UIImage(systemName: "play.fill")) { _ in session.confirmStillWatching() }
        case .skip(let segment):
            return UIAction(title: segment.kind.buttonTitle) { _ in session.skip(segment) }
        case .playNext:
            return UIAction(title: UpNextTiming.nextEpisodeTitle(countdown: nil), image: UIImage(systemName: "forward.fill")) { _ in
                Task { await session.playUpNext() }
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(session: session) }

    /// The player can close while the info panel is up (a link opens another title, the film ends): the panel goes with it.
    static func dismantleUIViewController(_ controller: AVPlayerViewController, coordinator: Coordinator) {
        // UIKit also answers with a screen that something around the player opened. The next title's is already up when
        // it's chosen while this one fades out, and closing that left the viewer on Home with nothing playing.
        guard let presented = controller.presentedViewController,
              presented is TVPanelHost || presented.presentingViewController === controller else { return }
        presented.dismiss(animated: false)
    }

    enum ContextualAction: Equatable {
        case keepWatching
        case skip(SkipSegment)
        case playNext
    }

    final class Coordinator: NSObject, AVPlayerViewControllerDelegate, UIGestureRecognizerDelegate {
        let session: PlaybackSession
        let chrome = TVPlayerChrome()
        var subtitleHost: UIHostingController<TVContentOverlay>?
        var action: ContextualAction?
        var bar: TopBar?
        private weak var controller: AVPlayerViewController?
        private weak var model: AppModel?
        private var onSubtitleSearch: () -> Void = {}
        init(session: PlaybackSession) { self.session = session }

        /// Down on the remote's click pad (the arrow keys in the Simulator) and a swipe down on its touch surface both
        /// open the info panel. They watch alongside AVKit's own handling rather than
        /// replacing it, and only begin when Down has nothing else to do (see `mayOpenPanel`).
        func installPanelTriggers(on controller: AVPlayerViewController, model: AppModel, onSubtitleSearch: @escaping () -> Void) {
            self.controller = controller
            self.onSubtitleSearch = onSubtitleSearch
            self.model = model
            let press = UITapGestureRecognizer(target: self, action: #selector(openPanelFromRemote))
            press.allowedPressTypes = [NSNumber(value: UIPress.PressType.downArrow.rawValue)]
            press.delegate = self
            controller.view.addGestureRecognizer(press)
            let swipe = UISwipeGestureRecognizer(target: self, action: #selector(openPanelFromRemote))
            swipe.direction = .down
            swipe.cancelsTouchesInView = false
            swipe.delegate = self
            controller.view.addGestureRecognizer(swipe)
        }

        /// The loading screen holds the remote until the film starts, and goes without handing it on. tvOS doesn't always look
        /// for a new place by itself, and with focus nowhere the controls don't answer and Back leaves Marquee instead of the
        /// film. So the player asks for it until it has come to stay: the loading screen is still fading when this begins.
        @MainActor func claimRemote() {
            claiming?.cancel()
            claiming = Task { [weak self] in
                var held = 0
                for _ in 0..<40 where held < 10 {
                    guard let controller = self?.controller, controller.presentedViewController == nil,
                          controller.view.isUserInteractionEnabled else { return }
                    let system = UIFocusSystem.focusSystem(for: controller.view)
                    if let item = system?.focusedItem, controller.contains(item) {
                        held += 1
                    } else {
                        held = 0
                        system?.requestFocusUpdate(to: Self.focusable(in: controller.view) ?? controller)
                        system?.updateFocusIfNeeded()
                    }
                    do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                }
            }
        }

        private static func focusable(in view: UIView) -> UIView? {
            view.canBecomeFocused ? view : view.subviews.lazy.compactMap(focusable).first
        }

        private var claiming: Task<Void, Never>?
        var tookRemote = false

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            MainActor.assumeIsolated {
                // Leave the entire touch surface to AVKit while paused, including
                // the downward arc of a circular seek. A Down click still opens Info.
                if gestureRecognizer is UISwipeGestureRecognizer, !session.isPlaying { return false }
                return mayOpenPanel()
            }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        /// Down opens the panel when the picture is bare, or when focus is on the scrubber, the lowest thing AVKit
        /// shows, where Down used to open AVKit's own panel. From the buttons above the scrubber Down still goes down
        /// to it, and nothing opens while the film is starting or a question is on screen.
        @MainActor private func mayOpenPanel() -> Bool {
            guard let controller, controller.presentedViewController == nil, session.hasNativePlaybackItem,
                  session.resumePrompt == nil, !session.asksStillWatching, session.tourPanel == nil else { return false }
            guard chrome.transportVisible else { return true }
            guard let focused = UIFocusSystem.focusSystem(for: controller.view)?.focusedItem as? UIView else { return true }
            return Self.isScrubber(focused, in: controller.view)
        }

        /// AVKit's scrubber: a focused view that spans most of the screen's width. The buttons beside and above it are
        /// small, and their menus are lists.
        static func isScrubber(_ view: UIView, in root: UIView) -> Bool {
            let frame = view.convert(view.bounds, to: root)
            return frame.width > root.bounds.width * 0.5
        }

        @MainActor @objc private func openPanelFromRemote() {
            guard mayOpenPanel(), let controller, let model else { return }
            presentPanel(from: controller, model: model)
        }

        /// The modal owns focus. Leave AVKit's transport installed so a paused
        /// movie keeps its scrubber and subtitle selection after dismissal.
        @MainActor func presentPanel(from controller: AVPlayerViewController, model: AppModel) {
            let host = TVPanelHost(rootView: TVPlayerPanels(session: session, model: model, onSubtitleSearch: onSubtitleSearch))
            host.rootView.close = { [weak host] in host?.dismiss(animated: false) }
            host.chrome = chrome
            host.view.backgroundColor = .clear
            host.modalPresentationStyle = .overFullScreen
            controller.present(host, animated: false)
        }

        func playerViewController(_ playerViewController: AVPlayerViewController, willTransitionToVisibilityOfTransportBar visible: Bool,
                                  with coordinator: AVPlayerViewControllerAnimationCoordinator) {
            Task { @MainActor [chrome] in chrome.transportVisible = visible }
        }

        func playerViewControllerShouldDismiss(_ playerViewController: AVPlayerViewController) -> Bool {
            // AVKit handles Back while its controls are open. Once it asks to exit, close the embedded view.
            Task { @MainActor in session.stop() }
            return false
        }
    }
}

/// How subtitles look, as a tab in Apple TV's info panel. A wide preview across the top shows the result, and
/// the subtitles on screen follow as it changes. Below it, each tile shows what's chosen and steps to the next
/// choice when selected, so the Siri Remote needs nothing but swipes and clicks.
struct SubtitleStyleTVPanel: View {
    let model: AppModel
    @FocusState private var focus: Field?

    /// The seven looks, then Reset, in the order focus moves through them.
    private enum Field: Hashable {
        case style(SubtitleStyleField)
        case reset
    }

    /// Four to a row: the seven looks and Reset make two even rows.
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 28), count: 4)
    fileprivate static let tileHeight: CGFloat = 104

    var body: some View {
        let settings = model.settings.subtitles
        VStack(alignment: .leading, spacing: 28) {
            preview(settings)
            LazyVGrid(columns: columns, spacing: 24) {
                ForEach(SubtitleStyleField.allCases) { field in
                    Button { model.settings.subtitles = Self.advanced(field, model.settings.subtitles) } label: {
                        StyleTile(title: field.title, value: field.currentTitle(settings), symbol: "chevron.up.chevron.down")
                    }
                    .buttonStyle(StyleTileButtonStyle())
                    .focused($focus, equals: .style(field))
                    .accessibilityLabel("\(field.title), \(field.currentTitle(settings))")
                    .accessibilityHint("Selects the next choice")
                }
                Button { model.settings.subtitles.resetAppearance() } label: {
                    StyleTile(title: "Reset", value: "Default", symbol: "arrow.counterclockwise")
                }
                .buttonStyle(StyleTileButtonStyle())
                .focused($focus, equals: .reset)
                .accessibilityLabel("Reset to Default")
            }
            .focusSection()
            Text(SubtitleStyleField.footer)
                .font(Theme.Typeface.fixed(20, weight: .regular))
                .foregroundStyle(Theme.Palette.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 80)
        .padding(.top, 28)
        .padding(.bottom, 40)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static func advanced(_ field: SubtitleStyleField, _ settings: SubtitleSettings) -> SubtitleSettings {
        var next = settings
        field.advance(&next)
        return next
    }

    /// Flow's own overlay on a band as wide as the panel, at the size it has on the television: the line sits
    /// near the foot of the band, as it sits near the foot of the picture.
    private func preview(_ settings: SubtitleSettings) -> some View {
        SubtitleOverlay(text: "This is how your subtitles will look", settings: settings)
            .frame(maxWidth: .infinity)
            .frame(height: 220)
            .background(LinearGradient(colors: [Color(white: 0.55), Color(white: 0.12)], startPoint: .top, endPoint: .bottom))
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.player, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// A label over its value, with a small mark for what selecting does.
private struct StyleTile: View {
    let title: String
    let value: String
    let symbol: String

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(Theme.Typeface.fixed(20, weight: .semibold)).opacity(0.75).lineLimit(1)
                Text(value)
                    .font(Theme.Typeface.fixed(30, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            Spacer(minLength: 0)
            Image(systemName: symbol).font(.system(size: 20, weight: .semibold)).opacity(0.7)
        }
        .padding(.horizontal, 26)
        .frame(maxWidth: .infinity, minHeight: SubtitleStyleTVPanel.tileHeight, alignment: .leading)
    }
}

/// Frosted at rest; white with dark ink when focused, as AVKit's own buttons in the same panel.
private struct StyleTileButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Tile(configuration: configuration)
    }

    private struct Tile: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isFocused) private var focused

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: Theme.Radius.player, style: .continuous)
            configuration.label
                .foregroundStyle(focused ? Color.black : Theme.Palette.text)
                .background(focused ? Color.white : Color.white.opacity(0.12), in: shape)
                .contentShape(shape)
                .scaleEffect(configuration.isPressed ? 0.98 : 1)
                .animation(Theme.Motion.snappy, value: configuration.isPressed)
                .modifier(FocusLift(scale: 1.05, ring: false))
        }
    }
}
#endif

#if os(macOS)
struct MacPlayerView: NSViewRepresentable {
    let player: AVPlayer
    var onView: (AVPlayerView) -> Void = { _ in }

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = .floating
        view.showsFullScreenToggleButton = true
        view.allowsPictureInPicturePlayback = true
        view.showsSharingServiceButton = false
        onView(view)
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }
}
#endif
