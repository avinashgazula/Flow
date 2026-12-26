# Marquee — guide for Claude Code

Marquee is a SwiftUI media app for iPhone, iPad, Mac and Apple TV. It's an Apple-quality front end
for the viewer's own sources: Jellyfin, Emby and Plex servers, WebDAV, IPTV (M3U, Xtream) and
Stremio-style stream add-ons. Metadata comes from TMDb and TVDB, tracking from Trakt, Simkl or
the device. It hosts no content. README.md lists every feature.

The product is called **Marquee**, and so are the Xcode project, its targets and schemes (`Marquee-iOS`,
`Marquee-tvOS`, `Marquee-macOS`) and the app module. The repo, the FlowKit package, the `Flow/` source folder,
`flow://` links, bundle ids and storage keys still say Flow, so don't "fix" them: changing bundle ids or storage keys
would split installed apps from their data. The design is the website's Index system
(`web/DESIGN.md`), adapted to Apple platforms; `Theme.swift` holds the tokens.

The job on this Mac: **build it, run it in the simulators, look at it, and make it better.** You can
see the app here, unlike on CI. Use that: check every change on screen before calling it done.
`docs/TEST_PLAN.md` is the full test-and-improve playbook. Start there for any "test" or
"improve" request, and read its **Session handover** section first: it says what earlier sessions
fixed, what's still open, and which simulator tricks work on this Mac.

## Layout

```
Flow/                 the app (one SwiftUI code base, #if os(...) where platforms differ)
  App/                AppModel (+Library, +Playback, +Shelves), RootView/TabShell/MacShell, routing (Route),
                      deep links, intents, ScreenshotTour, CalendarExport
  Features/           one folder per area: Home, Detail, Sources, Player, Explore, Search, Library,
                      Calendar, LiveTV, Sports, Person, Downloads, Settings, Onboarding
  Components/         shared views: Shelves (hero, rows, SectionHeader), Cards, FolderShelves, Images
  Design/             Theme.swift (tokens: Space, Radius, Palette, Typeface, Motion; flowGlass), ImagePipeline
  Platform/           Platform.swift (sizes, sheet helpers like sheetDismissButton/sheetSaveButton)
  Resources/          Info/entitlements plists (generated from project.yml), assets
Packages/FlowKit/     everything testable without UI: models, TMDb/Trakt/Simkl/servers clients, source
                      parsing and ranking, MKV demuxer + fMP4/HLS remuxer, Dolby Vision RPU rewriting,
                      subtitles, X-Ray matching, sync, stats. Pure Swift, also builds on Linux.
Packages/FlowDecoders FFmpeg audio decoders (DTS, TrueHD, Opus, Vorbis, ...) through the FFmpeg bundled with MPVKit
Widgets/, TopShelf/   widget and Apple TV Top Shelf extensions
web/                  Marquee for the web: Vite + React + TanStack; see web/README.md (npm run dev)
project.yml           XcodeGen spec. Marquee.xcodeproj is generated from it and committed.
scripts/sim.sh        simulator helper (below); scripts/screenshot-tour.sh is CI's screenshot tour
```

Key types: `AppModel` (observable app state, services, navigation `paths[tab]`), `PlaybackSession`
(one playing title: AVPlayer, remux, tracks, subtitles, skip segments, Up Next, X-Ray/Shazam hooks),
`PlayerView` (+ `IOSPlayerControls`, `TVPlayerController` in PlayerSurface.swift, `MacPlayerMenu`),
`UniversalPlayer` (+ `UniversalSurface`, `UniversalControls`: libmpv, the built-in decoder for what Apple's player can't play, driven by the session),
`SourcePickerView`, `DetailView`, `HeroCarousel`/`ShelfView` in Components/Shelves.swift.

## Commands

