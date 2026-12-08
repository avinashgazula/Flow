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
            Section(film: "Typefaces") {
                Text("Marquee is set in San Francisco, Apple's system typeface. The faces the Typeface and Titles settings offer are bundled under the SIL Open Font License 1.1, which lets them be used, studied, changed and shared, but not sold on their own. Inter: Copyright 2020 The Inter Project Authors (github.com/rsms/inter). Geist: Copyright 2024 The Geist Project Authors (github.com/vercel/geist-font). Manrope: Copyright 2018 The Manrope Project Authors (github.com/googlefonts/manrope). Archivo: Copyright 2020 The Archivo Project Authors (github.com/Omnibus-Type/Archivo). Onest: Copyright 2021 The Onest Project Authors (github.com/googlefonts/onest). Host Grotesk: Copyright 2023 The Host Grotesk Project Authors (github.com/Element-Type/HostGrotesk). TikTok Sans: Copyright 2024 TikTok Inc. (github.com/tiktok/TikTokSans). Atkinson Hyperlegible Next: Copyright 2020-2024 The Atkinson Hyperlegible Next Project Authors (github.com/googlefonts/atkinson-hyperlegible-next). Special Gothic: Copyright 2023 The Special Gothic Project Authors (github.com/AlistairMcCready/Special-Gothic). Mona Sans: Copyright 2022 The Mona Sans Project Authors (github.com/github/mona-sans), with Reserved Font Name \"Mona\". Familjen Grotesk: Copyright 2021 The Familjen Grotesk Project Authors (github.com/Familjen-Sthlm/Familjen-Grotesk). Schibsted Grotesk: Copyright 2023 The Schibsted-Grotesk Project Authors (github.com/schibsted/schibsted-grotesk). Zalando Sans: Copyright 2025 The Zalando Sans Project Authors (github.com/zalando/sans), with Reserved Font Name \"Zalando\". Mona Sans and Zalando Sans are bundled exactly as published; the others are cut to the weights and scripts Marquee uses, and Schibsted Grotesk's tabular figures are limited to the digits. Each licence is bundled with its font.")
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
            #if os(iOS)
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
                Text("About always lists the release date, runtime, director and rating at the foot of the page; this adds status, language, country, budget, revenue and production companies. Where to Watch shows streaming, rent and buy availability (JustWatch via TMDB). Reviews shows TMDB and Trakt reviews. Episode Spoilers off blurs the stills of aired episodes you haven't watched. Specials Season adds season 0 to a show's seasons.")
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
                Text("Content shelves such as Trending hold this many titles; on Apple TV a Show All poster follows them, opening the whole list. Upcoming lists the next episode of shows you're caught up on, with its air date. Watchlist premieres add new seasons and unreleased films from your watchlist, dated by their digital or theatrical release.")
            } }
            Section {
                Toggle("Show Release Year", isOn: $model.settings.general.showReleaseYear)
                Toggle("Show Titles Under Posters", isOn: $model.settings.general.showPosterTitles)
                Toggle("Show Episodes Left", isOn: $model.settings.general.showEpisodesRemaining)
            } header: {
                FilmSectionHeader("Posters")
            } footer: { FilmFooter {
                Text("The year appears under the title, or alone when titles are hidden. Show Episodes Left adds watched/aired counts such as 3/10 to series posters and \"6 episodes left\" to Continue Watching cards.")
            } }
            Section {
                FilmPicker("Text Size", selection: $model.settings.general.detailTextSize) {
                    ForEach(DetailTextSize.allCases) { Text($0.title).tag($0) }
                }
            } header: {
                FilmSectionHeader("Display")
            } footer: { FilmFooter {
                Text("Adjusts the size of titles, synopsis and other text on detail screens.")
            } }
            // Next to Display, which sets the size of the same text; five rows beside Appearance pushed the shelf toggles out of reach of the UI tests.
            TypefaceSection()
            #if os(iOS)
            Section {
                Toggle("Haptics", isOn: $model.settings.general.haptics)
            }
            #endif
            Section(film: "About") {
                NavigationLink("Open Source Licences") { LicencesView() }
            }
        }
    }
}

struct PlaybackSettingsView: View {
    @Environment(AppModel.self) private var model

