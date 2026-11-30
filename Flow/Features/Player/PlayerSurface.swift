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
                SubtitleLayer(session: session, settings: settings)
            }
            if session.asksStillWatching {
                StillWatchingPrompt(session: session).transition(.opacity)
            }
        }
        .animation(Theme.Motion.gentle, value: session.asksStillWatching)
    }
}

/// AVKit owns the Apple TV transport, track selection, scrubbing, and Siri Remote interactions. Marquee adds what
/// the system player lacks: Skip Intro and friends as its contextual button, Sources, subtitle search and timing,
/// What Did They Say? and Identify Song in its top bar, Info, Subtitle Style, Cast and Details as info panel tabs,
/// and a card with the title's logo over a paused picture.
/// The audio and stream-subtitle pickers stay AVKit's own.
struct TVPlayerController: UIViewControllerRepresentable {
    let session: PlaybackSession
    let model: AppModel
    let subtitleSettings: SubtitleSettings
    var onSubtitleSearch: () -> Void

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = session.player
        controller.delegate = context.coordinator
        session.tvPlayerController = controller
        // The session requests display matching before it assigns the HLS item.
        controller.appliesPreferredDisplayCriteriaAutomatically = false

        // Downloaded and disc captions sit beneath the system playback controls.
        if let overlay = controller.contentOverlayView {
            let host = UIHostingController(rootView: TVContentOverlay(session: session, settings: subtitleSettings, chrome: context.coordinator.chrome))
            host.view.backgroundColor = .clear
            host.view.isUserInteractionEnabled = false
            controller.addChild(host)
            host.view.frame = overlay.bounds
            host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            overlay.addSubview(host.view)
            host.didMove(toParent: controller)
            context.coordinator.subtitleHost = host
        }

