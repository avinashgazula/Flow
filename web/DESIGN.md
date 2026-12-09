---
name: Marquee
description: Admit One. Warm paper and ink in one quiet language: one family for everything (Instrument Sans, on every device), its condensed cut for titles like the letters on a cinema's marquee, a dark screen at the top of Home and of every title's page, capsule buttons and chips on a subtle surface, tinted rounded cards, hairlines instead of rules, rounded artwork with no frame, floating Liquid Glass navigation and controls, small print and facts lines in that face with tabular figures, one red that marks and acts, as on the app's ticket icon. Index, Opening Night and Studio are the other themes.
colors:
  bg: "#f4f1ea"
  fg: "#0a0a0a"
  red: "#c9120a"
  blue: "#c9120a"
  blue-pressed: "#a50e08"
  onblue: "#ffffff"
  muted: "#57534c"
  faint: "#625d55"
  tint-1: "#ebe7dd"
  tint-2: "#dfdacd"
  tint-3: "#ccc6b6"
  warn: "#a64b00"
  dark-bg: "#0d0b0a"
  dark-fg: "#f4f1ea"
  dark-red: "#ff5a4e"
  dark-blue: "#ff5a4e"
  dark-blue-pressed: "#ff8a80"
  dark-onblue: "#0a0a0a"
  dark-muted: "#b6b0a7"
  dark-faint: "#948e85"
  dark-tint-1: "#181513"
  dark-tint-2: "#24201d"
  dark-tint-3: "#37322e"
  overlay: "rgb(10 10 10 / 0.94)"
typography:
  display:
    fontFamily: "'Instrument Sans Variable', system-ui, sans-serif (Default; the viewer can choose one of fourteen others)"
    fontSize: "the Home lead's title without logo art, and the title page's name when it has no logo (bold, no uppercase); every other page's title is the page title below"
    fontWeight: 700
    fontStretch: "75% (condensed)"
    lineHeight: 1.02
    letterSpacing: "-0.005em"
  section-title:
    fontFamily: "the title face: Instrument Sans condensed"
    fontSize: "26px on a phone, 33px from 721px (22 and 28 times 1.18)"
    fontWeight: 700
    fontStretch: "75% (condensed)"
    lineHeight: 1.2
    letterSpacing: "-0.005em"
  reading:
    fontFamily: "the one typeface, as body"
    fontSize: "17px"
    fontWeight: 400
    lineHeight: 1.6
  body:
    fontFamily: "'Instrument Sans Variable', system-ui, sans-serif (Default; the viewer can choose one of fourteen others)"
    fontSize: "15px"
    fontWeight: 400
    lineHeight: 1.5
  control:
    fontFamily: "the viewer's typeface, as body"
    fontSize: "15px"
    fontWeight: 600
    lineHeight: 1.1
  page-title:
    fontFamily: "the title face: Instrument Sans condensed"
    fontSize: "40px on a phone, 52px from 721px (34 and 44 times 1.18)"
    fontWeight: 700
    fontStretch: "75% (condensed)"
    lineHeight: 1.1
    letterSpacing: "-0.005em"
  meta:
    fontFamily: "'Ioskeley Mono', ui-monospace, 'SF Mono', Menlo, monospace (codes read character by character, and the Mono choice)"
    fontSize: "12px"
    fontWeight: 400
    lineHeight: 1.4
rounded:
  pill: "999px"
  card: "14px"
  tile: "10px"
  art: "8px, 10px from 721px"
  player: "10px"
spacing:
  xxs: "4px"
  xs: "8px"
  s: "12px"
  m: "16px"
  l: "24px"
  xl: "32px"
  xxl: "48px"
  xxxl: "64px"
  gutter: "clamp(20px, 4vw, 64px)"
  section: "36px, 28px on a phone"
components:
  button:
    backgroundColor: "{colors.tint-2}"
    textColor: "{colors.fg}"
    typography: "{typography.control}"
    rounded: "{rounded.pill}"
    height: "48px"
    padding: "0 20px"
  button-primary:
    backgroundColor: "{colors.fg}"
    textColor: "{colors.bg}"
  button-hover:
    backgroundColor: "{colors.tint-3}"
    textColor: "{colors.fg}"
  button-danger-hover:
    backgroundColor: "{colors.red}"
    textColor: "{colors.bg}"
  chip:
    backgroundColor: "{colors.tint-2}"
    textColor: "{colors.fg}"
    typography: "{typography.control}"
    rounded: "{rounded.pill}"
    height: "40px"
    padding: "0 16px"
  chip-current:
    backgroundColor: "{colors.fg}"
    textColor: "{colors.bg}"
  field:
    backgroundColor: "{colors.tint-2}"
    textColor: "{colors.fg}"
    rounded: "{rounded.card}"
    height: "48px"
    padding: "0 16px"
  nav-cell:
    backgroundColor: "{colors.bg}"
    textColor: "{colors.fg}"
    typography: "{typography.control}"
    height: "56px"
    padding: "0 24px"
  nav-cell-current:
    backgroundColor: "{colors.fg}"
    textColor: "{colors.bg}"
  nav-logo:
    backgroundColor: "{colors.blue}"
    textColor: "{colors.onblue}"
    height: "56px"
    padding: "0 24px"
  row-hover:
    backgroundColor: "{colors.tint-1}"
    textColor: "{colors.fg}"
  artwork:
    rounded: "{rounded.art}"
    edge: "inset 1px, text colour at 8%"
  badge:
    backgroundColor: "{colors.tint-2}"
    textColor: "{colors.fg}"
    rounded: "{rounded.pill}"
---

# Design System: Marquee

## Overview

**Creative North Star: "The Picture House"**

Three things make a page recognisably Marquee, and each comes from a cinema. The **ticket** is the logo and the one red. The **marquee** is the titles: tall, narrow, bold letters, as on the board over the door. The **screen** is the top of Home and of a title's page: always dark, whatever the page is, because a picture is shown in the dark. Everything else is the paper programme, and stays quiet so those three are heard. Before adding a fourth idea, take something away.

