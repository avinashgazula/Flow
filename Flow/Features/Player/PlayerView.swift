import SwiftUI
import AVKit
import Combine
import FlowKit
#if os(iOS)
import GameController
#endif

struct PlayerView: View {
    @Bindable var session: PlaybackSession
    @Environment(AppModel.self) private var model
    @State private var showSubtitles = false
    @FocusState private var keyboardFocus: Bool
    #if os(iOS)
    /// The shortcuts are for a keyboard that is there: without one, focus has nothing to do but bring up iOS's own.
    private static var takesKeys: Bool { GCKeyboard.coalesced != nil }
    #elseif os(macOS)
    private static var takesKeys: Bool { true }
    #endif
    #if os(iOS)
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    #endif
    #if os(macOS)
    @State private var macControlsVisible = true
    @State private var macHideTask: Task<Void, Never>?
    #endif

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            surface
            #if os(macOS)
            // On iPhone and iPad subtitles sit between the video and Flow's controls; on tvOS in the
            // player's content overlay, beneath its transport bar.
            SubtitleLayer(session: session, settings: model.settings.subtitles)
                // Placed by the picture's edges, and the picture has the whole window.
                .ignoresSafeArea()
            #endif
            #if !os(tvOS)
            if session.showsInfo, session.phase == .playing {
                GeometryReader { geo in
                    let hPad: CGFloat = Platform.isPhone ? 16 : 28
                    #if os(iOS)
                    let topPad: CGFloat = Platform.isPhone ? (verticalSizeClass == .compact ? 56 : 62) : 76
                    let bottomReserved: CGFloat = Platform.isPhone ? (verticalSizeClass == .compact ? 110 : 190) : 180
                    #else
                    let topPad: CGFloat = 68
                    let bottomReserved: CGFloat = 160
                    #endif
                    ZStack(alignment: .topLeading) {
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture { session.showsInfo = false }
                            .accessibilityHidden(true)
                        PlaybackInfoPanel(session: session) {
                            session.showsInfo = false
                        }
                        .frame(maxWidth: min(360, max(220, geo.size.width - hPad * 2)),
                               maxHeight: max(140, geo.size.height - topPad - bottomReserved),
                               alignment: .topLeading)
                        .padding(.top, topPad)
                        .padding(.horizontal, hPad)
                        .padding(.bottom, 16)
                    }
                }
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .topLeading)))
                .zIndex(4)
            }
            // Locked, nothing is offered that can't be pressed.
            if !session.touchLocked { SkipAndUpNextOverlay(session: session) }
            #if os(iOS)
            if session.touchLocked {
                TouchLock(session: session)
                    .zIndex(6.5)
            }
            #endif
            #if os(macOS)
            // On iPhone and iPad the controls draw it, in the play button's place while that is showing.
            if session.isBuffering && session.phase == .playing {
                ProgressView()
                    .controlSize(.large)
                    .tint(Theme.Palette.spot)
                    .padding(22)
                    .playerPanel()
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
            #endif
            #endif
            #if !os(tvOS)
            // On Apple TV it sits in the player's content overlay instead, beneath the transport bar
            // and its Continue Watching button (TVPlayerController).
            if session.asksStillWatching {
                StillWatchingPrompt(session: session)
                    .transition(.opacity)
                    .zIndex(7)
            }
            #endif
            SongCard(recognizer: session.songs)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(.top, Platform.isTV ? 60 : (Platform.isPhone ? 62 : 76))
                .padding(.trailing, Platform.isTV ? 80 : (Platform.isPhone ? 16 : 28))
                #if os(tvOS)
                // Above the system player, never in the way of its focus.
                .allowsHitTesting(false)
                #endif
                .zIndex(5)
            switch session.phase {
            case .connecting(let progress):
                #if os(tvOS)
                ConnectingView(session: session, progress: progress)
                #else
                // `PlayerOpening` is over it.
                EmptyView().accessibilityHidden(progress >= 0)
                #endif
            case .failed(let message):
                PlaybackErrorView(message: message, detail: session.failureDetail,
                                  canTryAnother: session.canTryAnotherSource,
                                  externalPlayer: externalPlayerName,
                                  retry: { session.retry() },
                                  tryAnother: { session.tryNextSource() },
                                  openExternally: { session.handOffToExternalPlayer() },
                                  close: { session.stop() })
            case .finished where session.showsSuggestions:
                SuggestionsEndScreen(session: session)
                    .transition(.opacity)
                    .zIndex(6)
            default:
                EmptyView()
            }
            if let notice = session.notice {
                PlayerNotice(text: notice)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, Platform.isTV ? 60 : 64)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(5)
            }
            #if os(tvOS)
            // The tour can't swipe the remote, so it draws the info panel where it opens, at a tab of its choosing.
            if let tab = TVPanelTab(tourPanel: session.tourPanel) {
                TVPlayerPanels(session: session, model: model, tab: tab, interactive: false)
                    .allowsHitTesting(false)
                    .zIndex(8)
            }
            #endif
        }
        .animation(Theme.Motion.state, value: session.notice)
        .animation(Theme.Motion.spring, value: session.showsSuggestions)
        .animation(Theme.Motion.snappySpring, value: session.showsInfo)
        .animation(Theme.Motion.spring, value: session.asksStillWatching)
        // Subtitles inside the stream are styled by the player item, which only reads the look when it loads.
        .onChange(of: model.settings.subtitles) { _, _ in session.refreshTextStyle() }
        .sheet(isPresented: $showSubtitles) {
            SubtitlePickerView(session: session).environment(model)
        }
        #if os(macOS)
        .frame(minWidth: 640, minHeight: 360)
        .onExitCommand { session.stop() }
        #endif
        #if !os(tvOS)
        .focusable()
        .focusEffectDisabled()
        .focused($keyboardFocus)
        .onAppear { keyboardFocus = Self.takesKeys }
        // Given back on the way out. Left behind, it was what the page underneath returned to once its More menu opened, and
        // iOS brought up the on-screen keyboard for it.
        .onDisappear { keyboardFocus = false }
        .onKeyPress(.space) { session.togglePlay(); return .handled }
        .onKeyPress(.leftArrow) { session.seek(by: -Double(model.settings.playback.seekBackwardSeconds)); return .handled }
        .onKeyPress(.rightArrow) { session.seek(by: Double(model.settings.playback.seekForwardSeconds)); return .handled }
        .onKeyPress(.escape) { session.stop(); return .handled }
        #if os(macOS)
        .onKeyPress(characters: CharacterSet(charactersIn: "fF")) { _ in
            NSApp.keyWindow?.toggleFullScreen(nil)
            return .handled
        }
        #endif
        .onKeyPress(characters: CharacterSet(charactersIn: "sS")) { _ in
            if let segment = session.activeSegment { session.skip(segment); return .handled }
            return .ignored
        }
        #endif
        #if os(iOS)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        // Locked, a swipe from an edge asks twice before it leaves the film.
        .defersSystemGestures(on: session.touchLocked ? .all : [])
        .sensoryFeedback(.impact(weight: .medium), trigger: session.touchLocked)
        // Whatever needs an answer, or is over, needs the screen back.
        .onChange(of: needsTouch) { _, needed in if needed { session.touchLocked = false } }
        // Usually turned already by the opening.
        .onChange(of: session.phase == .playing, initial: true) { _, playing in
            if playing, model.settings.playback.autoRotate { OrientationLock.landscape() }
        }
        .onDisappear { OrientationLock.restore() }
        #endif
    }

    #if os(macOS)
    /// AVPlayerView brings Apple's own controls; the built-in decoder's picture gets Flow's.
    @ViewBuilder
    private var macVideo: some View {
        if let universal = session.universal {
            UniversalSurface(player: universal)
                .overlay { UniversalMacControls(session: session) }
        } else {
            MacPlayerView(player: session.player) { session.pictureView = $0 }
        }
    }
    #endif

    private var externalPlayerName: String? {
        let player = model.settings.playback.externalPlayer
        return player != .none && Platform.externalPlayers.contains(player) ? player.title : nil
    }

    /// Whether the loading, error or end screen is over the player, which then leaves the remote to it.
    private var isCovered: Bool {
        switch session.phase {
        case .connecting, .failed: true
        case .finished: session.showsSuggestions
        default: false
        }
    }

    #if os(iOS)
    private var needsTouch: Bool {
        if session.asksStillWatching { return true }
        switch session.phase {
        case .failed, .finished: return true
        default: return false
        }
    }
    #endif

    @ViewBuilder
    private var surface: some View {
        #if os(iOS)
        // Rapidly opening another title can reuse the outgoing controls during their
        // transition. Its layer, PiP controller and scrub position belong to one session.
        IOSPlayerControls(session: session, showSubtitles: $showSubtitles)
            .id(session.id)
        #elseif os(tvOS)
        if let universal = session.universal {
            UniversalTVPlayer(session: session, universal: universal, model: model) { showSubtitles = true }
                .disabled(isCovered)
        } else {
            TVPlayerController(session: session, model: model, subtitleSettings: model.settings.subtitles, takesRemote: !isCovered && !session.isStopping) { showSubtitles = true }
                .id(session.id)
                .ignoresSafeArea()
        }
        #else
        let topBarVisible = macControlsVisible || !session.isPlayingState || session.showsInfo
        macVideo
            .onContinuousHover { phase in
                if case .active = phase { revealMacControls() }
            }
            .onAppear { revealMacControls() }
            .onChange(of: session.isPlayingState) { _, _ in revealMacControls() }
            .overlay(alignment: .topLeading) {
                // Close sits top left, where a Mac window's own close lives; Esc does the same.
                MacControlBar {
                    MacBarButton(systemImage: "xmark", label: "Close Player") { session.stop() }
                }
                .padding(12)
                .opacity(topBarVisible ? 1 : 0)
                .allowsHitTesting(topBarVisible)
                .animation(macControlsVisible ? Theme.Motion.state : Theme.Motion.exit, value: topBarVisible)
            }
            .overlay(alignment: .topTrailing) {
                MacControlBar {
                    if !session.chapters.isEmpty {
                        Menu {
                            ForEach(session.chapters) { chapter in
                                Button(chapter.title.isEmpty ? TimeFormat.clock(chapter.start) : chapter.title) { session.seek(toChapter: chapter) }
                            }
                        } label: {
                            Image(systemName: "list.bullet.rectangle").macBarIcon()
                        }
                        .macBarMenu(label: "Chapters")
                    }
                    if !session.bitmapTracks.isEmpty {
                        Menu {
                            Picker("Subtitles", selection: Binding(get: { session.selectedBitmapTrack }, set: { session.selectBitmapSubtitle($0) })) {
                                Text("Off").tag(Int?.none)
                                ForEach(session.bitmapTracks) { Text($0.title).tag(Int?.some($0.id)) }
                            }
                            .pickerStyle(.inline)
                        } label: {
                            Image(systemName: session.selectedBitmapTrack == nil ? "captions.bubble" : "captions.bubble.fill").macBarIcon()
                        }
                        .macBarMenu(label: "Disc Subtitles")
                    }
                    if let universal = session.universal { UniversalTrackMenu(session: session, universal: universal) }
                    MacPlayerMenu(session: session)
                    MacBarButton(systemImage: session.showsInfo ? "info.circle.fill" : "info.circle", label: "Playback Info") { session.showsInfo.toggle() }
                    MacBarButton(systemImage: "magnifyingglass", label: "Search Subtitles") { showSubtitles = true }
                }
                .padding(12)
                .opacity(topBarVisible ? 1 : 0)
                .allowsHitTesting(topBarVisible)
                .animation(macControlsVisible ? Theme.Motion.state : Theme.Motion.exit, value: topBarVisible)
            }
        #endif
    }

    #if os(macOS)
    private func revealMacControls() {
        macControlsVisible = true
        macHideTask?.cancel()
        macHideTask = Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if !Task.isCancelled, session.isPlayingState { macControlsVisible = false }
        }
    }
    #endif
}

