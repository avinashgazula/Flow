import SwiftUI
import FlowKit
import FlowDecoders

/// Third-party software Marquee ships, with its licence (the typefaces, OFL 1.1; FFmpeg, LGPL 2.1). A list rather than one long
/// text so it scrolls with the Siri Remote too.
struct LicencesView: View {
    private let paragraphs: [String] = FFmpegLicence.text
        .components(separatedBy: "\n\n")
        .map { $0.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty }

    var body: some View {
        FilmList {
            Section(film: "Typography") {
                Text("Marquee is set in Bricolage Grotesque, with SF Mono for codes.")
                    .font(Theme.Typeface.caption).foregroundStyle(Theme.Palette.muted).focusableOnTV()
            }
            Section(film: "Built-in Player") {
                Text("The built-in decoder is libmpv (mpv 0.41, the LGPL build, through MPVKit 1.1.0) with FFmpeg n9.0.2 (LGPL 2.1+), libass, libplacebo, MoltenVK (Apache 2.0), dav1d (BSD), FreeType, HarfBuzz, FriBidi, GnuTLS, libbluray and lcms2. All are licensed under the LGPL or a more permissive licence; none is GPL. Marquee's source is public, so the app can be relinked against modified versions of these libraries. mpv: mpv.io; FFmpeg: ffmpeg.org; MPVKit: github.com/mpvkit/MPVKit.")
                    .font(Theme.Typeface.caption).foregroundStyle(Theme.Palette.muted).focusableOnTV()
            }
            Section(film: "Rating Marks") {
                Text("The marks beside each rating on a title page (IMDb, Rotten Tomatoes, Metacritic, TMDB, Letterboxd, Trakt) are from Simple Icons (simpleicons.org), released under CC0 1.0 Universal. The Popcornmeter bucket is drawn by Marquee. The marks are trademarks of their owners and only say where a score comes from; their owners do not endorse Marquee.")
                    .font(Theme.Typeface.caption).foregroundStyle(Theme.Palette.muted).focusableOnTV()
            }
            Section(film: "FFmpeg") {
                Text(FFmpegLicence.notice).focusableOnTV()
            }
            Section(film: "GNU Lesser General Public License 2.1") {
                ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, paragraph in
                    Text(paragraph).font(Theme.Typeface.caption).foregroundStyle(Theme.Palette.muted).focusableOnTV()
                }
            }
        }
        .flowPageTitle("Licences")
    }
}