```bash
scripts/sim.sh run ios            # build + install + launch on an iPhone simulator, signed in to Jellyfin's public demo server
scripts/sim.sh run ipad|tvos      # same for iPad / Apple TV;  --real uses real data and your keys
scripts/sim.sh mac                # build + run the Mac app
scripts/sim.sh shot ios home      # screenshot → shots/local/ios/home.png (platform first; then Read it)
scripts/sim.sh open "flow://title/movie/10331" ios   # deep link (Night of the Living Dead, on the demo server)
scripts/sim.sh logs ios           # app log;  reset = uninstall for a fresh first launch
scripts/sim.sh run ios --real -- -FlowOffline YES   # every request fails as if offline (debug builds)
scripts/sim.sh run tvos --real -- -FlowReadOnly YES   # real servers, but nothing is written to them (debug builds)
scripts/test-account.sh run ios   # the owner's real account, read-only, logged in from the Mac's keychain (also ipad, tvos)
scripts/player-check.sh ios       # every kind of file the library has and every player scenario, PASS/FAIL (also ipad, tvos, macos)
scripts/ui-test.sh ios|ipad|tvos   # XCUITest real taps, every test, on parallel simulator clones (UI_TEST_WORKERS)
scripts/ui-test.sh ios --smoke    # the dozen critical-path tests in a few minutes; --no-build reuses the last build
scripts/sim.sh tour ios|ipad|tvos|macos   # the whole screenshot tour, as CI runs it → shots/tour/
scripts/diagnostics.sh --days 7   # crashes, hangs and dropped frames the apps have reported (docs/DIAGNOSTICS.md)
cd Packages/FlowKit && swift test # unit tests (fast; run after any FlowKit change)
scripts/live-check.sh             # signs in to Jellyfin's public demo servers (current and next release); run before every release
scripts/free-space.sh             # clears old builds and shuts idle mq- simulators; a release runs it by itself
scripts/check-swift-unused.sh     # advisory: Periphery lists unused FlowKit code; check each by hand, never delete automatically
xcodegen generate                 # after adding/removing files or editing project.yml (sim.sh does it when needed)
```