#if os(tvOS)
/// While the stream starts: the title's pictures, one after the other, and its logo, which lights up as the film loads.
/// Nothing shouts; it's the opening of a film, not a loading screen.
struct ConnectingView: View {
    let session: PlaybackSession
    let progress: Double
    private var slow: Bool { session.isSlowToStart }
    @State private var wait: OpeningProgress
    @Environment(AppModel.self) private var model

    init(session: PlaybackSession, progress: Double) {
        self.session = session
        self.progress = progress
        _wait = State(initialValue: .ongoing(for: session.request.item))
    }

    private enum Choice: Hashable { case loading, resume, beginning, another }
    @FocusState private var focus: Choice?

    /// The resume screen goes on as it was until the first picture, with the buttons' row saying what is happening.
    var body: some View {
        TitleStage(item: session.request.item, logoPath: session.logoPath,
                   line: TitleStage<AnyView>.line(session.request.episodeRef, title: session.request.episode?.title), offer: session.openingOffer,
                   // Apple TV's own margins, which the resume screen before this one keeps to.
                   safeArea: EdgeInsets(top: 60, leading: 80, bottom: 60, trailing: 80), opening: wait) {
            HStack(spacing: Theme.Space.m) {
                if let position = session.resumePrompt {
                    Button { session.answerResume(true) } label: {
                        Label("Resume from \(TimeFormat.clock(position))", systemImage: "play.fill").lineLimit(1)
                    }
                    .buttonStyle(HeroButtonStyle(kind: .pill, fill: false))
                    .focused($focus, equals: .resume)
                    Button { session.answerResume(false) } label: {
                        Label("Start from the Beginning", systemImage: "arrow.counterclockwise").lineLimit(1)
                    }
                    .buttonStyle(HeroButtonStyle(kind: .labelled, fill: false))
                    .focused($focus, equals: .beginning)
                } else {
                    // One view throughout, as it holds the remote.
                    Text(slow ? "This is taking longer than usual." : wait.fact ?? "Loading from \(session.source.providerName)…")
                        .contentTransition(.opacity)
                        .font(Theme.Typeface.control)
                        .foregroundStyle(.white.opacity(0.85))
                        .accessibilityIdentifier("player-loading")
                        // Holds the remote while there is nothing to press, so Back leaves and the rest does nothing.
                        .focusable(!(slow && session.canTryAnotherSource))
                        .focused($focus, equals: .loading)
                        .openingFocus($focus, .loading)
                    if slow, session.canTryAnotherSource {
                        Button("Try Another Source") { session.tryNextSource() }
                            .buttonStyle(HeroButtonStyle(kind: .labelled, fill: false))
                            .focused($focus, equals: .another)
                            .openingFocus($focus, .another)
                    }
                }
            }
            // As tall as the resume screen's buttons, so the title above doesn't move when one takes over from the other.
            .fixedSize(horizontal: true, vertical: false)
            .frame(minHeight: 52 * Theme.scale, alignment: .leading)
        }
        .task { await wait.run(for: session.request.item, in: model) }
        .onChange(of: progress, initial: true) { note(ticked: false) }
        .onChange(of: wait.ticks) { note(ticked: true) }
        .onChange(of: session.resumePrompt != nil, initial: true) { _, asks in if asks { focus = .resume } }
        .transition(.opacity)
        .onExitCommand { session.stop() }
    }

    private func note(ticked: Bool) {
        wait.update(loaded: min(0.99, 0.1 + 0.9 * progress), source: session.source.id, ticked: ticked, asking: session.resumePrompt != nil)
    }
}
#endif

struct PlaybackErrorView: View {
    let message: String
    /// The player's error domain and code, small and selectable, for reporting.
    var detail: String?
    var canTryAnother = false
    var tryAnotherTitle = "Try Another Source"
    var externalPlayer: String?
    let retry: () -> Void
    var tryAnother: () -> Void = {}
    var openExternally: () -> Void = {}
    let close: () -> Void
    #if os(tvOS)
    private enum Choice: Hashable { case another, again }
    @FocusState private var focus: Choice?
    #endif

    var body: some View {
        ZStack {
            // Solid, as the system player's own spinner keeps turning underneath and showed through.
            Color.black.ignoresSafeArea()
            VStack(spacing: Theme.Space.m) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 34 * Theme.scale, weight: .semibold))
                    .foregroundStyle(Theme.Palette.warn)
                Text("Couldn't Play").font(Theme.Typeface.title)
                Text(message)
                    .font(Theme.Typeface.body)
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460 * Theme.scale)
                if let detail {
                    Text(detail)
                        .font(Theme.Typeface.micro)
                        .foregroundStyle(Theme.Palette.textTertiary)
                        #if !os(tvOS)
                        .textSelection(.enabled)
                        #endif
                }
                VStack(spacing: Theme.Space.s) {
                    if canTryAnother {
                        Button(tryAnotherTitle, action: tryAnother).buttonStyle(PlayerActionStyle(prominent: true))
                            #if os(tvOS)
                            .focused($focus, equals: .another)
                            #endif
                    }
                    if let externalPlayer {
                        Button("Open in \(externalPlayer)", action: openExternally).buttonStyle(PlayerActionStyle())
                    }
                    HStack(spacing: Theme.Space.s) {
                        Button("Try Again", action: retry)
                            .buttonStyle(PlayerActionStyle(prominent: !canTryAnother))
                            #if os(tvOS)
                            .focused($focus, equals: .again)
                            #endif
                        Button("Close", action: close).buttonStyle(PlayerActionStyle())
                    }
                }
                .padding(.top, Theme.Space.s)
            }
            .padding(Theme.Space.xl)
        }
        #if os(tvOS)
        // The player behind goes as this arrives, and it often took focus with it: the remote then had nothing to press.
        .openingFocus($focus, canTryAnother ? .another : .again)
        .onExitCommand(perform: close)
        #endif
    }
}

/// A brief, quiet message over the picture.
struct PlayerNotice: View {
    let text: String

    var body: some View {
        Text(text)
            .font(Theme.Typeface.control)
            .foregroundStyle(Theme.Palette.fg)
            .multilineTextAlignment(.center)
            .padding(.horizontal, Platform.isTV ? 30 : 18)
            .padding(.vertical, Platform.isTV ? 14 : 10)
            .playerCapsule()
            .overlay(Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 1))
            .frame(maxWidth: 520 * Theme.scale)
            .padding(.horizontal, 24)
            .allowsHitTesting(false)
    }
}

/// Flow's own subtitles: the viewer's font, colour, edge and background, or, with "Keep original ASS
/// styling", the colour, weight, size and placement an ASS/SSA author gave each line.
struct SubtitleOverlay: View, Equatable {
    let text: AttributedString?
    let settings: SubtitleSettings
    /// The cues on screen, for ASS styling. Only drawn (instead of `text`) when `keepASSStyling` is on.
    var cues: [SubtitleCue] = []
    var aboveTransport = false
    /// Lines that go at the top of the picture unless their own styling says otherwise.
    var atTop = false
    /// Drawn over the picture alone, not the whole screen, so its foot is where the picture ends.
    var onPicture = false
    /// How tall the black bar under the picture is; the lines stand wholly in it or wholly in the picture.
    var bar: CGFloat = 0
    /// How far the controls push the lines up.
    var lift: CGFloat = 0

    init(text: AttributedString?, settings: SubtitleSettings, cues: [SubtitleCue] = [], aboveTransport: Bool = false, atTop: Bool = false,
         onPicture: Bool = false, bar: CGFloat = 0, lift: CGFloat = 0) {
        self.text = text
        self.settings = settings
        self.cues = cues
        self.aboveTransport = aboveTransport
        self.atTop = atTop
        self.onPicture = onPicture
        self.bar = bar
        self.lift = lift
    }

    init(text: String?, settings: SubtitleSettings, cues: [SubtitleCue] = [], aboveTransport: Bool = false, onPicture: Bool = false,
         bar: CGFloat = 0, lift: CGFloat = 0) {
        self.init(text: text.map { AttributedString($0) }, settings: settings, cues: cues, aboveTransport: aboveTransport, onPicture: onPicture,
                  bar: bar, lift: lift)
    }

    private struct Line {
        let text: AttributedString
        /// What the line breaks leave, blank ones dropped.
        var rows: [AttributedString] {
            text.characters.split(separator: "\n").map { AttributedString(text[$0.startIndex..<$0.endIndex]) }
        }
        let style: SubtitleCueStyle?
    }

    /// Lines that share an alignment stack together; the others sit in their own corner.
    private struct Block: Identifiable {
        let alignment: Int
        let lines: [Line]
        var id: Int { alignment }
    }

