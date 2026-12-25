# Testing Marquee

What each automated test layer proves, how to run it, and how to add to it. `docs/TEST_PLAN.md` is the other half:
the by-hand checklist for looking at the app in the simulators.

`scripts/test-all.sh` runs every layer the machine can run (`--quick` stops after the unit tests). Run it on a Mac before a push: GitHub then runs only what a Mac can't, which is FlowKit on Linux and the website in Firefox and WebKit. The other CI jobs in the table run for a pull request or when their workflow is started by hand.
For Apple changes on `main`, `claude/**` and `codex/**`, push checks cover FlowKit, builds, UI smoke tests
and the bundled iPhone playback scenarios below. Full player checks, UI suites and screenshots run on
a schedule or by manual dispatch. Publishing a beta does not wait for these workflows.

## Playback checks before a beta

Run the same focused check as the iOS smoke job with bundled clips.

```sh
FLOW_CHECK_ONLY=formats,audio,replacement FLOW_CHECK_REQUIRE_PICTURE=1 scripts/player-check.sh ios
```

The check opens a mislabeled AVI and a known MKV, checks the selected engine, looks for a configured
video output, seeks forward and backward, switches audio tracks and tries an unavailable replacement
after playback has started. The unavailable file should return to the previous file at the saved position.
The built-in player also opens a replacement and holds it before playback. After a simulated seek completion
and stale zero tick, both a manual switch and an injected load failure must keep the original position.
A seek to three seconds during the interruption must override the previous six-second position.
For the mislabeled AVI, the built-in engine must select a track and open an audio output other than
mpv's silent fallback. The AVPlayer audio scenario verifies the selected track after each seek.
Neither check detects distortion at the speakers. Listen on a physical phone before closing a static report.

Debug builds use the release log level for mpv by default. Set `FLOW_MPV_VERBOSE=1` for a diagnostic run.
Verbose logging can skew startup measurements because the app redacts each message.

To reuse a simulator build, set `FLOW_CHECK_APP` to its Debug .app path and `SIM_UDID` to the simulator ID.

For a separate real-stream run, set `FLOW_CHECK_ONLY=formats` and supply `FLOW_CHECK_FORMAT_MATRIX`
privately. For each full movie set `minimumDurationSeconds` from the expected cut, `maximumStartupSeconds`
to 15, `requireAudio` to true and `seekPositions` to a forward and a backward jump, for example `[120,35]`.
Use a disposable simulator and read-only access. Keep private URLs, diagnostics and screenshots out of CI.
Record first attempts separately from retries because the same URL can return different content.

