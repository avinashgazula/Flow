# Marquee test and improvement playbook

For Claude Code (or anyone) on a Mac with Xcode. Read `CLAUDE.md` first for commands and rules.
This is the list of what to check, screen by screen and platform by platform, plus what has never
been seen on a real device. Then comes how to turn findings into improvements.

## The loop

Work one area at a time:

1. **Build and launch.** `scripts/sim.sh run ios` (then `ipad`, `tvos`, `mac`). Use your own
   server (`--real`, read-only) wherever it can be reached: the public demo server has only plain MP4 files.
2. **Walk it.** Go through the checks below for that area. Screenshot each state
   (`scripts/sim.sh shot <platform> <area>-<state>`) and Read the image. Watch `scripts/sim.sh logs`
   for errors.
3. **Write down findings** before fixing anything. For each one, record:
   - what happens and what should happen
   - the platform
   - the steps to reproduce
   - its severity:
     - **crash / data loss** (fix first)
     - **broken** (something doesn't work)
     - **wrong** (it works, but confusingly)
     - **polish** (spacing, wording, motion)
4. **Fix** in small commits. Logic fixes go in FlowKit with a test.
5. **Check the fix** on screen on every platform the change touches, with a before/after screenshot
   pair. Run `swift test` and build all three schemes.
6. When an area is clean, **look for improvements**: what would make it feel like Apple shipped it?
   Fewer taps, clearer words, better defaults, smoother motion, nicer empty and error states.

Report at the end of a session:
- What you tested, on which platforms.
- What you found and what you fixed, with screenshots.
- What's still open, and why.

## Data modes and accounts

| Mode | How | Good for |
|---|---|---|
| Public demo server | default (`-FlowTestServer YES`) | UI, layout, navigation and playing one plain MP4 per film. No MKV, HDR, subtitles or Live TV (`-FlowTestPlaylist <address>` adds channels) |
| Real data | `--real`, TMDb key at onboarding or in `Config/Secrets.xcconfig` | Real catalogue, search, people, ratings, subtitles search, Shazam, X-Ray "In This Scene" |
| Real sources | Settings → Media Servers / Sources / Live TV | Source picker ranking, MKV remux of real files, Dolby Vision, DTS/TrueHD, server progress |
| Tracking | Settings → Account (Trakt/Simkl need your own OAuth client in Secrets.xcconfig) | Scrobbling, watchlist sync, ratings, Up Next |

Account caveats:
- iCloud needs a paid team: the KV-store entitlement.
- ShazamKit has to be enabled as an App Service on the app identifier in the developer portal.
- Widgets and Top Shelf need App Groups.

The simulator has no microphone input by default, and Apple TV has no microphone at all.

## Areas

Platforms: **i** iPhone, **P** iPad, **M** Mac, **T** Apple TV. Unmarked means all.

### Onboarding

- Welcome over the poster wall. The TMDb key field validates and shows a clear error for a bad key.
- "I have a setup from another device" (Import Setup) works.
- Fresh install (`sim.sh reset`), then launch: nothing from the previous install leaks through.

### Home

The Film Stock design (October 2026): `web/DESIGN.md` records its rules, and the same palette and
pieces are in Theme.swift natively.

- **No greeting or date:** the lead is followed straight by Up Next and the shelves, one section gap
  (`Theme.Space.section`, 32 pt; 64 on Apple TV) between each, no rules.
- **Shelves:** each titled in Plex Sans semibold (21 pt on a phone, 24 elsewhere) with a chevron; the title is the See
  All link (VoiceOver: "See All Trending Movies"). Every poster in a row and in every grid is the same size: 2:3
  artwork in a 1 px frame, one line of facts, one line of title cut with "…". Cards are `Theme.Space.card` apart.
- **Lead:** a streaming app's hero (`HomeView`'s `LeadCarousel`): the backdrop edge to edge and up under the bar,
  fading into the page; over the fade the title's logo (its name in Archivo capitals when there is none), one line of facts ("S3 E7 · 18m left" for something started,
  "Drama · 2008 · TV-MA" otherwise), a Resume (or Play) pill, a round Details and dots. Height: phone about 68% of the
  window, iPad and Mac 16:9 up to 75%, Apple TV 78%. Words centred on a phone, lower left from 640 pt.
  - Turns by itself with a cross-fade (not with Reduce Motion or VoiceOver, and not while scrolling, touching,
    pointing or focused); a swipe follows the finger and a short slow drag settles back; the glyph at the end of the
    dots stops and restarts the turning. Look for: the logo readable on bright and dark art in light and dark mode
    (a light logo on a light page is flipped), the picture under the status bar with the bar's buttons legible, no seam
    where the fade meets the page, the dots centred under the buttons.
  - T: Resume is focused on arrival and the first shelf peeks under the lead. Down from the buttons reaches the dots;
    Left and Right there turn the carousel and Select stops or restarts the turning; focus is always visible.
