# Marquee

A native media hub for **iPhone, iPad, Mac and Apple TV**, built with SwiftUI.

Marquee puts your movies, shows and live TV in one place. It doesn't host any content. It plays from sources you set up yourself: your Jellyfin, Emby or Plex servers, WebDAV shares, IPTV providers (M3U or W3U playlists, or Xtream Codes) and Stremio-compatible stream add-ons such as AIOStreams. Metadata comes from your servers themselves, or from TMDb and TVDB with a free key. Watch history syncs with Trakt, Simkl, MDBList, PublicMetaDB or just this device, with iCloud keeping your devices in step.

See **[PLAN.md](PLAN.md)** for the full feature list and architecture.

**On the web:** [media.gazula.dev](https://media.gazula.dev) runs Marquee in any modern browser: Home, title pages, Explore, Search, Library, add-ons, Jellyfin/Emby/Plex and the player, including MKV files remuxed in the browser by a Rust/WebAssembly worker. It lives in [`web/`](web/README.md). Marquee's product page is [media.gazula.dev/about](https://media.gazula.dev/about/), a static page in [`web/public/about/`](web/public/about/index.html).

## Highlights

- **Home**: a hero in the shape of a streaming app's (the artwork edge to edge and up under the top bar, fading into the page; the title's logo art over the fade, with one line of facts, a Resume or Play pill, Details and a dot for each title; it turns by itself with a cross-fade, follows a swipe and pauses while you touch it), turning through the top picks from one or two sources (never what you are watching, which is Continue Watching's), Continue Watching with Up Next and episodes-remaining counts, Upcoming episodes and premieres, Streaming Services and Genres folders, "Because You Watched…" recommendations, your media servers' own library rows, and shelves you can configure, reorder, and copy or paste as JSON (trending, popular, TMDb Discover queries, Trakt and MDBList lists, media-server libraries).
- **Explore**: Movies and TV grids with filters for genre, year, release window, rating, language and streaming service.
- **Library**: Watchlist, Watch History, Favourites, Downloads (on Wi-Fi unless you allow mobile data, played first wherever you press Play, and at the top of Home when you're offline; optionally deleting watched episodes and fetching the next one), followed Sports teams, **Stats** (watch time, top genres, most-watched shows, streaks) and **Upcoming**, a day-by-day calendar of new episodes and releases from the shows and films you follow, any of which can go into Apple Calendar.
- **Live TV**: channel search, categories and languages with their channel counts, favourites, and a timeline guide with a live "now" line and programme details, fed by XMLTV or Xtream. Swipe (or press the arrow keys on a Mac) to change channels without leaving the player, with now-and-next and a progress bar for what's on. Playlists behind a username and password work, and a W3U list's channels that are only web pages open in a page of their own (on Apple TV, as a code to scan with a phone).
- **Search**: movies, shows and people, with a top-result card, genre browsing and recent searches.
- **Detail pages**: ratings from IMDb, Rotten Tomatoes, Popcornmeter, Metacritic, TMDb, Letterboxd and Trakt. Cast, trailers, seasons and episodes (TVDB numbering by default), Shuffle, Rewatch, labelled buttons for watched, watchlist, favourite, download and share, your own star rating (sent to Trakt or Simkl), Where to Watch (streaming, rental and purchase options from JustWatch via TMDb), an About section (status, country, budget, revenue, production companies), reviews from TMDb and Trakt with spoiler tags, a Request button for Seerr, Overseerr or Jellyseerr when a title isn't on your servers, optional episode-spoiler blurring, and adjustable text size.
- **Source picker**: gathers results from every provider in parallel. Categories and providers are ordered, there are optional sort rules, filters and a result cap, and the add-on text and badges are parsed. A video that turns out to be an add-on's error slate is treated as a failed source and the next one is tried; see [docs/SOURCE_LINKS.md](docs/SOURCE_LINKS.md).
- **Player**: resume, skip intro, recap and credits (from Jellyfin media segments, Plex markers, IntroDB, PublicMetaDB or MKV chapter names), a Playback Info panel, an Up Next card with a countdown ring (or one that waits for the episode to end), a heads-up when a film has a scene during or after its credits, "Because You Watched" suggestions as a film's credits roll and when it ends, double-tap to skip on iPhone, scrobbling, subtitle search (OpenSubtitles, SubDL, Wyzie, SubSource), AirPlay and Picture in Picture.
- **X-Ray**: pause (or tap X-Ray) and a panel opens beside the picture with the episode's cast and guest stars, the crew and the film's scenes. **In This Scene** names who's around from the last three minutes of dialogue, matching characters' names and speaker labels in the subtitles on screen, or in a hearing-impaired file fetched quietly when none are showing. Tap anyone for their biography, age and other work.
- **Shazam**: Identify Song names the music that's playing. For MKVs Marquee hands Shazam the soundtrack straight from its remuxer, so it works with headphones in; plain files are read directly, and only HLS streams fall back to the microphone. The song card links to Apple Music and adds to My Shazam, and X-Ray keeps a list of the songs found, each one a tap from where it played.
- **Watching aids**: What Did They Say? (hold the back button) replays the last ten seconds with subtitles on just for that stretch; hold the picture for 2× on iPhone and iPad; Marquee asks Are You Still Watching? after a few episodes play untouched; and the sleep timer fades the sound out.
- **Player controls (Apple TV)**: the tvOS system player's transport, Siri Remote gestures, audio and subtitle selection, and chapter navigation. Skip and Play Next appear in the system player when available. Press Down for Info, Subtitles and Chapters.
- **Player controls (iPhone and iPad)**: an options panel for audio, subtitles, source (switch mid-film without losing your place), speed, sleep timer, chapters and zoom; an episode shelf for shows; skip segments and chapters marked on the scrubber; a volume slider; and Advanced Options for subtitle delay, size, colour, background and position, plus Volume Boost, which raises quiet Dolby Digital (Plus) soundtracks in MKVs by the headroom their mix leaves.
- **External players**: Infuse, VLC, Outplayer, SenPlayer, VidHub, CineUltra and Moon Player on iPhone and iPad; Infuse, VidHub, IINA and mpv on the Mac. Marquee passes the resume position where the player accepts one.
- **Dolby Vision**: profiles 5 and 8 play as Dolby Vision; UHD Blu-ray profile 7 is converted to 8.1 on the fly (each frame's RPU rewritten, the enhancement layer dropped, the per-shot metadata kept), or everything can play as HDR10.
- **Subtitles** include a live preview for font, size, weight, colour, edge style, background, position and sync offset. On Apple TV, open Settings → Subtitles → Appearance. On Mac, the player’s Options menu also has a Subtitle Style submenu. Marquee supports ASS/SSA styling, language and forced-only selection, SDH preference, anime Sub/Dub rules, and Auto-sync (beta) for MKV dialogue.
- **Ratings and posters**: choose and order the ratings shown, tap one to open that site's reviews, use a custom icon pack, or swap posters for RatingPosterDB's rated artwork.
- **Settings in depth**: tab order, Paper or Ink app icon, notifications for new episodes and followed teams' matches, score-spoiler hiding, Resolution on Cellular, an SDR preference, download size and resolution limits with automatic source choice, source prefetching on detail pages, audio and subtitle language fallbacks, sources sorted by audio language, Play From This Library Only, per-domain iCloud sync status with storage use, granular cache and progress resets, tracking-data export, and a sync-issue readout for Trakt and Simkl.
- **MKV playback**: Matroska files play in Apple's own player. Marquee remuxes them on the device, without re-encoding, into HLS served from a loopback address.
  - Codecs: H.264, HEVC (HDR10, and Dolby Vision profiles 5 and 8; profile 7 plays as HDR10), AV1 (on devices with an AV1 decoder), AAC, Dolby Digital (Plus) with Atmos, FLAC and MP3, plus every audio codec Apple's player can't play: DTS (including DTS-HD Master Audio), Dolby TrueHD, Opus, Vorbis, MP2, ALAC, WavPack, TTA, Windows Media Audio, ADPCM and uncompressed PCM (8 to 32 bits, any sample rate, up to 8 channels). Marquee decodes them on the device (FFmpeg, and its own code for PCM) and hands them over as lossless FLAC, so seeking stays gap-free and a track that plays as it is is never converted.
  - Every audio track, text subtitles and chapters come through, plus Blu-ray and DVD picture subtitles (PGS and VobSub), which Marquee draws itself.
  - Scrubbing previews on Apple TV, iPhone and iPad.
  - Each file's index is cached, so reopening it is quick.
- **Sync**: Trakt sign-in (PKCE on iPhone, iPad and Mac, a device code on Apple TV; no client secret needed) or Simkl device sign-in, iCloud key-value sync (removals sync too, so something taken off a list stays off on every device), and Share/Import Setup by file, link or QR code.
- **Marquee Accounts**: one 16-digit number keeps settings and library the same on the website and every app (see docs/SYNC.md). On the website, Settings → Account → Use This Account in the App shows a link and QR code that log an iPhone, iPad or Mac in without typing the number or the server.
- **System**: a Continue Watching widget on iPhone and iPad, an Apple TV Top Shelf (Continue Watching with progress, and your Watchlist), Spotlight indexing, Handoff, `flow://` deep links, and Shortcuts/Siri actions for Continue Watching, Upcoming and Search. The widget and Top Shelf read a snapshot shared through the `group.<bundle id>` App Group, so enable App Groups for your team when you sign the app.
- **Welcome**: a new viewer connects their own server first, with no developer key: Jellyfin by Quick Connect (a code approved from a phone already signed in, the easy way on Apple TV) or a password, Emby by password, Plex by a code at plex.tv/link (with a QR code, and a button that opens the link on iPhone, iPad and Mac). Errors say which of five things went wrong: nothing at the address, something there that isn't a media server, a wrong password, a code that ran out, or Quick Connect turned off.
- **Without a TMDB key**: Home, title pages (overview, cast, genres, artwork, seasons and episodes), Search, Continue Watching and Next Up all come from the server's own metadata. Explore, the release calendar and people's pages say calmly that they need a key. Add one later in Settings → Metadata and everything lights up without a relaunch.

## Project layout

```
web/               Marquee for the web (React, TanStack Router and Query, a Rust/WASM Matroska remuxer)
Packages/FlowKit   Platform-independent core: models, API clients, parsers, ranking, sync (unit-tested, builds on Linux too)
Flow/              SwiftUI app shared by the iOS, macOS and tvOS targets
Widgets/           WidgetKit extension (iOS): Continue Watching
TopShelf/          Top Shelf extension (tvOS)
Shared/            The snapshot the app writes for its extensions
scripts/           sim.sh (build, run and screenshot in the simulators) and the screenshot tour used by CI
docs/              TEST_PLAN.md: what to test and improve, screen by screen
project.yml        XcodeGen spec for Marquee.xcodeproj
Config/            Build settings and optional baked-in API keys
```

## Getting started

Requires Xcode 16 or later. The apps target iOS 17, macOS 14 and tvOS 17.

1. Open `Marquee.xcodeproj`. If you change `project.yml`, regenerate it with `brew install xcodegen && xcodegen generate`.
2. Optionally copy `Config/Secrets.example.xcconfig` to `Config/Secrets.xcconfig`. Set your bundle ID, team and any default API keys there. This file is git-ignored.
3. Choose the **Marquee-iOS**, **Marquee-macOS** or **Marquee-tvOS** scheme and run it.
4. On first launch Marquee asks you to connect your Jellyfin, Emby or Plex server. A TMDb API key (free at themoviedb.org) is optional and goes in Settings → Metadata; everything else is optional too and lives in Settings.

iCloud sync uses the iCloud key-value store entitlement, which needs a paid developer team. With a free personal team, delete the `com.apple.developer.ubiquity-kvstore-identifier` entitlement and Marquee keeps your data on the device.

### Optional services

| Service | What it enables | Where to set it |
|---|---|---|
| Trakt / Simkl | Tracking, watchlist, scrobbling, lists | Settings → Account (needs your own OAuth client ID; Trakt needs no secret, just the redirect URI `flow://trakt-callback` on its app) |
| TVDB | TVDB episode ordering | Settings → Metadata |
| MDBList | Ratings row, list shelves, optional tracking | Settings → Account → API Keys |
| IntroDB / PublicMetaDB | Skip segments, tracking | Settings → Account → API Keys |
| OpenSubtitles / SubDL / SubSource | Subtitle search (Wyzie needs a free key from store.wyzie.io/redeem) | Settings → Account → API Keys |

## App Store archive

See [Marquee App Store builds](docs/APP_STORE.md) for signing, privacy and review setup.

## Install with AltStore

Each release's `Marquee-iOS.ipa` is unsigned, so install it with a tool that signs it with your own Apple ID. In AltStore or SideStore, open Sources, tap the plus and add this source once:

```
https://raw.githubusercontent.com/avinashgazula/Flow/altstore/source.json
```

Every new release then shows up under Updates. Marquee also looks for a new version once a day by itself and offers to open it in AltStore, SideStore or FlareStore, whichever is installed (Settings → About). On Apple TV it shows a code for the release page, and on the Mac a download. AltStore installs iPhone and iPad apps only: the Apple TV and Mac builds are on the [releases page](https://github.com/avinashgazula/Flow/releases). The release workflow keeps the source current (`scripts/altstore-source.py`, on the `altstore` branch), and `python3 scripts/test_altstore_source.py` tests it.

## Testing in the simulators

`scripts/sim.sh run ios` builds Marquee and launches it in an iPhone simulator, signed in to Jellyfin's public demo server (`ipad`, `tvos` and `mac` work too; `--real` uses your own keys). `scripts/sim.sh shot`, `open` and `logs` take screenshots, follow `flow://` links and stream the log. `CLAUDE.md` is the guide for working on Marquee with Claude Code, and `docs/TEST_PLAN.md` is the full test-and-improve checklist.

## Tests

```
cd Packages/FlowKit && swift test
```

`scripts/test-all.sh` runs every check on a Mac. A push runs the FlowKit tests on Linux in CI (`.github/workflows/ci.yml`), and a pull request builds all three apps there too.

Set `TEST_RUNNER_MARQUEE_UI_ANIMATIONS=1` when running `scripts/ui-test.sh ios` (or `ipad` or `tvos`) to exercise transitions with motion enabled. Use the Animation Hitches template in Instruments on a supported device to measure native frame pacing during those same interactions.

## Notes

- Apple's player can't play VP9 video from these files, and an MKV soundtrack with more than 8 channels, or one Marquee has no decoder for, is skipped: Marquee says so and prefers sources whose soundtrack plays. Opus, Vorbis and PCM audio play, because Marquee decodes them (Settings → Playback → Decode Audio Apple Can't Play). Media servers are asked for HLS when direct play isn't possible. On iPhone, iPad and Mac, MKV files can also go to an external player (Settings → Playback).
- The PublicMetaDB and IntroDB base URLs are configurable because deployments differ.

## Third-party software

Marquee is set in Bricolage Grotesque (The Bricolage Grotesque Project Authors), in the apps and on the website, bundled under the SIL Open Font License 1.1 with the licence beside the files (`Flow/Resources/Fonts`, `web/public/fonts`); `scripts/build-fonts.py` makes the cuts from Google Fonts' own file. Codes are in SF Mono in the apps and Ioskeley Mono (SIL OFL 1.1) on the website.

Marquee's built-in decoder for files Apple's player can't play is [mpv](https://mpv.io)'s libmpv, through
[MPVKit](https://github.com/mpvkit/MPVKit) 1.1.0-n9.0.2 (its LGPL product, never the GPL one). That brings
[FFmpeg](https://ffmpeg.org) n9.0.2 (LGPL 2.1 or later), libass, libplacebo, MoltenVK, dav1d, FreeType, HarfBuzz, FriBidi,
GnuTLS, libbluray and lcms2, all LGPL or more permissive; no GPL or non-free parts. The same FFmpeg decodes DTS, Dolby
TrueHD, Opus, Vorbis, MP2, ALAC, WavPack, TTA and Windows Media audio for the MKV remuxer (`Packages/FlowDecoders` only carries its headers; the old standalone build in
`Packages/FlowDecoders/FFmpegDecoders` is no longer linked, since two copies of FFmpeg clash). Because Marquee's
source is public, the app can be relinked against modified versions of these libraries. The licences appear in
the app under Settings → General → Open Source Licences, and **Decode Audio Apple Can't Play** in Playback settings
turns that decoding off.

What plays where: Apple's player plays MP4, MOV, HLS and TS directly, and MKV/WebM through the on-device remux. The
built-in decoder takes AVI, WMV/ASF, FLV, RealMedia, VOB/MPEG-PS and Ogg files; video in MPEG-2, VC-1, Xvid/DivX, VP8,
VP9, 10-bit H.264, and AV1 on devices with no AV1 decoder; and files whose only soundtrack Apple's player can't decode.
It takes over by itself ("Playing with Marquee's built-in decoder"), or for everything with Settings → Playback →
Player Engine → Always Built-in Decoder. It gives up Picture in Picture, AirPlay video and Dolby Vision passthrough
(HDR is tone mapped to SDR), and X-Ray's picture matching and scrub previews.

On the website, a second FFmpeg 7.1.1 build (`web/scripts/build-media-engine.sh`, `web/src/lib/media/pkg/`) reads AVI, MPEG-TS, WMV, FLV and other containers, converts sound a browser can't play, and (a second module) decodes pictures it can't, which the browser then encodes again as H.264 (MPEG-2, Xvid, WMV, 10-bit H.264, HEVC without a decoder; not 4K or HDR); it is LGPL 2.1 too, with no GPL or non-free part, and is listed under Settings → About → Open Source Licences.