struct GeneralSettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollViewReader { proxy in
            form
                // The screenshot tour scrolls to a row by id; nothing else sets this.
                .onChange(of: model.settingsScrollTarget) { _, target in
                    guard let target else { return }
                    proxy.scrollTo(target, anchor: .center)
                    model.settingsScrollTarget = nil
                }
        }
    }

    private var form: some View {
        @Bindable var model = model
        return FilmForm {
            #if os(iOS) || os(tvOS)
            AppIconSection()
            #endif
            NavigationSettingsSection()
            #if !os(tvOS)
            NotificationsSection()
            #endif
            Section(film: "Appearance") {
                #if !os(tvOS)
                FilmPicker("Appearance", selection: $model.settings.general.appearance) {
                    ForEach(AppearanceChoice.allCases) { Text($0.title).tag($0) }
                }
                #endif
                Toggle("Show Watched Check Marks", isOn: $model.settings.general.showWatchedBadges)
            }
            ThemeSection()
            Section(film: "Home") {
                FilmPicker("Top Pick From", selection: $model.settings.general.heroSource) {
                    ForEach(HeroSource.allCases) { Text($0.title).tag($0) }
                }
            }
            Section {
                Toggle("About", isOn: $model.settings.general.showAboutSection)
                Toggle("Where to Watch", isOn: $model.settings.general.showWhereToWatch)
                Toggle("Reviews", isOn: $model.settings.general.showReviews)
                Toggle("Episode Spoilers", isOn: $model.settings.general.showEpisodeSpoilers)
                Toggle("Specials Season", isOn: $model.settings.general.showSpecialsSeason)
            } header: {
                FilmSectionHeader("Detail Views")
            } footer: { FilmFooter {
                Text("Where to Watch comes from JustWatch via TMDB. With Episode Spoilers off, pictures of episodes you haven't watched are blurred.")
            } }
            Section {
                FilmPicker("Content Shelf Length", selection: $model.settings.general.contentShelfLength) {
                    ForEach([10, 20, 30, 40], id: \.self) { Text("\($0)").tag($0) }
                }
                Toggle("Show Continue Watching", isOn: $model.settings.general.showContinueWatching)
                FilmPicker("Shelf Limit", selection: $model.settings.general.continueWatchingLimit) {
                    Text("All").tag(Int?.none)
                    ForEach([5, 10, 20], id: \.self) { Text("\($0)").tag(Int?.some($0)) }
                }
                .disabled(!model.settings.general.showContinueWatching)
                Toggle("Show Continue Watching Release Date", isOn: $model.settings.general.showContinueWatchingReleaseDate)
                    .disabled(!model.settings.general.showContinueWatching)
                Toggle("Show Upcoming", isOn: Binding(
                    get: { model.settings.general.showUpcoming },
                    set: { on in
                        model.settings.general.showUpcoming = on
                        if on { model.ensureUpcomingShelf() }
                    }
                ))
                Toggle("Include Watchlist Premieres", isOn: $model.settings.general.includeWatchlistPremieres)
                    .disabled(!model.settings.general.showUpcoming)
                FilmPicker("Film Dates", selection: $model.settings.general.filmDates) {
                    ForEach(FilmDateKind.allCases) { Text($0.title).tag($0) }
                }
                .disabled(!model.settings.general.showUpcoming || !model.settings.general.includeWatchlistPremieres)
                FilmPicker("Upcoming Within", selection: $model.settings.general.upcomingWithinDays) {
                    ForEach([3, 7, 14, 30], id: \.self) { Text("\($0) days").tag($0) }
                }
                .disabled(!model.settings.general.showUpcoming)
            } header: {
                FilmSectionHeader("Home Shelves")
            } footer: { FilmFooter {
                Text("Upcoming lists the next episode of shows you're caught up on. Watchlist premieres add new seasons and unreleased films from your watchlist.")
            } }
            Section {
                Toggle("Show Release Year", isOn: $model.settings.general.showReleaseYear)
                Toggle("Show Titles Under Posters", isOn: $model.settings.general.showPosterTitles)
                Toggle("Show Episodes Left", isOn: $model.settings.general.showEpisodesRemaining)
            } header: {
                FilmSectionHeader("Posters")
            } footer: { FilmFooter {
                Text("Show Episodes Left adds counts such as 3/10 to posters.")
            } }
            Section {
                FilmPicker("Text Size", selection: $model.settings.general.detailTextSize) {
                    ForEach(DetailTextSize.allCases) { Text($0.title).tag($0) }
                }
            } header: {
                FilmSectionHeader("Display")
            }
            #if os(iOS)
            Section {
                Toggle("Haptics", isOn: $model.settings.general.haptics)
            }
            #endif
        }
    }
}

#if os(tvOS)
/// Long lists need their own scrollable rows and a clear path back to the calling form.
private struct TVSettingsChoice: View {
    let title: String
    let identifier: String
    let options: [(String, String)]
    @Binding var selection: String

    private var value: String {
        options.first { $0.0 == selection }?.1 ?? (selection.isEmpty ? "Default" : selection)
    }

    @State private var choosing = false
    @FocusState private var focused: Bool

    var body: some View {
        Button {
            choosing = true
        } label: {
            HStack {
                Text(title).foregroundStyle(.primary)
                Spacer(minLength: Theme.Space.m)
                Text(value).foregroundStyle(.secondary)
            }
        }
        .focused($focused)
        .accessibilityLabel(title)
        .accessibilityValue(value)
        .accessibilityIdentifier("settings-\(identifier)")
        .fullScreenCover(isPresented: $choosing, onDismiss: { focused = true }) {
            NavigationStack { Choices(picker: self) }
                .onExitCommand { choosing = false }
        }
    }

