import SwiftUI
import AVKit
import FlowKit

#if os(tvOS)
/// What the content overlay knows about the player's chrome, which SwiftUI can't observe directly.
@Observable
final class TVPlayerChrome {
    /// The transport bar is on screen; the paused card waits until it has gone. AVKit starts a film without its bar and
    /// only reports changes, so this starts false: true left "Swipe down for Info" over a film nobody had touched.
    var transportVisible = false
    /// The paused card is up, so the subtitles step aside for it.
    var pausedCardShown = false
    /// Marquee's info panel is open. The card stays away while it is: drawn under it, the logo and the overview
    /// showed through behind the tabs.
    var panelOpen = false
}

/// The tabs of Apple TV's info panel, in the order they sit along its top.
enum TVPanelTab: String, CaseIterable, Identifiable {
    case info = "Info"
    case subtitles = "Subtitles"
    case subtitleStyle = "Subtitle Style"
    case chapters = "Chapters"
    case details = "Details"

    var id: String { rawValue }

    /// Consistent panel height so sliding horizontally between tabs never jumps vertically.
    var height: CGFloat { 620 }

    /// The tab a tour panel name opens: "tv-info", "tv-subtitles", "subtitle-style", "tv-chapters" or "tv-details".
    init?(tourPanel: String?) {
        switch tourPanel {
        case "tv-info": self = .info
        case "tv-subtitles": self = .subtitles
        case "tv-chapters": self = .chapters
        case "subtitle-style": self = .subtitleStyle
        case "tv-details": self = .details
        default: return nil
        }
    }
}

/// Apple TV's info panel: Info, Subtitles and their style, Chapters, and Details in one card that comes down from the top of the
/// picture when the viewer swipes down, as Strand's does. AVKit's own info panel can only rise from the foot of the
/// screen and has no backing of its own, so its faces and words ran into the film; this one sits on the player's
/// flat ink, which reads over the brightest picture.
///
/// Focus starts on the tabs, and focusing a tab opens it, as in AVKit's panel. Down moves into the tab, Up from its
/// top row comes back to the tabs, and Up from the tabs or Back from anywhere closes the panel and brings the playback bar
/// back (a second Back then leaves the film).
struct TVPlayerPanels: View {
    let session: PlaybackSession
    let model: AppModel
    /// Where the panel opens. The tour opens each tab in turn.
    var tab: TVPanelTab = .info
    /// False for the tour's still copy, which takes no focus and can't be closed.
    var interactive = true
    var onSubtitleSearch: () -> Void = {}
    var close: () -> Void = {}

