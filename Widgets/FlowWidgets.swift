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
    let colors: FlowSnapshot.Colors

    static let placeholder = ContinueEntry(date: .now, cards: [], colors: .standard)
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
        return ContinueEntry(date: .now, cards: cards, colors: snapshot.colors ?? .standard)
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

/// Marquee's dark tokens (web/DESIGN.md) in the theme chosen in the app: ink ground, paper text, the theme's mark for
/// progress and labels. A widget is always dark, over artwork. The app writes the colours into the shared snapshot;
/// Black Leather is used until it has. Small print uses the system face with tabular figures, as the app's own does by
/// default, rather than bundling fonts into the extension.
private struct Ink: EnvironmentKey {
    static let defaultValue = Ink(current: .standard)
    let current: FlowSnapshot.Colors

    private func color(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
    var ground: Color { color(current.ground) }
    var paper: Color { color(current.paper) }
    var muted: Color { color(current.muted) }
    var red: Color { color(current.mark) }
    var track: Color { color(current.track) }

    static func small(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .default).monospacedDigit()
    }
}

private extension EnvironmentValues {
    var widgetInk: Ink {
        get { self[Ink.self] }
        set { self[Ink.self] = newValue }
    }
}

// MARK: Widget

struct ContinueWatchingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "app.flow.continue", provider: ContinueProvider()) { entry in
            let ink = Ink(current: entry.colors)
            ContinueWatchingView(entry: entry)
                .environment(\.widgetInk, ink)
                .containerBackground(for: .widget) { ink.ground }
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
                    Hero(card: first, compact: false)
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
                Hero(card: first, compact: family == .systemSmall)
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

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Artwork(image: card.image)
            // Ink over the picture's foot, so paper text reads on bright artwork.
            LinearGradient(colors: [.clear, ink.ground.opacity(0.92)], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 3) {
                if !compact {
                    Text("Continue Watching")
                        .font(Ink.small(11))
                        .foregroundStyle(ink.red)
                }
                Text(card.item.title)
                    .font(.system(size: compact ? 16 : 20, weight: .bold).width(.condensed))
                    .lineLimit(compact ? 2 : 1)
                if !card.item.subtitle.isEmpty {
                    Text(card.item.subtitle)
                        .font(Ink.small(11, .regular))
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
                Text(card.item.title).font(.system(size: 16, weight: .bold).width(.condensed)).lineLimit(1)
                Text(card.item.subtitle).font(Ink.small(11, .regular)).foregroundStyle(ink.muted).lineLimit(1)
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
                .font(.system(size: 16, weight: .bold).width(.condensed))
            Text("Start something in Marquee and it will wait for you here.")
                .font(Ink.small(11, .regular))
                .foregroundStyle(ink.muted)
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(ink.paper)
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ink.ground)
    }
}
