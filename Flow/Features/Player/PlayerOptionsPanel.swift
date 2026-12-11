#if os(iOS)
import SwiftUI
import AVFoundation
import FlowKit

/// Playback speeds on offer, in one place so the options panel and Advanced Options agree.
enum PlaybackSpeed {
    static let choices: [Double] = [0.5, 0.75, 1, 1.25, 1.5, 2]

    static func label(_ rate: Double) -> String {
        rate == 1 ? "Normal" : String(format: "%gx", rate)
    }
}

/// The media-selection state the panel shows. It lives in `IOSPlayerControls`, which owns the
/// AVFoundation groups (or reads the built-in player's track list), so the panel only reads values and calls back.
struct PlayerMediaOptions {
    var audio: [PlayerTrack] = []
    var audioSelection: PlayerTrack?
    var legible: [PlayerTrack] = []
    var legibleSelection: PlayerTrack?
    var speed = 1.0
    let selectAudio: (PlayerTrack) -> Void
    let selectLegible: (PlayerTrack?) -> Void
    let setSpeed: (Double) -> Void

    /// "Off", or the picture, embedded or downloaded subtitle on screen.
    @MainActor func subtitleSummary(for session: PlaybackSession) -> String {
        if let id = session.selectedBitmapTrack, let track = session.bitmapTracks.first(where: { $0.id == id }) { return track.title }
        if let option = legibleSelection { return option.title }
        if let track = session.subtitleTrack { return track.languageName }
        return "Off"
    }
}

/// A row of player buttons on one translucent capsule: close, picture in picture, info and AirPlay at the
/// top; episodes or chapters and options at the bottom.
///
/// The capsule isn't interactive itself: interactive glass answered touches of its own, and on iOS 26 it could take
/// the first tap meant for a button inside it, which is why options sometimes needed a second tap.
struct PlayerCluster<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 0) { content }
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .playerCapsule()
    }
}

struct ClusterButton: View {
    let systemImage: String
    let label: String
    /// Lit while its panel is open.
    var active = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 18, weight: .regular))
                .frame(width: 44, height: 44)
        }
        .buttonStyle(ClusterButtonStyle(active: active))
        .accessibilityLabel(label)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// White, with a round highlight while its panel is open, under the pointer or pressed.
private struct ClusterButtonStyle: ButtonStyle {
    let active: Bool

    func makeBody(configuration: Configuration) -> some View {
        ClusterButtonBody(configuration: configuration, active: active)
    }
}

private struct ClusterButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let active: Bool
    @State private var hovering = false

    var body: some View {
        configuration.label
            .foregroundStyle(.white)
            .background(Circle().fill(.white.opacity(configuration.isPressed ? 0.3 : active ? 0.24 : hovering ? 0.14 : 0)).padding(3))
            .contentShape(Circle())
            .animation(Theme.Motion.hover, value: active)
            .animation(Theme.Motion.hover, value: configuration.isPressed)
            #if !os(tvOS)
            .onHover { hovering = $0 }
            #endif
    }
}

/// A film's chapters as a row of pictures above the scrubber, the current one marked, each a tap
/// from its start.
struct ChapterStrip: View {
    let session: PlaybackSession
    let close: () -> Void

    private var cardWidth: CGFloat { Platform.isPhone ? 168 : 220 }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(Array(session.chapters.enumerated()), id: \.element.id) { index, chapter in
                        ChapterCardButton(session: session, chapter: chapter, number: index + 1, cardWidth: cardWidth, close: close)
                            .id(chapter.id)
                            .accessibilityLabel("Chapter \(index + 1), \(chapter.title), \(TimeFormat.clock(chapter.start))")
                    }
                }
                .padding(.horizontal, 2)
            }
            .scrollClipDisabled()
            .onAppear {
                if let current = session.chapters.last(where: { $0.start <= session.displayTime + 0.5 }) {
                    proxy.scrollTo(current.id, anchor: .center)
                }
            }
        }
    }
}

/// Leaf button so 2 Hz `displayTime` ticks only re-evaluate individual chapter highlight badges.
private struct ChapterCardButton: View {
    let session: PlaybackSession
    let chapter: PlayerChapter
    let number: Int
    let cardWidth: CGFloat
    let close: () -> Void

    private var isCurrent: Bool {
        session.chapters.last { $0.start <= session.displayTime + 0.5 } == chapter
    }

    var body: some View {
        Button {
            session.seek(toChapter: chapter)
            close()
        } label: {
            card
        }
        .buttonStyle(CardButtonStyle())
    }