    var body: some View {
        GeometryReader { proxy in
            let blocks = self.blocks
            ZStack {
                if blocks.isEmpty {
                    if let text, !text.characters.isEmpty {
                        block([Line(text: text, style: nil)], in: proxy.size)
                    }
                } else {
                    ForEach(blocks) { block($0.lines, in: proxy.size) }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }

    private var blocks: [Block] {
        guard settings.keepASSStyling else { return [] }
        let styled = cues.filter { $0.style != nil }
        guard !styled.isEmpty else { return [] }
        let grouped = Dictionary(grouping: styled) { $0.style?.alignment ?? 2 }
        return grouped.keys.sorted().map { key in
            Block(alignment: key, lines: grouped[key, default: []].map { Line(text: AttributedString($0.text), style: $0.style) })
        }
    }

    /// One alignment's lines, placed by the author's margins or, without them, where the viewer's
    /// own subtitles sit.
    private func block(_ lines: [Line], in size: CGSize) -> some View {
        let style = lines.first?.style
        let placement = style?.placement
        let vertical = placement?.vertical ?? (atTop ? .top : .bottom)
        let horizontal = placement?.horizontal ?? .centre
        let boxed = settings.background.drawsBox
        let textAlignment: TextAlignment = horizontal == .left ? .leading : horizontal == .right ? .trailing : .center
        let lineHeight = fontSize(style, height: size.height) * 1.22 + (boxed ? 6 * Theme.scale : 0)
        return SubtitleEdge(vertical: vertical, standard: standardMargin(style, size: size, top: vertical == .top),
                            raise: vertical == .bottom ? raise(style, height: size.height) : 0,
                            atLeast: vertical == .bottom && aboveTransport ? size.height * MPVOptions.transportShare : 0,
                            reserve: 2 * lineHeight + (boxed ? 3 : 0), bar: bar) {
            VStack(alignment: horizontal == .left ? .leading : horizontal == .right ? .trailing : .center, spacing: boxed ? 3 : 0) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    ForEach(Array(line.rows.enumerated()), id: \.offset) { _, part in
                        row(part, style: line.style, height: size.height, alignment: textAlignment)
                    }
                }
            }
            .padding(.leading, sideMargin(style?.marginL, width: size.width))
            .padding(.trailing, sideMargin(style?.marginR, width: size.width))
            .frame(maxWidth: .infinity, alignment: Alignment(horizontal: horizontal == .left ? .leading : horizontal == .right ? .trailing : .center, vertical: .center))
        }
    }

    /// The author's margin when they gave one; otherwise the usual spot.
    private func standardMargin(_ style: SubtitleCueStyle?, size: CGSize, top: Bool) -> CGFloat {
        let authored = (style?.marginV ?? 0) * size.height
        if authored > 0 { return authored }
        if top { return Platform.isTV ? 60 : 24 }
        return Platform.isTV ? size.height / 12 : onPicture ? size.height / 20 : 48
    }

    /// The viewer's setting, for lines whose author didn't place them, and the controls.
    private func raise(_ style: SubtitleCueStyle?, height: CGFloat) -> CGFloat {
        ((style?.marginV ?? 0) > 0 ? 0 : height * min(max(settings.verticalPosition, 0), 0.4)) + lift
    }

    private func sideMargin(_ fraction: Double?, width: CGFloat) -> CGFloat {
        if let fraction, fraction > 0 { return fraction * width }
        return 40
    }

    private func row(_ text: AttributedString, style: SubtitleCueStyle?, height: CGFloat, alignment: TextAlignment) -> some View {
        let size = fontSize(style, height: height)
        let color = style?.colour != nil ? Color(red: style?.red ?? 1, green: style?.green ?? 1, blue: style?.blue ?? 1) : settings.color.color
        let weight: Font.Weight = style?.bold.map { $0 ? .bold : .regular } ?? settings.weight.fontWeight
        return glyphs(text, font: font(size: size, weight: weight, italic: style?.italic == true), color: color, size: size, alignment: alignment)
            .padding(.horizontal, 10 * Theme.scale)
            .padding(.vertical, settings.background.drawsBox ? 3 * Theme.scale : 0)
            .background(settings.background.drawsBox ? Color.black.opacity(settings.background.boxOpacity(settings.backgroundOpacity)) : .clear,
                        in: RoundedRectangle(cornerRadius: 6 * Theme.scale, style: .continuous))
    }

    /// ASS sizes measure the whole line, a little more than the em SwiftUI sizes by, so the author's
    /// fraction of the picture height is trimmed to match.
    private func fontSize(_ style: SubtitleCueStyle?, height: CGFloat) -> CGFloat {
        if let scale = style?.scale, height > 0 { return max(scale * height * 0.85, 10) }
        return baseSize * settings.fontScale
    }

    private func font(size: CGFloat, weight: Font.Weight, italic: Bool) -> Font {
        var font: Font
        switch settings.font {
        case .system: font = .custom(Theme.Typeface.cut(size, weight), fixedSize: size)
        case .device, .condensed: font = .system(size: size, weight: weight, design: .default)
        case .rounded: font = .system(size: size, weight: weight, design: .rounded)
        case .serif: font = .system(size: size, weight: weight, design: .serif)
        case .monospaced: font = .system(size: size, weight: weight, design: .monospaced)
        }
        if settings.font == .condensed { font = font.width(.condensed) }
        return italic ? font.italic() : font
    }

    /// The text with its edge: shadows for the soft and relief looks, eight dark copies around it for an outline.
    @ViewBuilder
    private func glyphs(_ text: AttributedString, font: Font, color: Color, size: CGFloat, alignment: TextAlignment) -> some View {
        let base = Text(text).font(font).multilineTextAlignment(alignment)
        switch settings.edgeStyle {
        case .none:
            base.foregroundStyle(color)
        case .dropShadow:
            base.foregroundStyle(color)
                .shadow(color: .black.opacity(0.85), radius: 2.5, x: 1, y: 1.5)
        case .raised:
            base.foregroundStyle(color)
                .shadow(color: .black.opacity(0.85), radius: 0, x: 1, y: 1)
                .shadow(color: .white.opacity(0.6), radius: 0, x: -1, y: -1)
        case .depressed:
            base.foregroundStyle(color)
                .shadow(color: .white.opacity(0.6), radius: 0, x: 1, y: 1)
                .shadow(color: .black.opacity(0.85), radius: 0, x: -1, y: -1)
        case .outline:
            let width = max(1, size * 0.06)
            ZStack {
                ForEach(0..<8, id: \.self) { step in
                    let angle = Double(step) * .pi / 4
                    base.foregroundStyle(.black)
                        .offset(x: CGFloat(cos(angle)) * width, y: CGFloat(sin(angle)) * width)
                }
                base.foregroundStyle(color)
            }
        }
    }

    private var baseSize: CGFloat { Platform.isTV ? 44 : Platform.isPhone ? 20 : 28 }
}

/// Stands a block of lines off the top or the foot of the screen, once it is known how tall they came out.
private struct SubtitleEdge: Layout {
    let vertical: SubtitleCueStyle.Vertical
    let standard: CGFloat
    let raise: CGFloat
    let atLeast: CGFloat
    let reserve: CGFloat
    let bar: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions() }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for lines in subviews {
            let width = ProposedViewSize(width: bounds.width, height: nil)
            let height = lines.sizeThatFits(width).height
            let inset = SubtitlePlacement.inset(standard: standard, raise: raise, atLeast: atLeast, block: height, reserve: reserve,
                                                bar: bar, screenHeight: bounds.height)
            let y = switch vertical {
            case .top: bounds.minY + inset
            case .bottom: bounds.maxY - inset - height
            default: bounds.midY - height / 2
            }
            lines.place(at: CGPoint(x: bounds.minX, y: y), proposal: width)
        }
    }
}

extension SubtitleWeight {
    var fontWeight: Font.Weight {
        switch self {
        case .regular: return .regular
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        case .heavy: return .heavy
        }
    }
}

/// Skip Intro / Skip Credits and the Up Next countdown (iOS and macOS): in the corner over a bare picture, and with the
/// controls up in their own row beside the panel buttons (`NudgePill`), so nothing floats between the two.
struct SkipAndUpNextOverlay: View {
    let session: PlaybackSession
    @Environment(AppModel.self) private var model
    #if os(iOS)
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    #endif

    /// An iPhone held upright has no room for them beside the title: there they stand just over the row.
    private var rowTakesPill: Bool {
        #if os(iOS)
        session.controlsUp && !(Platform.isPhone && verticalSizeClass == .regular)
        #else
        false
        #endif
    }

    private var bottomInset: CGFloat {
        #if os(iOS)
        guard session.controlsUp else { return Platform.isPhone ? 10 : 24 }
        return Platform.isPhone ? 128 : 136
        #else
        // Over the Mac's own transport bar.
        return 120
        #endif
    }

    /// In line with the right edge of the scrubber and the panel buttons.
    private static var trailingInset: CGFloat {
        #if os(iOS)
        Platform.isPhone ? 16 : 28
        #else
        36
        #endif
    }

    var body: some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                // An open options or episodes panel takes this corner; nothing floats over it.
                if session.panelOpen {
                    EmptyView()
                } else if let countdown = session.upNextCountdown, let next = session.upNext {
                    if !rowTakesPill {
                        UpNextCard(next: next, countdown: countdown, total: model.settings.playback.nextEpisodeCountdownSeconds,
                                   play: { Task { await session.playUpNext() } },
                                   cancel: { session.cancelUpNext() })
                            .transition(.opacity)
                    }
                } else if session.showsSuggestions, session.phase == .playing {
                    SuggestionsCard(session: session)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                } else if session.offer != nil, !rowTakesPill {
                    NudgePill(session: session)
                        .transition(.scale(scale: 0.9, anchor: .bottomTrailing).combined(with: .opacity))
                }
            }
            .padding(.trailing, Self.trailingInset)
            .padding(.bottom, bottomInset)
        }
        .animation(Theme.Motion.gentle, value: session.activeSegment)
        .animation(Theme.Motion.gentle, value: session.panelOpen)
        .animation(Theme.Motion.gentle, value: session.upNextCountdown == nil)
        .animation(Theme.Motion.gentle, value: session.showsSuggestions)
        .animation(Theme.Motion.state, value: session.controlsUp)
    }
}

/// What the player offers at this moment as one button, as tall as the controls it stands beside: skip this, or the next
/// episode with the seconds left and a way to stay.
struct NudgePill: View {
    let session: PlaybackSession