    @State private var selected: TVPanelTab = .info
    @State private var shown = false
    @State private var dismissing = false
    @FocusState private var focusedTab: TVPanelTab?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            tabs
            content
                .frame(maxWidth: .infinity, alignment: .top)
                .frame(height: selected.height, alignment: .top)
                .clipped()
                .focusSection()
                .id(selected)
                .transition(.opacity)
        }
        .frame(maxWidth: .infinity)
        .background(Theme.Palette.overPicture, in: RoundedRectangle(cornerRadius: 40, style: .continuous))
        // A hairline lifts the card's edge off a dark picture, where flat ink alone would merge into it.
        .overlay(RoundedRectangle(cornerRadius: 40, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 1.5))
        .padding(.horizontal, 90)
        .padding(.top, 50)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .offset(y: shown || !interactive || reduceMotion ? 0 : -220)
        .opacity(shown || !interactive ? 1 : 0)
        .environment(model)
        .environment(\.colorScheme, .dark)
        .onAppear {
            selected = tab
            guard interactive else { return }
            focusedTab = tab
            withAnimation(reduceMotion ? Theme.Motion.state : Theme.Motion.spring) { shown = true }
        }
        .onChange(of: tab) { _, now in selected = now }
        .onChange(of: focusedTab) { before, now in
            guard let now, now != selected else { return }
            // Up out of a tab lands on whichever name is nearest; it belongs on the tab it came from.
            if before == nil { focusedTab = selected; return }
            withAnimation(reduceMotion ? Theme.Motion.state : Theme.Motion.spring) { selected = now }
        }
        .onExitCommand { leave() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("player-panel")
    }

    private func leave(then: @escaping () -> Void = {}) {
        guard interactive, shown, !dismissing else { return }
        dismissing = true
        withAnimation(Theme.Motion.exit) {
            shown = false
        } completion: {
            close()
            then()
        }
    }

    /// Chapters only for a film that has them.
    private var available: [TVPanelTab] {
        TVPanelTab.allCases.filter { $0 != .chapters || !session.chapters.isEmpty }
    }

    private var tabs: some View {
        HStack(spacing: 20) {
            ForEach(available) { tab in
                if interactive {
                    Button { selected = tab } label: { Text(tab.rawValue) }
                        .buttonStyle(TVPanelTabStyle(selected: tab == selected))
                        .focused($focusedTab, equals: tab)
                        .accessibilityIdentifier("player-panel-tab-\(tab.rawValue)")
                        .accessibilityAddTraits(tab == selected ? .isSelected : [])
                } else {
                    TVPanelTabLabel(title: tab.rawValue, selected: tab == selected, focused: tab == selected)
                }
            }
        }
        .padding(.top, 28)
        .padding(.bottom, 4)
        .focusSection()
        // Nothing is above the tabs: Up puts the panel away, as a swipe up does with AVKit's own.
        .onMoveCommand { if $0 == .up { leave() } }
    }

    @ViewBuilder
    private var content: some View {
        // The identifier lets the remote's tests see which tab is open: only the selected one is drawn.
        Group {
            switch selected {
            case .info: TVInfoPanel(session: session) { leave { Task { await session.playUpNext() } } }
            case .subtitles: TVSubtitlesPanel(session: session) { leave(then: onSubtitleSearch) }
            case .subtitleStyle: SubtitleStyleTVPanel(model: model)
            case .chapters:
                TVChaptersPanel(session: session) { chapter in
                    session.seek(toChapter: chapter)
                    leave()
                }
            case .details: TVDetailsPanel(session: session)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("player-tab-\(selected.rawValue)")
    }
}

/// A tab's name in the panel's row: a white pill with dark words while focused, a quiet pill once focus has moved
/// down into the tab it opened, and bare words otherwise.
private struct TVPanelPill: ViewModifier {
    let selected: Bool
    let focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .font(.system(size: 28, weight: .semibold))
            .foregroundStyle(focused ? Color.black : Theme.Palette.text.opacity(selected ? 1 : 0.7))
            .padding(.horizontal, 28)
            .padding(.vertical, 12)
            .background(focused ? Color.white : (selected ? Color.white.opacity(0.18) : .clear), in: Capsule())
            .scaleEffect(focused && !reduceMotion ? 1.06 : 1)
            .animation(reduceMotion ? .easeOut(duration: 0.12) : Theme.Motion.snappySpring, value: focused)
    }
}

/// The tour's still copy of a tab, drawn as if focused.
private struct TVPanelTabLabel: View {
    let title: String
    let selected: Bool
    let focused: Bool

    var body: some View { Text(title).modifier(TVPanelPill(selected: selected, focused: focused)) }
}

private struct TVPanelTabStyle: ButtonStyle {
    let selected: Bool

    func makeBody(configuration: Configuration) -> some View {
        Pill(configuration: configuration, selected: selected)
    }

    private struct Pill: View {
        let configuration: ButtonStyleConfiguration
        let selected: Bool
        @Environment(\.isFocused) private var focused

        var body: some View {
            configuration.label.modifier(TVPanelPill(selected: selected, focused: focused))
        }
    }
}

/// Holds the panel over AVKit's player. Presented over the full screen, so the film plays on beneath it and focus
/// stays inside it until Back closes it; while it is up the chrome knows, so the paused card keeps away.
final class TVPanelHost: UIHostingController<TVPlayerPanels> {
    weak var chrome: TVPlayerChrome?

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        chrome?.panelOpen = true
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        chrome?.panelOpen = false
    }
}

/// The first tab of Apple TV's info panel, in place of AVKit's plain one: the poster, what's playing, how it's
/// being played (the badges come from the source), and the next episode one click away.
struct TVInfoPanel: View {
    let session: PlaybackSession
    var onPlayNext: (() -> Void)? = nil

