import SwiftUI
import AVKit
import FlowKit

#if os(tvOS)
/// What the content overlay knows about AVKit's own controls, which SwiftUI can't observe directly.
@Observable
final class TVPlayerChrome {
    /// AVKit's transport bar is on screen; the paused card waits until it has gone.
    var transportVisible = true
    /// The paused card is up, so the subtitles step aside for it.
    var pausedCardShown = false
    /// How many of Marquee's info panel tabs are on screen. The card stays away while the panel is open: drawn under
    /// it, the logo and the overview showed through behind the tabs.
    var infoTabsShown = 0
}

/// An info panel tab that tells the chrome when it comes and goes. AVKit shows only the selected tab, so moving between
/// tabs is one leaving and the next arriving; the count is zero only when the panel is closed.
///
/// It also keeps Up from the tab's top row leading back to AVKit's tabs. From Subtitle Style's tiles the focus engine
/// found nothing above (AVKit's tab bar and the top of the hosted view are off screen) and Up did nothing, so a person
/// was stuck in the tiles. A focus guide across the top of the screen sends Up to the tab bar. It is switched on only while focus is inside the tab, so
/// Down from the tabs still lands on the nearest tile.
final class TVInfoTabController<Content: View>: UIHostingController<Content> {
    var chrome: TVPlayerChrome?
    /// For a tab whose top row has nothing above it that the focus engine can reach. Cast's faces scroll, and its scroll
    /// view already hands Up on to the tabs, so it goes without: a guide there would catch Up before the grid scrolled
    /// back to its first row.
    var upLeadsToTabs = false
    private let exitGuide = UIFocusGuide()

    private var guidePin: [NSLayoutConstraint] = []

    override func viewDidLoad() {
        super.viewDidLoad()
        view.addLayoutGuide(exitGuide)
        exitGuide.isEnabled = false
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // AVKit makes the hosted view taller than the screen, with its top (and the tab bar above it) out of sight, and
        // the focus engine never moves to anything off screen. So the guide sits at the top of what is visible: the
        // window's safe area, which is a common ancestor's anchor and so allowed. AVKit moves the tab in and out of its
        // panel, which drops a constraint to an outside anchor, so the guide is pinned again each time the tab appears.
        guard let window = view.window else { return }
        NSLayoutConstraint.deactivate(guidePin)
        guidePin = [
            exitGuide.topAnchor.constraint(equalTo: window.safeAreaLayoutGuide.topAnchor),
            exitGuide.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            exitGuide.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            exitGuide.heightAnchor.constraint(equalToConstant: 1),
        ]
        NSLayoutConstraint.activate(guidePin)
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        let inside = upLeadsToTabs && (context.nextFocusedView?.isDescendant(of: view) ?? false)
        exitGuide.preferredFocusEnvironments = inside ? tabBar().map { [$0] } ?? [] : []
        exitGuide.isEnabled = inside && !exitGuide.preferredFocusEnvironments.isEmpty
    }

    /// AVKit's row of tabs: the nearest collection view outside this tab, searching outwards from it.
    private func tabBar() -> UIView? {
        var branch: UIView = view
        while let ancestor = branch.superview {
            for sibling in ancestor.subviews where sibling !== branch {
                if let found = Self.collectionView(in: sibling) { return found }
            }
            branch = ancestor
        }
        return nil
    }

    private static func collectionView(in view: UIView) -> UICollectionView? {
        if let collection = view as? UICollectionView, !collection.isHidden { return collection }
        for subview in view.subviews {
            if let found = collectionView(in: subview) { return found }
        }
        return nil
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        chrome?.infoTabsShown += 1
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if let chrome { chrome.infoTabsShown = max(0, chrome.infoTabsShown - 1) }
    }
}

/// The first tab of Apple TV's info panel, in place of AVKit's plain one: the poster, what's playing, how it's
/// being played (the badges come from the source), and the next episode one click away.
struct TVInfoPanel: View {
    let session: PlaybackSession