    var body: some View {
        switch session.offer {
        case .nextEpisode(let countdown):
            HStack(spacing: 4) {
                if countdown != nil {
                    Button("Cancel") { session.cancelUpNext() }
                        .buttonStyle(QuietButtonStyle())
                        .accessibilityHint("Stays on this episode")
                }
                pill(UpNextTiming.nextEpisodeTitle(countdown: countdown), icon: "play.fill") { Task { await session.playUpNext() } }
            }
        case .skip(let segment):
            pill(segment.kind.buttonTitle, icon: "forward.end.fill") { session.skip(segment) }
        case nil:
            EmptyView()
        }
    }

    private func pill(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title).monospacedDigit().contentTransition(.numericText(countsDown: true))
                Image(systemName: icon).font(.system(size: 12, weight: .bold))
            }
            .font(Theme.Typeface.control)
            .lineLimit(1)
            .padding(.horizontal, 20)
            // The panel buttons' capsule beside it.
            .frame(height: 48)
        }
        .buttonStyle(PlayerPillStyle())
        .fixedSize()
    }
}

/// The next episode's still with a ring that drains as the countdown runs; tap it to play now.
struct UpNextCard: View {
    let next: PlaybackRequest
    let countdown: Int
    let total: Int
    let play: () -> Void
    let cancel: () -> Void

    private var fraction: Double { total > 0 ? Double(countdown) / Double(total) : 0 }

    var body: some View {
        HStack(spacing: 14) {
            Button(action: play) {
                RemoteImage(url: TMDBImage.url(next.episode?.stillPath, size: .still) ?? next.item.smallBackdropURL, maxPixel: 400, fallbackTitle: next.item.title)
                    .frame(width: 136, height: 76.5)
                    .overlay(Color.black.opacity(0.28))
                    .overlay {
                        ZStack {
                            Circle().stroke(.white.opacity(0.25), lineWidth: 2.5)
                            Circle()
                                .trim(from: 0, to: fraction)
                                .stroke(Theme.Palette.red, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                                .animation(.linear(duration: 1), value: fraction)
                            Image(systemName: "play.fill").font(.system(size: 13, weight: .bold))
                        }
                        .frame(width: 38, height: 38)
                    }
                    .artworkShape()
            }
            .buttonStyle(CardButtonStyle())
            .accessibilityLabel("Play next episode now")

            VStack(alignment: .leading, spacing: 3) {
                Text("Up Next · \(countdown)s")
                    .font(Theme.Typeface.micro)
                    .foregroundStyle(Theme.Palette.red)
                    .contentTransition(.numericText(countsDown: true))
                Text(next.episode?.title ?? next.item.title)
                    .font(Theme.Typeface.headline)
                    .foregroundStyle(Theme.Palette.fg)
                    .lineLimit(2)
                if let ep = next.episode {
                    Text("Season \(ep.season), Episode \(ep.number)")
                        .font(Theme.Typeface.caption)
                        .foregroundStyle(Theme.Palette.muted)
                }
                Button("Cancel", action: cancel)
                    .buttonStyle(QuietButtonStyle())
                    .padding(.leading, -(Theme.Space.m + 2))
                    .padding(.top, 4)
            }
            .frame(maxWidth: Platform.isPhone ? 156 : 188, alignment: .leading)
        }
        .padding(10)
        .padding(.trailing, 6)
        // It sits on the picture with no scrim, so it is a flat ink panel: grey text on clear glass vanished into a bright frame.
        .playerPanel(radius: Platform.isTV ? 32 : 20)
    }
}

struct CircleButton: View {
    let systemImage: String
    /// What VoiceOver says, and the Mac's tooltip: an icon alone reads as its symbol's name.
    let label: String
    var size: CGFloat = 44
    /// On a page of the app instead of over a film: the theme's ink, where white would be lost on light paper.
    var onPage = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size * 0.38, weight: .semibold))
                .frame(width: size, height: size)
        }
        .buttonStyle(PlayerButtonStyle(onPage: onPage))
        .accessibilityLabel(label)
        #if os(macOS)
        .help(label)
        #endif
    }
}

extension View {
    /// What every panel and notice over the picture wears, as in Apple's player: a rounded dark material with no
    /// border, dense enough that text stays readable over a bright frame. The player is always dark (`darkScope()`).
    func playerPanel(radius: CGFloat = Theme.Radius.player) -> some View {
        background(.regularMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .environment(\.colorScheme, .dark)
    }
}

extension View {
    /// What groups of controls over the picture sit on, as in Apple's player: Liquid Glass on iOS 26, an ultra-thin
    /// material capsule before it. Only for a group's backing; a single button is bare.
    func playerCapsule() -> some View { modifier(PlayerCapsule()) }
}

private struct PlayerCapsule: ViewModifier {
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26, macOS 26, tvOS 26, *) {
            // Not interactive: interactive glass could take the first tap meant for a button inside it.
            content.glassEffect(.regular, in: Capsule())
        } else {
            content.background(.ultraThinMaterial, in: Capsule())
        }
        #else
        content.background(.ultraThinMaterial, in: Capsule())
        #endif
    }
}

/// A button on the picture, like the system player's: no box and no border, a white symbol with a soft shadow for
/// bright frames, and a round highlight under the pointer, on focus and while pressed.
struct PlayerButtonStyle: ButtonStyle {
    var onPage = false

    func makeBody(configuration: Configuration) -> some View {
        PlayerButtonBody(configuration: configuration, onPage: onPage)
    }
}

private struct PlayerButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let onPage: Bool
    @Environment(\.isFocused) private var focused
    @State private var hovering = false

    var body: some View {
        let lit = focused || hovering
        let ink = onPage ? Theme.Palette.fg : .white
        configuration.label
            .foregroundStyle(ink)
            .shadow(color: .black.opacity(onPage ? 0 : 0.45), radius: 4, y: 1)
            .background(Circle().fill(ink.opacity(configuration.isPressed ? 0.28 : lit ? 0.16 : 0)))
            .contentShape(Circle())
            .modifier(PressFeedback(pressed: configuration.isPressed, scale: 0.94, animation: Theme.Motion.hover))
            .animation(Theme.Motion.hover, value: lit)
            #if !os(tvOS)
            .onHover { hovering = $0 }
            #endif
    }
}

/// Skip Intro and Next Episode: a white pill with dark text, the one filled control over the picture.
struct PlayerPillStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PlayerActionBody(configuration: configuration, prominent: true, compact: false, padded: false)
    }
}

/// A row in a player panel, like the system player's menus: no rule under it, a soft rounded highlight under the
/// pointer, on focus and while pressed.
struct PlayerRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PlayerRowBody(configuration: configuration)
    }
}

private struct PlayerRowBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.isFocused) private var focused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        let lit = focused || hovering || configuration.isPressed
        let corner = Platform.isTV ? 16 : Theme.Radius.player * 0.8
        configuration.label
            .foregroundStyle(focused ? Theme.Palette.onHighlight : Color.white)
            .padding(.vertical, Theme.Space.xs)
            .padding(.horizontal, Theme.Space.xs)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(focused ? Theme.Palette.highlight : Color.white.opacity(lit ? 0.14 : 0)))
            .contentShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .animation(reduceMotion ? .easeOut(duration: 0.12) : (Platform.isTV ? Theme.Motion.snappySpring : Theme.Motion.hover), value: lit)
            #if !os(tvOS)
            .onHover { hovering = $0 }
            #endif
    }
}

/// A tab in a player panel: a white capsule when current, a faint one otherwise. No borders. On Apple TV white is kept for
/// the focused one, and the current one rests a little brighter than the others.
struct PlayerChipStyle: ButtonStyle {
    let current: Bool

    func makeBody(configuration: Configuration) -> some View {
        PlayerChipBody(configuration: configuration, current: current)
    }
}

private struct PlayerChipBody: View {
    let configuration: ButtonStyleConfiguration
    let current: Bool
    @Environment(\.isFocused) private var focused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        let lit = focused || hovering
        let white = focused || (current && !Platform.isTV)
        let motion = reduceMotion ? .easeOut(duration: 0.12) : (Platform.isTV ? Theme.Motion.snappySpring : Theme.Motion.hover)
        configuration.label
            .font(Theme.Typeface.control)
            .padding(.horizontal, 14 * Theme.scale)
            .padding(.vertical, 7 * Theme.scale)
            .foregroundStyle(white ? Theme.Palette.onSpot : Color.white)
            .background(Capsule().fill(white ? Theme.Palette.spot : Color.white.opacity(current ? 0.3 : lit ? 0.25 : 0.12)))
            .contentShape(Capsule())
            .scaleEffect(focused && !reduceMotion ? 1.05 : 1)
            .animation(motion, value: lit)
            .modifier(PressFeedback(pressed: configuration.isPressed, scale: 0.96, animation: Theme.Motion.snappySpring))
            #if !os(tvOS)
            .onHover { hovering = $0 }
            #endif
    }
}

/// A text button in the player, like the system player's: a white pill for the main action, a glass one for the
/// rest. No borders.
struct PlayerActionStyle: ButtonStyle {
    var prominent = false
    /// For rows and cards, where a full-size pill would dominate.
    var compact = false
    /// Drawn as focused while something else holds the remote for it.
    var lit = false

    func makeBody(configuration: Configuration) -> some View {
        PlayerActionBody(configuration: configuration, prominent: prominent, compact: compact, padded: true, heldLit: lit)
    }
}

private struct PlayerActionBody: View {
    let configuration: ButtonStyleConfiguration
    let prominent: Bool
    let compact: Bool
    let padded: Bool
    var heldLit = false
    @Environment(\.isFocused) private var focused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    @ViewBuilder
    private var labelContent: some View {
        if padded {
            configuration.label
                .font(compact ? Theme.Typeface.controlSmall : Theme.Typeface.control)
                .padding(.horizontal, (compact ? 14 : 22) * Theme.scale)
                .padding(.vertical, (compact ? 7 : 12) * Theme.scale)
        } else {
            configuration.label
        }
    }