    var body: some View {
        let request = session.request
        HStack(alignment: .top, spacing: 56) {
            RemoteImage(url: TMDBImage.url(request.item.posterPath, size: .poster), maxPixel: 600, fallbackTitle: request.item.title)
                .frame(width: 250, height: 375)
                .artworkShape()
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 14) {
                if request.episode != nil {
                    Text(request.item.title)
                        .font(Theme.Typeface.interface(.semibold, 22 / Theme.scale, .headline).monospacedDigit())
                        .foregroundStyle(Theme.Palette.textSecondary)
                        .lineLimit(1)
                }
                Text(request.episode?.title ?? request.item.title)
                    .font(Theme.Typeface.fixed(52, weight: .semibold))
                    .foregroundStyle(Theme.Palette.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(Self.facts(request))
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .lineLimit(1)
                let badges = Self.badges(session.source)
                if !badges.isEmpty {
                    HStack(spacing: 10) {
                        ForEach(badges, id: \.text) { TVBadge(text: $0.text, symbol: $0.symbol) }
                    }
                }
                if let overview = request.episode?.overview ?? request.item.overview, !overview.isEmpty {
                    Text(overview)
                        .font(Theme.Typeface.fixed(26, weight: .regular))
                        .foregroundStyle(Theme.Palette.text)
                        .lineLimit(3)
                        .frame(maxWidth: 1100, alignment: .leading)
                }
                if let next = session.upNext {
                    Button {
                        if let onPlayNext { onPlayNext() }
                        else { Task { await session.playUpNext() } }
                    } label: {
                        HStack(spacing: 18) {
                            Image(systemName: "forward.fill").font(.system(size: 28, weight: .semibold))
                            VStack(alignment: .leading, spacing: 4) {
                                Text(next.episode == nil ? "Up Next" : "Next Episode").font(.system(size: 26, weight: .semibold))
                                Text(next.episode.map { "\($0.shortCode) · \($0.title)" } ?? next.item.title)
                                    .font(.system(size: 22))
                                    .opacity(0.75)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 24)
                            Image(systemName: "chevron.right").font(.system(size: 22, weight: .semibold)).opacity(0.6)
                        }
                        .padding(.horizontal, 28)
                        .padding(.vertical, 16)
                        .frame(width: 640, alignment: .leading)
                    }
                    .buttonStyle(TVPanelButtonStyle())
                    .padding(.top, 8)
                    .accessibilityLabel(next.episode.map { "Next Episode, \($0.shortCode), \($0.title)" } ?? "Up Next, \(next.item.title)")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 80)
        .padding(.vertical, 40)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// "Season 1, Episode 7 · 1h 2m · ★ 8.2 · Sci-Fi & Fantasy, Drama".
    static func facts(_ request: PlaybackRequest) -> String {
        var parts: [String] = []
        if let episode = request.episode {
            parts.append("Season \(episode.season), Episode \(episode.number)")
        } else if let year = request.item.releaseDate.map({ Calendar.current.component(.year, from: $0) }) {
            parts.append(String(year))
        }
        if let minutes = request.episode?.runtimeMinutes ?? request.item.runtimeMinutes, minutes > 0 {
            parts.append(TimeFormat.runtime(minutes))
        }
        if let rating = request.episode?.voteAverage ?? request.item.voteAverage, rating > 0 {
            parts.append("★ " + String(format: "%.1f", rating))
        }
        let genres = request.item.genres.prefix(2).map(\.name)
        if !genres.isEmpty { parts.append(genres.joined(separator: ", ")) }
        return parts.joined(separator: " · ")
    }

    /// What the release name says it carries, in the order the eye reads a spec sheet: picture, then sound, then size.
    static func badges(_ source: StreamSource) -> [(text: String, symbol: String?)] {
        let t = source.traits
        var out: [(text: String, symbol: String?)] = []
        if t.resolution != .unknown { out.append((t.resolution.label, nil)) }
        out += t.hdr.map { $0 == "DV" ? ("Dolby Vision", "eye") : ($0, nil) }
        let sound = StreamParser.audioBadges([source.title, source.detail, source.filename].compactMap { $0 }.joined(separator: " "))
        out += (sound.isEmpty ? [t.audioCodec].compactMap { $0 } : sound).map { name in
            (name, name == "Atmos" ? "dot.radiowaves.up.forward" : "speaker.wave.2.fill")
        }
        if let channels = t.audioChannels { out.append((channels, nil)) }
        if let size = t.sizeBytes { out.append((StreamParser.formatBytes(size), nil)) }
        return out
    }
}

/// Subtitles on and off, and which: the stream's own, a disc's, a downloaded file, or a search for more. AVKit's button
/// for them is a small speech bubble, and only there when the stream carries its own; this tab is always there.
struct TVSubtitlesPanel: View {
    let session: PlaybackSession
    let search: () -> Void
    @State private var options: [AVMediaSelectionOption] = []
    @State private var selected: AVMediaSelectionOption?

    private var isOff: Bool { selected == nil && session.subtitleTrack == nil && session.selectedBitmapTrack == nil }

    var body: some View {
        let titles = AVMediaSelectionOption.subtitleTitles(options)
        TVChoiceGrid {
            TVChoiceTile(title: "Off", checked: isOff) { choose(nil) }
                .accessibilityIdentifier("player-subtitles-off")
            if let track = session.subtitleTrack {
                TVChoiceTile(title: track.languageName, detail: track.release.isEmpty ? track.provider : track.release, checked: true) {}
            }
            ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                TVChoiceTile(title: titles[index], checked: session.subtitleTrack == nil && session.selectedBitmapTrack == nil && selected == option) { choose(option) }
                    .accessibilityIdentifier("player-subtitles-\(index)")
            }
            ForEach(session.bitmapTracks) { track in
                TVChoiceTile(title: track.title, detail: session.isDiscSubtitle(track.id) ? "From the disc" : nil, checked: session.selectedBitmapTrack == track.id) {
                    selected = nil
                    Task { await session.chooseDiscSubtitle(track.id) }
                }
            }
        } footer: {
            TVChoiceTile(title: "Search for More…", symbol: "magnifyingglass", action: search)
                .accessibilityIdentifier("player-subtitles-search")
        }
        // A new stream, or a choice made elsewhere, is read again.
        .task(id: session.itemGeneration) {
            let found = await session.streamSubtitles()
            guard !Task.isCancelled else { return }
            options = found.options
            selected = found.selected.flatMap { found.options.contains($0) ? $0 : nil }
        }
    }

    private func choose(_ option: AVMediaSelectionOption?) {
        // Ticked at once; the stream takes a moment to change.
        selected = option
        Task { await session.chooseStreamSubtitle(option) }
    }
}

/// The film's chapters; choosing one plays from there and puts the panel away.
struct TVChaptersPanel: View {
    let session: PlaybackSession
    let play: (PlayerChapter) -> Void
    @State private var activeChapterID: PlayerChapter.ID?

    var body: some View {
        TVChoiceGrid {
            ForEach(session.chapters) { chapter in
                let time = TimeFormat.clock(chapter.start)
                TVChoiceTile(title: chapter.title.isEmpty ? time : chapter.title, detail: chapter.title.isEmpty ? nil : time,
                             checked: chapter.id == activeChapterID) { play(chapter) }
            }
        }
        .background { TVActiveChapterObserver(session: session, activeID: $activeChapterID) }
    }
}

/// Observes `session.displayTime` at 2Hz without invalidating the surrounding chapter grid until the active chapter changes.
private struct TVActiveChapterObserver: View {
    let session: PlaybackSession
    @Binding var activeID: PlayerChapter.ID?

    var body: some View {
        let current = session.chapters.last { $0.start <= session.displayTime + 0.5 }?.id
        Color.clear
            .frame(width: 0, height: 0)
            .onAppear { if activeID != current { activeID = current } }
            .onChange(of: current) { _, next in activeID = next }
    }
}

/// Three choices to a row, scrolling when there are more than the tab can hold. The footer has the last row to itself, the
/// full width of it, so Down reaches it from every column.
private struct TVChoiceGrid<Content: View, Footer: View>: View {
    @ViewBuilder let content: Content
    @ViewBuilder let footer: Footer

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 24) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 28), count: 3), spacing: 24) { content }
                footer
            }
            .padding(.horizontal, 80)
            .padding(.vertical, 36)
        }
    }
}

