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
/// panel: subtitles, and the still-watching question (answered with the player's own button).
struct TVContentOverlay: View {
    let session: PlaybackSession
    let settings: SubtitleSettings

    var body: some View {
        ZStack {
            SubtitleLayer(session: session, settings: settings)
            if session.asksStillWatching {
                StillWatchingPrompt(session: session).transition(.opacity)
            }
        }
        .animation(Theme.Motion.gentle, value: session.asksStillWatching)
    }
}

/// AVKit owns the Apple TV transport, track selection, scrubbing, and Siri Remote interactions. Marquee adds what
/// the system player lacks: Skip Intro and friends as its contextual button, Sources, subtitle search and timing,
/// What Did They Say? and Identify Song in its top bar, and X-Ray, Subtitle Style and Details as info panel tabs.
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
            let host = UIHostingController(rootView: TVContentOverlay(session: session, settings: subtitleSettings))
            host.view.backgroundColor = .clear
            host.view.isUserInteractionEnabled = false
            controller.addChild(host)
            host.view.frame = overlay.bounds
            host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            overlay.addSubview(host.view)
            host.didMove(toParent: controller)
            context.coordinator.subtitleHost = host
        }

        // Tabs in the info panel beside Apple's own: X-Ray first, then how subtitles look, then the stream's details.
        controller.customInfoViewControllers = [
            infoTab("X-Ray", height: 400, XRayTVPanel(session: session, model: model)),
            infoTab("Subtitle Style", height: 440, SubtitleStyleTVPanel(model: model)),
            infoTab("Details", height: 360, PlaybackInfoPanel(session: session, card: false)),
        ]
        return controller
    }

    private func infoTab(_ title: String, height: CGFloat, _ view: some View) -> UIViewController {
        // The identifier lets the remote's tests see which tab is open: AVKit shows only the selected one.
        let tab = UIHostingController(rootView: view.environment(model)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("player-tab-\(title)"))
        tab.title = title
        tab.view.backgroundColor = .clear
        tab.preferredContentSize = CGSize(width: 0, height: height)
        return tab
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        let coordinator = context.coordinator
        if let host = coordinator.subtitleHost, host.rootView.settings != subtitleSettings {
            host.rootView = TVContentOverlay(session: session, settings: subtitleSettings)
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

    private static func sourceTitle(_ source: StreamSource) -> String {
        let t = source.traits
        let parts = [t.resolution == .unknown ? nil : t.resolution.label, t.quality == .unknown ? nil : t.quality.rawValue].compactMap { $0 }
        return parts.isEmpty ? source.providerName : parts.joined(separator: " ")
    }

    private static func sourceDetail(_ source: StreamSource) -> String {
        let t = source.traits
        let parts = [source.providerName] + t.hdr + [t.audioCodec, t.sizeBytes.map(StreamParser.formatBytes)].compactMap { $0 }
        return parts.joined(separator: " · ")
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
        var subtitleHost: UIHostingController<TVContentOverlay>?
        var action: ContextualAction?
        var bar: TopBar?
        init(session: PlaybackSession) { self.session = session }

        func playerViewControllerShouldDismiss(_ playerViewController: AVPlayerViewController) -> Bool {
            // AVKit handles Back while its controls are open. Once it asks to exit, close the embedded view.
            Task { @MainActor in session.stop() }
            return false
        }
    }
}

/// How subtitles look, as a tab in Apple TV's info panel beside X-Ray and Details. Each button shows
/// what's chosen and steps to the next choice when selected, so the Siri Remote needs nothing but
/// swipes and clicks; a preview shows the result, and the subtitles on screen follow as it changes.
struct SubtitleStyleTVPanel: View {
    let model: AppModel
    @FocusState private var focus: Field?

    /// The six looks, then Reset, in the order focus moves through them.
    private enum Field: Hashable {
        case style(SubtitleStyleField)
        case reset
    }

    /// Four to a row: the six looks and Reset make two rows beside the preview.
    private let columns = Array(repeating: GridItem(.flexible(), spacing: Theme.Space.s), count: 4)
    fileprivate static let tileHeight: CGFloat = 125

    var body: some View {
        let settings = model.settings.subtitles
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            HStack(alignment: .top, spacing: 40) {
                preview(settings)
                LazyVGrid(columns: columns, spacing: Theme.Space.s) {
                    ForEach(SubtitleStyleField.allCases) { field in
                        Button { model.settings.subtitles = Self.advanced(field, model.settings.subtitles) } label: {
                            StyleTile(title: field.title, value: field.currentTitle(settings), symbol: "chevron.right")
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
                // Takes whatever the preview leaves, so the tiles are wide enough for "Translucent Box".
                .frame(maxWidth: .infinity)
                .focusSection()
            }
            Text(SubtitleStyleField.footer)
                .font(Theme.Typeface.caption)
                .foregroundStyle(Theme.Palette.textSecondary)
                .lineLimit(2)
        }
        .padding(.horizontal, 60)
        .padding(.vertical, 30)
        .frame(maxWidth: .infinity, alignment: .leading)
        // The panel is a tab the viewer swipes into, so focus starts on its first button.
        .onAppear { if focus == nil { focus = .style(.size) } }
    }

    private static func advanced(_ field: SubtitleStyleField, _ settings: SubtitleSettings) -> SubtitleSettings {
        var next = settings
        field.advance(&next)
        return next
    }

    /// Flow's own overlay at the size it has on the screen, shrunk to fit beside the buttons. Its
    /// margins are those of a full picture, so the text sits where it would on the television.
    private func preview(_ settings: SubtitleSettings) -> some View {
        let scale: CGFloat = 0.6
        let size = CGSize(width: 1000, height: 455)
        return SubtitleOverlay(text: "Subtitles look like this.", settings: settings)
            .frame(width: size.width, height: size.height)
            .background(LinearGradient(colors: [.gray, .black], startPoint: .top, endPoint: .bottom))
            .scaleEffect(scale)
            .frame(width: size.width * scale, height: size.height * scale)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.frame, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// The tour can't open the system player's info panel, so it shows the Subtitle Style tab over the
/// picture, at the foot of the screen where the panel sits.
struct SubtitleStyleTourPanel: View {
    let model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            Text("Subtitle Style")
                .font(Theme.Typeface.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 60)
            SubtitleStyleTVPanel(model: model)
        }
        .padding(.top, 60)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.9)], startPoint: .top, endPoint: .center))
    }
}

/// A label over its value, with a small mark for what selecting does.
private struct StyleTile: View {
    let title: String
    let value: String
    let symbol: String

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xxs) {
            HStack {
                Text(title).font(Theme.Typeface.caption).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: symbol).font(.system(size: 18, weight: .bold))
            }
            Text(value)
                .font(Theme.Typeface.body)
                .fontWeight(.semibold)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, Theme.Space.s)
        .frame(maxWidth: .infinity, minHeight: SubtitleStyleTVPanel.tileHeight, alignment: .leading)
    }
}

/// Focus is the film-stock yellow with dark ink; at rest, the control ink with paper text.
private struct StyleTileButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Tile(configuration: configuration)
    }

    private struct Tile: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isFocused) private var focused

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
            configuration.label
                .foregroundStyle(focused ? Theme.Palette.onBlue : Theme.Palette.text)
                .background(focused ? Theme.Palette.blue : Theme.Palette.control, in: shape)
                .contentShape(shape)
                .scaleEffect(configuration.isPressed ? 0.98 : 1)
                .animation(Theme.Motion.snappy, value: configuration.isPressed)
                .modifier(FocusLift(scale: 1.05))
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
