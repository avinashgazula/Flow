# 001: Keep the player's feedback flash steady when a key is pressed repeatedly

Stamped at commit 5ff561b2. Severity: HIGH (keyboard action, pressed many times in a row).

## Problem

On the website player, every keyboard action (←/→ to skip, ↑/↓ for volume, Space) shows a disc in the middle
of the picture, and a double-tap on a phone shows one at the side. Each new flash is rendered with a new React
key, so the CSS keyframe restarts from `opacity: 0; scale(0.9)`. When someone holds → or taps it several times,
the disc blinks out and pops back in on every press instead of staying put and updating its text.

- `web/src/features/player/Overlays.tsx:113` and `:120`: `<div key={flash.id} ...>` remounts on each flash.
- `web/src/features/player/Player.module.css:170`: `animation: feedback 0.6s var(--ease-out) forwards;`
- `web/src/features/player/Player.module.css:224`: `animation: side 0.65s var(--ease-out) forwards;`

## Change

1. In `FeedbackFlash` (Overlays.tsx), track whether a flash is already showing when a new one arrives. If it
   is, set `data-again` on the element instead of changing the key, so it does not remount.
2. In Player.module.css, add a hold-only keyframe for repeats, with no entrance:
   ```css
   .feedback[data-again] { animation-name: feedbackHold; }
   @keyframes feedbackHold { 0%, 70% { opacity: 1; transform: translate(-50%, -50%) scale(1); } 100% { opacity: 0; transform: translate(-50%, -50%) scale(1.04); } }
   ```
   and the same for `.sideFlash[data-again]` with `scale` instead of `transform`.
   To restart the hold on each repeat without remounting, toggle between two identical keyframe names
   (`feedbackHold` / `feedbackHold2`) on alternate flashes.
3. `@keyframes feedback` animates `transform: ... scale()`, which the global reduced-motion rule
   (`styles/global.css:305`, which only zeroes the `translate` and `scale` properties) does not catch. Add
   `@media (prefers-reduced-motion: reduce) { .feedback { animation-name: feedbackFade; } }` with an
   opacity-only keyframe.

Don't change durations, easing tokens or the 600/650ms timers. Don't touch the apps: SwiftUI's player HUD
already updates in place.

## Verify

- `npm run -s typecheck` and `npx vitest run src/features/player`.
- `npm run dev`, open `/?demo`, play a title and press → five times quickly: the disc should appear once,
  stay solid while its seconds count up, then fade out 0.6s after the last press.
- Record the screen and scrub frame by frame: no frame between presses where the disc is faded.
- With macOS Reduce Motion on, the disc fades without scaling.
