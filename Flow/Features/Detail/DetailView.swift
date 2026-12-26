import SwiftUI
import FlowKit

/// The title page opens with artwork and facts. On a phone the playback row
/// follows progress so a long synopsis or a second row of ratings can't bury it.
struct DetailView: View {
    let item: MediaItem
    /// The library the title was opened from, if any.
    var libraryProviderID: String?
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var detail: MediaDetail?
    /// The title as its details describe it, there before the rest of the page: what is in the head has a place kept for it.
    @State private var head: MediaItem?
    /// Nil until they have been asked for.
    @State private var ratings: Ratings?
    @State private var error: String?
    @State private var episodesBySeason: [Int: [Episode]] = [:]
    @State private var loadingEpisodes = true
    @State private var episodesFailed = false
    @State private var selectedSeason = 1
    /// The viewer chose a season from the menu, so progress that arrives later leaves it alone.
    @State private var pickedSeason = false
    @State private var rewatching = false
    @State private var downloadRequest: PlaybackRequest?
    @State private var showFullOverview = false
    /// When the page began to open, and whether the sections under the first screen are in.
    @State private var opened = ContinuousClock.now
    @State private var showsRest = false
    /// Whether More has all of its actions yet; see `moreMenu`.
    @State private var menuIsFull = !Platform.isTV
    @State private var overviewHeights: (shown: CGFloat, full: CGFloat) = (0, 0)
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var reviews: [Review] = []
    /// The title has scrolled up under the navigation bar, so the bar shows it instead.
    @State private var titleBar = CollapsingTitle()
    /// The title has been in view since the page opened, so it can have scrolled away.
    @State private var titleSeen = false
    /// Where the navigation bar ends, so the title collapses once it has passed beneath it.
    @State private var barBottom: CGFloat = 100
    /// The page's size: its width chooses the phone's centred head or the wide page's column over the picture, and both
    /// size the picture.
    @State private var width: CGFloat = Platform.isPhone ? 0 : 1200
    @State private var viewport: CGFloat = Platform.isPhone ? 0 : 900
    /// The logo art, asked for once the details are in: an empty path is "none".
    @State private var logo: String?
    /// The logo is taking its time, so the name stands in its place.
    @State private var showsName = false
    /// Apple TV starts focus on Play, so Down from the tab bar and one press of Select play the title.
    @FocusState private var focus: DetailFocus?

    private enum DetailFocus: Hashable { case play, more }
    /// Where the page's own title is: below the bar, passing under it, or past it.
    private enum TitlePlace: Equatable, Sendable { case inView, leaving, gone }

    private var general: GeneralSettings { model.settings.general }
    private var current: MediaItem { detail?.item ?? head ?? item }
    /// A wide page sets the head over the picture's lower left, as Home's lead does; a phone centres it under the logo.
    private var wide: Bool { Platform.isTV || width >= HeroLead.wideFrom }
    private var shape: HeroLead.Shape { HeroLead.shape(width: Double(width), isTV: Platform.isTV) }

    var body: some View {
        ScrollViewReader { reader in
        ScrollView {
            PageStack {
                VStack(alignment: .center, spacing: Theme.Space.l) {
                    hero
                    #if os(tvOS)
                    tvAbout
                    #endif
                    if !wide {
                        headColumn(alignment: .center)
                            .padding(.horizontal, Theme.Space.gutter)
                    }
                }
                // Specials alone, with Specials Season off, leave nothing to list.
                if current.type == .show, let detail, detail.seasons.contains(where: { $0.number > 0 || general.showSpecialsSeason }) {
                    SeasonsSection(show: current, seasons: detail.seasons, episodesBySeason: episodesBySeason, selectedSeason: $selectedSeason, pickedSeason: $pickedSeason, libraryProviderID: libraryProviderID,
                                   isLoading: loadingEpisodes, failed: episodesFailed, download: { request in Task { await download(request) } }) { Task { await loadEpisodes(detail) } }
                        .id("detail-episodes")
                }
                if let detail {
                    if showsRest { sections(detail) }
                } else if let error {
                    ContentUnavailableView("Couldn't Load Details", systemImage: "exclamationmark.triangle", description: Text(error))
                }
            }
            .padding(.bottom, Theme.Space.xxl)
        }
        .scrollIndicators(.hidden)
        // The screenshot tour scrolls down to the episodes; nothing else sets this.
        .onChange(of: model.pageScrollTarget) { _, target in
            guard target == "detail-episodes" else { return }
            reader.scrollTo(target, anchor: .center)
            model.pageScrollTarget = nil
        }
        }
        .detailTextSize(general.detailTextSize)
        .background(AmbientBackground(url: nil))
        .onGeometryChange(for: CGSize.self) { $0.size } action: { new in
            if abs(new.width - width) > 0.5 { width = new.width }
            if abs(new.height - viewport) > 0.5 { viewport = new.height }
        }
        #if os(iOS)
        .ignoresSafeArea(edges: .top)
        .background {
            Color.clear.onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { new in
                if new > 0, abs(new - barBottom) > 0.5 { barBottom = new }
            }
        }
        #elseif os(tvOS)
        .ignoresSafeArea(edges: [.top, .horizontal])
        .defaultFocus($focus, .play)
        #endif
        .collapsingNavigationTitle(current.title, state: titleBar)
        .inlineNavigationTitle()
        .flowMinimizingToolbar()
        .task(id: item.id) { await load() }
        #if os(tvOS)
        .onChange(of: focus) { _, new in if new == .more { menuIsFull = true } }
        #endif
        .task(id: current.ids.tmdb) { await loadLogo() }
        .task(id: detail?.item.id) {
            guard let item = detail?.item else { return }
            await model.prefetchSources(for: item)
            await model.openAhead(for: item)
        }
        .task {
            // Long enough for a logo that is on its way not to be preceded by letters, and still inside the page's own opening.
            try? await Task.sleep(for: .milliseconds(350))
            withAnimation(Theme.Motion.fade) { showsName = true }
        }
        .advertisesTitle(current)
        .sheet(item: $downloadRequest) { request in
            SourcePickerView(request: request, forDownload: true).environment(model).largeSheetOnPad()
        }
    }

