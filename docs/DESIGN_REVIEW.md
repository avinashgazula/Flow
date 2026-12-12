# Marquee design review

Compare `codex/marquee-design` with beta 37 (`06160a1d`). Use a new browser profile or a simulator with sample data. No real account is needed.

| Before | After | Why |
| --- | --- | --- |
| The website opened on an empty TMDB field and disabled Continue button. | Log In and Explore with Sample Data come first. The key field opens when requested or when an account needs it. | Someone returning from another device can get to their saved setup without finding a key first. |
| The Apple welcome screen repeated the brand and explained metadata. | The ticket sits above “Connect your library” and a server button. | The first screen names the services you can connect. |
| A long synopsis and two rows of ratings pushed Resume close to the iPhone tab bar. | Play or Resume follows progress. | The action stays in reach as ratings load. |
| Library links filled the top of the phone screen. | Continue Watching comes first when there is progress. | Returning viewers can resume immediately. Apple TV now does the same. iPad, Mac and wide browsers keep the directory first. |
| Apple TV's title page put the ratings, synopsis and director above Play, on one line too narrow for the scores, which all read “…”. | The logo, facts, progress and buttons sit on the picture. The synopsis follows, with the ratings and director beside it. | Play is the first thing under the title, every score is readable and the page matches the website. |
| Explore, Library and Live TV opened on Apple TV without a title, and their margins were twice Home's. | Each opens with its name and puts its controls on the same row, on Home's margin. | Pages line up as you move between tabs and more fits on screen. |
| Every programme on now in the guide was solid white, as a focused one is. | A programme on now is a lighter tile with its progress line. Only focus is solid. | You can see where the remote is. |
| Apple TV listed streaming services and genres as underlined words. | Logo and artwork tiles. | They can be picked out and focused from across a room. |

## Browser checks

From `web/`, run `npm ci`, `npm run build`, then `npm run preview`. Open the preview URL in a fresh profile.

1. Try 320 and 390 px widths. Check for sideways scrolling. Use Tab and Enter to open each setup option. Back should return focus to the action that opened it.
2. Open Log In. Confirm the number and server fields line up. Return without submitting. Open Use a TMDB key and check the disabled and enabled states of Continue.
3. Open `/library?demo` on the preview server. At 390 px, Continue Watching should precede Upcoming. At 1280 px, the directory should come first. Check Tab order and remove a title.

Run the focused browser checks against the built site with Playwright browsers installed.

```sh
E2E_BROWSERS=chromium,webkit E2E_SUITE=site npm run e2e -- --workers=2 -g 'first run|welcome page|Library has|resume titles|Remove from Continue Watching|Account & Sync'
```

## Apple checks

In a demo simulator, inspect Welcome, the server chooser, Dune’s detail page and Library. Check a small iPhone and a larger text size. Confirm the title wraps, Play stays visible, More still expands the synopsis and a library without progress leaves no empty shelf.

```sh
FLOW_TOUR_ONLY=welcome,welcome-connect,home,detail-movie,library bash scripts/screenshot-tour.sh ios /tmp/marquee-review
```

The website still needs a catalogue key outside the demo, either supplied directly or restored from an account or setup. Direct server setup without a catalogue key is available in the Apple apps.

## Apple TV checks

Use the actual Siri Remote on Apple TV 4K for the circle gesture. Automated remote presses cover the menus and focus, and the unit tests cover the angle calculations.

1. Start a previously watched title from Home with Skip Details enabled. Check that the saved release resumes directly and Back returns to the originating control. Hold Select on the card to choose another source or start over.
2. Try a native stream and an MKV with multiple tracks. Check that the transport has one subtitle menu. Turn on captions, open and dismiss Info, and verify the choice persists. Up reveals the toolbar if it faded. Check captions with the controls both visible and hidden.
3. Pause a seekable title in each engine. Rest a finger on the outer ring, circle in both directions and cross the bottom of the ring. Verify smooth time changes and no unwanted Info panel. In the built-in player, Select commits the preview and Back cancels it.
4. From Playback, select Audio Language, choose English and cancel Audio Fallback. Verify focus returns to the row that opened each list. Check contrast with both light and dark system appearances.
5. Use a large playlist. Switch groups, page through the guide, switch to List, open a channel and return to the same group. Check that a second visit reuses the loaded lineup.