extension TVChoiceGrid where Footer == EmptyView {
    init(@ViewBuilder content: () -> Content) { self.init(content: content) { EmptyView() } }
}

/// One choice: its name, a word on it, and a tick when it's the one in use.
private struct TVChoiceTile: View {
    let title: String
    var detail: String?
    var symbol: String?
    var checked = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 18) {
                if let symbol { Image(systemName: symbol).font(.system(size: 26, weight: .semibold)) }
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 28, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                    if let detail { Text(detail).font(.system(size: 22)).monospacedDigit().opacity(0.75).lineLimit(1) }
                }
                Spacer(minLength: 12)
                if checked { Image(systemName: "checkmark").font(.system(size: 26, weight: .bold)) }
            }
            .padding(.horizontal, 28)
            .frame(maxWidth: .infinity, minHeight: 100, alignment: .leading)
        }
        .buttonStyle(TVPanelButtonStyle())
        .accessibilityAddTraits(checked ? .isSelected : [])
    }
}

/// A small rounded label, as on a spec sheet, with a mark for what kind of fact it is.
struct TVBadge: View {
    let text: String
    var symbol: String?

    var body: some View {
        HStack(spacing: 8) {
            if let symbol { Image(systemName: symbol).accessibilityHidden(true) }
            Text(text)
        }
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(Theme.Palette.text)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(.white.opacity(0.14), in: Capsule())
    }
}