    private var card: some View {
        // Rounded and borderless like the system player's chapters; only the current one gets a white outline.
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.artwork, style: .continuous)
        return VStack(alignment: .leading, spacing: 6) {
            ChapterThumbnail(session: session, time: chapter.start)
                .frame(width: cardWidth, height: cardWidth * 9 / 16)
                .overlay(alignment: .topLeading) {
                    if isCurrent {
                        Text("Now")
                            .font(Theme.Typeface.micro)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .background(Theme.Palette.red, in: Capsule())
                            .padding(8)
                    }
                }
                .artworkShape()
                .overlay(shape.strokeBorder(Color.white, lineWidth: isCurrent ? 2 : 0))
            HStack(spacing: 6) {
                Text("\(number)").foregroundStyle(Theme.Palette.faint).monospacedDigit()
                Text(chapter.title.isEmpty ? "Chapter \(number)" : chapter.title).lineLimit(1)
            }
            .font(Theme.Typeface.control)
            Text(TimeFormat.clock(chapter.start))
                .font(Theme.Typeface.facts)
                .foregroundStyle(Theme.Palette.muted)
        }
        .frame(width: cardWidth, alignment: .leading)
        .foregroundStyle(Theme.Palette.fg)
    }
}

/// The frame at a chapter's start, for MKVs Flow remuxes; a quiet plate otherwise.
private struct ChapterThumbnail: View {
    let session: PlaybackSession
    let time: Double
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            Rectangle().fill(Theme.Palette.tint2)
            if let image {
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill)
                    .transition(.opacity)
            }
        }
        // A second in, past the black frame many chapters open on.
        .task(id: time) {
            guard let previewer = session.scrubPreviewer, let found = await previewer.image(at: time + 1) else { return }
            withAnimation(Theme.Motion.fade) { image = found }
        }
    }
}

/// The player's options as one flat ink card under the top bar. Each row shows its current value and
/// pushes a list inside the same card, so nothing covers the picture more than it has to.
struct PlayerOptionsPanel: View {
    let session: PlaybackSession
    let media: PlayerMediaOptions
    @Binding var isPresented: Bool
    @Binding var fill: Bool
    let showSearch: () -> Void
    let showAdvanced: () -> Void

    private enum Page: Hashable {
        case root, audio, subtitles, source, speed, sleep, chapters

        var title: String {
            switch self {
            case .root: return "Options"
            case .audio: return "Audio"
            case .subtitles: return "Subtitles"
            case .source: return "Source"
            case .speed: return "Speed"
            case .sleep: return "Sleep Timer"
            case .chapters: return "Chapters"
            }
        }
    }

    @State private var page = Page.root
    @State private var listHeight: CGFloat = 0