Marquee for the web is an index of what the viewer owns: titles, episodes, channels, people. It speaks one language, the quiet one, which the Apple apps speak too (`Flow/Design/Theme.swift`): warm paper and ink, a bold page title at the top of each page, section titles with a chevron, pill and round buttons, capsule chips and segmented controls on a subtle surface, tinted rounded cards, and almost no lines. The earlier boxy Index language (giant uppercase titles with a heavy rule, outlined square buttons, red mono section labels, numbered lists) is gone from every page; what survives of it is the paper, the ink, the three themes and the small facts lines (see Quiet Language).

The page is warm paper and black ink, or the reverse: both sides are first-class. The system's side is followed until the viewer chooses, in the top bar, and the choice is kept in that browser. The colours come from the chosen theme (Settings → Appearance → Theme; see Themes below), Admit One unless chosen. Pages are told apart by space and their section titles, not by rules; there are no 2px rules left anywhere on a page. Controls sit on the subtle surface (`--tint-2`), cards and groups on the quieter one (`--tint-1`), with a faint hairline (`--tint-2` or `--tint-3`) between rows where rows need dividing. Artwork is the only colour on most screens. It is rounded a little (`--radius-art`) and wears no frame, only a faint line just inside its edge; it is never shadowed.

Artwork and reading surfaces use the selected Marquee palette. Navigation, sheets and video controls float above them as glass, with a light-catching edge, depth and stronger tints where people read. Where the browser supports the bevel filter, the navigation material bends the artwork at its edges. The red ticket sits on its own. Desktop tabs and utilities each have a compact capsule. On phones, the tabs move into the bottom dock. The selected tab moves on pointer input and snaps into place with reduced motion. Glass answers touch as iOS's interactive glass does (`lib/glassTouch.ts`): pressed, a control swells a little on a spring and glows under the finger, then settles back; a bar only leans and a sheet only glows. Under a mouse a soft light follows the pointer across the glass, and every pane carries a sheen from its upper left. On phones the tab bar shrinks to a round pane holding the current tab while the page scrolls down, and grows back on scrolling up or a tap; its selection can be dragged along the bar like a lens, and letting go over a tab goes there. The edge bend is Chromium's alone: Safari and Firefox can't draw an SVG filter as a backdrop, and keep the blur, sheen and rim.