    private struct Choices: View {
        let picker: TVSettingsChoice
        @Environment(\.dismiss) private var dismiss
        @FocusState private var focused: String?

        var body: some View {
            FilmList {
                ForEach(picker.options, id: \.0) { code, name in
                    let selected = picker.selection == code
                    Button {
                        picker.selection = code
                        dismiss()
                    } label: {
                        HStack {
                            Text(name)
                            Spacer()
                            if selected { Image(systemName: "checkmark").accessibilityHidden(true) }
                        }
                        .foregroundStyle(.primary)
                    }
                    .focused($focused, equals: code)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("settings-\(picker.identifier)-\(code.isEmpty ? "default" : code)")
                }
            }
            .tint(.primary)
            .defaultFocus($focused, picker.selection)
            .flowPageTitle(picker.title)
        }
    }
}
#endif

struct PlaybackSettingsView: View {
    @Environment(AppModel.self) private var model

    #if os(tvOS)
    private func audioChoice(_ preference: Binding<String?>) -> Binding<String> {
        Binding(get: { preference.wrappedValue ?? "" },
                set: { preference.wrappedValue = $0.isEmpty ? nil : $0 })
    }
    #endif

    var body: some View {
        @Bindable var model = model
        FilmForm {
            Section {
                #if os(iOS)
                Toggle("Auto Rotate to Landscape", isOn: $model.settings.playback.autoRotate)
                #endif
                Toggle("Skip Details on Continue Watching", isOn: $model.settings.playback.skipDetailsOnContinueWatching)
                FilmPicker("Preferred Resolution", selection: $model.settings.playback.preferredResolutionCap) {
                    ForEach([VideoResolution.uhd4k, .uhd1440, .hd1080, .hd720, .sd]) { Text($0 == .uhd4k ? "Up to 4K" : "Up to \($0.label)").tag($0) }
                }
                #if !os(tvOS)
                FilmPicker("Resolution on Cellular", selection: $model.settings.playback.cellularResolutionCap) {
                    ForEach([VideoResolution.uhd4k, .uhd1440, .hd1080, .hd720, .sd]) { Text($0 == .uhd4k ? "Up to 4K" : "Up to \($0.label)").tag($0) }
                }
                #endif
                Toggle("HDR When Available", isOn: $model.settings.playback.preferHDR)
            } footer: { FilmFooter {
                #if os(tvOS)
                Text("Sources above the preferred resolution are hidden.")
                #else
                Text("Sources above the preferred resolution are hidden. The cellular limit covers personal hotspots and Low Data Mode too.")
                #endif
            } }
            Section {
                Toggle("Show Progress", isOn: $model.settings.playback.showLoadingProgress)
            } header: { FilmSectionHeader("Loading Screen") } footer: { FilmFooter { Text("The title's logo lights up as it loads.") } }
            Section {
                Toggle("Auto-Play Next Episode", isOn: $model.settings.playback.autoPlayNextEpisode)
                FilmPicker("Countdown", selection: $model.settings.playback.nextEpisodeCountdownSeconds) {
                    ForEach([5, 10, 15, 20, 30], id: \.self) { Text("\($0) seconds").tag($0) }
                }
                Toggle("Wait for the Episode to End", isOn: $model.settings.playback.upNextWaitsForEnd)
                FilmPicker("Ask If Still Watching", selection: $model.settings.playback.stillWatchingAfterEpisodes) {
                    Text("Never").tag(0)
                    ForEach([2, 3, 4, 5], id: \.self) { Text("After \($0) Episodes").tag($0) }
                }
                Toggle("Reuse Last Source For Show", isOn: $model.settings.playback.rememberLastSourcePerShow)
            } header: {
                FilmSectionHeader("Episodes")
            }
            Section {
                FilmPicker("Intro", selection: $model.settings.playback.skipIntro) { ForEach(SkipBehaviour.allCases) { Text($0.title).tag($0) } }
                FilmPicker("Recap", selection: $model.settings.playback.skipRecap) { ForEach(SkipBehaviour.allCases) { Text($0.title).tag($0) } }
                FilmPicker("Credits", selection: $model.settings.playback.skipCredits) { ForEach(SkipBehaviour.allCases) { Text($0.title).tag($0) } }
            } header: {
                FilmSectionHeader("Skip Segments")
            }
            Section {
                Toggle("Post-Credits Scene Alert", isOn: $model.settings.playback.postCreditsAlert)
                Toggle("Because You Watched", isOn: $model.settings.playback.becauseYouWatched)
            } header: {
                FilmSectionHeader("Films")
            } footer: { FilmFooter {
                Text("When a film has a scene during or after its credits, Marquee says so and won't skip them by itself.")
            } }
            Section(film: "Resume & Progress") {
                Toggle("Ask Before Resuming", isOn: $model.settings.playback.askToResume)
                FilmPicker("Mark Watched At", selection: $model.settings.playback.watchedThresholdPercent) {
                    ForEach([80.0, 85, 90, 95], id: \.self) { Text("\(Int($0))%").tag($0) }
                }
                FilmPicker("Skip Back", selection: $model.settings.playback.seekBackwardSeconds) {
                    ForEach([5, 10, 15, 30], id: \.self) { Text("\($0)s").tag($0) }
                }
                FilmPicker("Skip Forward", selection: $model.settings.playback.seekForwardSeconds) {
                    ForEach([5, 10, 15, 30], id: \.self) { Text("\($0)s").tag($0) }
                }
            }
            Section {
                #if os(tvOS)
                TVSettingsChoice(title: "Audio Language", identifier: "audio-language",
                                 options: [("", "Default")] + SubtitleSettingsView.languageOptions,
                                 selection: audioChoice($model.settings.playback.preferredAudioLanguage))
                TVSettingsChoice(title: "Audio Fallback", identifier: "audio-fallback",
                                 options: [("", "None")] + SubtitleSettingsView.languageOptions,
                                 selection: audioChoice($model.settings.playback.audioFallbackLanguage))
                #else
                FilmPicker("Audio Language", selection: Binding(get: { model.settings.playback.preferredAudioLanguage ?? "" }, set: { model.settings.playback.preferredAudioLanguage = $0.isEmpty ? nil : $0 })) {
                    Text("Default").tag("")
                    ForEach(SubtitleSettingsView.languageOptions, id: \.0) { Text($0.1).tag($0.0) }
                }
                FilmPicker("Audio Fallback", selection: Binding(get: { model.settings.playback.audioFallbackLanguage ?? "" }, set: { model.settings.playback.audioFallbackLanguage = $0.isEmpty ? nil : $0 })) {
                    Text("None").tag("")
                    ForEach(SubtitleSettingsView.languageOptions, id: \.0) { Text($0.1).tag($0.0) }
                }
                #endif
                FilmPicker("Anime Audio", selection: $model.settings.playback.animeAudio) {
                    ForEach(AnimeAudio.allCases) { Text($0.title).tag($0) }
                }
                NavigationLink("Subtitle Languages & Style", value: Route.settings(.subtitles))
            } header: {
                FilmSectionHeader("Language")
            } footer: { FilmFooter {
                Text("For anime, Sub plays Japanese audio with subtitles and Dub plays your audio language without them.")
            } }
            Section {
                Toggle("Remember Tracks for Each Show", isOn: $model.settings.playback.rememberTracksPerShow)
                if !model.settings.playback.showTracks.isEmpty {
                    Button("Forget Remembered Tracks", role: .destructiveRow) { model.settings.playback.showTracks = [:] }
                }
            } header: {
                FilmSectionHeader("Audio")
            }
            // Dolby Vision and formats are for someone chasing a problem with one file, so they come last.
            Section {
                Toggle("Never Use Dolby Vision", isOn: $model.settings.playback.neverUseDolbyVision)
                Toggle("Keep Dolby Vision on Blu-ray Files", isOn: $model.settings.playback.convertDolbyVisionProfile7)
                    .disabled(model.settings.playback.neverUseDolbyVision)
            } header: {
                FilmSectionHeader("Dolby Vision")
            } footer: { FilmFooter {
                Text("With Keep Dolby Vision off, files copied from Blu-ray play in HDR10.")
            } }
            Section {
                Toggle("Try the Next Source Automatically", isOn: $model.settings.playback.tryNextSourceOnFailure)
                FilmPicker("Player Engine", selection: $model.settings.playback.playerEngine) {
                    ForEach(PlayerEngine.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Decode Audio Apple Can't Play", isOn: $model.settings.playback.decodeLosslessAudio)
                Toggle("Prefer Sources With Playable Audio", isOn: $model.settings.sources.preferPlayableAudio)
                #if os(iOS) || os(macOS)
                FilmPicker("MKV Files", selection: $model.settings.playback.matroskaPlayback) {
                    ForEach(MatroskaPlayback.allCases) { Text($0.title).tag($0) }
                }
                #endif
            } header: {
                FilmSectionHeader("Formats")
            } footer: { FilmFooter {
                #if os(tvOS)
                Text("Automatic uses Apple’s player, and Marquee’s for files Apple’s can’t play. Marquee’s has no Dolby Vision.")
                #else
                Text("Automatic uses Apple’s player, and Marquee’s for files Apple’s can’t play. Marquee’s has no Picture in Picture, AirPlay video or Dolby Vision.")
                #endif
            } }
            #if os(iOS) || os(macOS)
            Section {
                FilmPicker("Player", selection: $model.settings.playback.externalPlayer) {
                    ForEach(Platform.externalPlayers) { Text($0.title).tag($0) }
                }
                #if os(iOS)
                Toggle("Picture in Picture", isOn: $model.settings.playback.pictureInPicture)
                #endif
            } header: {
                FilmSectionHeader("Player")
            } footer: { FilmFooter {
                Text("Marquee tracks progress only in its own player.")
            } }
            #endif
        }
    }
}

struct SubtitleSettingsView: View {
    @Environment(AppModel.self) private var model

    static let languageOptions: [(String, String)] = [
        ("en", "English"), ("es", "Spanish"), ("fr", "French"), ("de", "German"), ("it", "Italian"), ("pt", "Portuguese"),
        ("nl", "Dutch"), ("sv", "Swedish"), ("da", "Danish"), ("no", "Norwegian"), ("fi", "Finnish"), ("pl", "Polish"),
        ("ru", "Russian"), ("tr", "Turkish"), ("ar", "Arabic"), ("hi", "Hindi"), ("ta", "Tamil"), ("te", "Telugu"),
        ("ja", "Japanese"), ("ko", "Korean"), ("zh", "Chinese"), ("he", "Hebrew"), ("el", "Greek"), ("cs", "Czech"),
    ]

    var body: some View {
        @Bindable var model = model
        FilmForm {
            SubtitlePreviewSection()
            SubtitleAppearanceSections()
            Section {
                Toggle("Auto-sync", isOn: $model.settings.subtitles.autoSync)
            } header: {
                FilmSectionHeader("Auto-sync (Beta)")
            } footer: { FilmFooter {
                Text("After a minute of playback, choose Auto-sync in the subtitle options. It works with MKV files.")
            } }
            Section {
                ForEach(Self.languageOptions, id: \.0) { code, name in
                    let index = model.settings.subtitles.preferredLanguages.firstIndex(of: code)
                    Button {
                        if let index { model.settings.subtitles.preferredLanguages.remove(at: index) }
                        else { model.settings.subtitles.preferredLanguages.append(code) }
                    } label: {
                        HStack {
                            Text(name).foregroundStyle(Platform.isTV ? .primary : Theme.Palette.fg)
                            Spacer()
                            if let index { Text("\(index + 1)").font(Theme.Typeface.micro).foregroundStyle(Platform.isTV ? .primary : Theme.Palette.blue) }
                        }
                    }
                }
            } header: {
                FilmSectionHeader("Preferred Languages")
            } footer: { FilmFooter {
                Text("Tap in order of preference.")
            } }
            Section(film: "Behaviour") {
                FilmPicker("Auto-Select", selection: $model.settings.subtitles.autoSelect) {
                    ForEach(AutoSubtitleMode.allCases) { Text($0.title).tag($0) }
                }
                FilmPicker("Type", selection: $model.settings.subtitles.subtitleType) {
                    ForEach(SubtitleTypePreference.allCases) { Text($0.title).tag($0) }
                }
            }
            Section(film: "Sources") {
                ForEach([("opensubtitles", "OpenSubtitles"), ("subdl", "SubDL"), ("wyzie", "Wyzie"), ("subsource", "SubSource")], id: \.0) { id, name in
                    Toggle(name, isOn: Binding(
                        get: { model.settings.subtitles.enabledProviders.contains(id) },
                        set: { on in
                            model.settings.subtitles.enabledProviders.removeAll { $0 == id }
                            if on { model.settings.subtitles.enabledProviders.append(id) }
                        }))
                }
                NavigationLink("Subtitle Keys", value: Route.settings(.apiKeys))
            }
        }
    }
}

struct MetadataSettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        FilmForm {
            TMDBKeySection()
            Section {
                FilmPicker("Episode Source", selection: $model.settings.metadata.episodeSource) {
                    ForEach(EpisodeSource.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Air Dates in My Time Zone", isOn: $model.settings.metadata.airDatesInLocalTimeZone)
            } header: {
                FilmSectionHeader("Episode Data")
            } footer: { FilmFooter {
                Text("TVDB usually matches streaming services. Changes apply to the next show you open.")
            } }
            Section {
                Toggle("Show Unreleased Titles", isOn: $model.settings.metadata.showUnreleasedTitles)
            } header: {
                FilmSectionHeader("Availability")
            } footer: { FilmFooter {
                Text("Off, titles that aren't out at home yet appear only in Search, your watchlist and upcoming releases.")
            } }
            Section(film: "Source") {
                FilmPicker("Primary Source", selection: $model.settings.metadata.primarySource) {
                    ForEach(PrimaryMetadataSource.allCases) { Text($0.title).tag($0) }
                }
            }
            Section {
                #if os(tvOS)
                TVSettingsChoice(title: "TMDB Language", identifier: "metadata-language",
                                 options: Self.languages, selection: $model.settings.metadata.language)
                TVSettingsChoice(title: "Region", identifier: "metadata-region",
                                 options: Self.regions.map { ($0, Locale.current.localizedString(forRegionCode: $0) ?? $0) },
                                 selection: $model.settings.metadata.region)
                #else
                FilmPicker("TMDB Language", selection: $model.settings.metadata.language) {
                    ForEach(Self.languages, id: \.0) { Text($0.1).tag($0.0) }
                }
                FilmPicker("Region", selection: $model.settings.metadata.region) {
                    ForEach(Self.regions, id: \.self) { Text(Locale.current.localizedString(forRegionCode: $0) ?? $0).tag($0) }
                }
                #endif
                Toggle("Include Adult Titles", isOn: $model.settings.metadata.includeAdult)
            } header: {
                FilmSectionHeader("Language")
            } footer: { FilmFooter {
                Text("Your region sets age ratings and where to watch.")
            } }
            Section {
                OptionalTextField(title: "TVDB API Key", text: $model.credentials.tvdbAPIKey, secure: true, prompt: BundleKeys.tvdb == nil ? "v4 project key" : "Using built-in key")
            } header: {
                FilmSectionHeader("TVDB API Key")
            } footer: { FilmFooter {
                Text("Needed for the TVDB episode source.")
            } }
            Section {
                Toggle("Find Sources Early", isOn: $model.settings.metadata.prefetchOnDetail)
            } header: {
                FilmSectionHeader("Performance")
            } footer: { FilmFooter {
                Text("Playback starts sooner, but uses more data.")
            } }
            Section {
                // Side by side, so not a FilmPicker, whose choices are in a menu.
                Picker("Poster Enhancement", selection: $model.settings.metadata.posterEnhancement) {
                    ForEach(PosterEnhancement.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                if model.settings.metadata.posterEnhancement != .off {
                    OptionalTextField(title: "RPDB API Key", text: $model.credentials.rpdbAPIKey, secure: true)
                }
            } header: {
                FilmSectionHeader("Poster Enhancement")
            } footer: { FilmFooter {
                Text("Requires a RatingPosterDB key.")
            } }
            Section {
                NavigationLink("Ratings Shown") { RatingsShownView() }
                Toggle("Tap a Rating to Open Its Reviews", isOn: $model.settings.metadata.tapRatingOpensReviews)
            } header: {
                FilmSectionHeader("Ratings")
            }
            Section {
                RatingIconPackField(url: $model.settings.metadata.ratingIconPackURL)
            } header: {
                FilmSectionHeader("Rating Icons")
            } footer: { FilmFooter {
                Text("Custom icons for the ratings row on detail pages: a URL to a JSON array of {\"name\", \"url\"}. Names: imdb, tomatometer, popcornmeter, metacritic, tmdb, letterboxd, trakt, mal.")
            } }
        }
    }

    static let languages: [(String, String)] = [
        ("en-US", "English"), ("en-GB", "English (UK)"), ("es-ES", "Spanish"), ("es-MX", "Spanish (Latin America)"), ("fr-FR", "French"),
        ("de-DE", "German"), ("it-IT", "Italian"), ("pt-BR", "Portuguese (Brazil)"), ("pt-PT", "Portuguese"), ("nl-NL", "Dutch"),
        ("sv-SE", "Swedish"), ("da-DK", "Danish"), ("nb-NO", "Norwegian"), ("fi-FI", "Finnish"), ("pl-PL", "Polish"), ("ru-RU", "Russian"),
        ("tr-TR", "Turkish"), ("ja-JP", "Japanese"), ("ko-KR", "Korean"), ("zh-CN", "Chinese (Simplified)"), ("zh-TW", "Chinese (Traditional)"),
        ("hi-IN", "Hindi"), ("ta-IN", "Tamil"), ("te-IN", "Telugu"), ("ar-SA", "Arabic"), ("he-IL", "Hebrew"),
    ]

    static let regions = ["US", "CA", "GB", "IE", "AU", "NZ", "IN", "DE", "FR", "ES", "IT", "NL", "SE", "NO", "DK", "FI", "BR", "MX", "JP", "KR"]
}

/// Tick a score to show it, drag to reorder (always in edit mode on iPhone and iPad); Apple TV and the Mac also get Move Up / Move Down.
struct RatingsShownView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let shown = model.settings.metadata.ratingsShown
        // Hidden scores sit below the shown ones, so a drag only ever reorders what's on screen.
        let ordered = shown + RatingSource.allCases.filter { !shown.contains($0) }
        FilmList {
            Section {
                ForEach(ordered) { source in
                    row(source, shown: shown)
                }
                .onMove { from, to in
                    var moved = ordered
                    moved.move(fromOffsets: from, toOffset: to)
                    model.settings.metadata.ratingsShown = moved.filter { shown.contains($0) }
                }
            } footer: { FilmFooter {
                Text("A title's page shows the first three of these that have a score. MyAnimeList has no score source yet.")
            } }
            Section {
                Button("Reset to Default") { model.settings.metadata.ratingsShown = RatingSource.allCases }
                    .disabled(shown == RatingSource.allCases)
            }
        }
        .flowPageTitle("Ratings Shown")
        #if os(iOS)
        .environment(\.editMode, .constant(.active))
        #endif
    }

    private func row(_ source: RatingSource, shown: [RatingSource]) -> some View {
        let isShown = shown.contains(source)
        return Button { toggle(source) } label: {
            HStack {
                Text(source.title)
                Spacer()
                if isShown { Image(systemName: "checkmark").foregroundStyle(Platform.isTV ? Color.primary : Theme.Palette.spot) }
            }
            .contentShape(Rectangle())
        }
        #if !os(tvOS)
        .buttonStyle(.plain)
        #endif
        .accessibilityAddTraits(isShown ? .isSelected : [])
        #if !os(iOS)
        .contextMenu {
            Button("Move Up", systemImage: "arrow.up") { move(source, by: -1, in: shown) }
                .disabled(shown.first == source || !isShown)
            Button("Move Down", systemImage: "arrow.down") { move(source, by: 1, in: shown) }
                .disabled(shown.last == source || !isShown)
        }
        #endif
    }

    private func toggle(_ source: RatingSource) {
        if model.settings.metadata.ratingsShown.contains(source) {
            model.settings.metadata.ratingsShown.removeAll { $0 == source }
        } else {
            model.settings.metadata.ratingsShown.append(source)
        }
    }

    #if !os(iOS)
    private func move(_ source: RatingSource, by offset: Int, in shown: [RatingSource]) {
        guard let index = shown.firstIndex(of: source), shown.indices.contains(index + offset) else { return }
        var moved = shown
        moved.swapAt(index, index + offset)
        model.settings.metadata.ratingsShown = moved
    }
    #endif
}

/// The icon pack URL as a text field. Edits are kept as typed and only applied once they parse, so a stray space doesn't clear the field.
struct RatingIconPackField: View {
    @Binding var url: URL?
    @State private var text = ""

    var body: some View {
        TextField("Icon pack JSON URL (optional)", text: $text)
            .autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.never)
            .keyboardType(.URL)
            #endif
            .onAppear { text = url?.absoluteString ?? "" }
            .onChange(of: text) { _, new in
                let trimmed = new.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty {
                    url = nil
                } else if let parsed = URL(string: trimmed), parsed.scheme != nil {
                    url = parsed
                }
            }
    }
}


/// The TMDB key, optional: Marquee works from the servers' own metadata without one. The key is checked with TMDB before
/// it's saved, so a mistyped one never quietly turns the catalogue off.
struct TMDBKeySection: View {
    @Environment(AppModel.self) private var model
    @State private var entry = ""
    @State private var checking = false
    @State private var problem: String?
    @State private var confirmsRemoval = false

