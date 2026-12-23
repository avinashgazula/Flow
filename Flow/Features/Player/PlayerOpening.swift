#if !os(tvOS)
import SwiftUI
import FlowKit

/// Where the picture that was tapped is on the screen, for the player to grow out of.
@MainActor
final class CardPlace {
    var frame = CGRect.zero
}

/// The one screen between pressing play and the film: from the search for a source to the first picture. The card that was
/// tapped grows to the width of the screen and fills it as an iPhone turns; what the viewer left on comes up over it, out of focus, and
/// sharpens as the film loads; then the film is there, on the same picture. Something not started has its artwork and logo.
struct PlayerOpening: View {
    let item: MediaItem
    let episode: EpisodeRef?
    let progress: PlaybackProgress?
    /// Nil while a source is looked for.
    let session: PlaybackSession?
    let close: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Filling the screen, rather than in the card's place.
    @State private var grown = false
    @State private var frame: CGImage?
    @State private var showsFrame = false
    private var slow: Bool { session?.isSlowToStart == true }
    /// How far the line along the edge has come with this source. It never goes back: the other player starting from nothing
    /// took it from full to a third, as if what had loaded were lost.
    @State private var reached: (source: String, part: Double) = ("", 0)
    #if !os(iOS)
    @State private var card: CGRect?
    #endif
    @State private var logo: String?
    @State private var safeArea = EdgeInsets()

    private var turns: Bool { Platform.isPhone && model.settings.playback.autoRotate }

    private var loaded: Double {
        guard let session else { return 0.1 }
        if case .connecting(let part) = session.phase { return 0.1 + 0.9 * min(1, max(0, part)) }
        return 1
    }

    /// Never sharp: the copy kept is small, and the film takes over from it.
    private var blur: CGFloat { showsFrame ? 4 + 14 * (1 - loaded) : 0 }

    private var place: Double? { ResumeOffer(progress: progress, runtimeMinutes: item.runtimeMinutes).position }