    var body: some View {
        let lit = focused || hovering || heldLit
        let motion = reduceMotion ? .easeOut(duration: 0.12) : (Platform.isTV ? Theme.Motion.snappySpring : Theme.Motion.hover)
        // On Apple TV only the focused button is white, so the main one rests frosted like the others.
        if prominent && !Platform.isTV {
            labelContent
                // The theme's own action colour, as the Play that led here.
                .foregroundStyle(lit ? Theme.Palette.onHighlight : Theme.Palette.onSolid)
                .background(Capsule().fill(lit ? Theme.Palette.highlight : Theme.Palette.solid))
                .opacity(configuration.isPressed ? 0.8 : 1)
                .shadow(color: .black.opacity(0.3), radius: 8, y: 2)
                .contentShape(Capsule())
                .scaleEffect(focused && !reduceMotion ? 1.06 : 1)
                .animation(motion, value: lit)
                .modifier(PressFeedback(pressed: configuration.isPressed, scale: 0.96, animation: Theme.Motion.snappySpring))
                #if !os(tvOS)
                .onHover { hovering = $0 }
                #endif
        } else {
            labelContent
                .foregroundStyle(lit ? Theme.Palette.onHighlight : Color.white)
                .background(Capsule().fill(lit ? Theme.Palette.highlight : .clear))
                .playerCapsule()
                .contentShape(Capsule())
                .scaleEffect(focused && !reduceMotion ? 1.06 : 1)
                .opacity(configuration.isPressed ? 0.8 : 1)
                .animation(motion, value: lit)
                .modifier(PressFeedback(pressed: configuration.isPressed, scale: 0.96, animation: Theme.Motion.snappySpring))
                #if !os(tvOS)
                .onHover { hovering = $0 }
                #endif
        }
    }
}

#if !os(tvOS)
/// Apple TV–style scrubber: a hairline track that thickens while you drag.
struct Scrubber: View {
    let current: Double
    let duration: Double
    var buffered: Double = 0
    /// A picture of the frame at `previewTime`, shown above the track while scrubbing.
    var preview: CGImage? = nil
    var previewTime: Double? = nil
    /// Intro, recap and credits spans, marked on the track so you can see what a skip button will jump over.
    var segments: [SkipSegment] = []
    /// Chapter start times in seconds, drawn as notches in the track.
    var chapters: [Double] = []
    let onScrub: (Double?) -> Void
    let onCommit: (Double) -> Void

    @State private var dragging: Double?
    @State private var cachedGapTimes: [Double] = []

    /// Segments that sit inside the runtime and have a length; anything else is bad metadata.
    private var markedSegments: [SkipSegment] {
        guard duration > 0 else { return [] }
        return segments.filter { $0.end > $0.start && $0.start >= 0 && $0.end <= duration }
    }

    /// Chapter starts worth a notch. A film with dozens of chapters would turn the track into a comb.
    private var chapterNotches: [Double] {
        guard duration > 0, chapters.count <= 40 else { return [] }
        return chapters.filter { $0 > 0 && $0 < duration }
    }

    private func recomputeGapTimes() -> [Double] {
        let edges = markedSegments.flatMap { [$0.start, $0.end] } + chapterNotches
        return Array(Set(edges.filter { $0 > 0 && $0 < duration })).sorted()
    }

    private func gapMask(width: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            Rectangle()
            ForEach(Array(cachedGapTimes.enumerated()), id: \.offset) { _, time in
                Rectangle()
                    .frame(width: 2)
                    .offset(x: width * time / duration - 1)
                    .blendMode(.destinationOut)
            }
        }
        .compositingGroup()
    }

    var body: some View {
        VStack(spacing: 8) {
            GeometryReader { proxy in
                let width = proxy.size.width
                let fraction = duration > 0 ? (dragging ?? current) / duration : 0
                ZStack(alignment: .leading) {
                    // A thin bar like Apple's: the track faint, what is buffered a step brighter, the played part in red.
                    ZStack(alignment: .leading) {
                        Rectangle().fill(.white.opacity(0.28))
                        Rectangle().fill(.white.opacity(0.4)).frame(width: width * min(1, buffered))
                        Rectangle().fill(Theme.Palette.red).frame(width: max(0, width * min(1, fraction)))
                    }
                    .mask { gapMask(width: width) }
                    .clipShape(Capsule())
                    if dragging != nil {
                        Circle().fill(Theme.Palette.red)
                            .frame(width: 14, height: 14)
                            .shadow(color: .black.opacity(0.35), radius: 3)
                            .offset(x: width * min(1, max(0, fraction)) - 7)
                            .transition(.scale.combined(with: .opacity))
                            .allowsHitTesting(false)
                    }
                }
                .frame(height: dragging == nil ? 4 : 9)
                .frame(maxHeight: .infinity)
                .overlay(alignment: .topLeading) {
                    if let preview, let time = dragging ?? previewTime, duration > 0 {
                        let card = ScrubPreviewCard.size(for: preview)
                        let x = min(max(width * min(1, time / duration), card.width / 2), width - card.width / 2)
                        ScrubPreviewCard(image: preview, time: time)
                            .offset(x: x - card.width / 2, y: -(card.height + 14))
                            .allowsHitTesting(false)
                            .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .bottom)))
                    }
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let t = max(0, min(duration, value.location.x / max(width, 1) * duration))
                            dragging = t
                            onScrub(t)
                        }
                        .onEnded { _ in
                            if let t = dragging { onCommit(t) }
                            dragging = nil
                            onScrub(nil)
                        }
                )
                .animation(Theme.Motion.snappy, value: dragging == nil)
            }
            .frame(height: 22)
            .onAppear { cachedGapTimes = recomputeGapTimes() }
            .onChange(of: segments) { _, _ in cachedGapTimes = recomputeGapTimes() }
            .onChange(of: chapters) { _, _ in cachedGapTimes = recomputeGapTimes() }
            .onChange(of: duration) { _, _ in cachedGapTimes = recomputeGapTimes() }
            HStack {
                Text(TimeFormat.clock(dragging ?? current))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 8)
                // What is left, and when that would be the end if it kept playing: it follows the clock.
                TimelineView(.everyMinute) { context in
                    let left = max(0, duration - (dragging ?? current))
                    Text("-" + TimeFormat.clock(left) + " · ends " + Reel.clock(context.date.addingTimeInterval(left)))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }
            // Timecode and the end time in mono.
            .font(Theme.Typeface.time)
            .foregroundStyle(Theme.Palette.fg)
            .shadow(color: .black.opacity(0.5), radius: 4)
        }
        .accessibilityElement()
        .accessibilityIdentifier("player-scrubber")
        .accessibilityLabel("Playback position")
        .accessibilityValue("\(TimeFormat.clock(current)) of \(TimeFormat.clock(duration))")
        .accessibilityAdjustableAction { direction in
            let step = 10.0
            onCommit(direction == .increment ? min(duration, current + step) : max(0, current - step))
        }
    }
}

/// The frame under the finger while scrubbing: a small picture with its time.
struct ScrubPreviewCard: View {
    let image: CGImage
    let time: Double

    private static var width: CGFloat { Platform.isPhone ? 168 : 220 }
    private var width: CGFloat { Self.width }

    /// The card's size: the picture plus the time beneath it.
    static func size(for image: CGImage) -> CGSize {
        CGSize(width: width, height: width * CGFloat(image.height) / CGFloat(max(image.width, 1)) + 6 + 18)
    }

    var body: some View {
        VStack(spacing: 6) {
            // An explicit size: the card lives in the scrubber track's overlay, which only offers the
            // track's own height, so a resizable picture would shrink to nothing.
            Image(decorative: image, scale: 1)
                .resizable()
                .frame(width: width, height: width * CGFloat(image.height) / CGFloat(max(image.width, 1)))
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.player * 0.8, style: .continuous))
                .shadow(color: .black.opacity(0.4), radius: 8, y: 2)
            Text(TimeFormat.clock(time))
                .font(Theme.Typeface.time)
                .foregroundStyle(Theme.Palette.fg)
                .shadow(color: .black.opacity(0.6), radius: 3)
                .frame(height: 18)
        }
        .fixedSize()
    }
}

#endif

#if os(iOS)
/// Flow's own iOS player chrome: tap to show/hide, scrubber, ±10s, AirPlay, PiP, subtitles, aspect.
struct IOSPlayerControls: View {
    let session: PlaybackSession
    @Binding var showSubtitles: Bool
    @Environment(AppModel.self) private var model
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var volume = SystemVolume()
    @State private var visible = true
    @State private var scrubbing: Double?
    @State private var hideTask: Task<Void, Never>?
    @State private var fill = false
    @State private var pip: AVPictureInPictureController?
    @State private var isPlaying = true
    /// A finger held on the picture: double speed until it lifts.
    @State private var boosting = false
    @State private var heldBack = false
    @State private var audioOptions: [AVMediaSelectionOption] = []
    @State private var legibleOptions: [AVMediaSelectionOption] = []
    @State private var audioGroup: AVMediaSelectionGroup?
    @State private var legibleGroup: AVMediaSelectionGroup?
    @State private var speed = 1.0
    @State private var audioChoice: AVMediaSelectionOption?
    @State private var legibleChoice: AVMediaSelectionOption?
    @State private var showsOptions = false
    @State private var showsEpisodes = false
    @State private var showsChapters = false
    @State private var showsAdvanced = false
    @State private var seekFlash: SeekFlash?
    @State private var preview: CGImage?
    @State private var previewTime: Double?
    @State private var previewTask: Task<Void, Never>?

