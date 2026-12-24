import SwiftUI
import FlowKit

/// Keeps the opening screen alive through a long wait: which picture it shows, how much of the logo is lit and what there is
/// to read (`OpeningWait`).
@MainActor @Observable
final class OpeningProgress {
    struct Picture {
        /// Counts up with each one shown, so the same picture coming round again is a new one.
        let number: Int
        let image: CGImage
    }

    /// Goes up twice a second; the screen answers with `update`, which it has the session for.
    private(set) var ticks = 0
    private(set) var part = 0.04
    private(set) var fact: String?
    /// Nil while the title's own artwork is shown.
    private(set) var picture: Picture?
    @ObservationIgnored private var facts: [String] = []
    @ObservationIgnored private var waited = 0.0
    @ObservationIgnored private var source = ""
    @ObservationIgnored private var sourceSince = 0.0
    @ObservationIgnored private var images: [CGImage] = []
    @ObservationIgnored private var hasAllImages = false
    @ObservationIgnored private var pictureShownFor = 0.0
    @ObservationIgnored private var foundDetail = false
    @ObservationIgnored private var lastUsed = Date.now
    @ObservationIgnored private var turn = 0

    static let step = 0.5

    @ObservationIgnored private static var latest: (id: String, progress: OpeningProgress)?

    /// Looking for a source and opening it are two screens on Apple TV and one wait: the second goes on where the first was.
    static func ongoing(for item: MediaItem) -> OpeningProgress {
        if let latest, latest.id == item.id, latest.progress.lastUsed.timeIntervalSinceNow > -1 { return latest.progress }
        let progress = OpeningProgress()
        latest = (item.id, progress)
        return progress
    }

    func run(for item: MediaItem, in model: AppModel) async {
        turn += 1
        let mine = turn
        let finding = foundDetail ? nil : Task { await find(item, in: model) }
        defer { finding?.cancel() }
        while !Task.isCancelled, mine == turn {
            do { try await Task.sleep(for: .seconds(Self.step)) } catch { return }
            guard mine == turn else { return }
            lastUsed = .now
            ticks += 1
            pictureShownFor += Self.step
            if pictureShownFor >= OpeningWait.eachPicture { showNext() }
        }
    }

    private func find(_ item: MediaItem, in model: AppModel) async {
        // Only a wait long enough to see any of it is worth a request.
        do { try await Task.sleep(for: .seconds(1)) } catch { return }
        guard let detail = try? await model.titleDetail(for: item), !Task.isCancelled else { return }
        facts = OpeningWait.facts(detail)
        // One at a time: the film needs the connection more.
        for path in OpeningWait.pictures(detail, artwork: item.backdropPath) {
            guard let url = TMDBImage.url(path, size: .backdropLarge) else { continue }
            let image = await ImagePipeline.shared.image(url, maxPixel: 1280)
            guard !Task.isCancelled else { return }
            if let image { images.append(image) }
        }
        hasAllImages = true
        foundDetail = true
    }

    private func showNext() {
        let shown = picture?.number ?? 0
        // Round again only when there is more than one, and not before they have all come.
        guard shown < images.count || (hasAllImages && images.count > 1) else { return }
        picture = Picture(number: shown + 1, image: images[shown % images.count])
        pictureShownFor = 0
    }

    /// `loaded` is what has really arrived of `source`, of 1. While the viewer is asked something, the time is theirs.
    func update(loaded: Double, source now: String, ticked: Bool, asking: Bool) {
        if ticked, !asking { waited += Self.step }
        // The search before the first source and the source it finds are one wait. Another source starts it again. It never
        // goes back otherwise: the other player starting from nothing took it from full to a third.
        let another = !source.isEmpty && now != source
        if another { sourceSince = waited }
        source = now
        part = max(another ? 0 : part, OpeningWait.lit(loaded: loaded, after: waited - sourceSince))
        let next = OpeningWait.fact(after: waited, count: facts.count).map { facts[$0] }
        if next != fact { withAnimation(.easeInOut(duration: 0.6)) { fact = next } }
    }
}

/// The title's logo, faint, lighting up from one end to the other as the film loads: the only progress there is on the screen.
struct OpeningLogo: View {
    let logoPath: String?
    let title: String
    let maxHeight: CGFloat
    var alignment: Alignment = .leading
    /// How much is lit, of 1. Nil for a viewer who has the progress turned off: all of it.
    let part: Double?

    /// How much of the width the light takes to fade out. A hard edge read as a cursor going through the letters.
    private static let edge = 0.16

    var body: some View {
        logo
            .grayscale(part == nil ? 0 : 1)
            .opacity(part == nil ? 1 : 0.32)
            .overlay {
                if let part {
                    logo.mask {
                        GeometryReader { proxy in
                            let edge = proxy.size.width * Self.edge
                            HStack(spacing: 0) {
                                Rectangle()
                                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: edge)
                            }
                            .frame(width: proxy.size.width + edge)
                            .offset(x: (proxy.size.width + edge) * (part - 1))
                        }
                        // Room for the logo's shadow.
                        .padding(-16)
                        .environment(\.layoutDirection, .leftToRight)
                        // As long as the wait for the next step, and even, so the steps join into one movement.
                        .animation(part >= 1 ? .easeOut(duration: 0.25) : .linear(duration: OpeningProgress.step), value: part)
                    }
                }
            }
            // Drawn as one picture: a shadow on anything around it otherwise shows both copies at full strength.
            .compositingGroup()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(part == nil ? title : "Loading \(title)")
            .accessibilityValue(part.map { "\(Int($0 * 100)) percent" } ?? "")
            .accessibilityAddTraits(.isHeader)
    }

    private var logo: some View { LogoOrTitle(logoPath: logoPath, title: title, maxHeight: maxHeight, alignment: alignment, hugsTitle: true) }
}
