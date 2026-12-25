import WidgetKit
import SwiftUI
import UIKit
import ImageIO

@main
struct FlowWidgets: WidgetBundle {
    var body: some Widget {
        ContinueWatchingWidget()
    }
}

// MARK: Timeline

struct ContinueEntry: TimelineEntry {
    struct Card {
        let item: FlowSnapshot.Item
        let image: UIImage?
    }

    let date: Date
    let cards: [Card]
    var look = Look()

    static let placeholder = ContinueEntry(date: .now, cards: [])
}

struct ContinueProvider: TimelineProvider {
    func placeholder(in context: Context) -> ContinueEntry { .placeholder }

    func getSnapshot(in context: Context, completion: @escaping (ContinueEntry) -> Void) {
        Task { completion(await entry(for: context.family)) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ContinueEntry>) -> Void) {
        Task {
            let entry = await entry(for: context.family)
            completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(30 * 60))))
        }
    }

    private func entry(for family: WidgetFamily) async -> ContinueEntry {
        guard let snapshot = FlowSnapshot.load() else { return .placeholder }
        let items = snapshot.continueWatching.isEmpty ? snapshot.watchlist : snapshot.continueWatching
        let count = family == .systemLarge ? 3 : 1
        // At most three requests. Preserve shelf order even if later images finish first.
        let cards = await withTaskGroup(of: (Int, UIImage?).self) { group in
            let visible = items.prefix(count)
            var images = [UIImage?](repeating: nil, count: visible.count)
            for (index, item) in visible.enumerated() {
                let url = item.imageURL ?? item.posterURL
                group.addTask { (index, await Self.image(url)) }
            }
            for await (index, image) in group { images[index] = image }
            return zip(visible, images).map { ContinueEntry.Card(item: $0, image: $1) }
        }
        return ContinueEntry(date: .now, cards: cards, look: Look(snapshot))
    }

    /// Decode at widget size without drawing a full-resolution bitmap first.
    private static func image(_ url: URL?) async -> UIImage? {
        guard let url,
              let (data, _) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 8)),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 800
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: thumbnail)
    }
}

// MARK: Palette

/// The theme chosen in the app, both sides of it: its colours, and the leather, marble or cloth its pages lie on. The app writes them
/// into the shared container; Black Leather's colours are used until it has.
struct Look {
    var dark = FlowSnapshot.Colors.standard
    var light: FlowSnapshot.Colors?
    var darkGround: UIImage?
    var lightGround: UIImage?
    var isAlwaysDark: Bool?

    init() {}

    init(_ snapshot: FlowSnapshot) {
        dark = snapshot.colors ?? .standard
        light = snapshot.lightColors
        isAlwaysDark = snapshot.isAlwaysDark
        darkGround = Self.ground(dark: true)
        lightGround = Self.ground(dark: false)
    }

    private static func ground(dark: Bool) -> UIImage? {
        FlowSnapshot.groundURL(dark: dark).flatMap { UIImage(contentsOfFile: $0.path) }
    }

    fileprivate func ink(_ scheme: ColorScheme) -> Ink {
        let isDark = isAlwaysDark ?? (scheme == .dark)
        guard !isDark, let light else { return Ink(current: dark, material: darkGround) }
        return Ink(current: light, material: lightGround)
    }
}

/// The side of the theme that is showing: its paper, text, and mark for progress and labels.
private struct Ink: EnvironmentKey {
    static let defaultValue = Ink(current: .standard, material: nil)
    let current: FlowSnapshot.Colors
    let material: UIImage?

    private func color(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
    var ground: Color { color(current.ground) }
    var paper: Color { color(current.paper) }
    var muted: Color { color(current.muted) }
    var red: Color { color(current.mark) }
    var track: Color { color(current.track) }
}

private extension EnvironmentValues {
    var widgetInk: Ink {
        get { self[Ink.self] }
        set { self[Ink.self] = newValue }
    }
}

/// Bricolage Grotesque, as in the app (UIAppFonts in project.yml).
private enum Face {
    static func title(_ size: CGFloat) -> Font { .custom("BricolageTitle-Bold", fixedSize: size) }
    static func small(_ size: CGFloat, strong: Bool = false) -> Font {
        .custom(strong ? "BricolageText-SemiBold" : "BricolageText-Regular", fixedSize: size).monospacedDigit()
    }
}

/// Puts the theme's side in place for everything inside, going by the system's appearance.
private struct Themed<Content: View>: View {
    let look: Look
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var scheme

