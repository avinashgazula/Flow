import SwiftUI
import FlowKit

/// A Continue Watching item waiting for the viewer's word on where to start.
struct ResumeRequest: Identifiable, Equatable {
    let item: MediaItem
    let entry: ContinueWatchingBuilder.Entry
    var id: String { entry.id }
}

/// What a Continue Watching item opens (with Skip Details on Continue Watching on), in place of the source list: the
/// title's artwork and logo, the episode, how far in the viewer is, and Resume, Start from the Beginning and Other
/// Sources. Resume and Start from the Beginning play at once from the source the title was last played from, or the
/// best one found, so the list only appears when it's asked for or nothing can be played. The player then doesn't
/// ask "resume or start over?" again.
///
/// Full screen on Apple TV, where Back returns to Home; a sheet elsewhere, the same as the source list.
struct ResumeView: View {
    let request: ResumeRequest
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// The film, or the show's episode to resume, once looked up.
    @State private var playback: PlaybackRequest?
    /// Every provider's sources, ranked; nil while they are still being gathered.
    @State private var ranked: [StreamSource]?
    /// The button pressed while the sources are still coming in; it shows progress and plays once they are here.
    @State private var pending: AppModel.StartChoice?
    @State private var showsPicker = false
    @FocusState private var focus: Choice?

    private enum Choice: Hashable { case play, beginning, sources }

    private var item: MediaItem { request.item }

    private var offer: ResumeOffer {
        ResumeOffer(progress: request.entry.progress, runtimeMinutes: playback?.episode?.runtimeMinutes ?? item.runtimeMinutes)
    }

    var body: some View {
        Group {
            if showsPicker, let playback {
                SourcePickerView(request: playback)
                    #if os(tvOS)
                    // Back from the list returns here rather than leaving for Home.
                    .onExitCommand { showsPicker = false }
                    #endif
            } else {
                screen.darkScope()
            }
        }
        .task(id: request.id) { await prepare() }
        .onChange(of: ranked) { _, _ in if let pending { start(pending) } }
    }

    // MARK: Layout

    private var screen: some View {
        ZStack {
            TitleStage(item: item, logoPath: item.logoPath, line: TitleStage<AnyView>.line(request.entry.episode, title: playback?.episode?.title),
                       offer: offer) { buttons }
            #if !os(tvOS)
            CircleButton(systemImage: "xmark", label: "Close") { dismiss() }
                .keyboardShortcut(.cancelAction)
                .padding(Theme.Space.m)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            #endif
        }
        #if os(macOS)
        .frame(minWidth: 640, minHeight: 480)
        #endif
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("resume-screen")
    }

    @ViewBuilder
    private var buttons: some View {
        let layout = Platform.isTV ? AnyLayout(HStackLayout(spacing: Theme.Space.s)) : AnyLayout(VStackLayout(spacing: Theme.Space.s))
        layout {
            if offer.canResume, let title = offer.resumeTitle {
                choice(.play, title: title, symbol: "play.fill", solid: true) { start(.resume) }
                    .accessibilityIdentifier("resume-primary")
                choice(.beginning, title: "Start from the Beginning", symbol: "arrow.counterclockwise") { start(.beginning) }
                    .accessibilityIdentifier("resume-beginning")
            } else {
                // A next episode not yet started: nothing to resume, so one Play.
                choice(.play, title: "Play", symbol: "play.fill", solid: true) { start(.beginning) }
                    .accessibilityIdentifier("resume-primary")
            }
            choice(.sources, title: "Other Sources", symbol: "rectangle.stack") { showsPicker = playback != nil }
                .accessibilityIdentifier("resume-sources")
                .disabled(playback == nil)
        }
        .frame(maxWidth: Platform.isTV ? nil : 420)
        .openingFocus($focus, .play)
    }

    private func choice(_ choice: Choice, title: String, symbol: String, solid: Bool = false, action: @escaping () -> Void) -> some View {
        let working: Bool = switch (choice, pending) {
        case (.play, .some(.resume)): true
        case (.play, .some(.beginning)): !offer.canResume
        case (.beginning, .some(.beginning)): offer.canResume
        default: false
        }
        return Button(action: action) {
            Label {
                Text(working ? "Finding a Source…" : title).lineLimit(1)
            } icon: {
                if working {
                    // Dark on the lit button, where the system's own light spinner can't be seen.
                    ProgressView().controlSize(.small).tint(solid ? Theme.Palette.bg : nil)
                } else {
                    Image(systemName: symbol)
                }
            }
        }
        .buttonStyle(HeroButtonStyle(kind: solid ? .pill : .labelled, fill: !Platform.isTV))
        // On Apple TV the buttons share a row that would otherwise squeeze Resume's longer title into smaller type.
        .fixedSize(horizontal: Platform.isTV, vertical: false)
        .focused($focus, equals: choice)
        .accessibilityValue(working ? "Finding a source" : "")
        // The choice is made: on Apple TV only it stays, where the player goes on to say that it is loading.
        .opacity(Platform.isTV && pending != nil && !working ? 0 : 1)
    }