    private var saved: String? { model.credentials.tmdbAPIKey?.nonEmpty }

    var body: some View {
        Section {
            if saved != nil {
                LabeledContent("TMDB API Key", value: "Saved")
                    .accessibilityIdentifier("tmdb-key-saved")
                Button("Remove Key", role: .destructiveRow) { confirmsRemoval = true }
                    .confirmationDialog("Remove the TMDB key?", isPresented: $confirmsRemoval, titleVisibility: .visible) {
                        Button("Remove Key", role: .destructive) { model.credentials.tmdbAPIKey = nil }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("Explore, trending titles and cast pages need it. You can add it again here.")
                    }
            } else {
                SecureField("TMDB API Key", text: $entry, prompt: Text(BundleKeys.tmdb == nil ? "v3 key or v4 read token" : "Using built-in key"))
                    .accessibilityIdentifier("tmdb-key-field")
                    .onSubmit { Task { await check() } }
                Button {
                    Task { await check() }
                } label: {
                    HStack { Text("Check and Save"); if checking { Spacer(); ProgressView() } }
                }
                .disabled(entry.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || checking)
                #if os(tvOS)
                TVSettingsWebLink(title: "Get a free key at themoviedb.org", url: URL(string: "https://www.themoviedb.org/settings/api")!)
                #else
                Link("Get a free key at themoviedb.org", destination: URL(string: "https://www.themoviedb.org/settings/api")!)
                #endif
            }
            if let problem {
                Text(problem).foregroundStyle(Theme.Palette.red).accessibilityIdentifier("tmdb-key-problem")
            }
        } header: {
            FilmSectionHeader("TMDB")
        } footer: { FilmFooter {
            Text("Optional. A free TMDB key adds trending titles, Explore, release calendars, cast pages and recommendations. Get one at themoviedb.org → Settings → API.")
        } }
    }

    private func check() async {
        let key = entry.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        checking = true
        defer { checking = false }
        do {
            _ = try await TMDBClient(credential: key, http: model.http).genres(.movie)
            problem = nil
            entry = ""
            model.credentials.tmdbAPIKey = key
        } catch FlowError.unauthorized {
            problem = "TMDB didn't accept that key. Check it at themoviedb.org → Settings → API and try again."
        } catch {
            problem = "Couldn't reach TMDB to check the key. Check your connection and try again."
        }
    }
}