/// A button inside the info panel: frosted at rest, white with dark ink when focused, as AVKit's own.
struct TVPanelButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Frosted(configuration: configuration)
    }

    private struct Frosted: View {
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
                // White is the focus here, as on AVKit's own buttons in the panel, so no ring is drawn round it.
                .modifier(FocusLift(scale: 1.04, ring: false))
        }
    }
}

/// The stream's details as four cards, two by two: Video and Audio, then Source and Playback.
/// Only the leaf row grid refreshes every second; focusable cards remain stable.
struct TVDetailsPanel: View {
    let session: PlaybackSession

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            let initialRows = session.infoRows()
            let sections = PlaybackSession.InfoSection.allCases.filter { section in initialRows.contains { $0.section == section } }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 28, alignment: .top), GridItem(.flexible(), spacing: 28, alignment: .top)],
                      alignment: .leading, spacing: 28) {
                ForEach(sections) { section in
                    TVDetailsCard(session: session, section: section)
                }
            }
            .padding(.horizontal, 80)
            .padding(.vertical, 36)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Playback Details")
    }
}

private struct TVDetailsCard: View {
    let session: PlaybackSession
    let section: PlaybackSession.InfoSection
    @Environment(\.isFocused) private var focused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.player, style: .continuous)
        VStack(alignment: .leading, spacing: 12) {
            Text(section.rawValue)
                .font(Theme.Typeface.interface(.semibold, 20 / Theme.scale, .headline))
                .foregroundStyle(Theme.Palette.textSecondary)
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                let rows = session.infoRows().filter { $0.section == section }
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 32, verticalSpacing: 10) {
                    ForEach(rows) { row in
                        GridRow {
                            Text(row.shortLabel)
                                .foregroundStyle(Theme.Palette.textSecondary)
                                .frame(minWidth: 220, alignment: .leading)
                            Text(row.value)
                                .foregroundStyle(Theme.Palette.text)
                                .lineLimit(2)
                                .truncationMode(.middle)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .font(.system(size: 24, weight: .medium).monospacedDigit())
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(focused ? 0.14 : 0.08), in: shape)
        .overlay(shape.strokeBorder(.white.opacity(focused ? 0.35 : 0.1), lineWidth: focused ? 2 : 1))
        .scaleEffect(focused && !reduceMotion ? 1.02 : 1)
        .animation(reduceMotion ? .easeOut(duration: 0.12) : Theme.Motion.snappySpring, value: focused)
        .focusable()
        .accessibilityElement(children: .combine)
    }
}