**Key Characteristics:**
- Paper `#f4f1ea` and ink `#0a0a0a` (dark: ink `#0d0b0a` and paper `#f4f1ea`) in the default theme; everything else is the mark, the action or a quiet tint.
- No rules: one section gap and a section title separate sections, and a faint hairline divides rows. Artwork has no frame.
- One family: Instrument Sans on every device, at its normal width for reading text and controls and condensed (75%) for titles. Two widths of one family, never a second sans beside it.
- The screen is dark in both modes: Home's lead and a title's hero, like the player, carry `data-theme="dark"`.
- Codes people read character by character use Ioskeley Mono, an open-licensed face drawn after Berkeley Mono. The viewer can choose another typeface in Settings > Appearance, and one of its own for titles; only Instrument Sans has the condensed cut, and the others set titles at their one width.
- One colour marks and one acts (the theme's; in Admit One they are the same red). Nothing else is coloured.
- Round: controls are capsules, a list's icon is a small rounded square, cards and fields are `--radius-card`, artwork is `--radius-art`; badges are tinted pills.
- Interaction is quiet: hover deepens the surface one step, the current choice is a solid ink pill, a primary button turns to the action colour on hover, focus is a ring in the action colour.

## Colors

Every theme has a light and a dark side, defined as tokens in `styles/tokens.css`: Admit One on `:root` (light) and `:root[data-theme="dark"]` (dark), the other themes under `[data-palette]`. A pre-paint script in `index.html` sets `data-theme` (light or dark) from the saved choice or `prefers-color-scheme`, and `data-palette` (the theme) from the saved setting, so no first frame is the wrong one. A subtree can force dark with `data-theme="dark"` (the player does), and the derived tokens follow. The values below are Admit One's; the other themes' are in Themes.

### Primary
- **Ink / Paper** (`--fg` / `--bg`): `#0a0a0a` on `#f4f1ea`, and in dark `#f4f1ea` on `#0d0b0a`. Text, rules, borders, the solid button, the current nav cell. 17.5:1.

### Secondary
- **Mark** (`--red`): `#c9120a` light, `#ff5a4e` dark. Section labels, row numerals, the second line of a title pair, progress fills, markers, "live", the dotted underline of a quiet link, destructive hover. 5.2:1 on paper (4.8:1 on the first tint), 6.4:1 on ink. Never for body text.
- **Action** (`--blue`, text on it `--onblue`): in Admit One the same red, `#c9120a` with white, in dark `#ff5a4e` with ink. Links, hover fills, selection, the focus ring, the Marquee logo cell, switch tracks. In Index it is blue (`#1a3dff`, dark `#8fa2ff`) and in Opening Night gold. `--blue-pressed` is the fill while pressed. The names are from when the action was always blue: `--red` is the theme's mark, `--blue` its action.

### Neutral
- **Muted** (`--muted`): `#57534c` / `#b6b0a7`. Secondary text, metadata. 6.8:1 or better on paper.
- **Faint** (`--faint`): `#625d55` / `#948e85`. Captions, placeholders, disabled. 5.8:1 on paper, 5.3:1 on the first tint; never body copy.
- **Tints** (`--tint-1..3`): quiet fills for what is not there yet or is only a track: skeletons (in the shape of what they stand for, no frame), slider and progress tracks, a hovered menu item. Tints are the quiet surfaces of the language: `--tint-2` for controls (buttons, chips, fields, the segmented track), `--tint-1` for cards and groups (Settings groups, Stats cards, the filters sheet), `--tint-3` for a hover, a track or a hairline inside a card.
- **Warn** (`--warn`): degraded states ("may stutter"). Rare.

The tokens are semantic: `--bg --fg --red --blue --blue-pressed --onblue --muted --faint --rule`, with `--tint-1..3` for tracks and skeletons. The previous system's names are gone.

### Themes

Four, chosen in Settings → Appearance → Theme (the apps' Settings → General → Theme, the same ids: `admitOne`, `index`, `openingNight`, `studio`), saved as `palette` and carried in a setup file or link as the apps' `general.theme`. Admit One is the default. Light or dark is separate: the Light and Dark cell in the top bar, kept per browser.

| Theme | Marks | Acts | Paper, light / dark |
|---|---|---|---|
| **Admit One** | red `#c9120a` / `#ff5a4e` | the same red, `#c9120a` / `#ff5a4e` | `#f4f1ea` / `#0d0b0a` |
| **Index** | red `#c9120a` / `#ff5a4e` | blue `#1a3dff` / `#8fa2ff` | `#ffffff` / `#0a0a0a` |
| **Opening Night** | red `#c9120a` / `#ff5a4e` | bulb gold `#8a5a00` / `#ffb21a` | `#fbf7ee` / `#0a0a0a` |
| **Studio** | blue `#1a44ea` / `#178bff` | ink `#010205` / `#fafbff` | `#ffffff` / `#010205` |

Studio is the one theme that changes shape as well as colour, after a premium engineered design system: controls are rounded rectangles at 12px (`--radius-pill`, so a control 24px tall or less is still a capsule and a square one is a rounded square rather than a circle), cards and sheets 24px, artwork and tiles 12px; rules are 1px hairlines in a soft grey (`--rule-ink`) instead of ink; the focus ring is the blue mark (`--focus`) rather than the action; and the glass frosts (a heavier blur, no rim of light or sheen, one soft shadow). Its greys are cool. A control that is round in the other themes takes `--radius-pill`, not `50%`, so it follows.

Every value, both sides, is in `testdata/contracts/themes.json`, which the apps' FlowKit and the website's tests both read: `tokens.css` and `index.html` are checked against it, and every pair the design uses (ink on paper; muted and faint on paper and on the first tint; the mark and the action on paper and tints; on-action on the action and its pressed fill; warn on paper) is checked for AA on both sides of all four. Change a colour in the file and in `tokens.css` together.

### Named Rules
**The Two Accents Rule.** One colour marks and one acts; a screen has no third colour besides artwork. If something is both, it acts. In Admit One the two are the same red, so a mark that sits inside an action fill (a row's numeral under the pointer) takes `--onblue`, as muted text does.
**The Solid Ink Rule.** The current choice (a chip, a segment, a day, a pressed toggle) is a solid ink pill with paper text, and the one next action is a solid ink pill as well; a hover steps the surface one tint deeper (a primary pill turns to the action colour). Never glow, shadow or underline thickness.
**The Dark Screen Rule.** Words over artwork sit on the theme's dark side in both modes. Never fade a picture into paper: it fogs the picture, and a logo drawn in white (most are) disappears.
**The Contrast Rule.** Every text pair is AA in both sides of every theme. The mark and the action are checked on paper and on the tints, and on-action text on the action fill; a mark is never left on an action fill.

## Typography

**Titles** are set by five tokens, so a face and its drawing change together: `--font-title`, `--title-stretch`, `--title-scale`, `--title-weight` and `--title-track` (`styles/tokens.css`). In Instrument Sans they are `condensed`, 1.18, 700 and -.005em: the narrow cut is set 18% larger to fill the same line. In any other face they are `normal`, 1, 600 (section titles) and -.02em. Write a title as `font: 700 var(--title-stretch) <size> / <leading> var(--font-title)`, with a size token that already carries the scale (`--fs-page-title`, `--fs-section`) or `calc(<size> * var(--title-scale))`. The sizes below are before the scale.
**Page title:** the title face at 700, `--fs-page-title` (34px on a phone, 44px from 721px), line-height 1.1, in the title's own case ("Explore", "Watch History"), with no rule under it (`.page-title`, `PageHead`). It is the page's h1. A small muted count can follow it ("123 watched") only when it adds something. A person's and a collection's name use the same style.
**Display:** the title face at 700, no uppercase, line-height 1.02: only the Home lead's name when TMDB has no logo, and a title page's name likewise (`--fs-display`, stepping down by length). It is no longer a page title.
**Headings:** the title face for section titles, empty-state headlines and Stats' one big number; the text face, semibold 17px, for row titles and the names of groups inside a card or sheet.
**Interface:** the one typeface, 400/600: Default (Instrument Sans on every device; never Segoe UI or Roboto), or the viewer's choice of the faces in `lib/typeface.ts`. It sets reading text too, and: nav, buttons, rows, settings, form fields, body copy that isn't reading text, footers. Chosen in Settings → Appearance; it is `<html data-font>`, set before first paint, and `--font` follows it (`styles/tokens.css`). Control text is semibold 15px, sentence case. On a touch screen a field's text is 16px, because iOS zooms the page into anything smaller (global.css).
**Facts and figures:** the interface face (`--font`, the viewer's choice) at 400/600 with `font-variant-numeric: tabular-nums`, as Apple's TV and Music apps set them: the fact and meta lines under artwork (13px regular), runtimes, sizes, times, ratings' names, the guide's clock and the shortcuts' keys, with small labels at 12px semibold. Monospace (`--font-mono`: Ioskeley Mono) is only for codes people read character by character: the account number, the sync key and PIN fields.
**Reading:** the text face at 400. Overviews, reviews, biographies, episode synopses. `.reading` sets it at 17px/1.6 within the measure.

All are SIL OFL, from the `@fontsource` and `@fontsource-variable` packages (Ioskeley Mono from `src/assets/fonts`), through Vite (`styles/fonts.css`): latin and latin-ext only, `font-display: swap`, every face but Ioskeley Mono (400 to 700) is variable. Instrument Sans's file has the width axis as well as weight, so text and titles come from one download (57 KB for latin, 27 KB more than weight alone); it is preloaded with the page. Any other face is downloaded only when chosen (or previewed on Settings → Appearance). Each web font has a metric-matched Arial stand-in (Instrument Sans has a second, narrow one for titles) ahead of the system stack so the swap barely moves anything. The licences are in `public/fonts/` and Settings → About → Open Source Licences.

### Hierarchy
- **Page title** (title face, 700, 34px on a phone and 44px from 721px, 1.1): every page's h1, with no rule.
- **Row title** (600, 17px, 1.25): a row in a list, with a muted 15px subtitle under it.
- **Section title** (title face, `--fs-section`: 22px on a phone and 28px from 721px, title case, `SectionHeader`): the name of every section on the browsing pages, followed by a chevron where a page opens from it; the title itself is the link ("See All Trending Movies").
- **Text action** (600, 15px, action colour, `.text-action`): the small trailing action of a section (More, Watch Season, Clear).
- **Body** (400, 15px, 1.5, the viewer's typeface): interface text. Control text is 600 15px, sentence case. The steps are the same in every face, sized so the mono face still fits.
- **Reading** (400, 17px, 1.6): anything a person reads as prose, 62ch at most.
- **Meta** (400, 13px, the interface face with tabular figures, muted): `2h 47 · 8.4`-style lines under artwork.

### Named Rules
**Mono Is for Codes.** Anything you press, the interface's own sentences, small print and facts lines take the viewer's typeface, with tabular figures where numbers should line up. The mono face (Ioskeley Mono) is kept only for codes read character by character (account number, sync key, PIN) and for the viewer's own Mono choice. Prose and controls are in the text face, and titles in the title face. Each place says which it is (`var(--font)`, `var(--font-title)` or `var(--font-mono)`); nothing is mono only because it inherits.
**The Tabular Rule.** Times, durations, sizes, ratings and counts use tabular figures (`.num`, set globally on `time`, `td`, `th`).

## Layout

One column of content with a generous side gutter (`--gutter`: `clamp(20px, 4vw, 64px)`; `--page-inset` grows it past 1800px). Structure is a page title (no rule) on every page, then sections each opened by a section title and told apart by one space (`--section`, 36px; 28px on a phone). Posters in a row or a grid are `--poster-gap` apart (10px; 12px from 721px) and every card is the same size whatever its name: a fixed 2:3 poster, one line of facts and one line of title cut with an ellipsis, in a caption of fixed height. Lists (Library, Settings, History, Live TV, Upcoming) are rows with a leading icon or artwork and a faint hairline between them. Space is the 4-pt scale `--space-xxs` to `--space-xxxl`.

The top bar is fixed, `--nav-height` high, with no rule. At 720px and narrower it is a single row (logo, Sample pill, Settings, theme), and the sections move to a fixed tab bar at the bottom with the safe-area inset. Touch targets are 44px or more in both: where a control is drawn smaller (a chip, a segment, a section's link, a name), an empty `::before` inside `@media (pointer: coarse)` carries the hit area past it.

### Named Rules
**The Space Is the Divider Rule.** There is no rule between sections or under a page title anywhere: one `--section` of space and the section title do it. Rows in a list get a faint hairline (`--tint-2`, or `--tint-3` inside a tinted card) or none.

## Elevation & Depth

None on content. There are no shadows, blurs, glass, gradients or translucency on content itself. What floats above it is Liquid Glass (`styles/glass.css`): the navigation, and in the film and live players the control capsules, the transport circles, Skip Intro, the panels, notices and cards. The filters sheet takes the glass's edge and shadow but is solid paper inside: it is a form, and posters showing through it made its chips vanish. The fades of the dark screens (Home's lead, a title's hero) and the player's scrim behind its controls are the only gradients.

### Named Rules
**The Flat Rule.** If a `box-shadow` or `backdrop-filter` is in a diff outside the glass material (`liquid-glass`, the navigation and the players), it is wrong, and a gradient is wrong outside the player and the dark screens' fades. (A 1px ring made with `box-shadow: 0 0 0 1px var(--hair)` is a border in disguise and is allowed, and so is artwork's inset edge, `box-shadow: inset 0 0 0 1px var(--art-edge)`.)

## Motion

Motion explains state and never decorates: a thing that appears eases in, a thing that leaves is quicker, a press is felt. The rules follow the animations.dev course (the `animate` skill) and are tokens in `styles/tokens.css`.

**Widths.** Rules and control borders are `--border-w` (2px) through `--rule`; a list's row dividers are `--rule-thin` (1px); fine marks use 1px. Artwork has no frame: its only line is the faint 1px edge inside it (`--art-edge`, the text colour at 8%). Cells that share an edge pull `--border-w-neg`, so the join is one rule wide at any width. Keyboard focus is 3px (`--focus-w`), thicker than any rule, so it is never mistaken for one. In dark the rule stays the full paper colour: softening it read as grey borders, not Index.

**Tokens.**
- `--ease-out` `cubic-bezier(.16, 1, .3, 1)`: every entrance and exit, and press feedback. Exits use it too, only shorter: `ease-in` starts slow, which delays the moment a viewer is watching.
- `--ease-move` `cubic-bezier(.645, .045, .355, 1)`: something already on screen that moves or breathes (skeleton pulse, the connecting bar).
- `ease` for hover colour, background and opacity changes. `linear` only for spinners and clocks (the Up Next countdown).
- Durations: `--dur-hover` 100ms (colour on hover), `--dur-state` 150ms (small state), `--dur-exit` 160ms, `--dur-move` 250ms, `--dur-enter` 300ms. UI motion stays under 300ms.

**Rules.**
1. Only `transform` and `opacity` move; colour and `background-color` change on hover. No `width`, `height`, `margin`, `top`, `left` or `border-width` in a transition or keyframe. Bars scale (`scaleX` with `transform-origin: left`) instead of resizing; three small things grow in size instead, because scaling would spoil their round ends, and each sits alone so nothing else on the page moves: the lead's current dot (`width`), the player's scrubber rail (`height`) and the phone's dock as it shrinks (contained).
2. Entrances use the individual `translate` and `scale` properties, never `transform`, so reduced motion can clear them in one rule. Nothing starts from `scale(0)`: sheets and menus start at 0.96 with opacity 0. Only one thing enters per container.
3. A sheet that unmounts plays its exit first: `useLeave` (`lib/leave.ts`) sets `data-leaving`, the CSS fades or slides it back the way it came, and the close runs 160ms later. The leaving sheet takes no clicks. Under reduced motion it closes at once.
4. Popovers grow from their trigger's corner (`transform-origin`), modals from the centre. A menu opened by keyboard or pointer is 150ms; a menu is not animated out.
5. Hover is gated to `(hover: hover)`, 100ms, colour only; press is `scale(.97)` on buttons, chips and the round buttons, through the individual `scale` property so reduced motion clears it. Keyboard-driven actions (arrow keys in lists, shortcuts) are instant.
6. Page changes use the View Transitions API where it exists (`defaultViewTransition` on the router): a quick opacity cross-fade of the page, with the top bar its own layer so it never fades. A title's poster still zooms into its page (`zoom.ts`). Browsers without it just swap.
7. Never block input: no animation waits to be clicked through, and nothing has `pointer-events` while it is leaving.
8. Keep content visible by default: a failed stylesheet or script leaves everything readable.

The Home lead's cross-fade is opacity only, the leaving slide over the new one for `--dur-enter`; a swipe moves with the finger (`transform`, direct manipulation, not an entrance) and settles in `--dur-move`.

**Reduced motion** means gentler, not none. One rule in `global.css` clears `translate` and `scale` everywhere and the view-transition zoom; opacity and colour changes stay, so state is still legible. Decorative loops (skeleton pulse, the idle connecting bar) stop; the spinner slows to 3s per turn so it still reads as busy; auto-advance and smooth scrolling are off. Transform-based transitions (the Home lead's rise, the scrubber rail, the Up Next lift) have their own reduce blocks next to them.

## Shapes

Controls are capsules (`--radius-pill`), a list's leading icon is a rounded square (`--radius-tile`, 10px), cards, groups, fields and dialogs are `--radius-card` (14px) or larger for a sheet (24px), and round icon buttons are circles. Artwork (posters, stills, episode thumbnails, backdrops in rows, service logos) is `--radius-art` (8px, 10px from 721px, as the iPad and Mac apps) with no frame; badges (a content rating, a resolution) are tinted pills; a person's photo is a circle; the ticket wordmark keeps its square corners. The player has `--radius-player` (10px) and `--radius-player-full`.

## Components

### Buttons
Capsules, min-height 48px, 600 15px in the viewer's typeface, sentence case, no outline. **Primary** (`.btn-primary`): a solid ink pill with paper text, the one next action on a screen (Play, Resume, Continue); it turns to the action colour on hover. **Secondary** (default `.btn`, `.btn-secondary`): a tinted pill (`--tint-2`) with an icon and a label; hover is `--tint-3`. **Quiet** (`.btn-quiet`): no fill, for small actions. **Icon-only** (`.btn-circle`): a 48px tinted circle with an `aria-label`; a toggle that is on (`aria-pressed`) is solid ink. `.btn-danger` hovers red. Compact is 40px (44px on touch). Disabled goes faint. There are no outlined square buttons anywhere, Settings forms included.

### Chips and Segmented Controls
**Chips** (`.chip`) are capsules on `--tint-2`, sentence case semibold, in one horizontally scrolling row (`ChipRow`, with `aria-pressed`); the current one is solid ink. A **segmented control** (`explore/Controls.tsx`, `components/Choice.tsx`) is one capsule track on `--tint-2` with the selected segment a solid ink pill; it keeps `role="radiogroup"` and the arrow keys. Hover is `--tint-3`.

### Fields
Rounded (`--radius-card`), `--tint-2`, 48px, no outline until focus, the viewer's typeface. Focus is the ring in the action colour. Search is a pill with a magnifier at its left; Settings search is the same.

### Links
In running text: the action colour, underlined; hover turns ink. A `.quiet-link` (footers, emphasised phrases) is ink, 600, with a 2px dotted red underline at 4px offset. A small action in a section's header or under a paragraph is a `.text-action`. Focus is always the 3px ring in the action colour, 2px offset (`:focus-visible`).

### Navigation
The **logo** (left) holds the Marquee wordmark as an admit-one ticket (`components/Logo.tsx`), as in the app icon: a square-cornered ticket in the mark red (`--red`) 1.5em tall, MARQUEE across it in the one typeface at 700 with .2em tracking, a notch cut into each short end, a column of perforation dots and, on the stub, a ring with an ink centre. The notches and dots are real holes (a CSS mask), so the page shows through in both themes; the lettering and the ring take `--onblue`. The ticket is the mark red in every theme; on hover it takes the action colour (`--blue`). The app icon (favicon and installed-app icons: `public/icon.svg`, PNGs from `scripts/render-icons.mjs` at the repo root, drawn in `design/icon/admit-one.svg`) is Admit One: a red cinema ticket, tilted, with a white M and a perforated stub, on paper. The apps' icon is the same drawing as a layered Liquid Glass icon (`Flow/Resources/AppIcon.icon`). The sections follow as sentence-case links with no cell or rule around them (600 15px in the viewer's typeface): the current one is a pill on `--tint-2`, hover is `--tint-2`. At the end, a small `--tint-2` **Sample data** pill (only while sample data is on; "Sample" on a phone) and **Settings** and the **Light/Dark** toggle as 44px round tinted icon buttons with spoken labels; Settings is solid ink while it is the current page. The toggle is a button with `aria-pressed` (true when dark); its label names the theme it switches to. The bar slides away on scroll down and returns on scroll up or when it takes keyboard focus; with reduced motion it just appears and disappears. At the very top of Home, over the lead (the lead sets `data-hero` on `<html>`), it is transparent: white links and translucent white pills on a dark scrim that fades out over its first 90px, so it reads over any artwork. The moment the page scrolls it is paper again, and every other page has the paper bar throughout. On phones the sections are the tab bar: five equal tabs, a sentence-case 11px label under an icon, the current tab with a `--tint-2` pill behind its icon and ink text, the rest muted, and a 1px `--tint-3` hairline above the bar.

### Rows and Lists
A `.row` is full width: a leading icon in a small rounded tile (`.tile`, `--radius-tile` on `--tint-2`) or artwork, a title in sentence case semibold (`.row-title`), a muted subtitle (`.row-sub`) and, for a link, a chevron (`.row-chevron`). Rows in a `.rows` list have a faint hairline between them, and a hover or focus is `--tint-1`. A row reaches 8px past the column on each side so its icon lines up with the page title above it. Used for Library's pages, Settings sections, Live TV channels, Upcoming, History and Welcome's ways in. No numbering, no uppercase titles.

### Home Lead
The top of Home is one picture across the whole window: the backdrop runs edge to edge and up under the top bar, with no frame, rule, gutter or corner. It is a **dark screen** in both modes (`data-theme="dark"` on its root): the picture sinks at its foot into the theme's dark, so the words read on any artwork, and in light mode the paper starts at a clean edge under it. The fade is the dark `--bg` under an eased mask, mostly from the bottom and, from 721px, a little from the left; it is not a gradient to a named colour, so in dark mode nothing seams where the shelves begin. Home's first rows follow it: there is no greeting and no date between them (a level-1 heading, "This Afternoon" by the hour, stays for screen readers, visually hidden).

**Size.** A phone: 68% of the window's height (never under 320px), the backdrop cropped to fill, centred on the face-high third. From 721px: 16:9, capped at 75% of the window's height (never under 380px), so the first shelf shows under it.

**Over the fade**, centred on a phone and at the column's left edge from 721px (the dots at its right): the title's logo, one line of facts, then the buttons.
- **Logo**: TMDB's `images.logos` for the title, the viewer's language, then English, then one with no language (`lib/tmdb/logo.ts`; the lists a lead is picked from carry none, so each slide asks for its own, and only once it is the one on show or the next to be). At most 96px high on a phone, 88 to 160px from 721px. TMDB's logos are made for dark screens, which this is, so they are shown as drawn; only a plain black one has its lightness flipped (`lib/tmdb/logoTone.ts` measures it once loaded). It is hidden until measured. With no logo, or one that fails to load, the name stands in, in bold (Typography), never an empty space.
- **Facts**: one line in the interface face with tabular figures and a middle dot between the parts. Something started: `S3 E7 · 18m left` (where you are, how long is left), with a thin red bar under it for how far through. Anything else: `Drama · 2008 · TV-MA` (the first genre, the year, the rating as the viewer's region prints it). Parts it doesn't know are left out.
- **Buttons**: **Resume** (or **Play**) is the one solid pill with the play glyph; beside it a 56px tinted circle with a **+** adds the title to the Watchlist and turns solid ink with a **✓** while it is in (`aria-pressed`; its spoken name is "Add to Watchlist" or "Remove from Watchlist", as on a title page and in search).
- **Dots**: one for each title, small (8px), the one on show wider; each is a 28 by 44px button ("Title 3 of 10"). At their end a pause or play glyph (44px) stops the turning for good, or starts it again.

**What it shows.** The top picks from Settings → Shelves → Top Pick (up to ten, the primary source with the secondary one mixed in), and nothing from Continue Watching or Up Next, which are their own rows below. A pick the viewer has started still shows its facts as `S3 E7 | 18m left`, the red bar and Resume.

**Turning.** It turns by itself every 8 seconds with a cross-fade (the leaving picture fades out over the one beneath it, so it never dips to the page), when Settings → Shelves → Rotate Automatically is on. It never turns while the pointer or keyboard focus is in it or a finger is on it, while scrolled out of view, with the tab hidden, or under reduced motion; choosing a title (a dot, an arrow key, a swipe) is deciding where to stop, so it stays put from then on. A swipe on a touch screen follows the finger (the whole slide moves, the neighbour comes in beside it) and finishes the move or settles back; the arrow keys turn it from anywhere inside it. Only the slide on show is read or reached.

Behind the words the picture is one link to the title ("Details, <title>"), so a click anywhere on it opens the title's page. The old plate, 2px frame, printed line under the picture and `01 / 10` pager are gone; the apps draw the same lead in SwiftUI, and the Fullscreen style is no more: the lead is always edge to edge, and Settings keeps only its sources and rotation. Before the page's script runs, `index.html` paints the last visit's still in the same box with the same dark fade (the `.shell-*` rules, which repeat each theme's dark `--bg`).

### Quiet Language
Since November 2026 the apps (`Flow/Design/Theme.swift`) and the website speak one quiet language on every page; the website keeps its own faces, themes and tokens. The rules, as the website draws them (the shared pieces are `.page-title`/`PageHead`, `SectionHeader`, `.btn`, `.chip`, the segmented controls, `.row`/`.tile`, `.text-action` and `.field`):
- **Artwork** (posters, stills, backdrops, the Continue Watching stills) is rounded (`--radius-art`) with no frame, only the faint edge (`.art-shape`); the navigation bars are quiet too.
- **Page titles** are the bold h1 with no rule; **controls** are pills, capsules and round circles on the subtle surface; **lists** are rows with a leading tile or artwork and a hairline; **stats and groups** are borderless tinted cards; **people** are round photos; the **source picker** is a rounded sheet with a pill resolution badge and a small solid Play on each row.
- **Sections** are not opened by a rule and a red label. Each has the **section title** (`components/SectionHeader.tsx`): the title face, title case, `--fs-section`, with a chevron after it when a page opens from it, and the title itself is that link (accessible name "See All Trending Movies"; the section is still named by the title alone). There is no separate See All. The same header is used on Home, Explore, Library, Search, and a title's page (Cast, Seasons, Where to Watch, Reviews, More Like This, About). One space, `--section`, separates sections; cards in a row or grid are `--poster-gap` apart.
- **Cards** are one size in a row or grid whatever their names: artwork at its fixed shape (2:3, or 16:9 for a still), one line of facts, one line of title cut with an ellipsis, in a caption of fixed height (`Frame.module.css`), so a long name next to a short one changes nothing.
- **Home** has no greeting and no date: Continue Watching follows the lead after 24px.
- **A title's page** (`features/detail`) opens as the lead does, standing still (`TitleHero`): the same dark screen, the backdrop edge to edge and up under the top bar, with the title's logo (the name in bold when there is none) over it and one line of facts, the certification a small tinted pill. Under it, in the order people need them: **Play** (or Resume, with the episode code in muted type) and the round buttons of one size, Watchlist, Watched, Favourite and More (Trailer, Choose Source, Shuffle, Rewatch, Add to Calendar and Share); the synopsis clamped to three lines with More; then the ratings in equal columns (the source's mark and its score on one line, no boxes; the columns stay one width when more scores arrive and wrap into more of them) and who made it. From 1100px the ratings and the makers are a column of their own at the right, level with Play. Nothing goes between the picture and Play. The round buttons are filled with the quiet tint, not outlined, step one tint deeper on hover and invert when on. The progress for something started is a thin red bar without a box, under the facts.
- **A title's page has almost no lines.** No rule opens a section and nothing is boxed: artwork is rounded and review cards are tinted, neither outlined. Cast is a row of round photos (initials in a tinted circle with no photo; name and role under each, one line each), About is names over values in columns, Where to Watch is a muted name over its logos. **Reviews** are cards of one size (equal width and height, the words clamped to six lines, Read More opening the whole review in a dialog), in a row. There is no best-version table (it loaded late and moved the page): Play uses the best source and the picker, from Play (when Settings says to choose) or from More, lists them all.
- **No layout shift on a title's page**: the hero has a fixed height, the logo a fixed slot (the name, two lines at most, fills it when there is no logo), the facts line a fixed line, the ratings row and the synopsis their room from the first paint, and the logo and the rest fade in.
- **Episodes** (`Episodes.tsx`) are a row of equal 16:9 cards under "Season N", which is the picker (a select drawn as the title, with a chevron) and opens at the next episode to watch. Each card has the still, "Episode 7" in muted small print, the title on one line, runtime and rating, the air date, with the thin red bar or the watched mark as before. An episode with no still shows the show's backdrop, dimmed, with its number large over it, never an empty box; Up Next does the same.

### The Apps: One Quiet Language
The dark screen in light mode, the condensed titles and Play above the ratings are the website's, from December 2026; the apps don't have them yet, so what follows describes the apps as they are.

Since the end of November 2026 every screen of the apps (iPhone, iPad, Mac, Apple TV) speaks the language of Home's lead and the title pages; the boxy Index pieces (giant uppercase page titles over a 2px rule, outlined square buttons, outlined box chips and segments, red mono section labels, numbered uppercase index lists, square initials boxes) are gone from them. Marquee's identity stays: IBM Plex, the three themes and their colours, the ticket wordmark, and the small facts lines ("2024 · Science Fiction"). The pieces live in `Flow/Design/Theme.swift` and the browse pieces in `Flow/Features/Explore/ExploreView.swift`:
- **Page title** (`PageTitle`, `BrowseHead`, `PageHead`): San Francisco bold in the page's own case ("Explore", "Watch History", a person's name), 34pt on iPhone, 40 on iPad and Mac, 36 scaled on Apple TV, with no rule under it. A small muted note follows it only when it says something ("6 titles", "3 watched"). Apple TV's tab roots keep no title.
- **Buttons**: the next action is a solid ink pill (`PrimaryButtonStyle`, as Play); the rest are pills tinted with the quiet surface, with an icon and a label (`GlassButtonStyle`: Filters, Refresh, Add All to Calendar, Follow a Team, Leave Demo, Explore with Sample Data); an icon alone is a round tinted circle (`GlassButtonStyle(circle:)`). Words on controls are title case, never capitals (no uppercase labels: Title Case titles, sentence-case labels). Hover and focus invert to the action colour.
- **Segmented control** (`SegmentedTabs`): one capsule track on the quiet surface, the current segment a solid ink pill, semibold sentence case. **Chips** (`FilterChipStyle`): capsules on the quiet surface, the current one solid ink, in one horizontal scroll.
- **Section headers**: San Francisco semibold, title case, ink (`SectionHeader`, `SectionLabel`, `SectionHead`), with a chevron when they open something. Settings groups use the same voice a step smaller (`FilmSectionHeader`).
- **Lists** (Library's pages, Search's genres, the welcome screen's ways in, Settings, channels, the calendar, Watch History): a leading symbol in a small tinted rounded square (`RowIcon`, `SettingsIcon`) or the artwork on a rounded thumbnail (`RowThumb`), the title in semibold sentence case, a muted subtitle, a chevron, and a faint hairline (`Palette.separator`) between rows. No numbering. Settings rows sit in rounded groups on the quiet surface; switches are round.
- **Surfaces**: figures and grouped facts sit on tinted cards with no border (`quietCard`: Stats, reviews, the account number); fields are rounded on the quiet surface, outlined in the action colour while focused (`quietField`). Channel logos and guide programmes are rounded tiles (`Radius.icon`).
- **Artwork**: posters, stills, episode thumbnails, Continue Watching and Up Next cards, backdrops in rows, row thumbnails, library and person-credit posters and the player panels' artwork are rounded by `Theme.Radius.artwork` (8pt on iPhone, 10 on iPad and Mac, 8 × `Theme.scale`, about 15, on Apple TV) with continuous corners and no frame. One modifier, `artworkShape()`, clips the picture, any progress bar along its foot and any badge over it to that shape and draws the faint edge inside it (`Palette.artworkEdge`, the text colour at 8%, 0.5pt), so a black poster keeps its shape on the dark page and a white one on paper. `artworkShape(interactive: true)` adds the pointer and focus ring in the same shape; on Apple TV focused artwork also keeps its lift. Progress on artwork is 3pt (scaled on Apple TV) on a translucent dark track (`Palette.artworkTrack`). The Home lead stays edge to edge with no corners; people stay circles; the ticket logo is unchanged. Badges (the content rating on a title's page, a source's resolution, a spoiler tag) are tinted capsules with no stroke.
- **People**: a round photo, or initials in a tinted circle (`PersonPortrait`), in Cast, on a person's page above the name, and in search results.
- **Specific screens**: Home's lead pairs Play with a round **+** that adds the title to the Watchlist (a check once it is on it; Apple TV: "More Info" and "Watchlist" pills); the picture and logo open the title. The source list heads with the poster, the title and "7 sources", round Refresh and Close, capsule resolution chips, and rows with the resolution as a pill badge and a small solid Play. Upcoming's days are tall capsule pills. The Mac sidebar names each section with its symbol, the current one on a rounded tint.

### Page Head
`.page-title` / `PageHead`: the title (`--fs-page-title`) in the title's own case, with no rule under it. An optional muted count follows it on the same line, and a button or two (Refresh, Search channels) sit at the far end as round tinted circles, on the title's centre line beside a compact title (Live TV on a phone). A toolbar under it (`Toolbar`) is a wrapping row of a segmented control, pills and a select, with no rules.

### Loading, Empty and Error States
Loading is the ring (`.spinner`: ink with a red quarter) or a bar with a red fill (`.pbar`). Empty and error states (`StateView`, `ErrorScreen`) are a bold headline, one sentence on what to do next, and an action, left-aligned with the page. An address the site doesn't have is the same: what happened, then Go to Home and Search. App notes (offline, updated) are boxes bottom left, above the tab bar on phones.

### Artwork
Posters, stills and backdrops in rows are rounded (`--radius-art`: 8px, 10px from 721px) with no frame: the picture is cut by the corners and a 1px line of the text colour at 8% sits just inside its edge (`.art-shape` in global.css, an inset `box-shadow` on `::after`), invisible on ordinary pictures but enough that a black poster keeps its shape on the dark page and a white one on paper. Under each picture is its title, then at most one quiet line (see Cards). Hover is a 2px ring in the action colour just outside the picture and keyboard focus the 3px one; both follow the corners. People are round photos, with initials in a tinted circle when there is none. Progress is a 3px red bar along the foot of the picture, inside its corners, on a translucent dark track (`--art-track`) so it reads on a bright still, or a plain red line. Loading ghosts are the same shape: a rounded tint fill, then flat bars for the title and its line.

### Player Chrome and Scrubber (the exception)
The video player is a conventional streaming player: its layout and controls are unchanged and it sits on true black. It is always dark: its root carries `data-theme="dark"` so every token resolves to the dark set whatever the page's theme. It follows the viewer's typeface for its words (the panels, rows and notices), sets times and small labels in the same face with tabular figures and keeps bold for the title, red for the played part of the scrubber and blue for keyboard focus. Its controls are Liquid Glass, as in the iOS player: the buttons of the control row sit in two glass capsules (playback and volume on the left, the panels and window on the right), the touch transport is glass circles, and Skip Intro is a glass capsule. The scrubber is a rounded 6px line that grows to 10px under the pointer, with a round thumb. The panels and cards over the picture (options, audio and subtitles, episodes, Up Next, notices, the channel list) are glass sheets tinted heavily enough to read on a white frame, with quiet muted group names, no rules between rows, and rows that light as rounded panes under the pointer. Nothing in the player has a ruled edge: the glass's rim light is its edge.

### Cards
A card is its picture, its title, and at most one quiet line under the title in muted small print, never a line of facts above it. The line says only what helps choose: for something started, where you are and how long is left (`S3 E7 · 18m left`, `1h44 left`), the time left the one fact in red; for the next episode, `S2 E4 · Up next`; on a poster, what is true for you (`Watched`, `3 of 10`, `New episode`, `On server`), else nothing. The year closes the line when Show Release Year (posters) or Show Continue Watching Release Date (Continue Watching) is on. When it would end, the format it last played in, how many episodes are left, the runtime, the seasons and the rating are on the title's page, the source list and the player, not on a card. The spoken label still says all of it.

### Facts Lines and Rating Cells
A line of facts (`2024 · Science Fiction, Adventure · 2h47`) is set in the interface face with tabular figures and a middle dot between parts, as in the apps: it wraps only between parts, and a line with too little room loses whole facts off its end. On a title's page the facts over the picture read as the apps' do (FlowKit's `TitleHead.facts`): the year, two genres, then the number of seasons or the film's length, with the certification after them as a small tinted pill. Ratings are equal columns shared out as the apps do (`ratingColumns`: at most four to a line on a phone and in the wide page's side column, six between, spread evenly so seven are four and three and no score sits alone on a line): the source's mark (a Simple Icons glyph, 18px, drawn as one flat shape and `aria-hidden`; Popcornmeter has none there, so a generic bucket stands in) and the score in semibold, on one line at one height. The source's name is the item's tooltip and spoken name.

### Settings Rows
Settings are a list of sections (an icon tile, the name, and on a phone what it holds and a chevron) beside, or on a phone instead of, the open page. A group is a rounded card on `--tint-1` with a semibold sentence-case title above it, rows with a faint hairline between them and a muted sentence-case footer. Row labels are semibold 15px in the viewer's typeface. Switches are pills (`--faint` off, the action colour on, a round knob); selects are pills; fields are rounded; every button is a pill. **Typeface** and **Theme** (Appearance) are lists of rows, each set in its own face or with its swatches; the chosen row takes `--tint-3` and carries a check.

## Do's and Don'ts

### Do:
- **Do** open every page with the bold title as its h1, no rule, in the title's own case.
- **Do** separate sections with one section space and the section title; separate rows with a faint hairline or nothing.
- **Do** make the current choice a solid ink pill and the one next action a solid ink pill; make secondary buttons tinted pills with an icon and a label, and icon-only buttons round tinted circles with an aria-label.
- **Do** keep both themes AA, and check red and blue on both grounds and on the tints.
- **Do** set titles in the title face through its tokens, and everything else in the text face (`--font`): prose, everything you press, and small print and facts lines with tabular figures; reserve the mono face (`--font-mono`) for codes.
- **Do** keep targets at 44px or more, and the 3px focus ring on everything focusable.
- **Do** give artwork its rounded shape (`.art-shape`, `--radius-art`; `artworkShape()` in the apps) and no frame, with its facts as small print beneath (the interface face with tabular figures).
- **Do** use the tokens (`--bg --fg --red --blue --onblue --muted --faint --tint-1..3 --radius-*`) and let `data-theme` do the rest.

### Don't:
- **Don't** fade artwork into paper, or put words over a picture outside a dark screen.
- **Don't** use the condensed cut below 22px, or for anything you press or read as prose: it is for titles.
- **Don't** draw an outlined or square button, a numbered list, an uppercase page or row title, or a red mono section label: use the shared pieces (`.btn`, `.chip`, `.row`, `SectionHeader`, `PageHead`).
- **Don't** add a rule under a title or between sections.
- **Don't** frame artwork in ink, square its corners or outline a badge: a badge is a tinted pill.
