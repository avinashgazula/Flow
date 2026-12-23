#if os(iOS)
import SwiftUI

/// The picture at the head of a title page on iPhone and iPad. It is the poster the page grew out of, which goes out of focus
/// as the title's wide picture comes up over it. They are seldom the same picture, and faded one into the other both were
/// seen at once: a poster's lettering across a face. Out of focus the poster is only its colours, so one picture seems to
/// come up out of the other.
struct OpeningArtwork: View {
    let poster: URL?
    let posterFallback: URL?
    /// Nil while it isn't known, and for a title that has none: the poster stays, sharp.
    let picture: URL?
    let maxPixel: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var image: CGImage?
    /// The wide picture has taken over.
    @State private var arrived = false
    /// It covers the poster completely, which needn't be drawn any more.
    @State private var settled = false

    var body: some View {
        ZStack {
            if !settled {
                RemoteImage(url: poster, maxPixel: 420, fallbackURL: posterFallback)
                    .blur(radius: arrived && !reduceMotion ? 28 : 0, opaque: true)
                    .animation(.easeOut(duration: 0.3), value: arrived)
            }
            if let image {
                // Always exactly the size on offer: a filled picture's own size must never leak into the layout.
                Color.clear
                    .overlay { Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill) }
                    .clipped()
                    .opacity(arrived ? 1 : 0)
                    // A moment after the poster has begun to soften.
                    .animation(.easeInOut(duration: 0.35).delay(reduceMotion ? 0 : 0.1), value: arrived)
            }
        }
        .task(id: picture) { await load() }
    }

    private func load() async {
        guard let picture else { return }
        var found = ImagePipeline.shared.cached(picture, maxPixel: maxPixel)
        if found == nil { found = await ImagePipeline.shared.image(picture, maxPixel: maxPixel) }
        guard let found, !Task.isCancelled else { return }
        image = found
        guard !arrived else { return }
        // Drawn once unseen, or there is nothing for it to come up from.
        do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
        arrived = true
        do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
        settled = true
    }
}
#endif