/// Over a paused picture once AVKit's controls have faded: the title's logo, the episode, and where the viewer is,
/// with the time it would finish if play were pressed now. Hidden again the moment it plays or the controls return.
struct TVPausedCard: View {
    let session: PlaybackSession
    let chrome: TVPlayerChrome
    @State private var shows = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var eligible: Bool {
        guard case .playing = session.phase, !session.isBuffering, !session.asksStillWatching else { return false }
        let panelOpen = chrome.panelOpen || session.tourPanel != nil
        return !session.isPlayingState && !chrome.transportVisible && !panelOpen
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if shows {
                LinearGradient(colors: [.black.opacity(0.75), .black.opacity(0.35), .clear], startPoint: .bottom, endPoint: .center)
                    .ignoresSafeArea()
                TimelineView(.everyMinute) { context in
                    card(now: context.date)
                }
                .padding(.horizontal, 100)
                .padding(.bottom, 90)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 14)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .animation(Theme.Motion.gentle, value: shows)
        .onChange(of: shows, initial: true) { _, now in chrome.pausedCardShown = now }
        .task(id: eligible) {
            if !eligible {
                shows = false
                return
            }
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            shows = true
        }
        .allowsHitTesting(false)
    }

    /// "1m" and "1h 2m" in minutes, as a film is measured; a clip shorter than a minute counts its seconds ("0:12").
    static func span(_ seconds: Double, of duration: Double) -> String {
        duration < 60 ? TimeFormat.clock(seconds) : TimeFormat.runtime(Int(seconds / 60))
    }

    private func card(now: Date) -> some View {
        let request = session.request
        var facts: [String] = []
        if let episode = request.episode { facts.append("S\(episode.season):E\(episode.number)") }
        if let rating = request.episode?.voteAverage ?? request.item.voteAverage, rating > 0 { facts.append("★ " + String(format: "%.1f", rating)) }
        let genres = request.item.genres.prefix(2).map(\.name)
        if !genres.isEmpty { facts.append(genres.joined(separator: ", ")) }

        return VStack(alignment: .leading, spacing: 14) {
            LogoOrTitle(logoPath: session.logoPath, title: request.item.title, maxHeight: 150, alignment: .leading)
                .frame(maxWidth: 700, alignment: .leading)
            if let episode = request.episode {
                Text(episode.title)
                    .font(Theme.Typeface.fixed(40, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.top, 10)
            }
            if !facts.isEmpty {
                Text(facts.joined(separator: " · "))
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(.white.opacity(0.85))
            }
            if let overview = request.episode?.overview ?? request.item.overview, !overview.isEmpty {
                Text(overview)
                    .font(Theme.Typeface.fixed(26, weight: .regular))
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(2)
                    .frame(maxWidth: 1100, alignment: .leading)
            }
            PausedCardStatusLine(session: session, now: now)
        }
        .transition(.opacity.combined(with: .offset(y: 20)))
        .accessibilityElement(children: .combine)
    }
}

/// Leaf view for pause card timestamps so timer/time ticks do not re-render LogoOrTitle, facts, and overview.
private struct PausedCardStatusLine: View {
    let session: PlaybackSession
    let now: Date

    var body: some View {
        let remaining = max(0, session.duration - session.currentTime)
        let rate = max(0.25, session.chosenSpeed)
        HStack(spacing: 14) {
            Label("Paused", systemImage: "pause.fill")
            if session.duration > 0 {
                Text("·")
                Text("\(TVPausedCard.span(session.currentTime, of: session.duration)) / \(TVPausedCard.span(session.duration, of: session.duration))")
                Text("·")
                Text("Ends \(now.addingTimeInterval(remaining / rate).formatted(date: .omitted, time: .shortened))")
            }
        }
        .font(Theme.Typeface.interface(.semibold, 22 / Theme.scale, .headline).monospacedDigit())
        .foregroundStyle(.white.opacity(0.8))
        .padding(.top, 14)
    }
}
#endif