    var body: some View { content.environment(\.widgetInk, look.ink(scheme)) }
}

/// What the widget lies on: the theme's paper and its material, as a page does in the app.
private struct Ground: View {
    @Environment(\.widgetInk) private var ink
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        ink.ground.overlay {
            if contrast != .increased, let material = ink.material { Image(uiImage: material).resizable().scaledToFill() }
        }
        .clipped()
    }
}

// MARK: Widget

struct ContinueWatchingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "app.flow.continue", provider: ContinueProvider()) { entry in
            Themed(look: entry.look) { ContinueWatchingView(entry: entry) }
                .containerBackground(for: .widget) { Themed(look: entry.look) { Ground() } }
        }
        .configurationDisplayName("Continue Watching")
        .description("Pick up where you left off.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

struct ContinueWatchingView: View {
    let entry: ContinueEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if let first = entry.cards.first {
            if family == .systemLarge {
                VStack(spacing: 0) {
                    Hero(card: first, compact: false, words: 0.48)
                    VStack(spacing: 10) {
                        ForEach(Array(entry.cards.dropFirst().enumerated()), id: \.offset) { _, card in
                            Link(destination: card.item.link) { Row(card: card) }
                        }
                    }
                    .padding(14)
                    .frame(maxHeight: .infinity, alignment: .top)
                }
                .widgetURL(first.item.playLink ?? first.item.link)
            } else {
                Hero(card: first, compact: family == .systemSmall, words: 0.6)
                    .widgetURL(first.item.playLink ?? first.item.link)
            }
        } else {
            Empty()
        }
    }
}

private struct Hero: View {
    @Environment(\.widgetInk) private var ink
    let card: ContinueEntry.Card
    let compact: Bool
    /// The part of the height, from the bottom, that the words take.
    let words: CGFloat

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Artwork(image: card.image)
                // The picture goes over into what the widget lies on, as a lead does on Home, and is all but gone behind the words.
                .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: max(0, 0.72 - words)),
                                             .init(color: .black.opacity(0.1), location: 1.04 - words), .init(color: .clear, location: 1)],
                                     startPoint: .top, endPoint: .bottom))
            VStack(alignment: .leading, spacing: 3) {
                if !compact {
                    Text("Continue Watching")
                        .font(Face.small(12, strong: true))
                        .foregroundStyle(ink.red)
                }
                Text(card.item.title)
                    .font(Face.title(compact ? 17 : 21))
                    .lineLimit(compact ? 2 : 1)
                if !card.item.subtitle.isEmpty {
                    Text(card.item.subtitle)
                        .font(Face.small(12))
                        .foregroundStyle(ink.muted)
                        .lineLimit(1)
                }
                if let progress = card.item.progress { ProgressLine(value: progress).padding(.top, 4) }
            }
            .foregroundStyle(ink.paper)
            .padding(compact ? 12 : 14)
        }
    }
}

private struct Row: View {
    @Environment(\.widgetInk) private var ink
    let card: ContinueEntry.Card

    var body: some View {
        HStack(spacing: 12) {
            Artwork(image: card.image)
                .frame(width: 96, height: 54)
                // The app's artwork corners (Theme.Radius.artwork on iPhone); the widget can't see the app's tokens.
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(card.item.title).font(Face.title(16)).lineLimit(1)
                Text(card.item.subtitle).font(Face.small(12)).foregroundStyle(ink.muted).lineLimit(1)
                if let progress = card.item.progress { ProgressLine(value: progress).padding(.top, 3) }
            }
            Spacer(minLength: 0)
            Image(systemName: "play.fill").font(.system(size: 12, weight: .bold)).foregroundStyle(ink.paper)
        }
        .foregroundStyle(ink.paper)
    }
}

private struct Artwork: View {
    @Environment(\.widgetInk) private var ink
    let image: UIImage?

    var body: some View {
        Color.clear.overlay {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                ink.track
            }
        }
        .clipped()
    }
}

private struct ProgressLine: View {
    @Environment(\.widgetInk) private var ink
    let value: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Rectangle().fill(ink.track)
                Rectangle().fill(ink.red).frame(width: max(3, proxy.size.width * min(1, max(0, value))))
            }
        }
        .frame(height: 3)
    }
}

private struct Empty: View {
    @Environment(\.widgetInk) private var ink
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "play.rectangle.on.rectangle.fill")
                .font(.system(size: 22, weight: .semibold))
            Text("Nothing in progress")
                .font(Face.title(16))
            Text("Start something in Marquee and it will wait for you here.")
                .font(Face.small(12))
                .foregroundStyle(ink.muted)
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(ink.paper)
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