    /// Clear of the top buttons.
    private let topInset: CGFloat = 60
    /// Just above the bottom row (title, scrubber and the button that opened it).
    private var bottomInset: CGFloat { Platform.isPhone ? 118 : 120 }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .bottomTrailing) {
                if isPresented {
                    // Tapping anywhere outside the card closes it.
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { close() }
                        .accessibilityHidden(true)
                    card(maxHeight: max(160, proxy.size.height - topInset - bottomInset))
                        .frame(width: min(Platform.isPhone ? 360 : 400, proxy.size.width - 32))
                        .padding(.bottom, bottomInset)
                        .padding(.trailing, Platform.isPhone ? 16 : 28)
                        .transition(.scale(scale: 0.94, anchor: .bottomTrailing).combined(with: .opacity))
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .bottomTrailing)
        }
        .allowsHitTesting(isPresented)
        .animation(Theme.Motion.snappy, value: isPresented)
        .onChange(of: isPresented) { _, open in
            if !open { page = .root }
        }
    }

    // MARK: Card

    private func card(maxHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            if page != .root {
                header
                PanelSeparator()
            }
            // Sized to its rows, so a short list doesn't leave an empty slab of glass; a long one scrolls.
            let visible = max(44, min(listHeight, maxHeight - (page == .root ? 12 : 60)))
            let overflows = listHeight > visible + 1
            ScrollView {
                list
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
                    .padding(.bottom, overflows ? 20 : 0)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: visible)
            // A fade at the foot says there is more below instead of a row cut in half.
            .mask {
                VStack(spacing: 0) {
                    Color.black
                    if overflows { LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 22) }
                }
            }
        }
        .padding(.vertical, 6)
        .id(page)
        .transition(.opacity)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .animation(Theme.Motion.snappy, value: page)
        .accessibilityAction(.escape) { close() }
    }

    private var header: some View {
        Button { go(.root) } label: {
            HStack(spacing: 8) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 14, weight: .bold))
                    .frame(width: 22)
                Text(page.title).font(Theme.Typeface.headline)
                Spacer()
            }
            .foregroundStyle(Theme.Palette.fg)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Back to options")
    }

    private var list: some View {
        let rows = items
        return VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, item in
                if index > 0 {
                    PanelSeparator()
                }
                PanelRow(item: item)
            }
        }
    }

    // MARK: Rows

    private var items: [PanelItem] {
        switch page {
        case .root: return rootItems
        case .audio:
            return media.audio.enumerated().map { index, option in
                PanelItem(id: "audio-\(index)", title: option.title, checked: media.audioSelection == option) {
                    media.selectAudio(option)
                    go(.root)
                }
            }
        case .subtitles: return subtitleItems
        case .source:
            return session.sources.map { source in
                PanelItem(id: source.id, title: source.providerName, detail: sourceDetail(source), checked: source.id == session.source.id) {
                    session.switchSource(to: source)
                    close()
                }
            }
        case .speed:
            return PlaybackSpeed.choices.map { rate in
                PanelItem(id: "speed-\(rate)", title: PlaybackSpeed.label(rate), checked: media.speed == rate) {
                    media.setSpeed(rate)
                    go(.root)
                }
            }
        case .sleep:
            let off = PanelItem(id: "sleep-off", title: "Off", checked: session.sleepTimer == nil) {
                session.sleepTimer = nil
                go(.root)
            }
            return [off] + SleepTimer.choices.map { choice in
                PanelItem(id: choice.id, title: choice.title, checked: session.sleepTimer == choice) {
                    session.sleepTimer = choice
                    go(.root)
                }
            }
        case .chapters:
            let current = session.chapters.last { $0.start <= session.currentTime + 0.5 }
            return session.chapters.enumerated().map { index, chapter in
                PanelItem(id: "chapter-\(index)", title: chapter.title.isEmpty ? "Chapter \(index + 1)" : chapter.title,
                          value: TimeFormat.clock(chapter.start), checked: chapter == current) {
                    session.seek(toChapter: chapter)
                    close()
                }
            }
        }
    }

    private var rootItems: [PanelItem] {
        var rows: [PanelItem] = []
        if !media.audio.isEmpty {
            rows.append(PanelItem(id: "audio", icon: "music.note", title: "Audio", value: media.audioSelection?.title ?? "Default", chevron: true) { go(.audio) })
        }
        rows.append(PanelItem(id: "subtitles", icon: subtitlesAreOff ? "captions.bubble" : "captions.bubble.fill", title: "Subtitles", value: subtitleSummary, chevron: true) { go(.subtitles) })
        if session.sources.count > 1 {
            let resolution = session.source.traits.resolution
            let value = resolution == .unknown ? session.source.providerName : "\(session.source.providerName) · \(resolution.label)"
            rows.append(PanelItem(id: "source", icon: "square.stack.3d.up", title: "Source", value: value, chevron: true) { go(.source) })
        }
        rows.append(PanelItem(id: "speed", icon: "gauge.with.dots.needle.67percent", title: "Speed", value: PlaybackSpeed.label(media.speed), chevron: true) { go(.speed) })
        rows.append(PanelItem(id: "sleep", icon: session.sleepTimer == nil ? "moon.zzz" : "moon.zzz.fill", title: "Sleep Timer", value: session.sleepTimer?.title ?? "Off", chevron: true) { go(.sleep) })
        if !session.chapters.isEmpty {
            rows.append(PanelItem(id: "chapters", icon: "list.bullet", title: "Chapters", value: "\(session.chapters.count)", chevron: true) { go(.chapters) })
        }
        rows.append(PanelItem(id: "zoom", icon: fill ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", title: "Zoom", value: fill ? "Fill" : "Fit") {
            withAnimation(Theme.Motion.snappy) { fill.toggle() }
        })
        rows.append(PanelItem(id: "replay", icon: "captions.bubble", title: "What Did They Say?") {
            close()
            session.replayWithSubtitles()
        })
        rows.append(PanelItem(id: "song", icon: "shazam.logo", title: "Identify Song", value: session.songs.isListening ? "Listening…" : session.songs.found.first?.title) {
            close()
            session.songs.identify(session)
        })
        rows.append(PanelItem(id: "advanced", icon: "slider.horizontal.3", title: "Advanced Options", chevron: true) {
            close()
            showAdvanced()
        })
        return rows
    }

    private var subtitleItems: [PanelItem] {
        var rows = [PanelItem(id: "off", title: "Off", checked: subtitlesAreOff) {
            clearEmbedded(); clearBitmap()
            // Always, so a search for automatic subtitles still under way knows the viewer wants none.
            Task { await session.selectSubtitle(nil) }
            go(.root)
        }]
        if let track = session.subtitleTrack {
            rows.append(PanelItem(id: "downloaded", title: track.languageName, detail: track.release.isEmpty ? track.provider : track.release, checked: true) { go(.root) })
        }
        for (index, option) in media.legible.enumerated() {
            rows.append(PanelItem(id: "legible-\(index)", title: option.title, checked: media.legibleSelection == option) {
                clearBitmap(); clearDownloaded()
                media.selectLegible(option)
                go(.root)
            })
        }
        for track in session.bitmapTracks {
            rows.append(PanelItem(id: "bitmap-\(track.id)", title: track.title, checked: session.selectedBitmapTrack == track.id) {
                clearEmbedded(); clearDownloaded()
                session.selectBitmapSubtitle(track.id)
                go(.root)
            })
        }
        if session.canAutoSync {
            rows.append(PanelItem(id: "autosync", icon: "waveform", title: "Auto-sync", detail: "Beta", value: session.isAutoSyncing ? "Syncing…" : nil) {
                session.autoSyncSubtitles()
                close()
            })
        }
        rows.append(PanelItem(id: "search", icon: "magnifyingglass", title: "Search for More…") {
            close()
            showSearch()
        })
        return rows
    }

    // MARK: State

    private var subtitlesAreOff: Bool {
        session.subtitleTrack == nil && session.selectedBitmapTrack == nil && media.legibleSelection == nil
    }

    private var subtitleSummary: String { media.subtitleSummary(for: session) }

    private func sourceDetail(_ source: StreamSource) -> String {
        var parts: [String] = []
        if source.traits.resolution != .unknown { parts.append(source.traits.resolution.label) }
        if let bytes = source.traits.sizeBytes, bytes > 0 { parts.append(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)) }
        parts.append(contentsOf: source.traits.hdr)
        if let audio = source.traits.audioCodec { parts.append(audio) }
        return parts.joined(separator: " · ")
    }

    /// Only one kind of subtitle shows at a time, so picking one switches the others off.
    private func clearEmbedded() { if media.legibleSelection != nil { media.selectLegible(nil) } }
    private func clearBitmap() { if session.selectedBitmapTrack != nil { session.selectBitmapSubtitle(nil) } }
    private func clearDownloaded() { if session.subtitleTrack != nil { Task { await session.selectSubtitle(nil) } } }

    private func go(_ next: Page) {
        withAnimation(Theme.Motion.snappy) { page = next }
    }

    private func close() {
        withAnimation(Theme.Motion.snappy) { isPresented = false }
    }
}