    // MARK: Head

    /// How far the picture runs up under the bar: the navigation bar on iPhone and iPad, the tab bar on Apple TV.
    private var topExtra: CGFloat {
        #if os(iOS)
        return barBottom
        #elseif os(tvOS)
        return 110
        #else
        return 0
        #endif
    }

    /// The title's picture, edge to edge and up under the bar, fading into the page, with the logo (or the name) and the
    /// facts over the fade: Home's lead, standing still. On a wide page the ratings, the synopsis and the actions join them
    /// in the column at the lower left, so Play is on the first screen; on a phone they follow under the picture.
    private var hero: some View {
        let pictureHeight = CGFloat(TitleHead.height(shape: shape, width: Double(width), viewport: Double(viewport + topExtra)))
        let alignment: HorizontalAlignment = wide ? .leading : .center
        return VStack(alignment: alignment, spacing: Theme.Space.s) {
            // One fixed slot from the first frame, whether the logo is still coming, arrives, or the name stands in.
            HeroLogo(path: logo, title: current.title, maxWidth: logoMaxWidth, maxHeight: logoMaxHeight,
                     nameSize: nameSize, alignment: wide ? .leading : .center, showsNameWhileLoading: showsName)
                .frame(height: logoMaxHeight, alignment: wide ? .bottomLeading : .bottom)
            factsLine(alignment: alignment)
            if wide {
                headColumn(alignment: .leading)
                    .padding(.top, Theme.Space.xs)
            }
        }
        .frame(maxWidth: wide ? (Platform.isTV ? 1100 : 640) : .infinity, alignment: wide ? .leading : .center)
        .frame(maxWidth: .infinity, alignment: wide ? .leading : .center)
        .padding(.horizontal, Theme.Space.gutter)
        .padding(.top, topExtra + Theme.Space.xl)
        // Apple TV's synopsis follows the buttons outside this stack, so the gap to it is the stack's own.
        .padding(.bottom, wide && !Platform.isTV ? Theme.Space.xl : 0)
        // At least the picture's height, and taller when the words need it (a phone on its side): the picture fills the rest.
        .frame(minHeight: pictureHeight, alignment: .bottom)
        .background(alignment: .top) {
            ZStack {
                Group {
                    #if os(iOS)
                    OpeningArtwork(poster: item.posterURL ?? item.tmdbPosterURL, posterFallback: item.tmdbPosterURL, picture: pictureURL,
                                   maxPixel: Platform.isPhone ? 1280 : 2400)
                        .accessibilityHidden(true)
                    #else
                    RemoteImage(url: TMDBImage.url(current.backdropPath, size: .original) ?? current.tmdbPosterURL,
                                maxPixel: Platform.isTV ? 1920 : 2400, fallbackTitle: nil, arrival: .easeInOut(duration: 0.35))
                        .accessibilityHidden(true)
                        #if os(tvOS)
                        // The whole picture, uncropped: it fills the screen and fades out behind the synopsis and ratings under the
                        // head, as on the website. Cropped to the head alone, it cut through faces.
                        .aspectRatio(16 / 9, contentMode: .fill)
                        #endif
                    #endif
                }
                .modifier(HeroMelt(wide: wide, column: !Platform.isTV))
                // Apple TV keeps only the logo, the facts and the buttons on the picture, so it needs no deeper fade than Home's.
                HeroFade(wide: wide, column: !Platform.isTV)
                HeroScrim(topInset: topExtra)
            }
            .clipped()
        }
        #if os(iOS)
        // With a margin each way, so the bar changing as the title collapses can't flip it straight back.
        .onGeometryChange(for: TitlePlace.self) { [barBottom] proxy in
            guard proxy.size.height > 0 else { return .leaving }
            let bottom = proxy.frame(in: .global).maxY
            if bottom < barBottom + 40 { return .gone }
            return bottom > barBottom + 56 ? .inView : .leaving
        } action: { place in
            switch place {
            case .inView:
                titleSeen = true
                if titleBar.collapsed { withAnimation(Theme.Motion.state) { titleBar.collapsed = false } }
            case .gone:
                // As the page opens its picture has no height yet, which reads as scrolled away: the bar's title flashed
                // over the picture. A title can only leave once it has been there.
                if titleSeen, !titleBar.collapsed { withAnimation(Theme.Motion.state) { titleBar.collapsed = true } }
            case .leaving:
                break
            }
        }
        #endif
    }