    var body: some View {
        ZStack {
            videoSurface
            .ignoresSafeArea()
            .overlay {
                // Double-tap either side to skip, single tap to show or hide the controls.
                GeometryReader { proxy in
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { location in
                            let forward = location.x > proxy.size.width / 2
                            let step = Double(forward ? model.settings.playback.seekForwardSeconds : -model.settings.playback.seekBackwardSeconds)
                            seek(by: step)
                            withAnimation(Theme.Motion.snappy) { seekFlash = SeekFlash(forward: forward, seconds: abs(Int(step))) }
                        }
                        .onTapGesture { toggle() }
                        // Hold for double speed, as long as the finger stays down.
                        .onLongPressGesture(minimumDuration: 0.45, maximumDistance: 40) {
                            guard session.isPlaying else { return }
                            session.noteInteraction()
                            boosting = true
                            session.setRateNow(2)
                        } onPressingChanged: { pressing in
                            guard !pressing, boosting else { return }
                            boosting = false
                            session.setRateNow(speed)
                        }
                }
                .ignoresSafeArea()
            }
            .overlay(alignment: .top) {
                if boosting {
                    Label("2×", systemImage: "forward.fill")
                        .font(Theme.Typeface.control)
                        .foregroundStyle(Theme.Palette.fg)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .playerPanel()
                        .padding(.top, 20)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                        .accessibilityLabel("Playing at double speed")
                }
            }
            .animation(Theme.Motion.snappy, value: boosting)
            .sensoryFeedback(.impact(weight: .light), trigger: seekFlash?.id) { _, new in new != nil }
            .sensoryFeedback(.impact(weight: .medium), trigger: boosting) { _, new in new }
            .gesture(MagnifyGesture().onEnded { value in fill = value.magnification > 1 })

            if let flash = seekFlash {
                SeekFlashView(flash: flash)
                    .id(flash.id)
                    .transition(.opacity)
                    .task(id: flash.id) {
                        try? await Task.sleep(nanoseconds: 650_000_000)
                        withAnimation(Theme.Motion.fade) { if seekFlash?.id == flash.id { seekFlash = nil } }
                    }
            }

            SubtitleLayer(session: session, settings: model.settings.subtitles, lifted: visible, fills: fill)
                // Picture subtitles are placed on the video, which fills the screen.
                .ignoresSafeArea()

            // The still-watching question stands alone: nothing else of the player shows through it.
            if session.isBuffering, !visible, session.phase == .playing {
                ProgressView().controlSize(.large).tint(Theme.Palette.spot).shadow(color: .black.opacity(0.5), radius: 8).allowsHitTesting(false).transition(.opacity)
            }
            if visible, !session.asksStillWatching {
                controls.transition(.opacity)
            }

            PlayerOptionsPanel(session: session, media: mediaOptions, isPresented: $showsOptions, fill: $fill,
                               showSearch: { showSubtitles = true }, showAdvanced: { showsAdvanced = true })
            if hasEpisodes {
                EpisodeShelf(session: session, isPresented: $showsEpisodes)
            }
        }
        // Controls come in and go out decelerating, as everything entering or leaving does; going out is a touch quicker.
        .animation(visible ? Theme.Motion.state : Theme.Motion.exit, value: visible)
        .onAppear { speed = session.chosenSpeed; scheduleHide() }
        .onChange(of: visible, initial: true) { _, up in
            session.controlsUp = up
            session.universal?.raiseSubtitles(up, settings: model.settings.subtitles)
        }
        // Another file or episode brings a player of its own, which hasn't heard that the controls are up.
        .onChange(of: session.universal.map(ObjectIdentifier.init), initial: true) { _, _ in
            session.universal?.raiseSubtitles(visible, settings: model.settings.subtitles)
        }
        .onChange(of: session.touchLocked) { _, locked in
            hideTask?.cancel()
            visible = !locked
            if !locked { scheduleHide() }
        }
        // The controls stay up while a panel or the sheet is open, then go back to timing out.
        .onChange(of: showsOptions) { _, open in
            if open { session.showsInfo = false }
        }
        .onChange(of: session.showsInfo) { _, open in if open { showsOptions = false } }
        .onChange(of: overlayOpen) { _, open in
            session.panelOpen = showsOptions || showsEpisodes || showsChapters
            if open { hideTask?.cancel(); visible = true } else { scheduleHide() }
        }
        .sheet(isPresented: $showsAdvanced) {
            AdvancedPlayerOptions(session: session, media: mediaOptions, showSearch: {
                // Let this sheet finish dismissing before the search sheet comes up.
                Task {
                    try? await Task.sleep(nanoseconds: 450_000_000)
                    showSubtitles = true
                }
            })
            .environment(model)
        }
        // Again whenever a stream becomes ready (a remuxed MKV has no item for its first seconds, and a
        // source or episode switch brings new tracks).
        .task(id: "\(session.itemGeneration)-\(session.phase == .playing)") { await loadMediaOptions() }
        .onChange(of: session.tourPanel) { _, panel in
            visible = true
            showsOptions = panel == "options"
            showsAdvanced = panel == "advanced"
        }
        .onChange(of: session.tourScrubPreview) { _, time in
            hideTask?.cancel()
            visible = true
            updatePreview(time)
        }
        .onReceive(NotificationCenter.default.publisher(for: AVPlayer.rateDidChangeNotification, object: session.player)) { _ in
            isPlaying = session.isPlaying
        }
        // The built-in player reports through the session instead of AVPlayer's notification.
        .onChange(of: session.universal?.isPaused) { _, _ in isPlaying = session.isPlaying }
    }

