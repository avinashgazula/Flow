# Marquee design review

Compare `codex/marquee-design` with beta 37 (`06160a1d`). Use a new browser profile or a simulator with sample data. No real account is needed.

| Before | After | Why |
| --- | --- | --- |
| The website opened on an empty TMDB field and disabled Continue button. | Log In and Explore with Sample Data come first. The key field opens when requested or when an account needs it. | Someone returning from another device can get to their saved setup without finding a key first. |
| The Apple welcome screen repeated the brand and explained metadata. | The ticket sits above “Connect your library” and a server button. | The first screen names the services you can connect. |
| A long synopsis and two rows of ratings pushed Resume close to the iPhone tab bar. | Play or Resume follows progress. | The action stays in reach as ratings load. |
| Library links filled the top of the phone screen. | Continue Watching comes first when there is progress. | Returning viewers can resume immediately. Larger screens keep the directory first. |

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