    var body: some View {
        let request = session.request
        HStack(alignment: .top, spacing: 56) {
            RemoteImage(url: TMDBImage.url(request.item.posterPath, size: .poster), maxPixel: 600, fallbackTitle: request.item.title)
                .frame(width: 250, height: 375)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.player, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 18) {
                if request.episode != nil {
                    Text(request.item.title)
                        .font(Theme.Typeface.interface(.semibold, 22 / Theme.scale, .headline).monospacedDigit())
                        .foregroundStyle(Theme.Palette.textSecondary)
                        .lineLimit(1)
                }
                Text(request.episode?.title ?? request.item.title)
                    .font(.custom(Theme.Face.sansSemiBold, size: 52))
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
                        .font(.custom(Theme.Face.serif, size: 26))
                        .foregroundStyle(Theme.Palette.text)
                        .lineLimit(3)
                        .frame(maxWidth: 1100, alignment: .leading)
                }
                if let next = session.upNext {
                    Button { Task { await session.playUpNext() } } label: {
                        HStack(spacing: 18) {
                            Image(systemName: "forward.fill").font(.system(size: 28, weight: .semibold))
                            VStack(alignment: .leading, spacing: 4) {
                                Text(next.episode == nil ? "Up Next" : "Next Episode").font(.system(size: 26, weight: .semibold))
                                Text(next.episode.map { "\($0.code) · \($0.title)" } ?? next.item.title)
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
                    .accessibilityLabel(next.episode.map { "Next Episode, \($0.code), \($0.title)" } ?? "Up Next, \(next.item.title)")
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
/// Refreshed every second, as the bitrate and buffer change.
struct TVDetailsPanel: View {
    let session: PlaybackSession

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let rows = session.infoRows()
            let sections = PlaybackSession.InfoSection.allCases.filter { section in rows.contains { $0.section == section } }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 28, alignment: .top), GridItem(.flexible(), spacing: 28, alignment: .top)],
                      alignment: .leading, spacing: 28) {
                ForEach(sections) { section in
                    card(section, rows.filter { $0.section == section })
                }
            }
            .padding(.horizontal, 80)
            .padding(.vertical, 36)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Playback Details")
    }

    private func card(_ section: PlaybackSession.InfoSection, _ rows: [PlaybackSession.InfoRow]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(section.rawValue)
                .font(Theme.Typeface.interface(.semibold, 20 / Theme.scale, .headline))
                .foregroundStyle(Theme.Palette.textSecondary)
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
            .font(.system(size: 24, weight: .medium))
        }
        .padding(28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.Radius.player, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// Over a paused picture once AVKit's controls have faded: the title's logo, the episode, and where the viewer is,
/// with the time it would finish if play were pressed now. Hidden again the moment it plays or the controls return.
struct TVPausedCard: View {
    let session: PlaybackSession
    let chrome: TVPlayerChrome
    /// Seconds paused, so the card doesn't flash up on a quick pause to answer the door bell and back.
    @State private var pausedSince: Date?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let paused = Self.isPaused(session)
            // Not under the info panel, nor under the tour's stand-in for it.
            let panelOpen = chrome.infoTabsShown > 0 || session.tourPanel != nil
            let shows = paused && !chrome.transportVisible && !panelOpen && (pausedSince.map { context.date.timeIntervalSince($0) >= 2 } ?? false)
            ZStack(alignment: .bottomLeading) {
                if shows {
                    LinearGradient(colors: [.black.opacity(0.75), .black.opacity(0.35), .clear], startPoint: .bottom, endPoint: .center)
                        .ignoresSafeArea()
                    card(now: context.date)
                        .padding(.horizontal, 100)
                        .padding(.bottom, 90)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .animation(Theme.Motion.gentle, value: shows)
            .onChange(of: paused, initial: true) { _, now in pausedSince = now ? context.date : nil }
            .onChange(of: shows, initial: true) { _, now in chrome.pausedCardShown = now }
        }
        .allowsHitTesting(false)
    }

    /// "1m" and "1h 2m" in minutes, as a film is measured; a clip shorter than a minute counts its seconds ("0:12").
    static func span(_ seconds: Double, of duration: Double) -> String {
        duration < 60 ? TimeFormat.clock(seconds) : TimeFormat.runtime(Int(seconds / 60))
    }

    /// Ready, not playing, and not still opening the stream or waiting on the network.
    private static func isPaused(_ session: PlaybackSession) -> Bool {
        guard case .playing = session.phase, !session.isBuffering, !session.asksStillWatching else { return false }
        return !session.isPlaying
    }

    private func card(now: Date) -> some View {
        let request = session.request
        let remaining = max(0, session.duration - session.currentTime)
        let rate = max(0.25, session.chosenSpeed)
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
                    .font(.custom(Theme.Face.sansSemiBold, size: 40))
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
                    .font(.custom(Theme.Face.serif, size: 26))
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(2)
                    .frame(maxWidth: 1100, alignment: .leading)
            }
            HStack(spacing: 14) {
                Label("Paused", systemImage: "pause.fill")
                if session.duration > 0 {
                    Text("·")
                    Text("\(Self.span(session.currentTime, of: session.duration)) / \(Self.span(session.duration, of: session.duration))")
                    Text("·")
                    Text("Ends \(now.addingTimeInterval(remaining / rate).formatted(date: .omitted, time: .shortened))")
                }
            }
            .font(Theme.Typeface.interface(.semibold, 22 / Theme.scale, .headline).monospacedDigit())
            .foregroundStyle(.white.opacity(0.8))
            .padding(.top, 14)
        }
        .shadow(color: .black.opacity(0.5), radius: 12)
        .transition(.opacity.combined(with: .offset(y: 20)))
        .accessibilityElement(children: .combine)
    }
}
#endif