    /// Laid out like Apple's own players: what you leave by top left, sound top right, the title and
    /// scrubber along the bottom with the panels' buttons at its end, the transport in the middle.
    private var controls: some View {
        ZStack {
            LinearGradient(stops: [.init(color: .black.opacity(0.55), location: 0), .init(color: .clear, location: 0.22),
                                   .init(color: .clear, location: 0.55), .init(color: .black.opacity(0.8), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .allowsHitTesting(false)
            VStack(spacing: 0) {
                HStack(alignment: .center) {
                    PlayerCluster {
                        ClusterButton(systemImage: "xmark", label: "Close Player") { session.stop() }
                        // The built-in decoder draws on its own layer: no Picture in Picture or AirPlay video from it.
                        if let pip, session.supportsPictureInPicture {
                            ClusterButton(systemImage: "pip.enter", label: "Picture in Picture") { pip.startPictureInPicture() }
                        }
                        ClusterButton(systemImage: session.showsInfo ? "info.circle.fill" : "info.circle", label: "Playback Info") { session.showsInfo.toggle() }
                        if session.supportsPictureInPicture {
                            RoutePicker()
                                .frame(width: 44, height: 44)
                                .shadow(color: .black.opacity(0.45), radius: 4, y: 1)
                                .accessibilityLabel("AirPlay")
                        }
                        ClusterButton(systemImage: "lock", label: "Lock Controls", action: lock)
                    }
                    Spacer(minLength: 12)
                    // iPhone in portrait has no room for it; the side buttons do the job there.
                    if !Platform.isPhone || verticalSizeClass == .compact {
                        VolumePill(volume: volume) { editing in
                            if editing { hideTask?.cancel() } else { scheduleHide() }
                        }
                    }
                }
                .padding(.top, 8)

                Spacer()

                GlassGroup(spacing: 28) {
                    HStack(spacing: Platform.isPhone ? 40 : 56) {
                        transportButton("gobackward.\(model.settings.playback.seekBackwardSeconds)", label: "Back \(model.settings.playback.seekBackwardSeconds) Seconds", size: 60) {
                            // The lift that ends a hold also reads as a tap: the replay has already gone back.
                            if heldBack { heldBack = false; return }
                            seek(by: -Double(model.settings.playback.seekBackwardSeconds))
                        }
                        // Held: "What did they say?" — back ten seconds with subtitles on.
                        .simultaneousGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in
                            heldBack = true
                            session.replayWithSubtitles()
                            scheduleHide()
                        })
                        // A finger that slides off before lifting sends no tap, so clear the flag on the lift
                        // itself (a turn later, after any tap from the same lift), or the next tap is lost.
                        .simultaneousGesture(DragGesture(minimumDistance: 0).onEnded { _ in
                            DispatchQueue.main.async { heldBack = false }
                        })
                        .accessibilityAction(named: "What Did They Say?") { session.replayWithSubtitles() }
                        transportButton(isPlaying ? "pause.fill" : "play.fill", label: isPlaying ? "Pause" : "Play", size: 84) { togglePlay() }
                            .opacity(session.isBuffering ? 0.01 : 1)
                            .overlay { if session.isBuffering { ProgressView().controlSize(.large).tint(Theme.Palette.spot).allowsHitTesting(false) } }
                        transportButton("goforward.\(model.settings.playback.seekForwardSeconds)", label: "Forward \(model.settings.playback.seekForwardSeconds) Seconds", size: 60) {
                            seek(by: Double(model.settings.playback.seekForwardSeconds))
                        }
                    }
                }
                // A landscape iPhone has no room for both: with Info open on the left, the buttons move right.
                .offset(x: Platform.isPhone && verticalSizeClass == .compact && session.showsInfo ? 150 : 0)
                .animation(Theme.Motion.gentle, value: session.showsInfo)
                .opacity(showsChapters ? 0 : 1)

                Spacer()

                if showsChapters {
                    ChapterStrip(session: session) { withAnimation(Theme.Motion.snappy) { showsChapters = false } }
                        .padding(.bottom, 14)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                Color.clear.frame(height: 0).task(id: session.chapters.count) { await readyChapters() }
                HStack(alignment: .bottom, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(session.title)
                            .font(Theme.Typeface.titleFace(Platform.isPhone ? 20 : 24, .title3))
                            .foregroundStyle(Theme.Palette.fg)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        if let line = session.subtitleLine {
                            Text(line)
                                .font(Theme.Typeface.caption)
                                .foregroundStyle(Theme.Palette.muted)
                                .lineLimit(1)
                        }
                    }
                    .shadow(color: .black.opacity(0.5), radius: 6)
                    Spacer(minLength: 8)
                    if !session.panelOpen, !(Platform.isPhone && verticalSizeClass == .regular) {
                        NudgePill(session: session).transition(.opacity)
                    }
                    PlayerCluster {
                        if hasEpisodes || !session.chapters.isEmpty {
                            ClusterButton(systemImage: "list.bullet.rectangle", label: hasEpisodes ? "Episodes" : "Chapters",
                                          active: showsEpisodes || showsChapters, action: toggleBrowse)
                        }
                        ClusterButton(systemImage: "gearshape", label: "Options", active: showsOptions, action: toggleOptions)
                    }
                }

                SessionScrubber(
                    session: session,
                    preview: preview,
                    previewTime: previewTime,
                    onScrub: { value in
                        scrubbing = value
                        if value != nil { hideTask?.cancel() } else { scheduleHide() }
                        updatePreview(value)
                        // Without preview pictures, the picture itself follows the finger.
                        if let value, session.scrubPreviewer == nil { session.previewSeek(to: value) }
                    },
                    onCommit: { target in session.seek(to: target) }
                )
                    .padding(.top, 12)
                    .padding(.bottom, 4)
            }
            .padding(.horizontal, Platform.isPhone ? 16 : 28)
        }
    }

    private struct SessionScrubber: View {
        let session: PlaybackSession
        let preview: CGImage?
        let previewTime: Double?
        let onScrub: (Double?) -> Void
        let onCommit: (Double) -> Void

        var body: some View {
            Scrubber(current: session.displayTime, duration: session.duration, buffered: session.bufferedFraction,
                     preview: preview, previewTime: previewTime,
                     segments: session.segments, chapters: session.chapters.map(\.start),
                     onScrub: onScrub, onCommit: onCommit)
        }
    }

    /// The pictures of the chapters around the playhead, fetched while the controls are up so the strip opens with them. A moment
    /// late, and one at a time: the film's own loading comes first.
    private func readyChapters() async {
        guard !NetworkConditions.isExpensive, session.chapters.count > 1, let previewer = session.scrubPreviewer else { return }
        do { try await Task.sleep(for: .seconds(1)) } catch { return }
        let now = session.chapters.lastIndex { $0.start <= session.displayTime + 0.5 } ?? 0
        for index in [now, now + 1, now - 1, now + 2, now + 3, now - 2] where session.chapters.indices.contains(index) {
            guard !Task.isCancelled, !session.isBuffering else { return }
            _ = await previewer.image(at: session.chapters[index].start + 1)
        }
    }

    /// Fetches the scrubbing preview for `time`, keeping the last picture until the new one is ready.
    private func updatePreview(_ time: Double?) {
        previewTask?.cancel()
        guard let time, let previewer = session.scrubPreviewer else {
            withAnimation(Theme.Motion.snappy) { preview = nil }
            previewTime = nil
            return
        }
        previewTime = time
        previewTask = Task {
            try? await Task.sleep(nanoseconds: 50_000_000)
            guard !Task.isCancelled, let image = await previewer.image(at: time), !Task.isCancelled else { return }
            withAnimation(Theme.Motion.snappy) { preview = image }
        }
    }

    private func transportButton(_ symbol: String, label: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * (size > 70 ? 0.52 : 0.5), weight: .medium))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: size, height: size)
        }
        .buttonStyle(PlayerButtonStyle())
        .accessibilityLabel(label)
    }

    /// Apple's player draws into an AVPlayerLayer, which also feeds Picture in Picture; the built-in
    /// decoder (libmpv) draws on a Metal layer of its own.
    @ViewBuilder
    private var videoSurface: some View {
        if let universal = session.universal {
            UniversalSurface(player: universal, fill: fill)
                .onAppear { session.streamCaptions.follow(nil) }
        } else {
            PlayerLayerView(player: session.player, gravity: fill ? .resizeAspectFill : .resizeAspect) { layer in
                session.pictureLayer = layer
                if AVPictureInPictureController.isPictureInPictureSupported(), pip?.playerLayer !== layer {
                    let controller = AVPictureInPictureController(playerLayer: layer)
                    session.streamCaptions.follow(controller)
                    controller?.canStartPictureInPictureAutomaticallyFromInline = model.settings.playback.pictureInPicture
                    DispatchQueue.main.async { pip = controller }
                }
            }
        }
    }

    private func setRate(_ rate: Double) {
        speed = rate
        session.setPlaybackSpeed(rate)
    }

    /// What the options panel and Advanced Options read and change.
    private var mediaOptions: PlayerMediaOptions {
        if let universal = session.universal {
            let audio = universal.audioTracks.map { PlayerTrack(id: $0.id, title: $0.title) }
            let legible = universal.subtitleTracks.map { PlayerTrack(id: $0.id, title: $0.title) }
            return PlayerMediaOptions(audio: audio, audioSelection: audio.first { $0.id == universal.selectedAudio },
                                      legible: legible, legibleSelection: legible.first { $0.id == universal.selectedSubtitle }, speed: speed,
                                      selectAudio: { session.chooseUniversalAudio($0.id) },
                                      selectLegible: { session.chooseUniversalSubtitle($0?.id) },
                                      setSpeed: setRate)
        }
        // Apple's tracks are numbered by their place in the group.
        func tracks(_ options: [AVMediaSelectionOption]) -> [PlayerTrack] { options.enumerated().map { PlayerTrack(id: $0.offset, title: $0.element.title) } }
        func track(_ option: AVMediaSelectionOption?, in options: [AVMediaSelectionOption]) -> PlayerTrack? {
            option.flatMap { options.firstIndex(of: $0) }.map { PlayerTrack(id: $0, title: options[$0].title) }
        }
        return PlayerMediaOptions(audio: tracks(audioOptions), audioSelection: track(audioChoice, in: audioOptions),
                                  legible: tracks(legibleOptions), legibleSelection: track(legibleChoice, in: legibleOptions), speed: speed,
                                  selectAudio: { if audioOptions.indices.contains($0.id) { select(audioOptions[$0.id], characteristic: .audible) } },
                                  selectLegible: { select($0.flatMap { legibleOptions.indices.contains($0.id) ? legibleOptions[$0.id] : nil }, characteristic: .legible) },
                                  setSpeed: setRate)
    }

    private var hasEpisodes: Bool { session.request.episode != nil && !session.seasonEpisodes.isEmpty }
    private var overlayOpen: Bool { showsOptions || showsEpisodes || showsChapters || showsAdvanced }

    private func toggleOptions() {
        audioChoice = selected(in: audioGroup)
        legibleChoice = selected(in: legibleGroup)
        withAnimation(Theme.Motion.snappy) {
            showsEpisodes = false
            showsChapters = false
            showsOptions.toggle()
        }
    }

    /// The grid button: a show's episodes, or a film's chapters.
    private func toggleBrowse() {
        withAnimation(Theme.Motion.snappy) {
            showsOptions = false
            if hasEpisodes { showsEpisodes.toggle() } else { showsChapters.toggle() }
        }
    }

    private func lock() {
        session.noteInteraction()
        session.showsInfo = false
        showsOptions = false
        showsEpisodes = false
        showsChapters = false
        session.touchLocked = true
    }

    private func toggle() {
        session.noteInteraction()
        visible.toggle()
        if visible { scheduleHide() }
    }

    private func scheduleHide() {
        hideTask?.cancel()
        #if DEBUG
        // UI tests (`-FlowKeepPlayerControls YES`) press buttons a few seconds apart; controls that hide in between make
        // every press a race with the timer.
        if UserDefaults.standard.bool(forKey: "FlowKeepPlayerControls") { return }
        #endif
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if !Task.isCancelled, isPlaying, scrubbing == nil, !overlayOpen { visible = false }
        }
    }

    private func togglePlay() {
        if session.isPlaying { session.pausePlayback() } else { session.playImmediately(rate: speed) }
        scheduleHide()
    }

    private func seek(by seconds: Double) {
        // The session adds quick repeated skips up, and doesn't clamp to a duration that isn't known yet.
        session.seek(by: seconds)
        scheduleHide()
    }

    private func loadMediaOptions() async {
        guard let asset = session.player.currentItem?.asset else {
            // Between streams (a source or episode switch) the last one's tracks mustn't stay on offer.
            audioGroup = nil; audioOptions = []; audioChoice = nil
            legibleGroup = nil; legibleOptions = []; legibleChoice = nil
            return
        }
        let audio = try? await asset.loadMediaSelectionGroup(for: .audible)
        let legible = try? await asset.loadMediaSelectionGroup(for: .legible)
        // Replaced while the groups loaded: they belong to a stream that's gone.
        guard !Task.isCancelled, session.player.currentItem?.asset === asset else { return }
        audioGroup = audio
        audioOptions = audio?.options ?? []
        legibleGroup = legible
        legibleOptions = legible?.options ?? []
        audioChoice = selected(in: audioGroup)
        legibleChoice = selected(in: legibleGroup)
    }

    private func selected(in group: AVMediaSelectionGroup?) -> AVMediaSelectionOption? {
        guard let group, let item = session.player.currentItem else { return nil }
        return item.currentMediaSelection.selectedMediaOption(in: group)
    }

    private func select(_ option: AVMediaSelectionOption?, characteristic: AVMediaCharacteristic) {
        guard let item = session.player.currentItem else { return }
        session.noteTrackChoice(characteristic, option: option)
        // Shown at once; the group loads asynchronously.
        if characteristic == .audible { audioChoice = option } else if characteristic == .legible { legibleChoice = option }
        Task {
            guard let group = try? await item.asset.loadMediaSelectionGroup(for: characteristic),
                  item === session.player.currentItem else { return }
            item.select(option, in: group)
        }
    }
}
#endif

#if os(iOS)
/// The locked screen: it takes every touch and answers only with the way out. Two steps, a tap anywhere and then one on the
/// button, so that a stray hand doesn't unlock it.
struct TouchLock: View {
    let session: PlaybackSession
    @State private var offered = true
    @State private var touches = 0
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    var body: some View {
        ZStack(alignment: .top) {
            Color.clear
                .contentShape(Rectangle())
                .ignoresSafeArea()
                .onTapGesture {
                    offered = true
                    touches += 1
                }
                .accessibilityHidden(true)
            // VoiceOver has no "anywhere" to tap, so the way out stays.
            if offered || voiceOver {
                Button { session.touchLocked = false } label: {
                    Label("Tap to Unlock", systemImage: "lock.fill")
                        .font(Theme.Typeface.control)
                        .padding(.horizontal, 20)
                        .frame(height: 48)
                }
                .buttonStyle(PlayerPillStyle())
                .accessibilityLabel("Unlock Controls")
                // Clear of the screen's edge, where a phone on its side has no status bar to hold it down.
                .padding(.top, 32)
                .transition(.opacity)
            }
        }
        .animation(offered ? Theme.Motion.state : Theme.Motion.exit, value: offered)
        // Said once as it locks, then only when touched.
        .task(id: touches) {
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            offered = false
        }
    }
}

struct SeekFlash: Equatable {
    let id = UUID()
    let forward: Bool
    let seconds: Int
}

/// The soft glow and chevrons that confirm a double-tap skip, on the side that was tapped.
struct SeekFlashView: View {
    let flash: SeekFlash

    var body: some View {
        HStack {
            if flash.forward { Spacer() }
            VStack(spacing: 6) {
                Image(systemName: flash.forward ? "chevron.forward.2" : "chevron.backward.2")
                    .font(.system(size: 22, weight: .bold))
                Text("\(flash.seconds) seconds")
                    .font(Theme.Typeface.control)
            }
            .foregroundStyle(Theme.Palette.fg)
            .frame(width: 132, height: 132)
            .background(
                Circle()
                    .fill(.black.opacity(0.45))
                    .overlay(Circle().strokeBorder(.white.opacity(0.14), lineWidth: 1))
            )
            .padding(.horizontal, 48)
            if !flash.forward { Spacer() }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
#endif

enum TimeFormat {
    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "0:00" }
        let s = Int(seconds)
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }

    static func remaining(_ seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded())
        return Reel.compactLeft(minutes: minutes)
    }

    static func runtime(_ minutes: Int) -> String {
        Reel.compactDuration(minutes: minutes)
    }
}