    /// The viewer's first or second subtitle language, which live in one list with Subtitles' other choices.
    private func subtitleLanguage(at index: Int) -> Binding<String> {
        Binding(
            get: {
                let languages = model.settings.subtitles.preferredLanguages
                return index < languages.count ? languages[index] : ""
            },
            set: { value in
                var languages = model.settings.subtitles.preferredLanguages
                if value.isEmpty {
                    if index < languages.count { languages.remove(at: index) }
                } else if index < languages.count {
                    languages[index] = value
                } else {
                    languages.append(value)
                }
                model.settings.subtitles.preferredLanguages = languages
            })
    }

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
                Text("Sources above the resolution are hidden from the picker, whatever your source ordering. Resolution on Cellular applies instead on cellular data, a personal hotspot or Low Data Mode. With HDR When Available off, a source's SDR version comes before its HDR one.")
            } }
            Section {
                Toggle("Never Use Dolby Vision", isOn: $model.settings.playback.neverUseDolbyVision)
                Toggle("Convert Profile 7 to Profile 8.1", isOn: $model.settings.playback.convertDolbyVisionProfile7)
                    .disabled(model.settings.playback.neverUseDolbyVision)
            } header: {
                FilmSectionHeader("Dolby Vision")
            } footer: { FilmFooter {
                Text("Never Use Dolby Vision plays its HDR10 picture instead (profile 5, which has none, still plays as Dolby Vision). Profile 7, from UHD Blu-ray remuxes, can't play as Dolby Vision on Apple devices; converting keeps the HDR10 picture and the Dolby Vision metadata for each shot, as profile 8.1. Off plays it as plain HDR10. Applies to MKV files Marquee plays itself.")
            } }
            Section(film: "Loading Screen") {
                Toggle("Show Progress Bar", isOn: $model.settings.playback.showLoadingProgress)
            }
            #if !os(tvOS)
            Section {
                Toggle("Show X-Ray When Paused", isOn: $model.settings.playback.xrayWhenPaused)
            } header: {
                FilmSectionHeader("X-Ray")
            } footer: { FilmFooter {
                Text("X-Ray shows the cast and crew, jumps to scenes, and names who's in the scene from the last few minutes of dialogue: from the subtitles on screen, or a file fetched for X-Ray from your subtitle services. Open it any time with the X-Ray button.")
            } }
            #endif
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
            } footer: { FilmFooter {
                Text("Up Next counts down as the credits start, or, with Wait for the Episode to End, so the next one begins as this one finishes.")
            } }
            Section {
                FilmPicker("Intro", selection: $model.settings.playback.skipIntro) { ForEach(SkipBehaviour.allCases) { Text($0.title).tag($0) } }
                FilmPicker("Recap", selection: $model.settings.playback.skipRecap) { ForEach(SkipBehaviour.allCases) { Text($0.title).tag($0) } }
                FilmPicker("Credits", selection: $model.settings.playback.skipCredits) { ForEach(SkipBehaviour.allCases) { Text($0.title).tag($0) } }
            } header: {
                FilmSectionHeader("Skip Segments")
            } footer: { FilmFooter {
                Text("Segments come from your media server (Jellyfin media segments, Plex markers), IntroDB, PublicMetaDB or the file's chapter names.")
            } }
            Section {
                Toggle("Post-Credits Scene Alert", isOn: $model.settings.playback.postCreditsAlert)
                Toggle("Because You Watched", isOn: $model.settings.playback.becauseYouWatched)
            } header: {
                FilmSectionHeader("Films")
            } footer: { FilmFooter {
                Text("When a film has a scene during or after its credits, Marquee says so as they begin and won't skip them by itself. Because You Watched suggests what to watch next as the credits roll, and when the film ends.")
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
                FilmPicker("Audio Language", selection: Binding(get: { model.settings.playback.preferredAudioLanguage ?? "" }, set: { model.settings.playback.preferredAudioLanguage = $0.isEmpty ? nil : $0 })) {
                    Text("Default").tag("")
                    ForEach(SubtitleSettingsView.languageOptions, id: \.0) { Text($0.1).tag($0.0) }
                }
                FilmPicker("Audio Fallback", selection: Binding(get: { model.settings.playback.audioFallbackLanguage ?? "" }, set: { model.settings.playback.audioFallbackLanguage = $0.isEmpty ? nil : $0 })) {
                    Text("None").tag("")
                    ForEach(SubtitleSettingsView.languageOptions, id: \.0) { Text($0.1).tag($0.0) }
                }
                FilmPicker("Subtitle Language", selection: subtitleLanguage(at: 0)) {
                    if model.settings.subtitles.preferredLanguages.isEmpty { Text("None").tag("") }
                    ForEach(SubtitleSettingsView.languageOptions, id: \.0) { Text($0.1).tag($0.0) }
                }
                FilmPicker("Subtitle Fallback", selection: subtitleLanguage(at: 1)) {
                    Text("None").tag("")
                    ForEach(SubtitleSettingsView.languageOptions, id: \.0) { Text($0.1).tag($0.0) }
                }
                .disabled(model.settings.subtitles.preferredLanguages.isEmpty)
                FilmPicker("Subtitle Type", selection: $model.settings.subtitles.subtitleType) {
                    ForEach(SubtitleTypePreference.allCases) { Text($0.title).tag($0) }
                }
                FilmPicker("Auto-Select Subtitles", selection: $model.settings.subtitles.autoSelect) {
                    ForEach(AutoSubtitleMode.allCases) { Text($0.title).tag($0) }
                }
                FilmPicker("Anime Audio", selection: $model.settings.playback.animeAudio) {
                    ForEach(AnimeAudio.allCases) { Text($0.title).tag($0) }
                }
            } header: {
                FilmSectionHeader("Language")
            } footer: { FilmFooter {
                Text("Automatic turns subtitles on only when the audio isn't in your subtitle language, such as a foreign-language film: your first language before your second, and a subtitle in the file before an online one. When the audio is in your subtitle language it shows only a forced subtitle from the file, for foreign-language scenes. Always turns them on for everything, Forced Only shows forced subtitles only, Never leaves them off. Audio Language also sorts sources: matching ones come first. For anime, Sub plays Japanese audio with subtitles and Dub plays your audio language without them.")
            } }
            Section {
                Toggle("Remember Tracks for Each Show", isOn: $model.settings.playback.rememberTracksPerShow)
                if !model.settings.playback.showTracks.isEmpty {
                    Button("Forget Remembered Tracks", role: .destructive) { model.settings.playback.showTracks = [:] }
                }
            } header: {
                FilmSectionHeader("Audio")
            } footer: { FilmFooter {
                Text("Pick Japanese audio and English subtitles once, and the rest of the show starts that way.")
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
                Text("Marquee plays MKV files itself by repackaging them on the fly for Apple's player, without re-encoding: HDR, Dolby Vision, Dolby Atmos, embedded and disc subtitles and chapters all come through, and audio Apple's player can't play (DTS, Dolby TrueHD, Opus, Vorbis, uncompressed PCM and more) is decoded to lossless FLAC. Files Apple's player can't play at all (AVI, WMV, FLV, DVD and Ogg files; MPEG-2, VC-1, Xvid, VP8 and VP9 video; 10-bit H.264; soundtracks it can't decode) play in Marquee's built-in decoder, automatically. It gives up Picture in Picture, AirPlay video and Dolby Vision passthrough, so Automatic keeps Apple's player for everything it can play; Always Built-in Decoder sends every file through it.")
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
                Text("Another player gets the stream's link (Infuse also the resume point). Marquee tracks progress only in its own player.")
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
                Text("Aligns out-of-sync subtitles to the dialogue. Turn it on, start playback, and an Auto-sync action appears in the player's subtitle options after a minute of watching. Works with subtitles Marquee loads itself, on files Marquee plays itself (MKVs).")
            } }
            Section {
                ForEach(Self.languageOptions, id: \.0) { code, name in
                    let index = model.settings.subtitles.preferredLanguages.firstIndex(of: code)
                    Button {
                        if let index { model.settings.subtitles.preferredLanguages.remove(at: index) }
                        else { model.settings.subtitles.preferredLanguages.append(code) }
                    } label: {
                        HStack {
                            Text(name).foregroundStyle(Theme.Palette.fg)
                            Spacer()
                            if let index { Text("\(index + 1)").font(Theme.Typeface.micro).foregroundStyle(Theme.Palette.blue) }
                        }
                    }
                }
            } header: {
                FilmSectionHeader("Preferred Languages")
            } footer: { FilmFooter {
                Text("Tap in order of preference. Numbers show the order used to rank search results.")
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
                Text("Sets where season/episode numbering, episode titles, and air dates come from. TVDB matches the numbering most stream sources use, so multi-part premieres and other ordering edge cases line up correctly. Trakt and TMDB use their own ordering. Posters and episode stills always come from TMDB. Takes effect on the next show you open.\n\nAir Dates in My Time Zone shows episodes with a known air time at that time where you are. An air date without a time is always shown as that day.")
            } }
            Section {
                Toggle("Show Unreleased Titles", isOn: $model.settings.metadata.showUnreleasedTitles)
            } header: {
                FilmSectionHeader("Availability")
            } footer: { FilmFooter {
                Text("Switch this off and Marquee uses TMDB release dates to drop titles you can't play yet — a film with only a cinema release, or one that hasn't opened at all — from home shelves, the hero, Show All, Discover and the trending rows.\n\nRows that exist to show what's coming are left alone: watchlists, Continue Watching, Upcoming, Now Playing, Anticipated, calendars, and any Discover shelf you pointed at future dates. Search still finds everything, so you can add a title before it's out.")
            } }
            Section(film: "Source") {
                FilmPicker("Primary Source", selection: $model.settings.metadata.primarySource) {
                    ForEach(PrimaryMetadataSource.allCases) { Text($0.title).tag($0) }
                }
            }
            Section {
                FilmPicker("TMDB Language", selection: $model.settings.metadata.language) {
                    ForEach(Self.languages, id: \.0) { Text($0.1).tag($0.0) }
                }
                FilmPicker("Region", selection: $model.settings.metadata.region) {
                    ForEach(Self.regions, id: \.self) { Text(Locale.current.localizedString(forRegionCode: $0) ?? $0).tag($0) }
                }
                Toggle("Include Adult Titles", isOn: $model.settings.metadata.includeAdult)
            } header: {
                FilmSectionHeader("Language")
            } footer: { FilmFooter {
                Text("Changes the language for titles, descriptions, and other metadata from TMDB. Region sets certifications and streaming providers.")
            } }
            Section {
                OptionalTextField(title: "TVDB API Key", text: $model.credentials.tvdbAPIKey, secure: true, prompt: BundleKeys.tvdb == nil ? "v4 project key" : "Using built-in key")
            } header: {
                FilmSectionHeader("TVDB API Key")
            } footer: { FilmFooter {
                Text("Needed for the TVDB episode source. Without it Marquee falls back to TMDB ordering.")
            } }
            Section {
                Toggle("Prefetch on Detail View", isOn: $model.settings.metadata.prefetchOnDetail)
            } header: {
                FilmSectionHeader("Performance")
            } footer: { FilmFooter {
                Text("Loads sources in the background when you open a detail page so tapping Play is instant. Turn off to save bandwidth on slow connections; Play then fetches sources on demand.")
            } }
            Section {
                FilmPicker("Poster Enhancement", selection: $model.settings.metadata.posterEnhancement) {
                    ForEach(PosterEnhancement.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                OptionalTextField(title: "RPDB API Key", text: $model.credentials.rpdbAPIKey, secure: true)
            } header: {
                FilmSectionHeader("Poster Enhancement")
            } footer: { FilmFooter {
                Text("Draws ratings onto poster art across every shelf, from RatingPosterDB (needs your RPDB key). Applies to newly loaded posters.")
            } }
            Section {
                NavigationLink("Ratings Shown") { RatingsShownView() }
                Toggle("Tap a Rating to Open Its Reviews", isOn: $model.settings.metadata.tapRatingOpensReviews)
            } header: {
                FilmSectionHeader("Ratings")
            } footer: { FilmFooter {
                Text("Ratings Shown picks which scores appear on detail pages and in what order. With Tap a Rating on, each score opens that site's page for the title, in its app if you have it installed.")
            } }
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
                Text("Scores with no value for a title are left out. MyAnimeList has no score source yet.")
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
                if isShown { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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

    private var saved: String? { model.credentials.tmdbAPIKey?.nonEmpty }

    var body: some View {
        Section {
            if saved != nil {
                LabeledContent("TMDB API Key", value: "Saved")
                    .accessibilityIdentifier("tmdb-key-saved")
                Button("Remove Key", role: .destructive) { model.credentials.tmdbAPIKey = nil }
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
                #if !os(tvOS)
                Link("Get a free key at themoviedb.org", destination: URL(string: "https://www.themoviedb.org/settings/api")!)
                #endif
            }
            if let problem {
                Text(problem).foregroundStyle(Theme.Palette.red).accessibilityIdentifier("tmdb-key-problem")
            }
        } header: {
            FilmSectionHeader("TMDB")
        } footer: { FilmFooter {
            Text("Optional. Your servers already describe what they hold. A free TMDB key adds trending titles and Explore, release calendars, cast pages, recommendations and richer artwork. Get one at themoviedb.org → Settings → API. It stays on this device.")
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