Build all three schemes before pushing: a change that compiles for iOS often breaks tvOS or macOS
(an API that's unavailable there, or a missing `#if`):

```bash
for s in Marquee-iOS Marquee-tvOS; do xcodebuild build -project Marquee.xcodeproj -scheme $s -destination "generic/platform=${s#Marquee-} Simulator" CODE_SIGNING_ALLOWED=NO -quiet; done
xcodebuild build -project Marquee.xcodeproj -scheme Marquee-macOS -destination 'generic/platform=macOS' CODE_SIGNING_ALLOWED=NO -quiet
```

Deployment targets are iOS 17, macOS 14 and tvOS 17. Guard newer APIs with `#available` (see
`flowGlass`, which uses Liquid Glass on 26 and a material elsewhere). CI builds with Xcode 16.4
and 26.3, so code must compile on both: wrap iOS 26-only symbols in `#if compiler(>=6.2)`.

## Seeing the app

- **There is no sample data.** Made-up libraries hid real bugs, so the app has none and none is to be added.
- **The public demo server (`-FlowTestServer YES`, the default in sim.sh):** a library of its own, emptied at every launch and
  signed in to Jellyfin's public demo server. Its films are real but few, each one MP4 file, and other people use it too: what
  is watched there changes, so count only on what `startTestHistory` records in the app. Add `-FlowTestPlaylist <address>` for
  Live TV, `-FlowSecondServer YES` for a second source per film, `-FlowTestAddon <address>` for a stream add-on and `-FlowNoTMDB YES` to hide a key. Nothing is written to it.
- **Real data (`--real`):** the one to trust, and the one every change is checked against, read-only (`-FlowReadOnly YES`); onboarding asks for a TMDb key. Keys can also be baked into
  `Config/Secrets.xcconfig`, which is git-ignored (copy Secrets.example.xcconfig). Use it for anything
  touching real sources, tracking, subtitles search, Shazam and X-Ray's dialogue matching.
- **Screenshot tour:** a scripted walk through ~25 screens: home, detail, sources, player and its
  panels, X-Ray, suggestions, person, explore, library, calendar, search, live TV and settings.
  - To capture a new screen deterministically, add a `Step` in `Flow/App/ScreenshotTour.swift`.
    That's often easier than tapping.
  - Steps can set `model.paths`, `selectedTab`, `activePlayback?.tourPanel`, and the like.
  - The tour writes each step to `$FLOW_TOUR_FILE`, which the script waits on.
- **Interacting:** `simctl` can't tap. On this Mac the built-in iOS Simulator control tool taps most
  reliably (portrait coordinates even in landscape), `axe describe-ui` reads VoiceOver labels, and
  Apple TV is reached through deep links and tour steps (use the tvOS 26.5 simulator). Use any of:
  - **XcodeBuildMCP** (`claude mcp add XcodeBuildMCP -- npx -y xcodebuildmcp@latest`): build, run, screenshot, tap,
    swipe, type and read the accessibility tree.
  - The **AXe** CLI (`brew install cameroncooke/axe/axe`, then `axe describe-ui`, `axe tap`, `axe swipe`; check
    `axe --help` for current flags).
  - Computer use on the Simulator window.
  - Deep links and tour steps, which are often enough.
- **Apple TV:** in the Simulator, arrow keys move focus, Return selects and Esc is Menu/Back.
  Check focus visibility on every tvOS change: something must always look focused.
- **Looking:** after a screenshot, Read the PNG and judge it like a picky Apple designer would:
  alignment, spacing rhythm, truncation, contrast on bright artwork, safe areas, the Dynamic
  Island in landscape, and focus states on tvOS.

## How to change things here

- **Match the surrounding code:** naming, comment density and the comment voice. Comments explain
  *why* in plain sentences; don't narrate the code.
- **Design system:** use Theme tokens (`Theme.Space`, `Theme.Radius`, `Theme.Palette`,
  `Theme.Typeface`, `Theme.Motion`, `flowGlass`, `GlassButtonStyle`, `PrimaryButtonStyle`,
  `CardButtonStyle`, `FocusLift`). Don't hard-code new colours or fonts unless the design calls for it.
  `Theme.scale` (1.9 on tvOS) sizes things for ten-foot viewing.
- **Platform sheet conventions:** tvOS has no visible Cancel/Done (Back dismisses), so use
  `sheetDismissButton`, `sheetDoneButton` and `sheetSaveButton`, which put Save under the form on tvOS.
- **Logic goes in FlowKit with a unit test** whenever it can: parsing, ranking, matching, dates,
  sync merges. The app layer can't be unit-tested on Linux CI, so keep it thin.
- **Words on screen:** plain sentences, Title Case for titles and toggles, sentence case for footers.
  Spell services the way they brand themselves ("TMDB"). Errors say what to do next.
- **Icon-only buttons** need a spoken label. `CircleButton` takes one as a required argument.
- **Settings** are `Codable` structs in FlowKit `Models/Settings.swift`. A new field needs a default
  so old saved settings still decode, because `SettingsCodec` fills missing keys from defaults. Then
  add it to the settings UI and to Settings search keywords (`SettingsPage.keywords`).
- **New source files** need `xcodegen generate`, and the regenerated `Marquee.xcodeproj` gets
  committed with them. Info.plist and entitlements keys go in `project.yml`, never only in the plists.
- **Testing, every time** (the owner's standing rules):
  1. **Reproduce first.** Before timing or trusting a fix, show that the test catches the bug, on real data: the owner's library,
     read-only, and not an empty test account.
  2. **No fixed waits.** A test waits for a condition (the screen has loaded, focus has settled), never for a number of seconds.
  3. **Small runs while working.** Only the affected tests while fixing; the full suite once, at the end.
  4. **Flag a bad test early.** If a test fails without your change too, say so and fix the test before building on it.
  5. **Coverage before any build.** New code comes with its tests. Run `scripts/flowkit-coverage.sh` (and `npm run coverage` in
     `web/` for the website) before a build is sent. Never send one with a folder under its floor, and never lower a floor.
  6. **Check a bug cheaply before chasing it.** Run just the failing test against the last release, and read the diff of the code it
     touches. If it fails there too, it was there before: note it in the report and move on. Reproduce only what is new on the branch,
     and if one focused try doesn't pin it down, stop and report what is known.
- **Before you call something done:**
  - `scripts/flowkit-coverage.sh` passes: it is `swift test` with the coverage floors.
  - All three schemes build.
  - You've seen the change on screen in the simulator on every platform it touches.
  - If it's a UI change, you have before/after screenshots.

## Rules

- **Never commit secrets:** API keys, tokens, passwords, server addresses or debrid links. The repo
  is public. Keys belong in `Config/Secrets.xcconfig` (git-ignored) or in the app's Settings.
  Screenshots taken with `--real` can show personal servers and history: keep them out of git
  (`shots/` is ignored).
- Don't weaken features to make a build pass. Find the right `#if` or `#available`.
- Don't disable or skip tests to get green.
- **Commit messages** describe what changed for the person using the app, in plain sentences.
  Look at `git log` for the house style.
- **Pushing:** run the checks on this Mac first: `scripts/test-all.sh`, or the parts your change touches. GitHub doesn't repeat them,
  since its Mac runners are few and take most of an hour. A push to `main`, `claude/**` or `codex/**` runs only what this Mac can't:
  FlowKit on Linux and, for web changes, the website's build and its tests in Firefox and WebKit. `main` and `claude/**` also publish
  the website; `codex/**` never does. Push a branch first and move `main` to it: what passed on the branch isn't run again
  (`scripts/ci-already-passed.sh`). The Xcode 16.4 build runs nightly. The Apple builds, Xcode 27, the App Store flavour, the screenshot
  tour, the player check and the UI suites run on GitHub only when a workflow is started by hand (a pull request gets the builds and
  the UI smoke tier). A tour started by hand puts its screenshots on the `ci-screenshots` branch as WebP; the PNGs stay in the run's artifacts.