An available audio track and a moving clock do not establish clean sound. Follow the TrueHD sample comparison
and physical output checks in [the test plan](TEST_PLAN.md#player-iphone-and-ipad). A configured video output
also cannot rule out a frozen image. Check motion on screen after seeking.

### HTTP playback checks

Run `swift test --filter 'MovieRangeTransportTests|HTTPByteSourceTests|PlayedFilesTests'` inside
`Packages/FlowKit`. The Apple tests include URLSession responses with a declared 8 GB body, a reply
that exceeds its range in chunks and a small file sent whole. All platforms check permanent refusals,
expired redirects and cancellation. The macOS and Linux tests also use a local Python 3 HTTP server.
For the first MKV read, allow 20 seconds of inactivity and 60 seconds total across attempts.
On Apple platforms, check that a slow response keeps going while bytes arrive. A refusal from
a redirected host can trigger a fresh link request. A permanent refusal from the original URL
should stop immediately. The opening limits exclude loading the seek index and starting the decoder.

For a simulator check, use the format matrix with the same one-minute MKV over three local HTTP paths.
Use a file larger than 3 MB. Serve correct byte ranges on the first path, cap each reply at 64 KB on
the second, and return the entire file with status 200 on the third. Require audio and a picture on
all three. On the first two, seek to 35 and then 8 seconds and verify AVPlayer stays active. On the
third, check that the initial range transfer stops early and the built-in player opens the file.
A server that ignores ranges cannot guarantee random access.

## The layers

| Layer | Proves | Where | Run it | CI job |
|---|---|---|---|---|
| FlowKit unit tests | The logic is right: parsing, ranking, sync, the remuxer, the player's decisions | `Packages/FlowKit/Tests` | `scripts/flowkit-coverage.sh` (or `cd Packages/FlowKit && swift test`) | FlowKit tests (Linux, macOS) |
| Contract vectors | The apps and the website give the same answer to the same input | `testdata/contracts`, read by `ContractTests.swift` and `web/src/contracts` | Runs with both unit suites | FlowKit tests; Web: Build and test |
| Website unit tests | The website's logic is right | `web/src/**/*.test.ts`, `web/proxy/*.test.js` | `cd web && npm run coverage` (or `npm test`) | Web: Build and test |
| Website browser tests | Every page and the main flows work in a real browser, with a keyboard, on a phone, offline, and pass an accessibility audit | `web/e2e` | `cd web && npm run build && E2E_SUITE=site npm run e2e` | Web: Browser tests (chromium, firefox, webkit) |
| Website playback matrix | Each container, picture codec and sound codec really plays through the engine the README promises, in each browser | `web/e2e/media` | See below | Web: Playback matrix (chromium, firefox, webkit) |
| App UI tests | Real taps reach real screens on iPhone and iPad; every main screen passes an accessibility audit and works at the largest text size; Apple TV always has exactly one thing focused | `UITests`, `UITestsTV` | `scripts/ui-test.sh ios` (also `ipad`, `tvos`) | UI tests (ios, ipad, tvos) |
| Player check | Both player engines play, seek, switch tracks, resume and fail properly on a real simulator and the Mac | `Flow/App/PlayerCheck.swift` | `scripts/player-check.sh ios` (also `tvos`, `macos`, `ipad`) | Player check (ios, tvos, macos) |
| Screenshot tour | Every main screen still draws; the screenshots are published for a person to look at | `Flow/App/ScreenshotTour.swift` | `scripts/sim.sh tour ios` | Screenshots |
| AltStore source | The release workflow's `source.json` update adds, replaces and trims versions, and the result has every field AltStore requires | `scripts/test_altstore_source.py` | `python3 scripts/test_altstore_source.py` | FlowKit tests (Linux) |
| Release guards | A release is built only from a committed checkout, its tag names the commit that was built, published files aren't replaced by accident, and CI looks at every folder the apps are built from | `scripts/test_release_guard.py` | `python3 scripts/test_release_guard.py` | FlowKit tests (Linux) |

## Rules

- **A test has to be able to fail.** Before you trust a new test, break the code it covers and watch it fail.
- **A failing test means the code is wrong until shown otherwise.** Fix the bug in the right layer. Never skip, disable
  or loosen a test to get green, and never lower a coverage floor.
- **No network, keys, wall clock or unseeded randomness.** Stub the transport, inject the clock, fix the seed. The
  exceptions are the app's UI tests and player check, which use a real server on purpose: made-up data hid real bugs. Network
  scenarios of the player check are labelled `[network]`, get one retry, and a retry is listed in the job summary.
- **Wait on a condition, never on a fixed sleep.** A timeout is how a wait fails, not how it passes.
- **A flake is a bug.** Find what raced.

## FlowKit

- `scripts/flowkit-coverage.sh` runs the suite with coverage, prints line coverage per folder and fails when a folder
  is under its floor in `Packages/FlowKit/coverage-floors.txt`. Raise a floor when you add tests.
- **Clients** (Trakt, Simkl, TMDB, TVDB, Jellyfin, Emby, Plex, WebDAV, Xtream, subtitle services) are tested through
  `StubTransport`: script the responses, assert the requests.
- **Fuzzing.** Every parser of outside bytes (Matroska, subtitles, M3U, W3U, XMLTV, links, settings, backups, zip and gzip,
  audio headers) is fed seeded corruptions of real fixtures (`FuzzSupport.swift`): no crash, no hang, a sensible
  result. A failure names its seed. `FLOW_FUZZ_SCALE=20 swift test --filter Fuzz` runs twenty times as many cases.
- **The remuxer's output is checked by ffmpeg**, not only by our own parser (`RemuxProbeTests.swift`): streams,
  codecs, packet counts, timestamps that only go forward, a clean decode. Without `ffprobe` on the PATH those tests
  skip; CI sets `FLOWKIT_REQUIRE_FFPROBE=1`, which turns a missing `ffprobe` into a failure.
- **The player's decisions** live in `Sources/FlowKit/Playback` as plain functions (`PlayerRouting`, `ResumeDecision`,
  `PlayerProgress`, `UpNextTiming`, `TrackSelection`, `StillWatching`) with a test row for every branch. A new rule
  about what the player should do goes there, with its rows, and `PlaybackSession` only calls it.

## Contract vectors

`testdata/contracts/<area>.json` holds cases of `{ name, input, expected }`, written from the intended behaviour, and
`manifest.json` says which side reads which file. Both readers fail when a file is not listed or not read.

When you change a rule that exists on both sides (links, sync, accounts, source parsing and ranking, languages and
track choice, calendar files), change the vectors first, then both implementations. If the two sides should differ on
purpose, leave the case out rather than writing two expectations, and say why where the rule is implemented.

