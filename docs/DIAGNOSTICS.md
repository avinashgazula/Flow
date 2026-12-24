# Diagnostics

Share Diagnostics (Settings → Data & Storage) sends crashes, freezes, dropped frames and playback trouble from the apps, and playback trouble from the website, to the account's server, so problems turn up without anyone having to describe them. It is off until someone turns it on. The switch is an ordinary setting, so an account carries it to every device, browsers included.

## What a report holds

A report is a random install id, the platform, system version, device model and build, the UUIDs of the app's own binaries, and a list of events. An event (`DiagnosticEvent`) is a time, a kind, the kind of screen, numbers and short codes. There is nowhere to put a sentence, and `DiagnosticEvent.code` cuts down anything that looks like one.

**Never in a report:** titles, people, channels, searches, addresses, file names, error messages, sign-ins, the account number or its id. A service everybody's app talks to (TMDB, Trakt) is named; a viewer's own servers are only `own`.

| Kind | When | Holds |
|---|---|---|
| `launch` | the app opened | `start_ms`, `memory_mb` |
| `screen` | another screen came up | `memory_mb` |
| `frames` | leaving a screen, or before sending | `frames`, `dropped`, `hitches` (50 ms or more), `worst_ms`, `seconds` |
| `hang` | the main thread stood still for 0.4 s or more | `ms`, and the stack it was stuck in |
| `crash` | read at the next launch | `signal`, and the crashing thread's stack |
| `vanished` | the last run ended on screen without a crash | `memory_mb`: usually memory, the watchdog, a force quit or a power cut |
| `memory.warning`, `thermal` | the system said so | `memory_mb`, `state` |
| `play.start`, `play.stall`, `play.fail`, `play.giveup`, `play.end` | playback | times, the engine, container, picture size, kind of source, an error's domain and number, why a source was given up on (it failed, was too slow, or the player was closed) |
| `play.slow` | website | a source still opening after 15 seconds: how long the search, the engine, the first data and the picture's size each took, and what the video element said |
| `net` | before sending | per service: `requests`, `failed`, `slow` (over 3 s), `average_ms`, `worst_ms` |
| `system.day`, `system.hang`, `system.crash` | iPhone, iPad and Mac, about once a day | what MetricKit measured, such as scrolling smoothness |

Dropped frames are counted on the main thread with the display's own clock. Frames the graphics chip drops on its own only show in `system.day`, which Apple TV doesn't have.

## How it travels

- `Flow/App/Diagnostics.swift` collects, `DiagnosticLog` keeps events in `Caches/FlowDiagnostics/events.jsonl` (1.5 MB at most), and `FlowCrash` is the C that runs inside a crashing app: it writes the signal and the return addresses to a file opened beforehand, then lets the crash go on as it would have.
- Reports go 15 seconds after launch (a crash from the last run goes at once), every 15 minutes, and as the app leaves the screen, to `POST /diagnostics/<account id>`, signed in like the account routes. The account only vouches for the sender: the Worker stores the report without it. A device with no account keeps its events until there is one.
- The Worker (`web/proxy/diagnostics.js`) keeps reports in the `reports` table of the `ACCOUNTS` D1 database for 30 days, 5,000 at most, and takes 60 an hour from an address. No route reads them back.
- Turning the switch off deletes what wasn't sent, and the install id.

- The website: `web/src/lib/diagnostics.ts` keeps up to 300 events in the browser's storage and sends them a moment later, or on the next visit. `web/src/features/player/playbackLog.ts` follows one source from Play to its end. Its `device` is the kind (iPhone, Mac), and `os` the system and browser with their versions, never the user agent.
- The Worker takes reports from the apps, which send no Origin, and from the pages in `ALLOWED_ORIGINS`.

## Reading them

```bash
scripts/diagnostics.sh --days 7
```

It needs the Worker's `wrangler.toml` and a signed-in wrangler. `--platform tvOS`, `--build "1.0.0 (64)"` and `--raw` narrow or list. `scripts/local-release.sh` keeps each release's symbols in `~/Library/Application Support/Marquee Symbols/<build>`, which turn addresses into function names and lines. A release built by GitHub Actions has none.

To see it work: a debug build with `-FlowDiagnostics YES -FlowTestHang YES -FlowTestCrash YES`, then again with only the first. `-FlowTestDiagnosticsOff YES` turns them off again just after launch, as settings sync can. `-FlowTestLaunchCrash YES` crashes before the first screen, which is caught from the second launch with diagnostics on.
