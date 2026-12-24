import SwiftUI
import FlowKit

/// The title's logo art when TMDb has one, otherwise the title in a bold display face.
struct LogoOrTitle: View {
    let logoPath: String?
    let title: String
    var maxHeight: CGFloat = 90
    var alignment: Alignment = .center

    /// As wide as its words rather than all the room there is, for something laid over it.
    var hugsTitle = false

    private struct Loaded { let url: URL; let image: CGImage; let tone: LogoTone }
    @State private var loaded: Loaded?
    /// The logo is late or can't be had: the name stands in.
    @State private var namesItself = false

    var body: some View {
        let url = TMDBImage.url(logoPath, size: .logo)
        let shown = url.flatMap { loaded?.url == $0 ? loaded : Self.cached($0) }
        Group {
            if let shown {
                Image(decorative: shown.image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    // Always over a dark picture, where a logo made for a light page would be lost.
                    .modifier(LogoFlip(active: shown.tone.flips(onDarkPage: true)))
                    .frame(maxHeight: maxHeight, alignment: alignment)
                    .shadow(color: .black.opacity(0.5), radius: 8)
                    .accessibilityLabel(title)
            } else {
                // Not at once, or the name in plain type flashes before the logo.
                titleText.opacity(url == nil || namesItself ? 1 : 0)
            }
        }
        .task(id: url) {
            namesItself = false
            guard let url else { loaded = nil; return }
            if let hit = Self.cached(url) { loaded = hit; return }
            let late = Task {
                try await Task.sleep(for: .milliseconds(600))
                namesItself = true
            }
            defer { late.cancel() }
            guard let image = await ImagePipeline.shared.image(url, maxPixel: Self.maxPixel) else {
                if !Task.isCancelled { namesItself = true }
                return
            }
            let tone = await ImagePipeline.shared.logoTone(for: url, image: image)
            guard !Task.isCancelled else { return }
            loaded = Loaded(url: url, image: image, tone: tone)
        }
    }

    private static var maxPixel: Int { Platform.isTV ? 1200 : 800 }

    private static func cached(_ url: URL) -> Loaded? {
        guard let image = ImagePipeline.shared.cached(url, maxPixel: maxPixel), let tone = ImagePipeline.shared.cachedLogoTone(url) else { return nil }
        return Loaded(url: url, image: image, tone: tone)
    }

    private var titleText: some View {
        Text(title)
            .font(Theme.Typeface.artworkTitle(maxHeight * 0.46))
            .tracking(-0.5)
            .multilineTextAlignment(alignment == .leading ? .leading : .center)
            .lineLimit(3)
            .minimumScaleFactor(0.5)
            .shadow(color: .black.opacity(0.6), radius: 6)
            .frame(maxWidth: hugsTitle ? nil : .infinity, alignment: alignment)
    }
}

/// Swaps TMDb posters for ratings-on-poster art. The model sets the key when Poster Enhancement or the RPDB key changes.
enum PosterEnhancer {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var key: String?

    static var rpdbKey: String? {
        get { lock.withLock { key } }
        set { lock.withLock { key = newValue } }
    }
}

extension MediaItem {
    /// RPDB's poster when Poster Enhancement is on, otherwise TMDb's.
    var posterURL: URL? { RatingPosterDB.posterURL(apiKey: PosterEnhancer.rpdbKey, item: self) ?? tmdbPosterURL }
    /// What `RemoteImage` falls back to when the enhanced poster won't load.
    var tmdbPosterURL: URL? { TMDBImage.url(posterPath, size: .poster) }
    var backdropURL: URL? { TMDBImage.url(backdropPath, size: .backdropLarge) }
    var smallBackdropURL: URL? { TMDBImage.url(backdropPath, size: .backdrop) }
}