    #if os(iOS)
    /// The wide picture. One the card already had stays, whatever the details say, or it would change twice.
    private var pictureURL: URL? {
        TMDBImage.url(item.backdropPath ?? current.backdropPath, size: Platform.isPhone ? .backdropLarge : .original)
    }
    #endif

    private var logoMaxHeight: CGFloat {
        switch shape {
        case .phone: return 104
        case .wide: return min(120, max(64, viewport * 0.14))
        case .tv: return 170
        }
    }

    private var logoMaxWidth: CGFloat {
        switch shape {
        case .phone: return 300
        case .wide: return 460
        case .tv: return 700
        }
    }

    /// The name in bold system type for a title with no logo, as Home's lead sets it.
    private var nameSize: CGFloat {
        switch shape {
        case .phone: return 44
        case .wide: return Platform.isMac ? 52 : 56
        case .tv: return 80
        }
    }

    /// "2024 · Science Fiction, Adventure · 2h47 · PG-13", centred under the logo (from the leading edge on a wide page).
    private func factsLine(alignment: HorizontalAlignment) -> some View {
        let certification = current.certification.flatMap { $0.isEmpty ? nil : $0 }
        let parts = TitleHead.facts(year: current.year, genres: current.genres.map(\.name),
                                    runtimeMinutes: current.type == .movie ? current.runtimeMinutes : nil,
                                    seasons: current.type == .show ? detail?.numberOfSeasons : nil) + [certification].compactMap { $0 }
        return Text(parts.isEmpty ? " " : HeroLead.line(parts))
            .lineLimit(2)
            .multilineTextAlignment(alignment == .leading ? .leading : .center)
            .font(Theme.Typeface.facts)
            .foregroundStyle(Theme.Palette.fg)
    }