## Website browser tests

- Playwright, against the production build. TMDB and TheSportsDB answer from recordings of what they really said
  (`e2e/recordings.ts` says how to make more), and the add-on, channels and files are small local ones. Nothing leaves the
  machine: a request to anywhere else fails the test.
- Every test also fails on a console error, a page error, an unhandled rejection or a failed request to the site.
- `E2E_BROWSERS=chromium,firefox,webkit` picks browsers (CI runs Firefox and WebKit on a push and all three otherwise, each as a desktop window and a phone).
- Prefer role and name selectors: they check accessibility as they go.

## Website unit coverage

`npm run coverage` runs vitest with coverage and fails when a folder of `web/src` is under its floor in
`web/coverage-floors.json`. The floors are what the suite reached, rounded down. The player, the remuxer and the
engines are low there on purpose: they are browser and worker code, and the browser tests and the playback matrix are
what exercise them. Raise a floor when you add tests; never lower one.

## Website playback matrix

The playback matrix (`web/e2e/media`, CI job "Playback matrix") plays 43 generated clips, each a different container,
picture codec and sound codec, through the real player in Chromium, Firefox and WebKit. For each it checks the engine
named in Playback Info, a running clock, the picture's colour bars, a measured tone, a seek, every sound track, and
the messages the README promises for 4K, HDR, a broken or missing video encoder and disc images.

```bash
cd web && npm run build && npm run e2e-media-fixtures
E2E_SUITE=media npx playwright test --project chromium-desktop --workers 1
```

It needs ffmpeg and Playwright's Chromium, and one worker: the machine runs out of resources with more. Each
browser's expectation is computed from what that browser itself says it can decode or encode, so a browser that
lacks a decoder is expected to convert, and one that can't convert is expected to show the promised message. A
failing cell prints what the page, the engine's worker and a real encode-and-append probe say.

Known gaps, written into the specs as open findings rather than skipped silently: in Playwright's WebKit a second
sound track and DTS or TrueHD in Matroska play silent, so those steps don't assert the tone there; Firefox on the CI
runner has no audio device, so its cells assert that sound is present and the clock runs, not the tone.

## Player check

- Scenarios print `PASS`/`FAIL` lines; the script exits 1 on a FAIL, 2 when the app dies, 3 on a hang.
  `shots/player-check/<platform>/` holds `check.log`, `summary.md` and screenshots; CI uploads them as an artifact.
- `FLOW_CHECK_ONLY=audio,resume scripts/player-check.sh ios` runs chosen scenarios.
- When a start fails, the log gets `DIAG` lines: what Apple's player was doing, its error log, and the last requests
  the local server answered.
- A new player feature gets a scenario here, on both engines where it applies.

## App UI tests

- XCUITest signed in to Jellyfin's public demo server (`-FlowTestServer YES`), started fresh per test. `UITests/Support/FlowUITestCase.swift` has
  the shared steps: launching, tabs, deep links, opening a film's page, choosing a source, pausing, reading the
  player's clock from the scrubber's spoken value.
- Debug builds take `-FlowKeepPlayerControls YES`, which the tests pass: the player's controls stay up, so a press never
  races their four-second hide timer.
- Others use that server too, so what is watched there, its newest titles and its order change. Count only on what the app
  records itself (`startTestHistory`) and on films being there. Live TV uses a public list of real channels, some of them off the
  air: read names off the screen. What needs a TMDB key is in `TMDBUITests`, skipped with a message in a build without one.
- Accessibility audits (`AccessibilityAuditUITests`) run on each main screen. Exclusions are one audit type on one kind
  of element, each with its reason in `AuditingUITestCase.deliberateChoice`; clipped text is not audited, because single
  line labels are a design choice. A timed-out audit runs once more. The audit reads a bordered button's ink border as
  its background, so a contrast finding on a button is measured from its own pixels inside the border and stands unless
  those reach 4.5:1; a button the floating tab bar covers is judged once scrolled into view, not through the bar. A
  contrast finding prints the element's picture to the log as base64 PNG.
- Apple TV (`UITestsTV`) drives the remote and checks that exactly one element has focus after every press and that
  Menu returns where it came from.
- A failing test prints the screen (`app.debugDescription`) at its first failure, so the CI log shows what was there.
- New stable hooks are accessibility identifiers (`settings-row-<page>`, `source-<id>`, `player-scrubber`,
  `search-field`, `onboarding-key`), never visible changes.
- `xcodegen generate` picks up the UI test targets from `project.yml`; regenerate and commit `Marquee.xcodeproj` on a Mac.