        // The info panel's tabs: what's playing (in place of AVKit's own, which the metadata leaves out), how subtitles
        // look, who's in it (X-Ray elsewhere; on a television "Cast" is the word people look for), and the stream's details.
        controller.customInfoViewControllers = [
            infoTab("Info", height: 480, chrome: context.coordinator.chrome, TVInfoPanel(session: session)),
            infoTab("Subtitle Style", height: 600, chrome: context.coordinator.chrome, upLeadsToTabs: true, SubtitleStyleTVPanel(model: model)),
            infoTab("Cast", height: 560, chrome: context.coordinator.chrome, XRayTVPanel(session: session, model: model)),
            infoTab("Details", height: 620, chrome: context.coordinator.chrome, TVDetailsPanel(session: session)),
        ]
        return controller
    }

    private func infoTab(_ title: String, height: CGFloat, chrome: TVPlayerChrome, upLeadsToTabs: Bool = false,
                         _ view: some View) -> UIViewController {
        // The identifier lets the remote's tests see which tab is open: AVKit shows only the selected one.
        let tab = TVInfoTabController(rootView: view.environment(model)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("player-tab-\(title)"))
        tab.chrome = chrome
        tab.upLeadsToTabs = upLeadsToTabs
        tab.title = title
        tab.view.backgroundColor = .clear
        tab.preferredContentSize = CGSize(width: 0, height: height)
        return tab
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        let coordinator = context.coordinator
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

        @MainActor init(session: PlaybackSession) {
            discTracks = session.bitmapTracks
            discSelection = session.selectedBitmapTrack
            sources = session.sources.map(\.id)
            currentSource = session.source.id
            delaysSubtitles = session.canDelaySubtitles
            delay = session.subtitleOffset
            autoSyncs = session.canAutoSync && !session.isMuxedDolbyVision
            autoSyncing = session.isAutoSyncing
            // The muxed Dolby Vision stream carries no text subtitles to bring back; a downloaded file still can.
            replays = !session.isMuxedDolbyVision || session.subtitle != nil || !session.bitmapTracks.isEmpty
            // Apple TV can't listen through a microphone: Shazam needs a soundtrack it can read from the file.
            identifiesSongs = session.usesRemux || session.directSoundtrack != nil
        }
    }

    private func topBarItems(_ bar: TopBar) -> [UIMenuElement] {
        var items: [UIMenuElement] = []
        if bar.sources.count > 1 {
            items.append(UIMenu(title: "Sources", image: UIImage(systemName: "rectangle.stack"), options: .singleSelection,
                                children: Self.sourceActions(session)))
        }
        // AVKit's subtitle picker handles stream captions. Picture-based disc tracks need their own selector.
        if !bar.discTracks.isEmpty {
            items.append(UIMenu(title: "Disc Subtitles", image: UIImage(systemName: "captions.bubble"), options: .singleSelection,
                                children: [discSubtitleAction(title: "Off", track: nil, selected: bar.discSelection)] +
                                    bar.discTracks.map { discSubtitleAction(title: $0.title, track: $0.id, selected: bar.discSelection) }))
        }
        items.append(UIAction(title: "Search Subtitles", image: UIImage(systemName: "magnifyingglass")) { [onSubtitleSearch] _ in onSubtitleSearch() })
        if bar.delaysSubtitles {
            items.append(UIMenu(title: "Subtitle Sync", image: UIImage(systemName: "timer"), children: Self.syncActions(session, bar)))
        }
        if bar.replays {
            // The captions bubble belongs to the subtitle menus; this one goes back ten seconds.
            items.append(UIAction(title: "What Did They Say?", image: UIImage(systemName: "gobackward.10")) { [session] _ in session.replayWithSubtitles() })
        }
        if bar.identifiesSongs {
            items.append(UIAction(title: "Identify Song", image: UIImage(systemName: "shazam.logo")) { [session] _ in session.songs.identify(session) })
        }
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
        let quality = t.quality == .unknown ? nil : t.quality.rawValue
        let facts = ([quality] + t.hdr.map(Optional.some) + [t.audioCodec, t.audioChannels, t.sizeBytes.map(StreamParser.formatBytes)]).compactMap { $0 }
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
        if let segment = session.activeSegment { return .skip(segment) }
        if session.upNextCountdown != nil { return .playNext }
        return nil
    }

    private func makeAction(_ action: ContextualAction) -> UIAction {
        switch action {
        case .keepWatching:
            return UIAction(title: "Keep Watching", image: UIImage(systemName: "play.fill")) { _ in session.confirmStillWatching() }
        case .skip(let segment):
            return UIAction(title: segment.kind.buttonTitle) { _ in session.skip(segment) }
        case .playNext:
            return UIAction(title: "Play Next", image: UIImage(systemName: "forward.fill")) { _ in
                Task { await session.playUpNext() }
            }
        }
    }

    private func discSubtitleAction(title: String, track: Int?, selected: Int?) -> UIAction {
        UIAction(title: title, state: track == selected ? .on : .off) { _ in session.selectBitmapSubtitle(track) }
    }

    func makeCoordinator() -> Coordinator { Coordinator(session: session) }

    enum ContextualAction: Equatable {
        case keepWatching
        case skip(SkipSegment)
        case playNext
    }

    final class Coordinator: NSObject, AVPlayerViewControllerDelegate {
        let session: PlaybackSession
        let chrome = TVPlayerChrome()
        var subtitleHost: UIHostingController<TVContentOverlay>?
        var action: ContextualAction?
        var bar: TopBar?
        init(session: PlaybackSession) { self.session = session }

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
                .font(.system(size: 20))
                .foregroundStyle(Theme.Palette.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 80)
        .padding(.vertical, 32)
        .frame(maxWidth: .infinity, alignment: .leading)
        // The panel is a tab the viewer swipes into, so focus starts on its first tile.
        .onAppear { if focus == nil { focus = .style(.font) } }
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

/// The tour can't open the system player's info panel, so it draws one of Marquee's tabs over the picture in a
/// frosted panel with the tab names above, where AVKit puts the panel.
struct TVInfoTourPanel: View {
    let session: PlaybackSession
    let model: AppModel
    /// "Info", "Subtitle Style", "Cast" or "Details".
    let tab: String

    /// The tab a tour panel name opens: "tv-info", "subtitle-style", "tv-cast" or "tv-details".
    static func tab(for panel: String?) -> String? {
        switch panel {
        case "subtitle-style": return "Subtitle Style"
        case "tv-info": return "Info"
        case "tv-cast": return "Cast"
        case "tv-details": return "Details"
        default: return nil
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 44) {
                ForEach(["Info", "Subtitle Style", "Cast", "Details"], id: \.self) { name in
                    Text(name)
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(name == tab ? Color.black : Theme.Palette.text)
                        .padding(.horizontal, 26)
                        .padding(.vertical, 10)
                        .background(name == tab ? Color.white : .clear, in: Capsule())
                }
            }
            .padding(.top, 24)
            Group {
                switch tab {
                case "Info": TVInfoPanel(session: session)
                case "Cast": XRayTVPanel(session: session, model: model)
                case "Details": TVDetailsPanel(session: session)
                default: SubtitleStyleTVPanel(model: model)
                }
            }
            .environment(model)
        }
        .frame(maxWidth: .infinity)
        // As dark as AVKit's own panel, so the words read over any picture.
        .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 40, style: .continuous))
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 40, style: .continuous))
        .padding(.horizontal, 90)
        .padding(.top, 60)
        .frame(maxHeight: .infinity, alignment: .top)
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
                Text(title).font(.system(size: 20, weight: .medium)).opacity(0.75).lineLimit(1)
                Text(value)
                    .font(.system(size: 30, weight: .semibold))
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

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = .floating
        view.showsFullScreenToggleButton = true
        view.allowsPictureInPicturePlayback = true
        view.showsSharingServiceButton = false
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }
}
#endif
