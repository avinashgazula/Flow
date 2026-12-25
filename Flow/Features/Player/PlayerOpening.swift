#if !os(tvOS)
import SwiftUI
import FlowKit

/// Where the picture that was tapped is on the screen, for the player to grow out of.
@MainActor
final class CardPlace {
    var frame = CGRect.zero
}

/// The one screen between pressing play and the film: from the search for a source to the first picture. The card that was
/// tapped grows to the width of the screen and fills it as an iPhone turns; the title's other pictures follow it, one after the
/// other, while its logo lights up as the film loads; then the film is there.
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
    private var slow: Bool { session?.isSlowToStart == true }
    @State private var wait: OpeningProgress
    #if !os(iOS)
    @State private var card: CGRect?
    #endif
    @State private var logo: String?
    @State private var safeArea = EdgeInsets()

    init(item: MediaItem, episode: EpisodeRef?, progress: PlaybackProgress?, session: PlaybackSession?, close: @escaping () -> Void) {
        self.item = item
        self.episode = episode
        self.progress = progress
        self.session = session
        self.close = close
        _wait = State(initialValue: .ongoing(for: item))
    }

    private var turns: Bool { Platform.isPhone && model.settings.playback.autoRotate }

    private var loaded: Double {
        guard let session else { return 0.1 }
        if case .connecting(let part) = session.phase { return min(0.99, 0.1 + 0.9 * max(0, part)) }
        return 1
    }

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
                OpeningPictures(shown: wait.picture, reduceMotion: reduceMotion).opacity(grown ? 1 : 0).accessibilityHidden(true)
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
        .task { await wait.run(for: item, in: model) }
        .animation(Theme.Motion.enter, value: slow)
        .onChange(of: loaded, initial: true) { note(ticked: false) }
        .onChange(of: wait.ticks) { note(ticked: true) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(session == nil ? "resume-loading" : "player-loading")
    }

    private func note(ticked: Bool) {
        wait.update(loaded: loaded, source: session?.source.id ?? "", ticked: ticked, asking: session?.resumePrompt != nil)
    }

    private func open() async {
        #if !os(iOS)
        card = reduceMotion ? nil : model.openingCard
        #endif
        model.openingCard = nil
        logo = item.logoPath ?? session?.logoPath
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
        guard logo == nil else { return }
        guard let catalog = model.catalog else { logo = ""; return }
        // A slow answer must not leave the screen without a name.
        let late = Task {
            try await Task.sleep(for: .milliseconds(600))
            withAnimation(Theme.Motion.enter) { logo = "" }
        }
        let found = await catalog.logo(for: item)
        late.cancel()
        if !Task.isCancelled { withAnimation(Theme.Motion.enter) { logo = found ?? "" } }
    }

    // MARK: The picture

    #if !os(iOS)
    private func picture(_ size: CGSize) -> some View {
        ZStack {
            // The card's own copy is in memory, so it is there on the first frame. The large one is there from the start too:
            // put in later, it had its full size at once and was seen beside the one still growing.
            Group {
                RemoteImage(url: item.smallBackdropURL ?? item.tmdbPosterURL, maxPixel: 700)
                RemoteImage(url: TMDBImage.url(item.backdropPath, size: .original), maxPixel: 1600, fillsWhileLoading: false).opacity(grown ? 1 : 0)
            }
            .comesNearer(true)
            OpeningPictures(shown: wait.picture, reduceMotion: reduceMotion).opacity(grown ? 1 : 0)
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .accessibilityHidden(true)
    }
    #endif

    // MARK: What is on it

    /// Where the player's own Close comes up. It used to be 40 points away, so the button moved from under a finger as the film
    /// began, and the press went to the picture.
    private var closeInset: EdgeInsets {
        #if os(iOS)
        // The player's margins, and the glass around its buttons.
        EdgeInsets(top: safeArea.top + 10, leading: safeArea.leading + (Platform.isPhone ? 20 : 32), bottom: 0, trailing: 0)
        #else
        EdgeInsets(top: 12, leading: 12, bottom: 0, trailing: 0)
        #endif
    }

    /// The player's own button, so that it stays as it is when the film begins.
    @ViewBuilder
    private var closeButton: some View {
        #if os(macOS)
        MacControlBar { MacBarButton(systemImage: "xmark", label: "Close Player", action: close) }
            // While a source is looked for there is no player yet to answer Esc.
            .background { Button("", action: close).keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true) }
        #else
        CircleButton(systemImage: "xmark", label: "Close Player", action: close).frame(width: 44, height: 44)
        #endif
    }

    /// How much larger the words are than on a phone: a desk or a table is further off, and a logo of 330 points is lost in a window
    /// of 1,600.
    private func room(_ size: CGSize) -> CGFloat { Platform.isPhone ? 1 : min(1.9, max(1, size.width / 900)) }

    private func chrome(_ size: CGSize) -> some View {
        let edge = max(20, size.width * 0.06)
        return ZStack {
            LinearGradient(stops: [.init(color: .black.opacity(0.35), location: 0), .init(color: .clear, location: 0.25), .init(color: .clear, location: 0.5),
                                   .init(color: .black.opacity(0.82), location: 1)], startPoint: .top, endPoint: .bottom)
            // Behind the logo, which a bright picture would swallow while it is faint.
            LinearGradient(colors: [.black.opacity(0.5), .clear], startPoint: .leading, endPoint: UnitPoint(x: 0.55, y: 0.5))
            VStack(alignment: .leading, spacing: 0) {
                Spacer(minLength: 0)
                foot(size)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .padding(.horizontal, edge)
            .padding(.bottom, 28 * room(size))
            closeButton
                .padding(.leading, closeInset.leading)
                .padding(.top, closeInset.top)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .foregroundStyle(.white)
        .darkScope()
    }

    @ViewBuilder
    private func foot(_ size: CGSize) -> some View {
        let room = room(size)
        let words = room > 1.25 ? Theme.Typeface.rowTitle : Theme.Typeface.body
        VStack(alignment: .leading, spacing: Theme.Space.s * room) {
            if let logo {
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    OpeningLogo(logoPath: logo, title: item.title, maxHeight: 92 * room, part: model.settings.playback.showLoadingProgress ? wait.part : nil)
                        .frame(maxWidth: 330 * room, alignment: .leading)
                    if let line = TitleStage<AnyView>.line(episode, title: session?.request.episode?.title) { Text(line).font(words) }
                }
            }
            // Everything else goes under the film's name, which used to give way to it.
            if let session, let position = session.resumePrompt {
                HStack(spacing: Theme.Space.s) {
                    Button { session.answerResume(true) } label: { Label("Resume from \(TimeFormat.clock(position))", systemImage: "play.fill").lineLimit(1) }
                        .buttonStyle(PlayerActionStyle(prominent: true))
                    Button { session.answerResume(false) } label: { Label("Start from the Beginning", systemImage: "arrow.counterclockwise").lineLimit(1) }
                        .buttonStyle(PlayerActionStyle())
                }
                .padding(.top, Theme.Space.xs)
            } else if slow {
                Text("This is taking longer than usual.").font(words)
                if let session, session.canTryAnotherSource {
                    Button("Try Another Source") { session.tryNextSource() }.buttonStyle(PlayerActionStyle())
                }
            } else if let fact = wait.fact ?? place.map({ "Picking up at \(TimeFormat.clock($0))" }) {
                Text(fact)
                    .font(words)
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(2)
                    .frame(maxWidth: 480 * room, alignment: .leading)
                    .id(fact)
                    .transition(.opacity)
            }
        }
        .shadow(color: .black.opacity(0.4), radius: 6)
        .transition(.opacity)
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