#if os(iOS)
/// iPhone plays video in landscape, then hands the device back the way it was.
/// Turns an iPhone to landscape for the player and back afterwards.
///
/// Asking for landscape alone isn't enough: while the app still allows portrait, iOS turns back to
/// match how the phone is held, then forward again as the request lands, so the picture flips a few
/// times. The app's allowed orientations (FlowAppDelegate) narrow to landscape first, and widen
/// again only when the player closes.
@MainActor
enum OrientationLock {
    /// What the app allows right now; FlowAppDelegate hands this to iOS.
    static var allowed: UIInterfaceOrientationMask = .allButUpsideDown

    static func landscape() {
        guard Platform.isPhone, allowed != .landscape else { return }
        apply(allowed: .landscape, request: .landscape)
    }

    static func restore() {
        guard Platform.isPhone, allowed != .allButUpsideDown else { return }
        apply(allowed: .allButUpsideDown, request: .portrait)
    }

    /// Turns to landscape once a sheet that is still leaving has gone: it only stands upright, and the phone turned back for it.
    static func landscapeOnceFree() async {
        guard Platform.isPhone, allowed != .landscape else { return }
        for _ in 0..<40 where UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow?.rootViewController?.presentedViewController }).first != nil {
            do { try await Task.sleep(for: .milliseconds(25)) } catch { return }
        }
        landscape()
        try? await Task.sleep(for: .milliseconds(350))
    }

    private static func apply(allowed mask: UIInterfaceOrientationMask, request: UIInterfaceOrientationMask) {
        allowed = mask
        guard let scene = UIApplication.shared.connectedScenes.first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene else { return }
        for window in scene.windows {
            window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: request)) { _ in }
    }
}

/// Only here to tell iOS which orientations the app allows at the moment (see OrientationLock).
final class FlowAppDelegate: NSObject, UIApplicationDelegate {
    /// Downloads finished or stopped while the app was closed: iOS opened it for a moment to deal with them.
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {
        if !DownloadManager.shared.deliverEvents(for: identifier, then: completionHandler) { completionHandler() }
    }

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Platform.isPhone ? OrientationLock.allowed : .all
    }
}
#endif

/// Draws a Blu-ray picture subtitle where the disc placed it. The subtitle canvas is mapped onto
/// the aspect-fit video rectangle, width-aligned and centred, so captions authored in the
/// letterbox of a cropped encode still land there.
/// Technical details, refreshed every second.
struct PlaybackInfoPanel: View {
    let session: PlaybackSession
    /// The glass card for iPhone, iPad and Mac; plain rows inside Apple TV's info panel.
    var card = true
    var onClose: (() -> Void)? = nil

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let rows = session.infoRows()
            Group {
                if card {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Playback Info")
                                .font(Theme.Typeface.headline)
                                .foregroundStyle(Theme.Palette.fg)
                            Spacer()
                            if let onClose {
                                CircleButton(systemImage: "xmark", label: "Close Playback Info", size: 28, action: onClose)
                            }
                        }
                        ScrollView(.vertical, showsIndicators: false) {
                            grid(rows)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                    }
                    .padding(14)
                    .playerPanel()
                } else {
                    grid(rows)
                        .padding(40)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Playback Info")
    }

    private func grid(_ rows: [PlaybackSession.InfoRow]) -> some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: Platform.isTV ? 12 : 6) {
            ForEach(rows) { row in
                GridRow {
                    Text(row.label)
                        .foregroundStyle(Theme.Palette.muted)
                        .fixedSize(horizontal: true, vertical: false)
                        .gridColumnAlignment(.leading)
                    Text(row.value)
                        .foregroundStyle(Theme.Palette.fg)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        }
        .font(Theme.Typeface.interface(.regular, (Platform.isTV ? 24 : 13) / Theme.scale, .caption).monospacedDigit())
    }
}

/// Text subtitles Marquee draws (downloaded ones, or the file's own) and picture subtitles from the file, above the video and below the controls.
struct SubtitleLayer: View {
    let session: PlaybackSession
    let settings: SubtitleSettings
    /// Raised clear of the scrubber while the controls show, as in Apple's TV app.
    var lifted = false
    var lift: CGFloat = 72
    /// The picture is enlarged to cover the screen.
    var fills = false

    var body: some View {
        GeometryReader { proxy in
            let picture = uprightPicture(in: proxy.size)
            let area = picture ?? CGRect(origin: .zero, size: proxy.size)
            words(onPicture: picture != nil, in: proxy.size)
                .frame(width: area.width, height: area.height)
                .position(x: area.midX, y: area.midY)
        }
        .overlay {
            if !session.asksStillWatching, let bitmap = session.bitmapSubtitle {
                BitmapSubtitleView(overlay: bitmap, aboveTransport: Platform.isTV && lifted)
                    .offset(y: lifted && !Platform.isTV ? -lift : 0)
            }
        }
        .animation(Theme.Motion.snappy, value: lifted)
        .allowsHitTesting(false)
    }

    /// Where the picture is on a device held upright: a band across the middle, with the foot of the screen far below it.
    private func uprightPicture(in size: CGSize) -> CGRect? {
        #if os(iOS)
        guard size.height > size.width, !fills else { return nil }
        let picture = session.universal?.videoSize ?? session.player.currentItem?.presentationSize ?? .zero
        guard picture.width > picture.height, picture.height > 0 else { return nil }
        return BitmapSubtitleView.fit(picture, in: size)
        #else
        return nil
        #endif
    }

    /// How tall the black bars over and under a wide film are.
    private func bar(in size: CGSize) -> CGFloat {
        guard !fills else { return 0 }
        let picture = session.universal?.videoSize ?? session.player.currentItem?.presentationSize ?? .zero
        return SubtitlePlacement.bar(pictureWidth: picture.width, pictureHeight: picture.height, screenWidth: size.width, screenHeight: size.height)
    }

    private func words(onPicture: Bool, in size: CGSize) -> some View {
        let raised: CGFloat = lifted && !Platform.isTV && !onPicture ? lift : 0
        return ZStack {
            // Hidden under the still-watching question, which stands alone.
            if !session.asksStillWatching {
                if let subtitle = session.subtitle ?? session.fileSubtitle {
                    // Its own clock, a tenth of a second: the session's half-second tick would show lines late.
                    TimelineView(.periodic(from: .now, by: 0.1)) { _ in
                        let cues = subtitle.cues(at: session.playbackTime, offset: session.subtitleOffset)
                        SubtitleOverlay(text: cues.isEmpty ? nil : cues.map(\.text).joined(separator: "\n"), settings: settings,
                                        cues: settings.keepASSStyling ? cues : [], aboveTransport: Platform.isTV && lifted, onPicture: onPicture,
                                        bar: onPicture ? 0 : bar(in: size), lift: raised)
                            .equatable()
                    }
                }
                #if !os(macOS)
                if session.subtitle == nil, session.fileSubtitle == nil, session.universal == nil {
                    let lines = session.streamCaptions.lines
                    let bar = onPicture ? 0 : bar(in: size)
                    if let top = lines.top { SubtitleOverlay(text: top, settings: settings, atTop: true, onPicture: onPicture, bar: bar) }
                    if let bottom = lines.bottom { SubtitleOverlay(text: bottom, settings: settings, aboveTransport: Platform.isTV && lifted, onPicture: onPicture, bar: bar, lift: raised) }
                }
                #endif
            }
        }
    }
}

struct BitmapSubtitleView: View {
    let overlay: BitmapOverlay
    var aboveTransport = false

    var body: some View {
        GeometryReader { proxy in
            let video = Self.fit(overlay.videoSize == .zero ? overlay.canvas : overlay.videoSize, in: proxy.size)
            // The canvas spans the picture's width; a cropped picture (2.40:1 inside a 16:9 canvas)
            // keeps the canvas centred on it.
            let scaleX = overlay.canvas.width > 0 ? video.width / overlay.canvas.width : 1
            let scaleY = scaleX / max(overlay.pixelAspect, 0.1)
            let originY = video.midY - overlay.canvas.height * scaleY / 2
            // Move bottom captions as one unit only as far as needed. Leave signs in place.
            let bottom = overlay.pieces.map { originY + $0.rect.maxY * scaleY }.max() ?? 0
            let lift = aboveTransport ? max(0, bottom - proxy.size.height * (1 - MPVOptions.transportShare)) : 0
            ForEach(Array(overlay.pieces.enumerated()), id: \.offset) { _, piece in
                Image(decorative: piece.image, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: piece.rect.width * scaleX, height: piece.rect.height * scaleY)
                    .position(x: video.minX + piece.rect.midX * scaleX, y: originY + piece.rect.midY * scaleY - (originY + piece.rect.midY * scaleY > proxy.size.height / 2 ? lift : 0))
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    static func fit(_ video: CGSize, in container: CGSize) -> CGRect {
        guard video.width > 0, video.height > 0 else { return CGRect(origin: .zero, size: container) }
        let scale = min(container.width / video.width, container.height / video.height)
        let size = CGSize(width: video.width * scale, height: video.height * scale)
        return CGRect(x: (container.width - size.width) / 2, y: (container.height - size.height) / 2, width: size.width, height: size.height)
    }
}

/// After several episodes in a row with nobody touching anything: carry on, or call it a night.
struct StillWatchingPrompt: View {
    let session: PlaybackSession

    var body: some View {
        ZStack {
            Color.black.opacity(0.72).ignoresSafeArea()
            VStack(spacing: Theme.Space.m) {
                Text("Are You Still Watching?").font(Theme.Typeface.title).foregroundStyle(Theme.Palette.fg)
                if let next = session.upNext?.episode {
                    Text("Next: \(next.shortCode) · \(next.title)")
                        .font(Theme.Typeface.body)
                        .foregroundStyle(Theme.Palette.textSecondary)
                        .lineLimit(1)
                }
                #if os(tvOS)
                // Apple TV answers from the player's own button (Keep Watching), or Menu to stop.
                Text("Choose Keep Watching, or press Menu to stop.")
                    .font(Theme.Typeface.caption).foregroundStyle(Theme.Palette.textSecondary)
                #else
                VStack(spacing: Theme.Space.s) {
                    Button { session.confirmStillWatching() } label: {
                        Label("Continue Watching", systemImage: "play.fill").frame(minWidth: 220)
                    }
                    .buttonStyle(PlayerActionStyle(prominent: true))
                    Button("Stop") { session.stop() }.buttonStyle(PlayerActionStyle())
                }
                .padding(.top, Theme.Space.s)
                #endif
            }
            .padding(Theme.Space.xl)
        }
        #if os(tvOS)
        .allowsHitTesting(false)
        #endif
    }
}
