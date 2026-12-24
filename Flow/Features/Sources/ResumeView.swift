import SwiftUI
import FlowKit

/// Captures the card that was pressed, even if the library syncs while providers are answering.
struct ResumeRequest: Identifiable, Equatable {
    /// `resume` takes the best source when the last one is gone; `lastSource` shows the list then.
    enum Action { case options, resume, lastSource, beginning, sources }

    let item: MediaItem
    let entry: ContinueWatchingBuilder.Entry
    let action: Action
    /// The library the title was opened from, for Play From This Library Only.
    var library: String?
    var id: String { entry.id }

    /// Nothing to choose first.
    var startsAtOnce: Bool { action != .options && action != .sources }
}

/// Resolve the episode once, then let the source picker perform a single search. On a direct
/// start its rows stay hidden unless no source is playable.
struct ResumeView: View {
    let request: ResumeRequest
    /// Out of sight, looking for a source while `PlayerOpening` has the screen. The list still needs a place of its own.
    var isUnderOpening = false
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var playback: PlaybackRequest?
    @State private var selection: ResumeRequest.Action?
    @FocusState private var focus: Choice?

    private enum Choice: Hashable { case play, beginning, sources }

    private var item: MediaItem { request.item }
    private var action: ResumeRequest.Action { selection ?? request.action }

    private var offer: ResumeOffer {
        ResumeOffer(progress: request.entry.progress, runtimeMinutes: playback?.episode?.runtimeMinutes ?? item.runtimeMinutes)
    }

    var body: some View {
        ZStack {
            if action == .options {
                screen.darkScope()
            } else if let playback {
                SourcePickerView(request: playback, continuation: ResumeRequest(item: item, entry: request.entry, action: action), isUnderOpening: isUnderOpening)
            } else if isUnderOpening {
                // The opening shows the wait.
                Color.clear
            } else {
                ResumeLoading(request: request)
            }
        }
        .task(id: request.id) {
            guard playback == nil else { return }
            let found = await model.playbackRequest(for: item, episode: nil, library: request.library, continuing: request.entry.episode)
            guard !Task.isCancelled else { return }
            guard let found else {
                model.showToast("No episodes available yet.")
                // Under the opening there is no sheet to dismiss.
                if isUnderOpening { model.resumeRequest = nil } else { dismiss() }
                return
            }
            playback = found
        }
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
            choice(.sources, title: "Other Sources", symbol: "rectangle.stack") { selection = .sources }
                .accessibilityIdentifier("resume-sources")
        }
        .frame(maxWidth: Platform.isTV ? nil : 420)
        .openingFocus($focus, .play)
    }

    private func start(_ action: ResumeRequest.Action) {
        guard !model.playSaved(item, request.entry.episode, start: action == .resume ? .resume : .beginning, progress: request.entry.progress) else { return }
        selection = action
    }

    private func choice(_ choice: Choice, title: String, symbol: String, solid: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).lineLimit(1)
        }
        .buttonStyle(HeroButtonStyle(kind: solid ? .pill : .labelled, fill: !Platform.isTV))
        .fixedSize(horizontal: Platform.isTV, vertical: false)
        .focused($focus, equals: choice)
    }
}

struct ResumeLoading: View {
    let request: ResumeRequest
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @State private var wait: OpeningProgress

    init(request: ResumeRequest) {
        self.request = request
        _wait = State(initialValue: .ongoing(for: request.item))
    }

    var body: some View {
        ZStack {
            TitleStage(item: request.item, logoPath: request.item.logoPath,
                       line: TitleStage<AnyView>.line(request.entry.episode, title: nil),
                       offer: ResumeOffer(progress: request.entry.progress, runtimeMinutes: request.item.runtimeMinutes), opening: wait) {
                Text(wait.fact ?? "Finding a Source…")
                    .contentTransition(.opacity)
                    .font(Theme.Typeface.control)
                    .foregroundStyle(.white.opacity(0.85))
                    // As tall as what the player puts here next, so the title above doesn't move.
                    .frame(minHeight: Platform.isTV ? 52 * Theme.scale : nil, alignment: .leading)
            }
            #if !os(tvOS)
            CircleButton(systemImage: "xmark", label: "Close") { dismiss() }
                .keyboardShortcut(.cancelAction)
                .padding(Theme.Space.m)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            #endif
        }
        .darkScope()
        .task { await wait.run(for: request.item, in: model) }
        .onChange(of: wait.ticks) { wait.update(loaded: 0.1, source: "", ticked: true, asking: false) }
        .accessibilityIdentifier("resume-loading")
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
    /// Loading: the title's pictures follow each other and its logo lights up.
    var opening: OpeningProgress?
    @ViewBuilder let actions: Actions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppModel.self) private var model
    /// The logo looked up for a title that came without one, as a Continue Watching item does; empty when it has none.
    @State private var foundLogo: String?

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
                .comesNearer(opening != nil)
                .ignoresSafeArea()
                .accessibilityHidden(true)
            if let opening {
                OpeningPictures(shown: opening.picture, reduceMotion: reduceMotion).ignoresSafeArea().accessibilityHidden(true)
            }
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
            logo(maxHeight: Platform.isTV ? 170 : 96, alignment: Platform.isPhone ? .center : .leading)
                .frame(maxWidth: Platform.isTV ? 760 : 340, alignment: Platform.isPhone ? .center : .leading)
                .accessibilityAddTraits(.isHeader)
                // Held back while the logo is looked up, so the name in plain type doesn't flash before it.
                .opacity(logoPath ?? foundLogo == nil ? 0 : 1)
                .task(id: item.id) { await findLogo() }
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

    @ViewBuilder private func logo(maxHeight: CGFloat, alignment: Alignment) -> some View {
        if let opening {
            OpeningLogo(logoPath: logoPath ?? foundLogo, title: item.title, maxHeight: maxHeight, alignment: alignment,
                        part: model.settings.playback.showLoadingProgress ? opening.part : nil)
        } else {
            LogoOrTitle(logoPath: logoPath ?? foundLogo, title: item.title, maxHeight: maxHeight, alignment: alignment)
        }
    }

    private func findLogo() async {
        guard logoPath == nil, foundLogo == nil else { return }
        guard let catalog = model.catalog else { foundLogo = ""; return }
        // A slow answer must not leave the screen without a name.
        let fallback = Task {
            try? await Task.sleep(for: .milliseconds(600))
            if !Task.isCancelled, foundLogo == nil { foundLogo = "" }
        }
        let found = await catalog.logo(for: item)
        fallback.cancel()
        if !Task.isCancelled { foundLogo = found ?? "" }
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
