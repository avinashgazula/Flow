# Plans

| # | Plan | Status | Depends on |
| --- | --- | --- | --- |
| 001 | [Keep the player's feedback flash steady when a key is pressed repeatedly](001-player-feedback-repeat.md) | Open | — |

Audit of 2026-12-15 (commit 5ff561b2), website and apps. Everything else came back clean:
- **Website:** shared easing and duration tokens (`styles/tokens.css:307–314`). No `ease-in`, no `transition: all`, no
  `scale(0)`. Spinners are linear. Sheets stay within the 500ms drawer allowance (FiltersSheet 0.38s with the drawer
  curve). The Up Next countdown is linear on `transform`. Settings' 2.4s "found" glow is a one-off highlight.
- **Apps:** every animation goes through `Theme.Motion`. The exceptions have a reason: the skeleton pulse (which turns
  off under Reduce Motion), the player's slow artwork drift (also guarded) and the linear Up Next countdown.