    private func headColumn(alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: Theme.Space.m) {
            #if os(tvOS)
            actions(alignment: alignment)
            #else
            if Platform.isPhone { actions(alignment: alignment) }
            ratingsRow(centered: alignment == .center)
            overviewBlock(alignment: alignment)
            if !Platform.isPhone { actions(alignment: alignment) }
            #endif
        }
        .frame(maxWidth: wide ? .infinity : 560 * Theme.scale, alignment: wide ? .leading : .center)
    }

    #if os(tvOS)
    /// Under the buttons: the synopsis, then one line across the page with every score and, at its far end, who made it. In a
    /// block of two rows beside the synopsis, the scores were the busiest thing on the screen where you decide what to watch.
    private var tvAbout: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            overviewBlock(alignment: .leading)
            HStack(spacing: Theme.Space.xl) {
                ratingsRow(centered: false)
                Spacer(minLength: 0)
                creditLine
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Theme.Space.gutter)
    }

    /// "Directed by Denis Villeneuve" under the ratings, or a series' creators: who made it, as the ten-foot page says.
    @ViewBuilder
    private var creditLine: some View {
        let crew = detail?.crew ?? []
        let directors = crew.filter { $0.role == "Director" }.map(\.name)
        let creators = crew.filter { $0.role == "Creator" }.map(\.name)
        let names = directors.isEmpty ? creators : directors
        if !names.isEmpty {
            HStack(spacing: Theme.Space.xs) {
                Text(directors.isEmpty ? "Created by" : "Directed by").foregroundStyle(Theme.Palette.muted)
                Text(ListFormatter.localizedString(byJoining: Array(names.prefix(3)))).foregroundStyle(Theme.Palette.fg)
            }
            .font(Theme.Typeface.body)
            .lineLimit(1)
            .accessibilityElement(children: .combine)
        }
    }
    #endif

    /// The scores fade in where their line was kept from the first frame, so
    /// the synopsis and Play don't move when they arrive. A stack and not a Group: a Group with nothing in it has no
    /// frame either, so no line was kept and the synopsis dropped by one.
    private func ratingsRow(centered: Bool) -> some View {
        let reserved: CGFloat = model.settings.metadata.ratingsShown.contains { $0 != .mal } ? 36 * Theme.scale : 0
        return ZStack(alignment: .top) {
            // A server's own score could be from anywhere, so without TMDB it isn't shown as TMDB's.
            // All of them at once: TMDB's own used to stand there alone and then give way to three others.
            if let ratings, !ratings.isEmpty || (current.voteAverage != nil && model.metadataSource.hasTMDB) {
                RatingsRow(ratings: ratings.isEmpty ? Ratings(tmdb: current.voteAverage) : ratings, item: current, centered: centered)
            }
        }
        .frame(minHeight: reserved, alignment: .top)
    }

    /// The synopsis, three lines until More; the credits-scene note comes with the rest of it.
    @ViewBuilder
    private func overviewBlock(alignment: HorizontalAlignment) -> some View {
        if let overview = current.overview, !overview.isEmpty {
            let textAlignment: TextAlignment = alignment == .center ? .center : .leading
            // Measured, once there is a width to measure against. Until then a guess from its length, so the button is there from
            // the first frame wherever it is going to be: four lines hold about this much on the narrowest phone.
            let long = overviewIsCut ?? (overview.count > (Platform.isTV ? 220 : typeSize > .large ? 60 : 140))
            VStack(alignment: alignment, spacing: Theme.Space.xs) {
                Text(overview)
                    .font(Theme.Typeface.reading)
                    .foregroundStyle(Theme.Palette.fg)
                    .lineSpacing(4)
                    .multilineTextAlignment(textAlignment)
                    .lineLimit(showFullOverview ? nil : overviewLines)
                    .fixedSize(horizontal: false, vertical: true)
                    .background { overviewMeasure(overview) }
                // Decided by what is known from the first frame, so the button never appears late and moves what follows.
                if long {
                    Button(showFullOverview ? "Less" : "More") { withAnimation(reduceMotion ? nil : Theme.Motion.spring) { showFullOverview.toggle() } }
                        .buttonStyle(QuietButtonStyle())
                        // On a wide page the word sits over the faded artwork. The fade is solid paper there, but the
                        // accessibility audit measures against the picture under it and failed the word (iPad); paper of
                        // its own, the colour already showing, gives it something solid to be read against.
                        .background(Theme.Palette.bg, in: Theme.controlShape)
                        // The word lines up with the text above, not with the button's own padding.
                        .padding(.leading, alignment == .leading ? -(Theme.Space.m + 2) : 0)
                        // On Apple TV the button fills when focused, and pulled up it covered the foot of the last line.
                        .padding(.vertical, Platform.isTV ? 0 : -Theme.Space.xs)
                }
                if showFullOverview || !long, let scenes = detail?.creditsScenes, scenes.any {
                    Text(scenes.afterCredits ? (scenes.duringCredits ? "Scenes during and after the credits" : "Scene after the credits")
                                              : "Scene during the credits")
                        .font(Theme.Typeface.facts)
                        .foregroundStyle(Theme.Palette.muted)
                }
            }
            .frame(maxWidth: 640 * Theme.scale, alignment: alignment == .center ? .center : .leading)
        }
    }

    private var overviewLines: Int { Platform.isTV ? 3 : 4 }

    /// The synopsis twice over, unseen: as many lines as the page shows, and one more. The taller of the two says whether
    /// anything was cut off.
    private func overviewMeasure(_ overview: String) -> some View {
        func height(_ lines: Int, _ keep: @escaping (CGFloat) -> Void) -> some View {
            Text(overview)
                .font(Theme.Typeface.reading)
                .lineSpacing(4)
                .lineLimit(lines)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { keep($0) }
        }
        return ZStack(alignment: .top) {
            height(overviewLines) { shown in overviewHeights.shown = shown }
            height(overviewLines + 1) { full in overviewHeights.full = full }
        }
        .hidden()
        .accessibilityHidden(true)
    }

    private var overviewIsCut: Bool? {
        guard overviewHeights.shown > 0, overviewHeights.full > 0 else { return nil }
        return overviewHeights.full > overviewHeights.shown + 1
    }

    // MARK: Actions

    /// What Play says: the verb, with the episode it would play ("S3 E7") beside it in muted type. A film's time left is
    /// already on the line above, so its button says only Resume.
    private var playParts: (verb: String, detail: String?) {
        if current.type == .movie, let p = model.progress(for: current), p.percent > 1 {
            return ("Resume", nil)
        }
        if current.type == .show, let key = current.key, let entry = model.continueWatching.first(where: { $0.key == key }), let ep = entry.episode {
            return (entry.progress != nil ? "Resume" : "Play", ep.shortCode)
        }
        // What Play opens: the next unwatched aired episode (a rewatch keeps its own list, so just "Play").
        if current.type == .show, !rewatching, let detail, let key = current.key {
            let aired = AppModel.airedEpisodes(detail)
            let state = model.showStates[key] ?? ShowWatchState(key: key)
            if let next = state.nextUp(aired: aired) ?? aired.first { return ("Play", next.shortCode) }
        }
        return ("Play", nil)
    }

    /// "Resume S3 E7", "Resume · 1 h 44 min left", "Play · ends 21:40": the button's spoken name, in full.
    private var playLabel: String {
        let parts = playParts
        if current.type == .movie, parts.verb == "Resume" {
            if let p = model.progress(for: current), let minutes = Reel.minutesLeft(progress: p, runtimeMinutes: current.runtimeMinutes) {
                return "Resume · \(Reel.left(minutes: minutes))"
            }
            return "Resume"
        }
        if let code = parts.detail { return "\(parts.verb) \(code)" }
        if current.type == .movie, let runtime = current.runtimeMinutes, runtime > 0 {
            return "Play · ends \(Reel.clock(Reel.endDate(from: Date(), minutesLeft: runtime)))"
        }
        return parts.verb
    }

    /// The height of every button in the row, and the width of each round one.
    private var buttonSide: CGFloat { Platform.isPhone ? 46 : 52 }

    /// Play, Watchlist and More, in one row: everything else that can be done with the title is in More. Your rating, the
    /// next airing and Request follow when there is one.
    private func actions(alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: Theme.Space.s) {
            HStack(spacing: Theme.Space.xs) {
                playButton
                watchlistButton
                moreMenu
            }
            .frame(maxWidth: wide ? nil : .infinity)
            #if os(tvOS)
            // Down from the tab bar goes to whichever button is nearest. Coming into the row lands on Play, so
            // one press of Select carries on watching.
            .focusSection()
            .defaultFocus($focus, .play, priority: .userInitiated)
            #endif
            RequestButton(item: current, seasons: detail?.seasons ?? [])
            #if !os(tvOS)
            // Apple TV rates from More, where the remote can reach every star.
            if model.isWatched(current) || model.rating(for: current) != nil { RatingStars(item: current, size: 18) }
            #endif
            if let next = detail?.nextEpisode, let date = next.airDate { airsLine(next, date: date) }
        }
    }

    /// The one solid control: Resume or Play, with what it would play in muted type, taking the row's spare width on a phone.
    private var playButton: some View {
        let parts = playParts
        return Button {
            Task {
                if parts.verb == "Resume" { await model.resume(current, library: libraryProviderID) }
                else { await model.play(current, library: libraryProviderID) }
            }
        } label: {
            HStack(spacing: 6 * Theme.scale) {
                Image(systemName: "play.fill")
                Text(parts.verb)
                if let detail = parts.detail {
                    Text(detail).opacity(0.75)
                }
            }
            // Apple TV's row carries every action with its name, so Play takes only the room its words need.
            .frame(minWidth: wide && !Platform.isTV ? 180 * Theme.scale : nil)
        }
        .buttonStyle(HeroButtonStyle(kind: .pill, size: buttonSide, fill: !wide))
        // Apple TV's longer row of named pills is the one to give way: Play always says in full what it plays.
        .fixedSize(horizontal: Platform.isTV, vertical: false)
        .layoutPriority(1)
        .accessibilityLabel(playLabel)
        .focused($focus, equals: .play)
        .returnsFocusAfterPlaying()
    }

    private var trailers: [Video] { detail?.trailers ?? [] }

    private var watchlistButton: some View {
        let listed = model.isWatchlisted(current)
        return round(listed ? "Remove from Watchlist" : "Add to Watchlist", symbol: listed ? "bookmark.fill" : "bookmark", on: listed) {
            Task { await model.toggleWatchlist(current) }
        }
    }

    /// One round action. One that is on draws its symbol filled, so "on" is told by shape and not by colour alone.
    /// Apple TV names it too, in a pill of the same height: a remote has no pointer to hover for a tooltip.
    private func round(_ label: String, symbol: String, on: Bool = false, perform: @escaping () -> Void) -> some View {
        #if os(tvOS)
        Button(action: perform) { Label("Watchlist", systemImage: symbol) }
            .buttonStyle(HeroButtonStyle(kind: .labelled, size: buttonSide))
            .accessibilityLabel(label)
        #else
        Button(action: perform) { Image(systemName: symbol) }
            .buttonStyle(HeroButtonStyle(kind: .circle, size: buttonSide))
            .accessibilityLabel(label)
            .help(label)
            .sensoryFeedbackIfAvailable(on)
        #endif
    }

    /// Everything else that can be done with the title. Apple TV builds a whole menu, submenus too, along with its button, which
    /// was a quarter of the frame the page opened in. So there it has one action until More
    /// has focus, which is always before it can be opened.
    private var moreMenu: some View {
        Menu {
            // Resume goes straight to the last source, so the others get a way in here. A film saved on this device has its own.
            if menuIsFull, playParts.verb == "Resume", model.resumeEntry(for: current) != nil,
               !(Platform.supportsDownloads && current.type == .movie && DownloadManager.shared.any(current, nil)?.state == .finished) {
                Button { Task { await model.showSources(for: current, episode: nil, library: libraryProviderID, start: .resume) } } label: {
                    Label("Other Sources", systemImage: "rectangle.stack")
                }
            }
            let watched = model.isWatched(current)
            Button { Task { await model.setWatched(current, episodes: nil, watched: !watched) } } label: {
                Label(watched ? "Mark as Unwatched" : "Mark as Watched", systemImage: watched ? "checkmark.circle.fill" : "checkmark.circle")
            }
            if menuIsFull {
                let favourite = model.isFavourite(current)
                Button { Task { await model.toggleFavourite(current) } } label: {
                    Label(favourite ? "Remove from Favourites" : "Add to Favourites", systemImage: favourite ? "heart.fill" : "heart")
                }
                #if os(tvOS)
                rateMenu
                #endif
                // The main one. The rest are a row of pictures down the page, where their names have room.
                if let video = trailers.first {
                    Button { openTrailer(video) } label: { Label("Trailer", systemImage: "film") }
                }
                if current.type == .show {
                    Button { Task { await model.shufflePlay(current) } } label: { Label("Shuffle Play", systemImage: "shuffle") }
                    Button { toggleRewatch() } label: {
                        Label(rewatching ? "End Rewatch" : "Rewatch", systemImage: "arrow.counterclockwise")
                    }
                }
                if Platform.supportsDownloads {
                    if current.type == .movie {
                        DownloadMenuItems(item: current, episode: nil) { request in Task { await download(request) } }
                    } else {
                        Button { Task { await downloadNext() } } label: { Label("Download Next Episode", systemImage: "arrow.down.circle") }
                    }
                }
                #if !os(tvOS)
                TitleShareLink(item: current) { Label("Share", systemImage: "square.and.arrow.up") }
                #endif
            }
        } label: {
            #if os(tvOS)
            Text("More")
            #else
            Image(systemName: "ellipsis")
            #endif
        }
        .buttonStyle(HeroButtonStyle(kind: Platform.isTV ? .labelled : .circle, size: buttonSide))
        .menuIndicator(.hidden)
        .accessibilityLabel("More")
        .accessibilityIdentifier("detail-more-menu")
        .focused($focus, equals: .more)
        #if !os(tvOS)
        .sensoryFeedbackIfAvailable(model.isFavourite(current))
        .sensoryFeedbackIfAvailable(model.isWatched(current))
        #endif
    }

    #if os(tvOS)
    /// Named for the rating it has, in halves as trackers keep it ("Your Rating: 3.5 of 5").
    private var rateMenu: some View {
        let rated = model.rating(for: current) ?? 0
        return Menu {
            ForEach(1...5, id: \.self) { star in
                Button { Task { await model.rate(current, star * 2 == rated ? nil : star * 2) } } label: {
                    Label("\(star) Star\(star == 1 ? "" : "s")", systemImage: star * 2 == rated ? "checkmark" : "star")
                }
            }
            if rated > 0 {
                Button(role: .destructive) { Task { await model.rate(current, nil) } } label: { Label("Clear Rating", systemImage: "xmark.circle") }
            }
        } label: {
            Label(rated > 0 ? "Your Rating: \((Double(rated) / 2).formatted()) of 5" : "Rate", systemImage: rated > 0 ? "star.fill" : "star")
        }
    }
    #endif

    private func openTrailer(_ video: Video) {
        if let url = video.youtubeURL { model.openExternally(url) }
    }

    @ViewBuilder
    private func airsLine(_ next: Episode, date: Date) -> some View {
        let line = Text("\(next.shortCode) airs \(AirDateFormatting.string(for: date, localTimeZone: model.settings.metadata.airDatesInLocalTimeZone))")
            .font(Theme.Typeface.facts)
            .foregroundStyle(Theme.Palette.muted)
        #if os(tvOS)
        line
        #else
        Menu {
            AddToCalendarButton(item: current, episode: next, date: date)
        } label: {
            line
        }
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        #endif
    }

    private func toggleRewatch() {
        Task {
            if rewatching { await model.endRewatch(current) } else { await model.startRewatch(current) }
            rewatching.toggle()
        }
    }

    /// Through the picker, unless automatic downloads pick for themselves.
    private func download(_ request: PlaybackRequest) async {
        if model.settings.downloads.downloadAutomatically, await model.downloadAutomatically(request) { return }
        downloadRequest = request
    }

    /// The episode Play would open.
    private func downloadNext() async {
        guard let episode = await model.nextEpisodeToPlay(for: current) else { return model.showToast("No episodes available yet.") }
        if let there = DownloadManager.shared.any(current, episode.ref), there.state != .failed {
            return model.showToast("\(episode.shortCode) is already \(there.state == .finished ? "downloaded" : "in Downloads")")
        }
        await download(PlaybackRequest(item: current, episode: episode))
    }

    // MARK: Sections

    @ViewBuilder
    private func sections(_ detail: MediaDetail) -> some View {
        if !detail.castRow.isEmpty {
            CastSection(cast: Array(detail.castRow.prefix(30)), linksToPeople: model.metadataSource.hasDiscovery)
        }
        if detail.trailers.count > 1 {
            TrailersSection(videos: Array(detail.trailers.prefix(12)), title: current.title, fallback: current.smallBackdropURL, open: openTrailer)
        }
        if general.showWhereToWatch, let availability = detail.availability, !availability.isEmpty {
            WhereToWatch(availability: availability)
        }
        if general.showReviews, !reviews.isEmpty {
            ReviewsSection(reviews: reviews, textSize: general.detailTextSize)
        }
        if let collection = detail.collection { collectionRow(collection) }
        if !detail.recommendations.isEmpty {
            RuledSection(title: "More Like This", paddedContent: false) {
                PosterRow(items: detail.recommendations, context: "recs-\(current.id)")
            }
        }
        if !detail.similar.isEmpty && detail.recommendations.count < 6 {
            RuledSection(title: "Similar", paddedContent: false) {
                PosterRow(items: detail.similar, context: "similar-\(current.id)")
            }
        }
        let about = AboutSection(detail: detail, essentialsOnly: !general.showAboutSection,
                                 airDatesInLocalTimeZone: model.settings.metadata.airDatesInLocalTimeZone)
        if !about.isEmpty { about }
    }

    /// The collection a film belongs to, as one row that lights up under the pointer or in focus.
    private func collectionRow(_ collection: MediaCollection) -> some View {
        RuledSection(title: "Collection") {
            Button { model.navigate(to: .collection(id: collection.id, name: collection.name)) } label: {
                CollectionCell(collection: collection)
            }
            .buttonStyle(RuledCellStyle())
        }
    }

    // MARK: Loading

    /// Skipped entirely when Reviews is off, so no request goes out.
    private func fetchReviews(from catalog: CatalogService, for item: MediaItem) async -> [Review] {
        guard general.showReviews else { return [] }
        return await catalog.reviews(for: item)
    }

    /// The title's logo art (cached by the catalogue), or "" when it has none, so its name is set instead.
    private func loadLogo() async {
        if let path = current.logoPath, !path.isEmpty {
            logo = path
            return
        }
        guard let catalog = model.catalog else { return }
        let found = await catalog.logo(for: current) ?? ""
        guard !Task.isCancelled else { return }
        logo = found
    }

    /// On an iPhone or iPad the page grows out of the poster that was tapped, for about half a second. A row of episodes or of
    /// cast laid out in that time cost the moving page frames, so those wait. The logo, the facts and the synopsis don't: they
    /// have their places, and held back with the rest they left the page without a name until after it had opened.
    private func waitForOpening() async {
        #if os(iOS)
        guard !reduceMotion, !UserDefaults.standard.bool(forKey: "FlowUITest") else { return }
        try? await Task.sleep(until: opened + .milliseconds(520), clock: .continuous)
        #endif
    }

    private func load() async {
        do {
            // The facts and the synopsis as they were last time, while today's are asked for: a title opened yesterday stood
            // there with only its name until the network had answered.
            if head == nil, let kept = try? await ResponseCache.savedFirst(upTo: 30 * 86400, { try await model.titleDetail(for: item) }),
               kept.isOld, let known = kept.value, !Task.isCancelled {
                withAnimation(reduceMotion ? nil : Theme.Motion.fade) { head = known.item }
            }
            // Without a TMDB key, the server that holds the title describes it.
            guard let loaded = try await model.titleDetail(for: item) else {
                if model.catalog == nil { error = "This title isn't on your server any more." }
                return
            }
            Task {
                await model.prefetchSources(for: loaded.item)
                #if !os(tvOS)
                // Resume on this page goes back to a file already known, so that one can be opened ahead as well.
                if let entry = model.resumeEntry(for: loaded.item) {
                    await model.prepareResume([(loaded.item, entry.episode, entry.progress?.positionSeconds)])
                }
                #endif
            }
            withAnimation(reduceMotion ? nil : Theme.Motion.fade) { head = loaded.item }
            // Asked for now, so they are there when the page has opened and not a request later.
            let catalog = model.catalog
            Task {
                let fetched = await catalog?.ratings(for: loaded.item) ?? Ratings()
                await waitForOpening()
                withAnimation(reduceMotion ? nil : Theme.Motion.fade) { ratings = fetched }
            }
            await waitForOpening()
            withAnimation(reduceMotion ? nil : Theme.Motion.fade) { detail = loaded }
            Task {
                // What is off the screen comes a moment after what is on it, so neither has the other's frame to fit into.
                if Platform.isPhone { try? await Task.sleep(for: .milliseconds(80)) }
                showsRest = true
            }
            if let path = loaded.item.logoPath, !path.isEmpty {
                logo = path
            } else if model.catalog == nil {
                // The server's own logo art, when that's where the details came from.
                logo = ""
            }
            if let key = loaded.item.key, loaded.item.type == .show {
                model.completedShowThresholds[key] = AppModel.airedEpisodes(loaded).count
                rewatching = await model.isRewatching(loaded.item)
                if !pickedSeason { selectedSeason = seasonToOpen(loaded, key: key) }
                if !model.continueWatchingIsBuilt { Task { await reopenSeason(loaded, key: key) } }
            }
            // Fetch episodes and reviews concurrently and apply each as soon as it arrives.
            if let catalog {
                await withTaskGroup(of: Void.self) { group in
                    group.addTask {
                        let fetchedReviews = await fetchReviews(from: catalog, for: loaded.item)
                        await MainActor.run {
                            guard !Task.isCancelled else { return }
                            withAnimation(reduceMotion ? nil : Theme.Motion.fade) { reviews = fetchedReviews }
                        }
                    }
                    if loaded.item.type == .show {
                        group.addTask { await loadEpisodes(loaded) }
                    }
                }
            } else if loaded.item.type == .show {
                await loadEpisodes(loaded)
            }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

extension DetailView {
    /// The season of the episode Play would start, so the row below agrees with the button; the first season otherwise.
    fileprivate func seasonToOpen(_ loaded: MediaDetail, key: MediaKey) -> Int {
        let next = model.continueWatching.first { $0.key == key }?.episode
            ?? (rewatching ? nil : model.showStates[key]?.nextUp(aired: AppModel.airedEpisodes(loaded)))
        if let next, next.season > 0 || general.showSpecialsSeason, loaded.seasons.contains(where: { $0.number == next.season }) { return next.season }
        return loaded.seasons.first { $0.number > 0 }?.number ?? 0
    }

    /// A page opened by a link or a widget as the app starts is drawn before the viewer's progress is in, and stayed on
    /// Season 1. Once it is in, the page moves to the right season, unless one has been chosen meanwhile.
    fileprivate func reopenSeason(_ loaded: MediaDetail, key: MediaKey) async {
        await model.wait(upTo: 30) { model.continueWatchingIsBuilt }
        guard !pickedSeason else { return }
        selectedSeason = seasonToOpen(loaded, key: key)
    }

    /// Every season's episodes in one go; a failure leaves a Try Again in place of the list.
    fileprivate func loadEpisodes(_ loaded: MediaDetail) async {
        loadingEpisodes = true
        episodesFailed = false
        do {
            episodesBySeason = try await model.allEpisodes(of: loaded)
        } catch is CancellationError {
            return
        } catch {
            episodesFailed = true
        }
        loadingEpisodes = false
    }
}


/// Cast as a row of round portraits (initials when TMDB has none), each with the name and the role under it, at one size.
private struct TrailersSection: View {
    let videos: [Video]
    let title: String
    let fallback: URL?
    let open: (Video) -> Void

    var body: some View {
        RuledSection(title: "Trailers & Clips", paddedContent: false) {
            FilmScroller(ids: videos.map(\.id), itemWidth: Platform.landscapeWidth) {
                ForEach(videos) { video in
                    Button { open(video) } label: { card(video) }
                        .buttonStyle(CardButtonStyle(lift: 1.04))
                        .accessibilityLabel("\(video.shortName(in: title)), \(video.type)")
                        .accessibilityHint("Opens in YouTube")
                }
            }
        }
    }

    private func card(_ video: Video) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            // YouTube's picture is 4:3 with black above and below, which the 16:9 frame cuts away.
            RemoteImage(url: video.thumbnailURL, maxPixel: Platform.isTV ? 800 : 640, fallbackURL: fallback)
                .frame(width: Platform.landscapeWidth, height: Platform.landscapeWidth * 9 / 16)
                .overlay {
                    Image(systemName: "play.fill")
                        .font(.system(size: 15 * Theme.scale, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 40 * Theme.scale, height: 40 * Theme.scale)
                        .background(.black.opacity(0.55), in: Circle())
                }
                .artworkShape(interactive: true)
            VStack(alignment: .leading, spacing: 2) {
                let name = video.shortName(in: title)
                Text(name).font(Theme.Typeface.cardTitle).foregroundStyle(Theme.Palette.fg)
                // "Official Trailer" has said what it is.
                Text(name.localizedCaseInsensitiveContains(video.type) ? " " : video.type).font(Theme.Typeface.facts).foregroundStyle(Theme.Palette.muted)
            }
            .lineLimit(1)
        }
        .frame(width: Platform.landscapeWidth, alignment: .leading)
    }
}

private struct CastSection: View {
    let cast: [CastMember]
    /// People's pages come from TMDB; a server's cast is shown without them.
    var linksToPeople = true

    private var side: CGFloat { (Platform.isPhone ? 88 : 104) * Theme.scale }
    /// The people with a photo; when nobody has one, everyone, as names.
    private var shown: [CastMember] {
        let pictured = cast.filter { $0.profilePath != nil }
        return pictured.isEmpty ? cast : pictured
    }

    var body: some View {
        RuledSection(title: "Cast", paddedContent: false) {
            FilmScroller(ids: shown.map(\.id), itemWidth: side) {
                ForEach(shown, id: \.id) { member in
                    Group {
                        if linksToPeople {
                            NavigationLink(value: Route.person(id: member.id, name: member.name)) {
                                CastCell(member: member, side: side)
                            }
                            .buttonStyle(CardButtonStyle(lift: 1.04))
                        } else {
                            #if os(tvOS)
                            // Still focusable, so the remote can move along the row and the page scrolls to it.
                            Button {} label: { CastCell(member: member, side: side) }
                                .buttonStyle(CardButtonStyle(lift: 1.04))
                            #else
                            CastCell(member: member, side: side)
                            #endif
                        }
                    }
                    .accessibilityLabel(member.role.isEmpty ? member.name : "\(member.name), \(member.role)")
                }
            }
        }
    }
}

private struct CastCell: View {
    let member: CastMember
    let side: CGFloat
    @Environment(\.isFocused) private var focused

    var body: some View {
        VStack(spacing: Theme.Space.xs) {
            if member.profilePath != nil { PersonPortrait(path: member.profilePath, side: side, focused: focused) }
            // Two lines kept for every name, so a long one wraps and the row stays even.
            VStack(spacing: 2) {
                Text(member.name)
                    .font(Theme.Typeface.cardTitle)
                    // With a photo its ring shows focus; a bare name has only its own colour to say so.
                    .foregroundStyle(focused && member.profilePath == nil ? Theme.Palette.highlight : Theme.Palette.fg)
                    .lineLimit(2, reservesSpace: true)
                Text(member.role.isEmpty ? " " : member.role)
                    .font(Theme.Typeface.caption)
                    .foregroundStyle(Theme.Palette.muted)
                    .lineLimit(1)
            }
            .multilineTextAlignment(.center)
            .frame(width: side)
        }
        .frame(width: side)
    }
}

/// The collection row: the franchise's still, its name and a line saying what is behind it.
private struct CollectionCell: View {
    let collection: MediaCollection
    @Environment(\.cellLit) private var lit

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            RowThumb(url: TMDBImage.url(collection.backdropPath, size: .backdrop), title: collection.name,
                     width: 120 * Theme.scale, height: 120 * Theme.scale * 9 / 16)
            Text(collection.name)
                .font(Theme.Typeface.rowTitle)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(Theme.Space.s)
    }
}

/// The title page's column. Apple TV builds the sections below the first screen only as they come near, so the title and
/// Play show sooner. iPhone, iPad and the Mac keep a plain stack: a lazy one froze iPhone when the source sheet opened over
/// a page scrolled far enough for the title to sit in the bar, placing its rows again and again without settling.
private struct PageStack<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        #if os(tvOS)
        LazyVStack(alignment: .leading, spacing: Theme.Space.section) { content }
        #else
        VStack(alignment: .leading, spacing: Theme.Space.section) { content }
        #endif
    }
}