    var body: some View {
        GeometryReader { proxy in
            let screen = proxy.size
            #if os(iOS)
            ZStack {
                OpeningPicture(small: item.smallBackdropURL ?? item.tmdbPosterURL, large: TMDBImage.url(item.backdropPath, size: Platform.isPhone ? .backdropLarge : .original),
                               card: model.openingCard, turns: turns, reduceMotion: reduceMotion) {
                    withAnimation(.easeOut(duration: 0.25)) { grown = true }
                }
                lastFrame(screen).clipped()
                if grown { chrome(screen).transition(.opacity) }
            }
            .frame(width: screen.width, height: screen.height)
            #else
            let from = grown ? nil : card
            let size = from?.size ?? screen
            ZStack {
                Color.black.opacity(grown ? 1 : 0)
                picture(size)
                    .overlay { if grown { chrome(screen).transition(.opacity) } }
                    .frame(width: size.width, height: size.height)
                    .clipShape(RoundedRectangle(cornerRadius: from == nil ? 0 : Theme.Radius.artwork, style: .continuous))
                    .position(from.map { CGPoint(x: $0.midX, y: $0.midY) } ?? CGPoint(x: screen.width / 2, y: screen.height / 2))
            }
            #endif
        }
        .ignoresSafeArea()
        .background {
            Color.clear.onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { safeArea = $0 }
        }
        .statusBarHiddenOnPhone()
        .contentShape(Rectangle())
        .task { await open() }
        .animation(Theme.Motion.enter, value: slow)
        .onChange(of: loaded, initial: true) { _, now in
            let source = session?.source.id ?? ""
            // The search before it and the source it finds are one wait.
            let same = reached.source == source || reached.source.isEmpty
            reached = (source, same ? max(reached.part, now) : now)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(session == nil ? "resume-loading" : "player-loading")
    }

    private func open() async {
        #if !os(iOS)
        card = reduceMotion ? nil : model.openingCard
        #endif
        model.openingCard = nil
        logo = item.logoPath ?? session?.logoPath
        let id = PlaybackRequest(item: item, episode: episode.map { Episode(showTMDB: item.ids.tmdb ?? 0, season: $0.season, number: $0.episode, title: "") }).id
        async let left = place == nil ? nil : LastFrames.image(for: id)
        #if os(iOS)
        // The picture says when it has arrived; what goes over it comes after.
        while !grown { do { try await Task.sleep(for: .milliseconds(20)) } catch { return } }
        #else
        if card == nil {
            withAnimation(.easeOut(duration: 0.2)) { grown = true }
        } else {
            // One frame in the card's place first, or there is nothing to grow from.
            try? await Task.sleep(for: .milliseconds(16))
            // Critically damped: nothing this size should bounce.
            withAnimation(.spring(duration: 0.4, bounce: 0)) { grown = true }
        }
        #endif
        if let found = await left, !Task.isCancelled {
            frame = found
            withAnimation(.easeInOut(duration: 0.6)) { showsFrame = true }
        }
        if logo == nil, let catalog = model.catalog {
            let found = await catalog.logo(for: item)
            withAnimation(Theme.Motion.enter) { logo = found ?? "" }
        }
    }

    // MARK: The picture

    #if !os(iOS)
    private func picture(_ size: CGSize) -> some View {
        ZStack {
            // The card's own copy is in memory, so it is there on the first frame. The large one is there from the start too:
            // put in later, it had its full size at once and was seen beside the one still growing.
            RemoteImage(url: item.smallBackdropURL ?? item.tmdbPosterURL, maxPixel: 700)
            RemoteImage(url: TMDBImage.url(item.backdropPath, size: .original), maxPixel: 1600, fillsWhileLoading: false).opacity(grown ? 1 : 0)
            lastFrame(size)
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .accessibilityHidden(true)
    }
    #endif

    @ViewBuilder private func lastFrame(_ size: CGSize) -> some View {
        if let frame {
            Image(decorative: frame, scale: 1)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: size.width, height: size.height)
                // Past the edges, where a blur would show the picture under it.
                .scaleEffect(1.08)
                .blur(radius: blur)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.5), value: blur)
                .opacity(showsFrame ? 1 : 0)
        }
    }

    // MARK: What is on it

    /// Where the player's own Close comes up. It used to be 40 points away, so the button moved from under a finger as the film
    /// began, and the press went to the picture.
    private var closeInset: EdgeInsets {
        #if os(iOS)
        // The player's margins, and the glass around its buttons.
        EdgeInsets(top: safeArea.top + 10, leading: safeArea.leading + (Platform.isPhone ? 20 : 32), bottom: 0, trailing: 0)
        #else
        EdgeInsets(top: 16, leading: 16, bottom: 0, trailing: 0)
        #endif
    }

    private func chrome(_ size: CGSize) -> some View {
        let edge = max(20, size.width * 0.06)
        return ZStack {
            LinearGradient(stops: [.init(color: .black.opacity(0.35), location: 0), .init(color: .clear, location: 0.25), .init(color: .clear, location: 0.5),
                                   .init(color: .black.opacity(0.75), location: 1)], startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 0) {
                Spacer(minLength: 0)
                foot
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .padding(.horizontal, edge)
            .padding(.bottom, 28)
            CircleButton(systemImage: "xmark", label: "Close Player", action: close)
                .frame(width: 44, height: 44)
                .padding(.leading, closeInset.leading)
                .padding(.top, closeInset.top)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            if model.settings.playback.showLoadingProgress { bar }
        }
        .foregroundStyle(.white)
        .darkScope()
    }

    @ViewBuilder
    private var foot: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            if let session, let position = session.resumePrompt {
                HStack(spacing: Theme.Space.s) {
                    Button { session.answerResume(true) } label: { Label("Resume from \(TimeFormat.clock(position))", systemImage: "play.fill").lineLimit(1) }
                        .buttonStyle(PlayerActionStyle(prominent: true))
                    Button { session.answerResume(false) } label: { Label("Start from the Beginning", systemImage: "arrow.counterclockwise").lineLimit(1) }
                        .buttonStyle(PlayerActionStyle())
                }
            } else {
                if showsFrame, let place {
                    Text("Picking up at \(TimeFormat.clock(place))").font(Theme.Typeface.headline)
                } else if let logo {
                    VStack(alignment: .leading, spacing: Theme.Space.xs) {
                        LogoOrTitle(logoPath: logo, title: item.title, maxHeight: 84, alignment: .leading).frame(maxWidth: 300, alignment: .leading)
                        if let line = TitleStage<AnyView>.line(episode, title: session?.request.episode?.title) { Text(line).font(Theme.Typeface.body) }
                    }
                }
                // Under the film's name, which used to give way to it.
                if slow {
                    Text("This is taking longer than usual.").font(Theme.Typeface.body)
                    if let session, session.canTryAnotherSource {
                        Button("Try Another Source") { session.tryNextSource() }.buttonStyle(PlayerActionStyle())
                    }
                }
            }
        }
        .shadow(color: .black.opacity(0.4), radius: 6)
        .transition(.opacity)
    }

    /// A line along the very edge, as wide as the screen: how far along the loading is, and nothing to read.
    private var bar: some View {
        Rectangle()
            .fill(.white.opacity(0.2))
            .overlay {
                // The theme's action colour, as the tab bar's selection and switches have.
                Rectangle().fill(Theme.Palette.spot)
                    .scaleEffect(x: reached.part, anchor: .leading)
                    .animation(.easeOut(duration: 0.6), value: reached.part)
            }
            .frame(height: 3)
            .frame(maxHeight: .infinity, alignment: .bottom)
            .accessibilityElement()
            .accessibilityLabel("Loading")
            .accessibilityValue("\(Int(reached.part * 100)) percent")
    }
}

private extension View {
    @ViewBuilder func statusBarHiddenOnPhone() -> some View {
        #if os(iOS)
        statusBarHidden().persistentSystemOverlays(.hidden)
        #else
        self
        #endif
    }
}
#endif