/// One row of the panel: a menu entry with a value and chevron, or a choice with a checkmark.
private struct PanelItem: Identifiable {
    let id: String
    var icon: String?
    let title: String
    var detail: String?
    var value: String?
    var checked = false
    var chevron = false
    let action: () -> Void

    init(id: String, icon: String? = nil, title: String, detail: String? = nil, value: String? = nil,
         checked: Bool = false, chevron: Bool = false, action: @escaping () -> Void) {
        self.id = id
        self.icon = icon
        self.title = title
        self.detail = detail
        self.value = value
        self.checked = checked
        self.chevron = chevron
        self.action = action
    }
}

private struct PanelRow: View {
    let item: PanelItem

    var body: some View {
        Button {
            Platform.haptic()
            item.action()
        } label: {
            HStack(spacing: 12) {
                if let icon = item.icon {
                    Image(systemName: icon)
                        .font(.system(size: 15, weight: .medium))
                        .frame(width: 22)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(Theme.Typeface.body)
                        .fontWeight(item.checked ? .semibold : .regular)
                        .lineLimit(2)
                    if let detail = item.detail, !detail.isEmpty {
                        Text(detail)
                            .font(Theme.Typeface.caption)
                            .opacity(0.7)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 8)
                if let value = item.value {
                    Text(value)
                        .font(Theme.Typeface.body)
                        .opacity(0.7)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if item.checked {
                    Image(systemName: "checkmark").font(.system(size: 13, weight: .bold))
                }
                if item.chevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .opacity(0.5)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PanelRowStyle())
    }
}

/// A row that inverts to blue while pressed or under the pointer, as every row in Marquee does.
/// A faint hairline between a panel's rows, like the system player's menus; a bright rule read as a box.
private struct PanelSeparator: View {
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let height = Platform.isTV ? Theme.Rule.thin : 1 / max(1, displayScale)
        Rectangle().fill(Color.white.opacity(0.12)).frame(height: height).accessibilityHidden(true)
    }
}

private struct PanelRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PanelRowBody(configuration: configuration)
    }
}

private struct PanelRowBody: View {
    let configuration: ButtonStyleConfiguration
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        configuration.label
            .foregroundStyle(.white)
            .background(
                shape
                    .fill(.white.opacity(configuration.isPressed ? 0.18 : hovering ? 0.1 : 0))
                    .padding(.horizontal, 6)
            )
            .animation(Theme.Motion.hover, value: hovering)
            .modifier(PressFeedback(pressed: configuration.isPressed, scale: 0.98, animation: Theme.Motion.hover))
            .onHover { hovering = $0 }
    }
}
#endif
