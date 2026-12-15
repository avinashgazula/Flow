# Overnight pass, 15 December 2026 (beta 41)

What was asked: fix the architecture items from the review of the last week's bugs, run the aiforui.dev prompts and the
aiforui and Emil skills where they fit, look at fallow, then push and release a beta. This records what was applied,
what wasn't and why, and the evidence. Checks used sample data or a throwaway local library; no personal data is here.

## Architecture items

| Item | Done | Evidence |
| --- | --- | --- |
| One request scheduler per server | Yes (apps) | `RequestScheduler` in FlowKit, every `HTTPClient` wrapped. `RequestSchedulerTests` (8), incl. pressing Play restarting a queued search's time limit (`testPromotionRestartsTheTimeLimit`, `testBackgroundWorkStillTimesOut`). A background search whose servers already gave up isn't reused. The website searches only on the page you're on, so it needs none. |
| Shared test cases for Swift and TypeScript | Yes | `fixtures/shared/*.json`, read by `SharedFixtureTests` and `shared.fixtures.test.ts`. They found two real differences (0 min written "0m" by the apps; the website missing the Xtream numbered-object fix), both fixed. |
| Records that copy display data | Partly | Artwork is now looked up by ID in one place for every card on the website (`Plate artFor`). The storage format and sync payload are unchanged on purpose, so old saved data and other devices keep working. |
| Difficult sample data | Yes (website) | `?demo=hard`: missing art, a repeated play, 10,000 extra channels in 180+ languages with untidy groups, slow servers. `hardDemo.test.ts`. The apps' equivalent was not built tonight. |
| Sample data never touches your library | Yes (website) | Sample data lives under `flow.sample.*` keys; the store moves keys whenever the setting changes. Tests: a watchlist-, history- or favourites-only library sharing an ID with a sample title survives `?demo`, `?demo=hard`, a reload and leaving; sample watching stays in the sample; account sync uploads nothing while the sample shows, including when another tab turns it on mid-sync (verified to fail without the guard). Checked again in Chromium. |
| Provider data cleaned in one layer | Partly | iptv-org's "Undefined" group is treated as no group, on both platforms, with a shared case. |
| tvOS focus by item ID, player presentation IDs, shared core | No | Too large to verify overnight. Not started. |

## Live TV regressions found by review, fixed

- The apps no longer wait for iptv-org's language list before the first channels: `LiveLineup.load` returns channels only;
  `withLanguages` runs detached, and its result is applied only if the same lineup is still showing. Ten-second limit.
  `testChannelsDoNotWaitForLanguages`, `testNoLookupWhenThePlaylistSaysItsLanguages`.
- The website publishes the guide and writes its cache without waiting for languages, which are applied later only to the
  list still on screen, with a ten-second limit. `load.languages.test.ts`, and a deadline test in `languages.test.ts`.
- The sample playlist says its channels' language, so sample Live TV makes no iptv-org requests (0 in Chromium).

## aiforui.dev prompts

| # | Prompt | Applied | Result |
| --- | --- | --- | --- |
| 1 | Polish pass | Partly | Phone and desktop widths, touch emulation, slow network on the main pages; findings below. |
| 2 | Fix layout shift | Yes | Production build, cache off, 150 ms / 1.6 Mbps, 390 and 1440 wide, 9 pages: CLS 0.000–0.041, all under 0.1. The small shifts come from the scroll-away bar after a deliberate scroll. No change needed. |
| 3 | Size skeletons to the real UI | No | Not measured tonight. |
| 4 | Keyboard only | Yes | Tabbed through 7 pages. Fixed: cast listed by name had no visible focus. Cards are ringed on their picture (checked by screenshot). |
| 5 | Cut extra words | Earlier | Done in the previous pass; not repeated. |
| 6 | Remove the slop | Earlier | Done in the previous pass (Sports page and elsewhere). |
| 7 | Rebuild on a scale | No | Would fight the established Index design system. |
| 8 | Implicit state machines | Partly | Fixed one: the player's feedback flash (now an explicit run with repeat state). Others to do: Live TV load state, account sync phases. |
| 9 | Learn from last week's bugs | Yes | The architecture table above. |
| 10 | The missing 10x | Partly | The scheduler (what you press goes first) and Live TV not waiting for languages. |
| 11 | Smaller first load | Checked | 121.8 KB JS / 6.4 KB CSS gzipped against a 125 / 12 KB budget. Tonight's code adds only the small sample-scope helper to it. |
| 12 | Faster web fonts | Already done | Inter is split into latin (48 KB) and latin-ext (85 KB) behind `unicode-range`. |
| 13 | Make it verifiable | Yes | Shared test cases, hard sample data, `npm run check:code`. |
| 14 | Everything that's broken | Partly | Fixed what review and the checks above found. |
| 15 | Could this be simpler | Partly | Removed duplicate date helpers on the website; broke the player's import loops (28 → 23). |
| 16 | A little delusional | No | Not attempted. |

## Emil skills

- emil-improve-animations: plan 001 written and carried out. The disc held at opacity 1.00 through five presses; it used
  to drop to 0 and 0.85 between presses. Reduce Motion fades without scaling.
- emil-ui-review / emil-touch-and-accessibility: the keyboard sweep and the cast focus fix.
- emil-fix-layout-shift: the CLS sweep above.
- emil-prep-for-prod, emil-unslop-design: run in the previous pass.

## fallow

Worth keeping as an on-demand report: `npm run check:code` runs unused code, import cycles and duplication, prints each
result and fails if any does. Today: unused code and import cycles report findings, duplication passes. Many unused
exports are deliberate (tests, workers), so it is not a CI gate.

## Periphery (Swift)

`scripts/check-swift-unused.sh` runs Periphery over FlowKit, keeping public API the apps use. It is advisory: in a review
run, Periphery 3.8.0 listed 98 candidates, 64 of them fields that are assigned but never read, many of them Decodable or
platform-specific. Check each by hand; nothing is deleted automatically.