    // MARK: Starting

    /// Looks up the episode, then gathers the sources while the viewer decides, so Resume usually plays at once.
    private func prepare() async {
        guard playback == nil else { return }
        guard let found = await model.playbackRequest(for: item, episode: nil) else {
            model.showToast("No episodes available yet.")
            dismiss()
            return
        }
        playback = found
        let sources = await model.rankedSources(for: found)
        guard !Task.isCancelled else { return }
        ranked = sources
        if let best = model.autoPickSource(for: found, in: sources) {
            PlaybackSession.prepareFocusedSource(best)
        }
    }

    /// Plays from the remembered or best source; until the sources are in, the button shows progress. With nothing
    /// playable the source list takes over, with its own reasons and Search Again.
    private func start(_ choice: AppModel.StartChoice) {
        // Pressed already, and still looking.
        guard pending == nil || ranked != nil else { return }
        pending = choice
        guard let playback, let ranked else { return }
        pending = nil
        guard let source = model.autoPickSource(for: playback, in: ranked) else {
            showsPicker = true
            return
        }
        let fallbacks = ranked.filter { $0.isPlayable && $0.id != source.id }
        model.startPlayback(source, request: playback, alternatives: fallbacks, start: choice)
    }
}

/// A title about to play: its picture across the screen and, low on the leading side, its logo, the episode, how far in
/// the viewer is, and what can be done about it. The resume screen and, on Apple TV, the player's own loading share it, so going
/// from one to the other changes nothing but the line at the foot.
struct TitleStage<Actions: View>: View {
    let item: MediaItem
    let logoPath: String?
    let line: String?
    let offer: ResumeOffer?
    /// Kept clear of the edges by hand where the surroundings have given up the safe area, as the player has.
    var safeArea = EdgeInsets()
    @ViewBuilder let actions: Actions

    /// "S2 E5 · Ozymandias", the title filled in once the episode has been looked up.
    static func line(_ episode: EpisodeRef?, title: String?) -> String? {
        guard let episode else { return nil }
        let code = "S\(episode.season) E\(episode.episode)"
        guard let title, !title.isEmpty else { return code }
        return "\(code) · \(title)"
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color.black.ignoresSafeArea()
            RemoteImage(url: item.backdropURL, maxPixel: Platform.isTV ? 1920 : 1280, fallbackURL: item.smallBackdropURL)
                .ignoresSafeArea()
                .accessibilityHidden(true)
            // Dark where the words sit, the picture left clear above and to the side.
            LinearGradient(colors: [.black.opacity(0.92), .black.opacity(0.55), .clear], startPoint: .bottom, endPoint: .top)
                .ignoresSafeArea()
            if Platform.isTV {
                LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: .leading, endPoint: .center)
                    .ignoresSafeArea()
            }
            details
                .padding(.horizontal, Theme.Space.gutter)
                .padding(.bottom, Platform.isTV ? 90 : Theme.Space.xl)
                .padding(safeArea)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: Platform.isPhone ? .bottom : .bottomLeading)
        }
    }

    private var details: some View {
        VStack(alignment: Platform.isPhone ? .center : .leading, spacing: Theme.Space.s) {
            LogoOrTitle(logoPath: logoPath, title: item.title, maxHeight: Platform.isTV ? 170 : 96,
                        alignment: Platform.isPhone ? .center : .leading)
                .frame(maxWidth: Platform.isTV ? 760 : 340, alignment: Platform.isPhone ? .center : .leading)
                .accessibilityAddTraits(.isHeader)
            if let line {
                Text(line)
                    .font(Theme.Typeface.titleFace(Platform.isPhone ? 17 : 20, .headline, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.top, Theme.Space.xs)
            }
            if let offer, offer.canResume || offer.timeLeft != nil { progress(offer) }
            actions.padding(.top, Theme.Space.m)
        }
        .frame(maxWidth: Platform.isTV ? .infinity : 520, alignment: Platform.isPhone ? .center : .leading)
    }

    private func progress(_ offer: ResumeOffer) -> some View {
        HStack(spacing: Theme.Space.s) {
            if offer.canResume {
                ProgressCapsule(value: offer.fraction, height: 4 * Theme.scale)
                    .frame(width: 220 * Theme.scale)
            }
            if let left = offer.timeLeft {
                Text(left)
                    .font(Theme.Typeface.facts)
                    .foregroundStyle(.white.opacity(0.85))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(offer.spokenTimeLeft ?? "")
    }
}