- **Up Next:** framed stills with the same strips. On a wide window (P, M from 760 pt, T always)
  they sit beside the lead, in one or two columns; otherwise they form a row below it.
  - Progress agrees everywhere. After playing, Home, Library and the title page show the same time
    left, and the perforations match it (the tour's `home-after-playback` step shows this).
  - iOS 27: swipe for Watched and Remove; Remove asks first. The long-press menu still offers Go to
    Details, Mark as Watched and Remove.
  - "Skip Details on Continue Watching" plays directly.
- **Other shelves:** posters at one fixed size; Upcoming, Streaming Services and Genres folders, Because
  You Watched, media server rows, custom Discover shelves. Shelves load lazily, show placeholders and
  never jump.
- **Mac:** hovering a row shows paging arrows.
- **Apple TV:** Settings is the last tab. Something is always visibly focused.
- **Pull to refresh** (i, P). iOS 27: the navigation bar shrinks on scroll; Settings stays pinned.
- **Yellow is earned:** only the next action, focus, the current selection, watched perforations and
  time left. Toolbar icons are paper.

### Detail page

- **Header:** opens as Home's lead does (`TitleHero` parts in DetailView): the backdrop edge to edge under the bar,
  the logo (or the name in Archivo) over the fade, then one line of facts with the certification in an outlined badge.
  - Ratings in one row of equal columns, mark and score, no boxes (iPhone: four to a line, shared evenly, so seven
    are four and three). Tapping one opens that site's reviews (not on T).
  - Three lines of synopsis with More (which also shows the tagline).
  - Play or Resume naming the right episode ("RESUME S03E07", the code muted), then round buttons of one height.
    On iPhone the Play row is on the first screen.
  - "Your Rating" stars appear on watched titles. Tapping a star sets it; tapping the same star clears it.
- **Actions:** round buttons with spoken labels: Add to Watchlist, Mark Watched, and on iPad Trailer and Favourite;
  everything else (Trailer and Favourite on iPhone, Download, Shuffle Play, Rewatch, Share) is under More (i, P).
  The Mac and Apple TV have no More and show every action as a button.
  - Focused buttons turn blue on T; Down from the tab bar lands on Play.
  - Share opens the share sheet with the TMDb link.
- **Collapsing title (i, P):** scroll until the logo goes under the navigation bar. The bar should
  fill in with the title, and clear again when scrolling back. *Never seen on a device.*
- **"S2E5 airs …" line:** offers Add to Calendar (i, P, M).
  - The first use asks for calendar access.
  - It creates an all-day event when there's no air time.
  - Denying access shows a clear toast.
- **Seasons and episodes:**
  - A row of equal 16:9 cards under "Season N ⌃⌄" (a menu when there is more than one season), opening at the
    next episode to watch. Each: "EPISODE 7", the title on one line, runtime · rating, the air date.
  - An episode with no still (or hidden as a spoiler) shows the show's art dimmed with its number: never an empty box.
    The tour's `detail-show-no-stills` step shows it.
  - Left and Right move across the row on T.
  - Watch Season. Watched shows as a full red bar under the still.
  - Specials season, following the setting.
  - Episode spoiler blur, following the setting.
  - "Mark Watched Up to Here."
  - Episodes that fail to load show Try Again.
- **Almost no lines:** sections are separated by space and their titles. No best-version table (Play picks the
  best source; the picker lists them all). Nothing below the picture moves as the page loads: the logo's slot and the
  ratings' lines are kept from the first frame.
- **Other sections:** Cast as a row of round portraits → Person, Where to Watch, About (name over value, no grid),
  Reviews (cards of one size, spoiler tags),
  trailers, collection, recommendations. The Request button appears when Seerr is set up.
- **Transitions:** posters zoom into the detail page and back (i, P, iOS 18+).

### Source picker

Redesigned in October 2026 as a plain table: no Best Match card, no sparkles or gold, no boxed rows.

- **Order:** sources stay in the order the add-on or server gives them (AIOStreams' own sort).
  Custom ordering only applies when Settings → Sources → Use Custom Source Ordering is on.
- **Play button** at the top when there are 2+ sources, with one caption saying what it starts:
  "4K · Dolby Vision · Atmos · 18.20 GB · AIOStreams". It starts the source the title was **last
  played** from when that's still offered ("Last played · …"), else the first playable one.
  Remember Last Source (Settings → Sources) turns that off. Auto-Play starts the same source.
- **Rows:** one grouped surface per provider, under "AIOStreams 5", with hairlines between rows.
  - The resolution sits in a left-aligned column on the release type's baseline; the size is
    right-aligned in tabular digits.
  - Dolby Vision, HDR and premium audio are small outlined badges; codecs and channels are plain words.
  - Under them, languages and release group, then only the exceptions: "Last played", "Not cached",
    "Needs a debrid-enabled add-on". "Cached" is the norm and isn't shown.
  - Pressing highlights the row like a table cell (i, P). The Mac highlights on hover. On T each row
    is its own surface and turns white with dark text when focused.
  - Filenames only appear when Settings → Source Appearance asks for them; otherwise "Copy File Name" is in the menu.
- **States:** placeholder rows while searching, "Searching AIOStreams…" under the title, No Sources (a film that is only in cinemas says "In Cinemas" or "Not Out Yet" instead; the tour's sources-in-cinemas step shows it),
  and a line per failed or timed-out provider under the list.
- **Largest text sizes:** the resolution column folds into the title ("1080p · WEB-DL · 3.98 GB").
- **Settings respected:** Source Appearance (title, badges pack, size, compact, add-on formatting),
  filters, result cap, resolution cap (and on cellular), HDR preference, audio-language sort, Play
  From This Library Only, prefetch on detail.
- **Close and refresh** are glass circles (i, P, M). Back dismisses on T.

### Player: iPhone and iPad

- **Controls:**
  - Tap shows and hides them; they auto-hide after 4 s.
  - Double-tap a side to skip, with a flash and a light haptic.
  - Pinch to fill. The scrubber shows a thumbnail preview for MKVs.
- **Hold the picture:** plays at 2× with a "2×" pill and a haptic. Lifting returns to the chosen speed.
- **What Did They Say?** (hold the back button, or the options panel):
  - It goes back 10 s and shows subtitles until the moment it was asked, then hides them.
  - It must not skip back twice when the finger lifts.
  - It must not be remembered as a subtitle choice.
- **Options panel:** Audio, Subtitles, Source (switching mid-film keeps the position), Speed,
  Sleep Timer, Chapters, Zoom, What Did They Say?, Identify Song, Advanced Options.
  - In landscape on iPhone the list scrolls. Check that Advanced Options is reachable.
- **Advanced Options:** subtitle delay, size, font, colour, edge, background and position (with a
  live preview), Auto-sync (beta), Volume Boost (Dolby MKVs only).
- **Info card:** the stats card. In iPhone landscape the transport buttons move right while it's open.
- **X-Ray:**
  - It opens on pause (Settings → Playback → Show X-Ray When Paused) and closes on play.
  - The X-Ray button toggles it.
  - **Sections:**
    - **In This Scene:** needs subtitles on, or a subtitle service to fetch an SDH file. *Never seen
      with real data.*
    - **Cast,** including episode guest stars.
    - **Crew, Scenes** (tapping one seeks) and **Music.**
  - Tapping a person opens a sheet with bio, age and Also In, and pauses the film.
- **Shazam (Identify Song):**
  - Real MKV: reads the soundtrack (works with headphones).
  - Plain MP4: read directly.
  - HLS: asks for the microphone, then listens.
  - The card shows the artwork, Apple Music and My Shazam. The song then appears in X-Ray → Music,
    and tapping it seeks to where it played.
  - *Matching has never been run on a device.* Check that the errors read clearly when ShazamKit
    isn't enabled for the app ID, and when there's no network.
- **Up Next:**
  - The card and countdown ring, or waiting for the end.
  - Skip intro, recap and credits (button or automatic).
  - Scenes during or after the credits get a heads-up.
  - Because You Watched appears when a film ends, with **How was it?** stars.
- **Are You Still Watching?** After N unattended episodes (Settings → Playback, default 3), the
  next one waits for Continue Watching or Stop. Any tap, skip, seek or pause resets the count.
  *Never seen.* To test it, set the count to 2, use short episodes, and don't touch anything.
- **Sleep timer:** minutes and end of episode. The last 30 s fade the sound, then it pauses and the volume comes back.
- **System:**
  - Picture in Picture (and automatic PiP on leaving the app). AirPlay.
  - Lock screen and Control Centre Now Playing.
  - Resume prompt when Ask Before Resuming is on.
  - Rotation lock setting.
- **Failures:**
  - The connecting screen with progress.
  - The error screen with Try Again, Try Another Source and Open in external player.
  - Automatic next source when a stream won't start. Repeat after a successful play and a manual source switch.
  - Include a link that returns a short MP4 in place of a full movie. Check that the app skips it with automatic
    fallback enabled and offers another source when disabled. In `FLOW_CHECK_FORMAT_MATRIX`, set
    `minimumDurationSeconds` to the shortest valid cut and `maximumStartupSeconds` to 15 for each full movie.
    A playing clock alone can pass on a provider's error video.
  - Reconnect after a dropped stream, which must keep the audio and subtitle picks.
- **Formats** (with real files):
  - MKV remux: H.264, HEVC, AV1 on supported hardware.
  - Dolby Vision 5 and 8. Profile 7 converted to 8.1.
  - DTS and TrueHD decoded to FLAC. For TrueHD, exercise 48 kHz 7.1 audio across several segment boundaries.
    Compare the decoded samples from the app's FLAC output against a separate decode of the same track, aligned
    by sample and channel. The synthetic `truehd-clock.mkv` test checks packet delivery when timestamps repeat.
    Listen on physical phone speakers with each engine, including after a seek. Record the output route and
    engine separately from any simulator results.
  - Opus, Vorbis, MP2, ALAC, WavPack, TTA, Windows Media Audio and PCM in MKV decoded to FLAC: every track of the file is in the
    audio menu ("English (Opus 5.1)"), plays, keeps lip-sync (Opus's CodecDelay and pre-skip are handled) and seeks without a click.
    `FLOW_CHECK_REAL=1 scripts/player-check.sh` plays what the signed-in library has of them. Also
    try a 5.1 Opus and a 5.1 Vorbis (check the channels land in the right speakers) and an A_MS/ACM file (WMA, ADPCM) if you have one.
    Turn **Decode Audio Apple Can't Play** off and the file's message must say how to turn it on.
  - PGS subtitles drawn by Marquee. ASS styling.

### Player: Apple TV

- The system player handles playback, scrubbing, track selection and chapter navigation. Use Play/Pause,
  the clickpad, and Back to verify it returns focus to the originating screen.
- Down opens Info, Subtitle Style, Chapters, Cast and Details. Back, or Up from the tabs, closes the panel and the
  bar comes back; with nothing open Back leaves the film. There is one subtitles button, in the bar: it lists every kind
  (the stream's, the disc's, a downloaded one) and Search for More.
- Skip twenty times quickly in a 4K file: the picture comes back where you stopped, without "Reconnecting".
- `-FlowBrokenSource YES` (debug builds) makes every stream fail, to see the error screen: a button has focus and Back leaves.
- `-FlowSlowClose YES` (debug builds) holds the app still for four seconds as the player closes: the remote still returns to the card.
- Skip segments and Next Episode use the system player's contextual controls. An episode's closing credits offer Next Episode, films'
  offer Skip Credits, and one press of the remote's centre runs either, in both players. `-FlowTestCredits 20` (debug builds) starts the credits at 20 seconds.
- **Still watching:** shows as a dimmed prompt beneath the transport bar, with a "Keep Watching"
  contextual button. Menu stops. Subtitles hide while it's up.
- **Live TV:**
  - The transport bar has Previous Channel, Next Channel and a Channels list.
  - The info panel shows the channel and what's on.

### Player: Mac

- Glass buttons at the top right: options (…), chapters, disc subtitles, X-Ray, info, subtitle search, close.
- **The options menu:** source, episodes, speed, sleep timer, subtitle timing, Volume Boost, What
  Did They Say? (⌘R), Identify Song (⇧⌘I).
- **Keyboard:** Space plays and pauses. ←/→ skip. F is full screen. S skips a segment. Esc closes.
- The window resizes down to 640×360 without overlapping controls. The X-Ray panel and song card fit.

### Explore, Search, Person

- **Explore:**
  - Movies/TV switch and genre chips.
  - Filters (year, window, rating, language, provider), then Reset.
  - Infinite scroll with no duplicates.
  - Changing filters mid-load shows the new filters' results.
- **Search:**
  - Debounced as you type, with a top result card and sections.
  - Media server results.
  - Recents keep one entry per search (not every prefix) and can be removed from the context menu.
  - Typing one character shows the idle content.
  - The empty state reads well.
- **Person:** the photo or a coloured monogram, born (with age), the bio, Known For, and Filmography filters.

### Library, Stats, Calendar, Downloads

- **Library tiles:** a two-column grid on iPhone (nothing truncated). Downloads, Upcoming,
  Sports, History and Stats.
- **Stats:**
  - The periods: This Year, Last 30 Days and All Time.
  - The hero time, the films / episodes / shows counts and the chart.
  - Top genres, most watched, longest streak and busiest day.
  - Empty states.
  - With Trakt on, history up to 2,000 entries: check how long it takes and whether Trakt honours the limit.
  - *Never seen with real history.*
- **Upcoming:**
  - The day strip with dots, which scrolls to its day.
  - Just Aired, then days.
  - Add to Calendar in the long-press menu (i, P, M).
  - Check a DST boundary: change the simulator's time zone and date.
- **Downloads (i, P, M):**
  - Picking a source within the limits. Automatic choice.
  - Progress, pausing, resuming and deleting.
  - A failed download shows its error and is not "done".
  - Playing offline (airplane mode).
- **Smart Downloads** (Settings → Data & Storage): Delete Watched Episodes and Download Next
  Episode. *Never seen.* Make sure deleting the file of the episode that just finished doesn't
  disturb playback of the next one.

### Live TV and Sports

- **List:**
  - Groups and favourites; the group chips fall back to All when the last favourite is removed.
  - Search.
  - Coloured monograms.
  - Progress bars tick every 30 s.
- **Guide:**
  - The timeline starts beside the channel column with no gap, especially on T.
  - The now line.
  - Tap an upcoming programme for its details sheet.
  - Long-press a live one for Watch Now or Details.
  - In a Debug Apple TV build, launch with `-FlowTestServer YES -FlowTestPlaylist https://iptv-org.github.io/iptv/index.m3u` for a guide of thousands of real channels.
    Down from a group should reach the pager. Press Next three times without moving focus. Page four starts at channel 145.
    Scroll past the first twelve rows and check the station beside each focused programme. Scroll right and check that
    no tile appears behind or to the left of the channel column. Test the last partial page and return with Previous.
    Run `scripts/ui-test.sh tvos -only-testing:FlowTVUITests/TVGuidePagingUITests` for the 200-channel remote test.
    Use a physical TV for timing and avoid querying the accessibility tree during measurements.
- **Player:**
  - Turns to landscape on iPhone like films do (Auto Rotate), and back to portrait on Close.
  - Close sits under the system player's AirPlay button; the now-and-next card sits above the
    scrubber and left of the play buttons.
  - Swipe up and down (i, P) or ↑/↓ (M) to change channel.
  - The now-and-next card.
  - The error screen offers Next Channel.
- **Sports:** follow teams, fixtures, channels showing a game, score-spoiler hiding.

### Settings and sync

Open every page and check each control does what its footer says. Check the Settings search finds
recent options (Volume Boost, Dolby Vision, X-Ray, Still Watching, Smart Downloads).

- **Apple TV:** Save sits under the form and focus reaches it. There are no invisible Cancel or Done items.
- **iCloud** (two simulators signed into the same Apple ID, or a simulator and a device):
  - A change on one device appears on the other.
  - Items removed from the watchlist, favourites or history stay removed.
  - Ratings sync.
  - A settings change isn't reverted by an older copy.
- **Share / Import Setup:**
  - Round trip by link and QR.
  - Passwords and keys on the receiving device are kept.
- **Export Tracking Data** produces sensible JSON.

### System integration

- The widget (i, P) and Top Shelf (T) show Continue Watching.
- Spotlight finds titles. Handoff works.
- `flow://` links: `title/movie/<id>`, `play/movie/<id>`, `continue`, `upcoming`, `search?q=`, `setup?d=`.
- Shortcuts and Siri actions.
- Notifications for new episodes and matches. Check the permission flow.

## Across every screen

- **Accessibility:**
  - VoiceOver labels on every control. The icon-only player buttons especially.
  - The order makes sense.
  - Dynamic Type at the largest sizes: no clipping, and tiles stack.
  - Reduce Motion. Increase Contrast.
  - Touch targets ≥ 44 pt.
  - On tvOS, focus is always visible.
- **Typography:** everything is in Bricolage Grotesque (`Theme.Typeface`), with no setting for it. San Francisco on a page means the
  bundled fonts weren't registered or a label bypassed `Theme.Typeface`; only alerts, the keyboard, Apple TV's tab bar and
  its own player should have it.
  - Check the largest Dynamic Type sizes and Bold Text for clipped or truncated labels.
  - Times and ratings must not move as they count (`monospacedDigit`).
- **Colour themes:** Settings → General → Theme (Black Leather, the default, White Leather, Black Marble, White Marble, Matinee, Sherbet, Lavender, Pistachio, Peach, Drive-In), and Settings →
  Appearance on the website. Appearance still picks the light or dark side of each.
  - Choosing one repaints the whole app at once, behind the open Settings page, with no relaunch; navigation, scroll
    position and a playing video are untouched. Switches, the tab bar's selection and links take the theme's action colour.
  - Look for a mark-coloured numeral, bar or label left on an action fill under the pointer or the Apple TV focus: it must
    turn to the on-action colour.
  - On tvOS something must visibly have focus in every theme, on mark-coloured content too.
  - The widget and the Top Shelf follow the theme after the app has run once (the snapshot carries the colours).
  - The tour has `home-black-leather`, `home-white-leather`, `home-black-marble`, `home-white-marble`, `home-sherbet`, `home-lavender`, `home-pistachio`, `home-peach` and `home-drive-in` (each also `-light`) and `settings-theme`.
- **Layout:**
  - iPhone SE size to Pro Max; portrait and landscape (Dynamic Island on the leading edge in landscape).
  - iPad split view and Stage Manager sizes.
  - Mac windows small to full screen.
  - Apple TV at 1080p and 4K.
- **Performance:**
  - Scroll Home, Explore and the Guide fast in Instruments (Time Profiler, Hangs, Animation Hitches).
  - Memory while paging the hero and long grids (ImagePipeline caching).
  - First launch time.
  - Remux start time for a large MKV.
- **Offline and slow networks:** `scripts/sim.sh run ios --real -- -FlowOffline YES` makes every
  request fail as if there were no connection (debug builds). On a device, Settings → Developer →
  Network Link Conditioner. Cached pages should still render, and errors should read clearly.
- **Words:**
  - Every message in plain sentences, with no jargon.
  - Errors say what to do next.
  - Consistent capitalisation: titles in Title Case, footers in sentence case.

## Not yet seen on a device (start here)

Built with care and checked by code review and CI screenshots. Status after the October 2026
simulator sessions (see "Session handover" below):

1. Shazam matching: the MKV soundtrack path, the direct-file path and the microphone path, plus
   the error wording. *Open: needs ShazamKit enabled on the App ID.*
2. X-Ray In This Scene with real subtitles and the person sheet. *Open.*
3. Are You Still Watching?, the sleep-timer fade, What Did They Say? and hold-for-2×.
   *Seen and fixed except the sleep-timer fade, which hasn't been watched to the end.*
4. The collapsing navigation title on the detail page. *Seen and fixed.*
5. Ratings reaching Trakt and Simkl. Ratings syncing over iCloud. *Open: Config/Secrets.xcconfig
   still has placeholder Trakt and Simkl keys.*
6. Add to Calendar, both the permission flow and the events created. *Seen: allow, deny and the
   event itself all correct.*
7. Smart Downloads, especially the deletion timing during auto-advance. *Fixed in code (deletion
   waits until the player lets go of the file); not yet seen running.*
8. The Stats page with real Trakt history. *Open: needs Trakt keys.*
9. The Apple TV Settings tab, and "Open Settings" buttons landing on it. *Seen; the blank tab in
   the tour was the tour's own fault and is fixed.*
10. Share on a `ShareLink` styled as a detail action, especially on Mac. *Seen on iPhone (now with
    the poster in the sheet); Mac only in CI screenshots.*

## Ideas worth building next

Bigger:
- **Watch Together:** SharePlay with `AVPlayerPlaybackCoordinator`. Each person plays from their
  own sources, and play, pause and seek stay in sync.
- **X-Ray trivia and music credits** from a source that allows it.
- **"Previously on…":** a recap of where you left off, for shows not watched in a while.

Smaller:
- Per-show playback speed memory.
- A queue ("Play Next").
- Picture-in-picture for Live TV.
- A Stats share card.
- Calendar events that update when air dates change.

Judge any idea by whether it makes Marquee simpler to use, not just bigger.

## Session handover

### Built-in decoder (libmpv), added without a Mac to run it on

`UniversalPlayer.swift` plays what Apple's player and the remuxer can't (MPVKit 1.1.0-n9.0.2, LGPL product). It was written and pushed
from a Linux machine and verified only by CI builds and tour screenshots, so check on a Mac first:
- `-FlowPlayerEngine universal` forces it; the tour steps `player-universal*` and `scripts/player-check.sh <platform>` with
  `FLOW_CHECK_ONLY=universal` run the bundled MKV through it. Look for a drawn picture (not black), controls, and on Apple TV
  focus on the scrubber and the panel rows.
- Rendering uses gpu-next on Vulkan/MoltenVK. If the simulator shows black, that is the first thing to fix (vo=gpu fallback).
- Open on a device: HDR/Dolby Vision colours (tone mapped to SDR), real AVI/WMV/MPEG-2/VP9 files, background audio, tvOS
  remote feel (held left/right), IPA size change.
- FlowDecoders no longer links its own FFmpeg: it uses MPVKit's headers and library (two copies clash).
- CI runs `scripts/player-check.sh` on iPhone, Apple TV and Mac (job "Player check") and fails on any FAIL line, a run that
  hangs (each scenario has a time limit inside the app) or an app that dies. Debug simulator builds take
  2 to 4 seconds to build the first decoded audio segment, so allow for that in timeouts. Scenarios that play over
  the internet are marked [network] and get one retry; the job summary lists any retry.
- Seen once on the Mac: the built-in player opened a file before mpv had reported its length, and a saved resume point
  past the end brought up the resume prompt. The length now travels with the "file loaded" event.


### Downloads and the Apple TV player's bar (22 December 2026)

- Downloads: `DownloadManager` has one background session for any connection and one that keeps to Wi-Fi; changing Download on
  Cellular hands what is under way from one to the other. `FLOW_CHECK_ONLY=downloads,saved` with `scripts/download-check.py`
  running covers drops, pauses, expired links, wrong file types and playing the saved copy. UI tests: `DownloadUITests`, which
  saves a real film from the demo server, with `-FlowPretendOffline YES` (what Home shows; requests still work) and `-FlowPretendMetered YES`.
  Open: a real phone on mobile data. A simulator can't be metered.
- AVKit's bar differs between releases. tvOS 26.2 leaves out a `UIMenu` inside a menu, and a menu that holds nothing else, so
  Speed and Sleep Timer were missing there. 26.5 shows them. `submenu` lists them inline before 26.5. 26.2 also ignores
  `allowedSubtitleOptionLanguages = []`, but not a language no film has.
- The nightly run is the only one on tvOS and iOS 26.2. Read its failures as real ones first: this one was reported every night for
  a week and taken for a flaky test. A push to a temporary `probe/**` branch with its own workflow file runs only that file.
- This Mac has 16 GB. Three test clones and a build at once push it into swap, and tests then fail for no reason of their own:
  `UI_TEST_WORKERS=1` with `SIM_UDID` is slower and finishes.

### Driving a real Apple TV (December 2026)

- With UI Automation turned on in the Apple TV's Developer settings, XCUITest's `XCUIRemote` presses the real remote's buttons, and
  `XCUIScreen` takes screenshots there. Build with another `FLOW_BUNDLE_ID` so the owner's own app is left alone. Turn off the test
  plan's screen recording for 4K playback. The link drops at random, so make scripts stop when something isn't found.
- A real Apple TV refuses writes to Application Support, which the simulator allows: settings were never saved there. They go to
  Caches now with a copy in UserDefaults. Check anything about storage on the device.
- tvOS 27 can drop the first focus request in a full-screen cover; `openingFocus` asks until it lands.
- The shell is disabled while the player is up, so focus has nowhere to return to when it closes: `ReturnsFocusAfterPlaying`
  puts it back on the Up Next card that was chosen.
- A lazy stack isn't lazy for the remote: to find what is below, tvOS goes through every row. Eleven thousand channels in
  Live TV's List held the app for 28 seconds a press. Lists that can grow long are split into pages (`LiveGuidePage`).
- Some HEVC releases leave the parameter sets out of the file's header (`hvcC` with no arrays). Apple's player refuses them
  with CoreMedia error -4. `HEVCParameterSets.completed` copies them from the first picture.
- A full-screen cover taken down within a fraction of a second of opening leaves the remote on the disabled page behind, and
  Back then leaves Marquee. A ready source starts playing without the Finding a Source cover for that reason.
- Circling the Siri Remote's ring can't be sent by `XCUIRemote`. It needs a person.
- `-FlowOfflineFor 10` (debug builds, real data) fails every request for the first ten seconds, as when the app opens before the
  network is back. Up Next must still fill in. On a new simulator, a `library.json` with a few watched episodes in Caches/Flow is
  enough to give it something to show; don't seed an install that is signed in, which would sync it.

### Timing the Apple TV app (26 December 2026)

- `TVRemoteTimingUITests` walks the app with real remote presses, and `-FlowFrameLog YES` (debug builds) writes how long every
  frame took to Caches/frames.log. It runs only with `MARQUEE_TIMING=1`. `MARQUEE_WALK` is `short`, `full` (Home, Explore and
  title pages) or `deep` (Down and Up held on Explore for a minute), and `MARQUEE_ARGUMENTS` adds launch arguments.
  Build with `SWIFT_OPTIMIZATION_LEVEL=-O` and another `FLOW_BUNDLE_ID`, keep both builds and let them take turns.
- **Hold the button.** Single presses showed no stutters on Explore; a held one showed the 20 or so a minute in the owner's
  own reports, with a test account. A run now and then goes astray: check the screens it names before using it.
- What held presses cost: tvOS shows an index bar while Down is held, and builds it again each time the page's length changes. Pages of
  20 titles changed it every few rows, so Apple TV now asks for four at a time (`Page.run`) and keeps the spinner's place.
- Tried on Explore without a clear gain: no focus ring, no context menu, a fixed height for the grid. Hiding the index bar
  (`indexDisplayMode = .alwaysHidden`) stops a held press from scrolling at all.
- Tried on title pages without a clear gain: starting at the last page size, working out page types early, holding lower sections
  back. A page with nothing on it still takes about 35 ms to open, and a tab's first opening is mostly tvOS photographing the old one.

| Apple TV 4K (2nd generation), three runs each | Before | After |
| --- | --- | --- |
| Held presses on Explore, frames of 50 ms or more | 23, 13, 19 | 8, 14, 9 |
| First title page, slowest frame | 171, 171, 171 ms | 156, 149, 149 ms |
| Later title pages, median slowest frame | 99 ms | 93 ms |
| Opening Explore, slowest frame | 100, 192, 175 ms | 102, 168, 164 ms |

What the October 2026 sessions learned about working here, so the next one can start straight away.
Commits on `claude/build-flow-app` describe each fix; `git log` is the full record.

**Driving the simulators**
- `scripts/sim.sh shot <platform> <name>`: the platform comes first.
- Taps: the built-in iOS Simulator control tool is the most reliable. Its coordinates are portrait
  points even when the player has turned the screen to landscape. Attach it to the right device first.
- AXe: `axe describe-ui --udid <udid>` reads the accessibility tree and is the way to check
  VoiceOver labels. It can time out just after a simulator boots; try again a minute later.
- Apple TV: use the tvOS 26.5 Apple TV 4K simulator, as the tour does. On the tvOS 27 simulator Marquee
  launches in the background, and `sim.sh` picks the newest runtime, so run it as
  `SIM_UDID=<the 26.5 Apple TV's udid> scripts/sim.sh run tvos` (`xcrun simctl list devices` shows it). The Simulator app can't be scripted here, so there are no remote presses:
  reach Apple TV screens through deep links and ScreenshotTour steps.
- Mac: `screencapture` fails from Claude's shell even with Screen Recording allowed, so the local Mac
  tour captures nothing. Use CI's Mac screenshots: `git fetch origin ci-screenshots`, then
  `git show FETCH_HEAD:macos/<file>.webp > /tmp/<file>.webp`. (This Mac's checkout leaves that branch out of ordinary
  fetches: every night replaces the whole set, and the old ones had filled 12 GB.)
- The player hides its controls after 4 s, which is faster than a tool round trip. To test a gesture on
  them, temporarily lengthen `scheduleHide()` in PlayerView.swift, and don't commit it.
- Offline: `scripts/sim.sh run ios --real -- -FlowOffline YES` (debug builds) fails every request as
  if there were no connection.
- The test library is emptied at every launch, so anything remembered (last source, recents) lasts one, unless `-FlowKeepProfile YES` is passed.

**The App Store flavour**
- `FLOW_APP_STORE=YES` on any xcodebuild line (or `FLOW_APP_STORE=YES scripts/sim.sh run ios`, which builds into
  `build/dd-appstore`) compiles with `APP_STORE`, and the app runs as `Distribution.appStore` (FlowKit
  `Models/Distribution.swift`, unit-tested in `DistributionTests`). It leaves out stream add-ons and all they reach
  (torrents, debrid, cache markers, the Add-ons settings page and its search words), release-scene labels (CAM/TS/TC,
  WEB-DL, REMUX…), and the source search for a film still in cinemas (Play shows the film's page and says when it comes
  out at home).
  CI's "Build App Store flavour" job builds all three schemes with it.
- Saved settings are never rewritten to match: the App Store build ignores add-ons a synced setup carries, so syncing
  back can't delete them from the viewer's other devices.
- No build passes a private AVFoundation key. Media servers get their token in the address (`StreamAuth`: Jellyfin
  `ApiKey` plus the legacy `api_key`, Emby `api_key`, Plex `X-Plex-Token`); IPTV User-Agents go through
  `AVURLAssetHTTPUserAgentKey`; a stream that needs any other header plays through the built-in decoder. The player
  check's `auth` scenario plays from a loopback server that refuses any request without its key.

**Releases**
- Pushing a tag like `v1.0.0` or `v1.0.0-beta.1` runs `.github/workflows/release.yml`, which builds
  unsigned `Marquee-iOS.ipa`, `Marquee-tvOS.ipa` and `Marquee-macOS.zip` on GitHub (so no local API keys get
  baked in) and attaches them to a GitHub release. A tag with a hyphen is marked as a pre-release.
  Never build release IPAs locally: they'd carry the keys in Config/Secrets.xcconfig.

**Keys**
- Config/Secrets.xcconfig has real TMDB and TVDB keys. Its Trakt, Simkl and bundle-id lines are still
  the example placeholders, which Marquee now treats as no key. Trakt and Simkl testing waits on real keys.
- The local bundle id is `com.yourname.flow`; the tour script reads whichever was built.

**Added in these sessions** (all with FlowKit tests where there's logic)
- `FlowLink` parses every `flow://` link (tv works like show; unknown links are ignored).
- `LastSource` remembers the source a title was played from (description only, never the link; left
  out of shared setups).
- `StillWatching` counts unattended episodes; a pause in an episode's last seconds doesn't reset it.
- `AirDateFormatting` keeps a bare TMDB air date on its own day in every time zone.
- `ReviewText` cleans TMDB and Trakt reviews (entities, tags, Markdown).
- `RecentSearches`, `ConfiguredKey`, `RatingSource.spokenScore`, and `FlowError.from(URLError)` for
  plain connection errors.
- `Theme.Palette.overPicture` tints glass that floats over video without a scrim.
- A `player-still-watching` tour step on every platform.
- The Film Stock redesign: `Reel` (edge-print time: `compactLeft`, `compactDuration`, `watchedFraction`),
  `WatchlistOrder` (a drag-arranged watchlist kept on the device over the tracker's order), and the
  `home-after-playback` tour step. iOS 27 APIs sit behind `#if compiler(>=6.4)` and
  `#available(iOS 27, macOS 27, tvOS 27, *)`. CI's Xcode 27 legs are experimental: they report but
  don't block. The swipe, reorder and confirm-removal interactions compile but haven't been tried by hand.

**Automated player and UI checks** (run these after any player change)
- `scripts/player-check.sh ios|ipad|tvos|macos` (debug; the demo server, or your own with `FLOW_CHECK_REAL=1`): one of each kind of file through
  start, time, seek, skip back, pause, 2×, every audio and subtitle track, the MKV remux, chapters and
  PGS, then switching source, Skip Intro, fallback from a broken source, the error screen's wording,
  Up Next moving on, Ask Before Resuming and the panels. 75 checks, PASS/FAIL with evidence, and a
  screenshot of each screen in `shots/player-check/<platform>/`. All four platforms passed 75/75 on
  2026-10-12. `FLOW_CHECK_ONLY=episodes,resume` runs a subset.
- `scripts/ui-test.sh ios|ipad|tvos`: XCUITest with real taps (the remote's presses on Apple TV), signed
  in to the public demo server: Home, every tab, title pages, the source list, the player, deep links, Live TV, Settings,
  Search, the accessibility audit and each device's own layout. CI runs it on all three (job "UI tests").
  - `--smoke` runs only the critical-path list at the top of the script (about a dozen tests); without it,
    every test. `--no-build` tests what the last run built: iPhone and iPad share one build.
  - CI runs each device on its own runner with one worker. Local runs use half this Mac's cores by default,
    capped at six, or two for smoke. Apple TV smoke runs on the simulator itself because both tests are in one class.
    Parallel testing hands out whole classes, so a long test belongs in its own class (the Settings walk is three).
    `UI_TEST_WORKERS=1` runs on the simulator itself and logs every step with its time ("t = …" in
    build/ui-tests-<platform>.log): that is how to see where a slow test spends its seconds.
  - Writing tests: wait with `appears(within:)`, never XCTest's `waitForExistence`, which first looks
    only after a second and so costs a second on every wait. When one of two things can appear, wait on
    both at once (`waitUntil { a.exists || b.exists }`) rather than letting the first wait run out.
    Give `openLink` what the link shows (`expecting:`). Launches pass `-FlowUITest YES` (debug builds
    only): UIKit animations are off and loading shimmers hold still, so no tap waits for the app to idle.
    Accessibility audits request their checks together and fall back to individual checks if that audit fails to run.
  - The onboarding tests fail on this Mac because Config/Secrets.xcconfig bakes in a TMDB key, which
    skips the welcome screen; CI has no key and runs them.
- Simulator tool taps are not trustworthy inside UIKit-presented covers or on rotated screens; if a
  tap "does nothing", confirm with a UI test before changing code.

**Design changes to keep in mind**
- iPhone has its own tab bar (`Flow/App/FlowTabBar.swift`): a dark glass capsule of icons where the
  current tab grows into a white pill with its name. The system `TabView` still holds the tabs (its
  bar is hidden on iPhone), so each tab keeps its place. Search's field sits under its title on iPhone.
  iPad keeps the system top bar; Mac and Apple TV are unchanged. Don't bring back the stock bar: the
  owner asked for Marquee to look like itself rather than the app it was modelled on.
- Lists of choices are grouped tables (`Flow/Components/GroupedTable.swift`): one surface, hairlines,
  table-cell highlight, white focused rows on Apple TV. The source picker, Live TV and Sports use it.
- A title's page ends with one About table (essentials always; the rest with Settings → General → About).

**Server-first welcome and no TMDB key** (December 2026, branch `claude/server-first-welcome`)
- The welcome screen leads with Connect to Your Server (`Flow/Features/Onboarding/ServerConnectView.swift`): Jellyfin Quick
  Connect or password, Emby password, Plex PIN at plex.tv/link. FlowKit `ServerSignIn.swift` holds the address handling, server
  identification, Quick Connect, Plex PIN status and `ServerSignInError`, which keeps the five failures apart.
- `needsOnboarding` is now "no server, no TMDB key and no Marquee Account". `MetadataSource` (FlowKit `ServerMetadata.swift`)
  decides what steps aside without a key; `AppModel+Metadata.swift` picks TMDB or the server for title pages, seasons,
  lookups, search and Up Next.
- `-FlowNoTMDB YES` hides a build's key, and `-FlowWelcome YES` shows the welcome screen over a library. The onboarding UI tests start from
  nothing (`-FlowSignedOut YES`) and sign in to the public demo server, approving the code themselves.
- The tour: `FLOW_TOUR_ARGS="-FlowNoTMDB YES" scripts/sim.sh tour ios` walks the sign-in steps and the no-key screens
  (`nokey-*` steps). The normal tour gains the `welcome-*` sign-in steps.

**Still open**
- Trakt and Simkl sign-in, ratings sync and Stats with real history (keys).
- Shazam on a device (ShazamKit on the App ID), X-Ray In This Scene with real subtitles.
- The sleep-timer fade watched to the end; Smart Downloads seen running.
- Not yet reviewed closely: Sports, the person page in depth, performance in Instruments.

