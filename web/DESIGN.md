---
name: Marquee
description: Admit One. Warm paper and ink, ruled with 2px lines where the page needs structure and 1px round artwork, a grotesque for titles, the viewer's own typeface for everything you press, monospaced type for small labels and figures, one red that marks and acts, as on the app's ticket icon. Index and Opening Night are the other themes.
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
    fontFamily: "'Archivo', 'Helvetica Neue', Helvetica, Arial, sans-serif"
    fontSize: "clamp(44px, 13.5vw, 72px) at the top of a title page; 0.82 of it for a section page; the Home lead sets a title without logo art at its own, smaller size"
    fontWeight: 700
    lineHeight: 0.84
    letterSpacing: "-0.03em"
  title:
    fontFamily: "'IBM Plex Sans', 'Helvetica Neue', Arial, sans-serif"
    fontSize: "40px"
    fontWeight: 700
    lineHeight: 1.1
  heading:
    fontFamily: "'IBM Plex Sans', 'Helvetica Neue', Arial, sans-serif"
    fontSize: "22px"
    fontWeight: 700
    lineHeight: 1.1
  reading:
    fontFamily: "'IBM Plex Serif', Georgia, serif"
    fontSize: "17px"
    fontWeight: 400
    lineHeight: 1.6
  body:
    fontFamily: "-apple-system, BlinkMacSystemFont, 'SF Pro Text', 'Segoe UI', Roboto, system-ui, sans-serif (the viewer's choice: System, Inter, Geist, Manrope or IBM Plex Mono)"
    fontSize: "15px"
    fontWeight: 400
    lineHeight: 1.5
  control:
    fontFamily: "the viewer's typeface, as body"
    fontSize: "13px"
    fontWeight: 600
    lineHeight: 1.1
    letterSpacing: "0.06em"
  label:
    fontFamily: "'IBM Plex Mono', ui-monospace, 'SF Mono', Menlo, monospace"
    fontSize: "13px"
    fontWeight: 600
    lineHeight: 1.3
    letterSpacing: "0.12em"
  meta:
    fontFamily: "'IBM Plex Mono', ui-monospace, 'SF Mono', Menlo, monospace"
    fontSize: "12px"
    fontWeight: 400
    lineHeight: 1.4
rounded:
  none: "0"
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
  section: "40px"
components:
  button:
    backgroundColor: "{colors.bg}"
    textColor: "{colors.fg}"
    typography: "{typography.control}"
    rounded: "{rounded.none}"
    height: "48px"
    padding: "0 18px"
  button-primary:
    backgroundColor: "{colors.fg}"
    textColor: "{colors.bg}"
  button-hover:
    backgroundColor: "{colors.blue}"
    textColor: "{colors.onblue}"
  button-danger-hover:
    backgroundColor: "{colors.red}"
    textColor: "{colors.bg}"
  chip:
    backgroundColor: "{colors.bg}"
    textColor: "{colors.fg}"
    typography: "{typography.control}"
    rounded: "{rounded.none}"
    height: "40px"
    padding: "0 14px"
  chip-current:
    backgroundColor: "{colors.fg}"
    textColor: "{colors.bg}"
  field:
    backgroundColor: "{colors.bg}"
    textColor: "{colors.fg}"
    rounded: "{rounded.none}"
    height: "48px"
    padding: "0 14px"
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
    backgroundColor: "{colors.blue}"
    textColor: "{colors.onblue}"
---

# Design System: Marquee

## Overview

**Creative North Star: "The Index"**

Marquee for the web is an index of what the viewer owns: titles, episodes, channels, people. The design is that of a printed index set by a Swiss typographer and then made brutal: a sheet of paper, ruled in ink, with one huge word at the top of each page and everything below it in rows, cells and plain lines. The language comes from reference material the owner chose (an index site with giant uppercase titles, bordered nav cells and ruled lists); nothing of its content, name or wording is used. The Apple apps share its paper, ink, type and inversion and, since the November 2026 pass, its quieter browsing pages (see Quiet Browsing Pages).

The page is warm paper and black ink, or the reverse: both sides are first-class. The system's side is followed until the viewer chooses, in the top bar, and the choice is kept in that browser. The colours come from the chosen theme (Settings → Appearance → Theme; see Themes below), Admit One unless chosen. Structure is made by **2px ink rules** (the nav, page heads, toolbars, Settings, controls), while browsing pages (Home, Explore, Library, Search, a title's page) are told apart by space and their section titles, not by rules (see Quiet Browsing Pages). Artwork is the only colour on most screens, and it sits in a **1px** ink frame: posters and stills are square, never rounded, never shadowed.

It is explicitly not: a glass or blur UI, a gradient or shadow UI, a rounded-card dashboard, a streaming service's dark carousel wall, a badge-and-pill interface, or a decorative film motif. Nothing is soft. The video player is one exception (see Player Chrome); the Home lead is the other: at the top of the page one picture runs edge to edge and fades into the paper, as a streaming app's hero does (see Home Lead).

**Key Characteristics:**
- Paper `#f4f1ea` and ink `#0a0a0a` (dark: ink `#0d0b0a` and paper `#f4f1ea`) in the default theme; everything else is the mark, the action or a quiet tint.
- 2px ink rules structure the page where it is a tool: under the nav, under page heads, around toolbars and controls, Settings; 1px ink lines divide the rows of a list and frame artwork. Browsing pages use one section gap and a big section title instead of rules.
- Open-source faces: Archivo for the giant title, Plex Sans for headings, Plex Serif for reading, Plex Mono for small labels and figures, and the viewer's own typeface (System, Inter, Geist, Manrope or Mono) for the interface and body text.
- One colour marks and one acts (the theme's; in Admit One they are the same red). Nothing else is coloured.
- Square: every radius is 0 outside the player.
- Interaction is inversion: hover fills with the action colour, the current place is inverted ink, focus is a ring in the action colour.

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
- **Tints** (`--tint-1..3`): quiet fills for what is not there yet or is only a track: skeletons (always inside a 2px frame), slider and progress tracks, a hovered menu item. Nothing that holds content is tint-filled, with two quiet exceptions: a review card (one size, no border) and the round buttons under Play; that is a rule and the inversion.
- **Warn** (`--warn`): degraded states ("may stutter"). Rare.

The tokens are semantic: `--bg --fg --red --blue --blue-pressed --onblue --muted --faint --rule`, with `--tint-1..3` for tracks and skeletons. The previous system's names are gone.

### Themes

Three, chosen in Settings → Appearance → Theme (the apps' Settings → General → Theme, the same ids: `admitOne`, `index`, `openingNight`), saved as `palette` and carried in a setup file or link as the apps' `general.theme`. Admit One is the default. Light or dark is separate: the Light and Dark cell in the top bar, kept per browser.

| Theme | Marks | Acts | Paper, light / dark |
|---|---|---|---|
| **Admit One** | red `#c9120a` / `#ff5a4e` | the same red, `#c9120a` / `#ff5a4e` | `#f4f1ea` / `#0d0b0a` |
| **Index** | red `#c9120a` / `#ff5a4e` | blue `#1a3dff` / `#8fa2ff` | `#ffffff` / `#0a0a0a` |
| **Opening Night** | red `#c9120a` / `#ff5a4e` | bulb gold `#8a5a00` / `#ffb21a` | `#fbf7ee` / `#0a0a0a` |

Every value, both sides, is in `testdata/contracts/themes.json`, which the apps' FlowKit and the website's tests both read: `tokens.css` and `index.html` are checked against it, and every pair the design uses (ink on paper; muted and faint on paper and on the first tint; the mark and the action on paper and tints; on-action on the action and its pressed fill; warn on paper) is checked for AA on both sides of all three. Change a colour in the file and in `tokens.css` together.

### Named Rules
**The Two Accents Rule.** One colour marks and one acts; a screen has no third colour besides artwork. If something is both, it acts. In Admit One the two are the same red, so a mark that sits inside an action fill (a row's numeral under the pointer) takes `--onblue`, as muted text does.
**The Inversion Rule.** The current place and every hover are shown by swapping colours (ink on paper becomes paper on ink, or ink on paper becomes on-action text on the action fill), never by tint, glow, shadow or underline thickness.
**The Contrast Rule.** Every text pair is AA in both sides of every theme. The mark and the action are checked on paper and on the tints, and on-action text on the action fill; a mark is never left on an action fill.

## Typography

**Display:** Archivo 700 (self-hosted). Page titles and the Home lead: uppercase, line-height .84, letter-spacing -.03em, and one scale. `--fs-display` (`clamp(44px, 13.5vw, 72px)`, stepping up at 721 and 1100px) is what a short title page name gets, and a section page's title (`--fs-head`, `.page-title`) is 0.82 of it. The Home lead usually sets no Archivo at all: it shows the title's logo art. A title that has none gets its name in Archivo capitals at `clamp(40px, 12vw, 56px)` under 721px and `clamp(40px, 4.8vw, 72px)` from there, up to three lines on a phone and two beside the column, and it steps down by length as a title page's name does. A title page's name, a person's and a collection's step down by length exactly as the lead does. Long words use `.page-title.long`.
**Headings:** IBM Plex Sans 600/700. Section and row titles, big numbers, empty-state headlines, the search bar's input. Uppercase for category names.
**Interface:** the viewer's typeface, 400/600: System (the default: the device's own font, SF Pro, Segoe UI or Roboto), Inter, Geist, Manrope or Mono (IBM Plex Mono). The body face: nav, buttons, rows, settings, form fields, body copy that isn't reading text, footers. Chosen in Settings → Appearance; it is `<html data-font>`, set before first paint, and `--font` follows it (`styles/tokens.css`). Control text is uppercase with .06em tracking.
**Labels and figures:** IBM Plex Mono 400/600, whatever the choice (`--font-mono`). The small uppercase labels (the red section labels, the page note, the names above a fact, `Browse by Genre`) and the lines of figures that should line up (the fact and meta lines under artwork, runtimes, sizes, times, ratings' names, the guide's clock, the shortcuts' keys, code and raw filenames).
**Reading:** IBM Plex Serif 400/600 and 400 italic. Overviews, reviews, biographies, episode synopses. `.reading` sets it at 17px/1.6 within the measure.

All are SIL OFL, from the `@fontsource` and `@fontsource-variable` packages, through Vite (`styles/fonts.css`): latin and latin-ext only, `font-display: swap`, only the weights above (Inter, Geist and Manrope are variable). Archivo 700 and Plex Mono 400 are preloaded by the build; the rest load when text uses them, so Inter, Geist and Manrope are downloaded only when chosen (or previewed on Settings → Appearance) and System downloads nothing. Each web font has a metric-matched Arial stand-in ahead of the system stack so the swap barely moves anything. The licences are in `public/fonts/` and Settings → About → Open Source Licences.

### Hierarchy
- **Display** (700, `--fs-head`, .84): the page title. A 2px rule runs under it, edge to edge.
- **Title** (700, 40/34px, 1.1, Plex Sans): a title page's name, a person's name.
- **Heading** (700, 22px, 1.1, Plex Sans): a row's title in a list.
- **Section title** (600, 22px on a phone and 28px from 721px, Plex Sans, title case, `SectionHeader`): the name of every section on the browsing pages, followed by a chevron where a page opens from it; the title itself is the link ("See All Trending Movies").
- **Label** (600, 13px, uppercase, .12em, red): the name of a section above its list, `Browse by Genre`.
- **Body** (400, 15px, 1.5, the viewer's typeface): interface text. Control text is 600 13px uppercase .06em. The steps are the same in every face, sized so Plex Mono, the widest, still fits.
- **Reading** (400, 17px, 1.6, Serif): anything a person reads as prose, 62ch at most.
- **Meta** (400, 12px, Plex Mono, muted): `2H 47 · 8.4`-style lines under artwork.

### Named Rules
**The Mono Is the Label Rule.** Anything you press, and the interface's own sentences, take the viewer's typeface. Plex Mono is fixed for the small uppercase labels and for lines of figures that should line up, whatever the choice, so the index's printed look survives in System or Inter. Anything you read as prose is serif. Headings are Plex Sans. The giant title is the only Archivo. Each place says which it is (`var(--font)` or `var(--font-mono)`); nothing is mono only because it inherits.
**The Tabular Rule.** Times, durations, sizes, ratings and counts use tabular figures (`.num`, set globally on `time`, `td`, `th`).

## Layout

One column of content with a generous side gutter (`--gutter`: `clamp(20px, 4vw, 64px)`; `--page-inset` grows it past 1800px). Structure is a page head (giant title, rule) on the section pages, then sections each opened by a section title and told apart by one space (`--section`, 36px; 28px on a phone). Posters in a row or a grid are `--poster-gap` apart (10px; 12px from 721px) and every card is the same size whatever its name: a fixed 2:3 poster, one line of facts and one line of title cut with an ellipsis, in a caption of fixed height. Lists (Settings, History) keep full-width ruled rows. Space is the 4-pt scale `--space-xxs` to `--space-xxxl`.

The top bar is fixed and 56px (+2px rule). At 720px and narrower it is a single 52px row (logo, Settings, theme), and the sections move to a fixed bar of bordered cells at the bottom, 52px high with the safe-area inset. Touch targets are 44px or more in both.

### Named Rules
**The Rule Is the Divider Rule (tools).** In Settings, toolbars, lists and controls, separate things with a line: a 2px rule opens a block, 1px lines separate its rows. **The Space Is the Divider Rule (browsing).** On Home, Explore, Library, Search and a title's page there is no rule between sections: one `--section` of space and the section title do it.

## Elevation & Depth

None. There are no shadows, blurs, glass, gradients or translucency on content. Depth is order: the nav is fixed above the page and is the same paper with a rule. Over video, the player's own chrome uses a flat translucent ink (`--overlay`). The Home lead's fade is the one gradient on content, and over the lead the top bar is transparent on a dark scrim (see Navigation).

### Named Rules
**The Flat Rule.** If a `box-shadow` or `backdrop-filter` is in a diff outside the player, it is wrong, and a gradient is wrong outside the player and the Home lead's fade. (A 1px ring made with `box-shadow: 0 0 0 1px var(--hair)` is a border in disguise and is allowed.)

## Motion

Motion explains state and never decorates: a thing that appears eases in, a thing that leaves is quicker, a press is felt. The rules follow the animations.dev course (the `animate` skill) and are tokens in `styles/tokens.css`.

**Widths.** Rules and control borders are `--border-w` (2px) through `--rule`; a list's row dividers are `--rule-thin` (1px); artwork frames (`--frame`, `--frame-w`: posters, stills, backdrops) and fine marks use 1px. Cells that share an edge pull `--border-w-neg`, so the join is one rule wide at any width. Keyboard focus is 3px (`--focus-w`), thicker than any rule, so it is never mistaken for one. In dark the rule stays the full paper colour: softening it read as grey borders, not Index.

**Tokens.**
- `--ease-out` `cubic-bezier(.16, 1, .3, 1)`: every entrance and exit, and press feedback. Exits use it too, only shorter: `ease-in` starts slow, which delays the moment a viewer is watching.
- `--ease-move` `cubic-bezier(.645, .045, .355, 1)`: something already on screen that moves or breathes (skeleton pulse, the connecting bar).
- `ease` for hover colour, background and opacity changes. `linear` only for spinners and clocks (the Up Next countdown).
- Durations: `--dur-hover` 100ms (colour on hover), `--dur-state` 150ms (small state), `--dur-exit` 160ms, `--dur-move` 250ms, `--dur-enter` 300ms. UI motion stays under 300ms.

**Rules.**
1. Only `transform` and `opacity` move; colour and `background-color` change on hover. No `width`, `height`, `margin`, `top`, `left` or `border-width` in a transition or keyframe. Bars scale (`scaleX` with `transform-origin: left`) instead of resizing; the scrubber rail grows with `scaleY`.
2. Entrances use the individual `translate` and `scale` properties, never `transform`, so reduced motion can clear them in one rule. Nothing starts from `scale(0)`: sheets and menus start at 0.96 with opacity 0. Only one thing enters per container.
3. A sheet that unmounts plays its exit first: `useLeave` (`lib/leave.ts`) sets `data-leaving`, the CSS fades or slides it back the way it came, and the close runs 160ms later. The leaving sheet takes no clicks. Under reduced motion it closes at once.
4. Popovers grow from their trigger's corner (`transform-origin`), modals from the centre. A menu opened by keyboard or pointer is 150ms; a menu is not animated out.
5. Hover is gated to `(hover: hover)`, 100ms, colour only; press is `scale(.97)` on `.btn:active`. Keyboard-driven actions (arrow keys in lists, shortcuts) are instant.
6. Page changes use the View Transitions API where it exists (`defaultViewTransition` on the router): a quick opacity cross-fade of the page, with the top bar its own layer so it never fades. A title's poster still zooms into its page (`zoom.ts`). Browsers without it just swap.
7. Never block input: no animation waits to be clicked through, and nothing has `pointer-events` while it is leaving.
8. Keep content visible by default: a failed stylesheet or script leaves everything readable.

The Home lead's cross-fade is opacity only, the leaving slide over the new one for `--dur-enter`; a swipe moves with the finger (`transform`, direct manipulation, not an entrance) and settles in `--dur-move`.

**Reduced motion** means gentler, not none. One rule in `global.css` clears `translate` and `scale` everywhere and the view-transition zoom; opacity and colour changes stay, so state is still legible. Decorative loops (skeleton pulse, the idle connecting bar) stop; the spinner slows to 3s per turn so it still reads as busy; auto-advance and smooth scrolling are off. Transform-based transitions (the Home lead's rise, the scrubber rail, the Up Next lift) have their own reduce blocks next to them.

## Shapes

There are no radius tokens: new code writes no radius. The round things on the page are the loading ring and, in the Home lead, the Resume pill, the Details circle and the dots. The player has `--radius-player` (10px) and `--radius-player-full`. Sliders have a square ink thumb and colour swatches are square chips with an ink edge.

## Components

### Buttons
Square, 2px ink border, min-height 48px, 600 13px uppercase .06em in the viewer's typeface. **Primary** (`.btn-primary`): solid ink, paper text; the one next action on a screen (Resume, Play). **Secondary** (default `.btn`, `.btn-secondary`): paper with the ink border. **Quiet** (`.btn-quiet`): no border, for icons and small actions. Hover fills blue with white text (blue border). `.btn-danger` hovers red. Icon buttons (`.btn-circle`, named for what it was) are 52px square. Compact is 40px (44px on touch). Disabled goes faint.

### Chips and Segmented Controls
Bordered mono uppercase cells. Current is inverted (ink fill, paper text), never blue. Hover is blue. Segmented controls share borders (cells touch).

### Fields
Square, 2px ink border, 48px, the viewer's typeface. Focus is the blue ring. Search is the exception in scale: a giant Plex Sans input in a ruled bar with a solid ink "go" block.

### Links
In running text: blue, underlined; hover turns ink. A `.quiet-link` (footers, emphasised phrases) is ink, 600, with a 2px dotted red underline at 4px offset. Focus is always the 3px blue ring, 2px offset (`:focus-visible`).

### Navigation
The top bar is bordered cells on a 2px bottom rule. The **logo cell** (left) holds the Marquee wordmark as an admit-one ticket (`components/Logo.tsx`), as in the app icon: a square-cornered ticket in the mark red (`--red`) 1.5em tall, MARQUEE across it in Plex Sans 700 with .2em tracking, a notch cut into each short end, a column of perforation dots and, on the stub, a ring with an ink centre. The notches and dots are real holes (a CSS mask), so the page shows through in both themes; the lettering and the ring take `--onblue`. The ticket is the mark red in every theme; on hover it takes the action colour (`--blue`). The app icon (favicon and installed-app icons: `public/icon.svg`, PNGs from `scripts/render-icons.mjs` at the repo root, drawn in `design/icon/admit-one.svg`) is Admit One: a red cinema ticket, tilted, with a white M and a stub ring, on paper. The sections, **Sample Data** (only while sample data is on, in red), **Settings** and the **Light/Dark** toggle follow as cells with 2px left borders: uppercase 600 14px in the viewer's typeface, 56px high. Current is inverted; hover is blue; focus is blue with an inset ring. The toggle is a button with `aria-pressed` (true when dark); its label names the theme it switches to. Between 721 and 1100px Settings and the toggle show icons only (spoken labels stay). The bar slides away on scroll down and returns on scroll up or when it takes keyboard focus; with reduced motion it just appears and disappears. At the very top of Home, over the lead (the lead sets `data-hero` on `<html>`), it is transparent: white cells and white 40% rules on a dark scrim that fades out over its first 90px, the current cell white with ink text, so it reads over any artwork. The moment the page scrolls it is paper again, and every other page has the paper bar throughout. On phones the sections are the bottom bar: five equal cells, icon over a 12px label, 2px top rule, current inverted.

### Rows and Lists
A `.row` is full width; on hover and focus it inverts to blue. A list (`.rows`) has a 2px rule above and 1px ink lines between rows. Numbered lists use red Plex Sans numerals (`01`) in a fixed column; titles are Plex Sans (uppercase for categories) or Serif; metadata is mono and muted, and turns white on the blue hover.

### Home Lead
The top of Home is one picture across the whole window: the backdrop runs edge to edge and up under the top bar, with no frame, rule, gutter or corner, and fades at its foot into the page's own colour so the words read on any artwork and the shelves begin where the picture ends. The fade is solid paper (ink in dark) under an eased mask, mostly from the bottom and, from 721px, a little from the left; it is not a gradient to a named colour, so it is exact in every theme. Home's first rows follow it: there is no greeting and no date between them (a level-1 heading, "This Afternoon" by the hour, stays for screen readers, visually hidden).

**Size.** A phone: 68% of the window's height (never under 320px), the backdrop cropped to fill, centred on the face-high third. From 721px: 16:9, capped at 75% of the window's height (never under 380px), so the first shelf shows under it.

**Over the fade**, centred on a phone and at the column's left edge from 721px (the dots at its right): the title's logo, one line of facts, then the buttons.
- **Logo**: TMDB's `images.logos` for the title, the viewer's language, then English, then one with no language (`lib/tmdb/logo.ts`; the lists a lead is picked from carry none, so each slide asks for its own, and only once it is the one on show or the next to be). At most 96px high on a phone, 88 to 160px from 721px. TMDB's logos are made for dark screens, so a light one on a light page (or a dark one on a dark page) has its lightness flipped (`lib/tmdb/logoTone.ts` measures it once loaded; the CSS inverts and turns the hue back, so a coloured logo keeps its colours). It is hidden until measured. With no logo, or one that fails to load, the name stands in, in Archivo capitals (Typography), never an empty space.
- **Facts**: one line in Plex Mono capitals with a 1px rule between the parts. Something started: `S3 E7 | 18M LEFT` (where you are, how long is left), with a thin red bar under it for how far through. Anything else: `DRAMA | 2008 | TV-MA` (the first genre, the year, the rating as the viewer's region prints it). Parts it doesn't know are left out.
- **Buttons**: **Resume** (or **Play**) is the one solid pill, the system's primary button made round, with the play glyph; **Details** is a 56px circle with the info glyph, the system's secondary button made round, its spoken name still "Details". Hover and focus invert them to the action colour as everywhere.
- **Dots**: one for each title, small (8px), the one on show wider; each is a 28 by 44px button ("Title 3 of 10"). At their end a pause or play glyph (44px) stops the turning for good, or starts it again.

**What it shows.** The top picks from Settings → Shelves → Top Pick (up to ten, the primary source with the secondary one mixed in), and nothing from Continue Watching or Up Next, which are their own rows below. A pick the viewer has started still shows its facts as `S3 E7 | 18M LEFT`, the red bar and Resume.

**Turning.** It turns by itself every 8 seconds with a cross-fade (the leaving picture fades out over the one beneath it, so it never dips to the page), when Settings → Shelves → Rotate Automatically is on. It never turns while the pointer or keyboard focus is in it or a finger is on it, while scrolled out of view, with the tab hidden, or under reduced motion; choosing a title (a dot, an arrow key, a swipe) is deciding where to stop, so it stays put from then on. A swipe on a touch screen follows the finger (the whole slide moves, the neighbour comes in beside it) and finishes the move or settles back; the arrow keys turn it from anywhere inside it. Only the slide on show is read or reached.

Behind the words the picture is one link to the title, so a click anywhere on it opens Details. The old plate, 2px frame, printed line under the picture and `01 / 10` pager are gone; the apps draw the same lead in SwiftUI, and the Fullscreen style is no more: the lead is always edge to edge, and Settings keeps only its sources and rotation. Before the page's script runs, `index.html` paints the last visit's still in the same box with the same fade (the `.shell-*` rules).

### Quiet Browsing Pages
Since November 2026 the apps (`Flow/Design/Theme.swift`) and the website lay out their browsing pages the same quiet way; they share paper, ink, type and inversion, and the website keeps its own faces, themes and tokens. The rules, as the website draws them:
- **Artwork** (posters, stills, backdrops, the Continue Watching stills) wears a **1px** ink frame (`--frame`), not 2px; controls and the rules that structure a tool page (nav, page heads, toolbars, Settings) keep 2px.
- **Sections** are not opened by a rule and a red label. Each has the **section title** (`components/SectionHeader.tsx`): Plex Sans semibold, title case, 22px on a phone and 28px from 721px, with a chevron after it when a page opens from it, and the title itself is that link (accessible name "See All Trending Movies"; the section is still named by the title alone). There is no separate See All. The same header is used on Home, Explore, Library, Search, and a title's page (Cast, Seasons, Where to Watch, Reviews, More Like This, About). One space, `--section`, separates sections; cards in a row or grid are `--poster-gap` apart.
- **Cards** are one size in a row or grid whatever their names: artwork at its fixed shape (2:3, or 16:9 for a still), one line of facts, one line of title cut with an ellipsis, in a caption of fixed height (`Frame.module.css`), so a long name next to a short one changes nothing.
- **Home** has no greeting and no date: Continue Watching follows the lead after a short space.
- **A title's page** (`features/detail`) opens as the lead does, standing still (`TitleHero`): the backdrop runs edge to edge and up under the top bar and fades into the page, with the title's logo (the name in Archivo when there is none) over it and one line of facts, the certification an outlined 1px badge. Under it, in this order: one row of ratings in equal columns (the source's mark and its score on one line, no boxes; the columns stay one width when more scores arrive and the row wraps into more of them); the synopsis clamped to three lines with More; then **Play** (or Resume, with the episode code in muted type) and the round buttons of one size: Watchlist, Watched, Favourite and More (Trailer, Choose Source, Shuffle, Rewatch, Add to Calendar and Share). The round buttons are filled with the quiet tint, not outlined, and invert when on. The progress for something started is a thin red bar without a box, under the facts.
- **A title's page has almost no lines.** No rule opens a section and nothing is boxed but artwork and review cards: Cast is a row of round photos (initials in a tinted circle with no photo; name and role under each, one line each), About is names over values in columns, Where to Watch is a muted name over its logos. **Reviews** are cards of one size (equal width and height, the words clamped to six lines, Read More opening the whole review in a dialog), in a row. There is no best-version table (it loaded late and moved the page): Play uses the best source and the picker, from Play (when Settings says to choose) or from More, lists them all.
- **No layout shift on a title's page**: the hero has a fixed height, the logo a fixed slot (the name, two lines at most, fills it when there is no logo), the facts line a fixed line, the ratings row and the synopsis their room from the first paint, and the logo and the rest fade in.
- **Episodes** (`Episodes.tsx`) are a row of equal 16:9 cards under "Season N", which is the picker (a select drawn as the title, with a chevron) and opens at the next episode to watch. Each card has the still, "Episode 7" in muted mono, the title on one line, runtime and rating, the air date, with the thin red bar or the watched mark as before. An episode with no still shows the show's backdrop, dimmed, with its number large over it, never an empty box; Up Next does the same.

### The Apps: One Quiet Language
Since the end of November 2026 every screen of the apps (iPhone, iPad, Mac, Apple TV) speaks the language of Home's lead and the title pages; the boxy Index pieces (giant uppercase page titles over a 2px rule, outlined square buttons, outlined box chips and segments, red mono section labels, numbered uppercase index lists, square initials boxes) are gone from them. Marquee's identity stays: IBM Plex, the three themes and their colours, the ticket wordmark, and the small mono facts lines ("2024 · SCIENCE FICTION"). The pieces live in `Flow/Design/Theme.swift` and the browse pieces in `Flow/Features/Explore/ExploreView.swift`:
- **Page title** (`PageTitle`, `BrowseHead`, `PageHead`): Plex Sans bold in the page's own case ("Explore", "Watch History", a person's name), 34pt on iPhone, 40 on iPad and Mac, 36 scaled on Apple TV, with no rule under it. A small muted note follows it only when it says something ("6 titles", "3 watched"). Apple TV's tab roots keep no title.
- **Buttons**: the next action is a solid ink pill (`PrimaryButtonStyle`, as Play); the rest are pills tinted with the quiet surface, with an icon and a label (`GlassButtonStyle`: Filters, Refresh, Add All to Calendar, Follow a Team, Leave Demo, Explore with Sample Data); an icon alone is a round tinted circle (`GlassButtonStyle(circle:)`). Words on controls are title case, never capitals. Hover and focus invert to the action colour.
- **Segmented control** (`SegmentedTabs`): one capsule track on the quiet surface, the current segment a solid ink pill, semibold sentence case. **Chips** (`FilterChipStyle`): capsules on the quiet surface, the current one solid ink, in one horizontal scroll.
- **Section headers**: Plex Sans semibold, title case, ink (`SectionHeader`, `SectionLabel`, `SectionHead`), with a chevron when they open something. Settings groups use the same voice a step smaller (`FilmSectionHeader`).
- **Lists** (Library's pages, Search's genres, the welcome screen's ways in, Settings, channels, the calendar, Watch History): a leading symbol in a small tinted rounded square (`RowIcon`, `SettingsIcon`) or the artwork on a rounded thumbnail (`RowThumb`), the title in Plex Sans semibold sentence case, a muted subtitle, a chevron, and a faint hairline (`Palette.separator`) between rows. No numbering. Settings rows sit in rounded groups on the quiet surface; switches are round.
- **Surfaces**: figures and grouped facts sit on tinted cards with no border (`quietCard`: Stats, reviews, the account number); fields are rounded on the quiet surface, outlined in the action colour while focused (`quietField`). Channel logos, guide programmes and row thumbnails are rounded tiles (`Radius.icon`). Posters, stills and the lead stay square, with their thin frame.
- **People**: a round photo, or initials in a tinted circle (`PersonPortrait`), in Cast, on a person's page above the name, and in search results.
- **Specific screens**: Home's lead pairs Play with a round **+** that adds the title to the Watchlist (a check once it is on it; Apple TV: "More Info" and "Watchlist" pills); the picture and logo open the title. The source list heads with the poster, the title and "7 sources", round Refresh and Close, capsule resolution chips, and rows with the resolution as a pill badge and a small solid Play. Upcoming's days are tall capsule pills. The Mac sidebar names each section with its symbol, the current one on a rounded tint.

### Page Head
`.page-title`: the Archivo title (`--fs-head`), uppercase, with the 2px rule under it running edge to edge. A short uppercase mono note or a count (`.page-note`) can sit at its right.

### Loading, Empty and Error States
Loading is the ring (`.spinner`: ink with a red quarter) or a bordered bar with a red fill (`.pbar`). Empty and error states (`StateView`, `ErrorScreen`) are a Plex Sans headline, one serif sentence on what to do next, and an action, left-aligned with the page. App notes (offline, updated) are ruled boxes bottom left, above the tab bar on phones.

### Artwork
Posters and stills are square, in a 1px ink frame, with their metadata as mono text underneath. Progress is a thin red bar along the foot of the picture, or a plain red line. Loading ghosts are the same box: a 1px frame with a tint fill, then flat bars for the printed line, title and year.

### Player Chrome and Scrubber (the exception)
The video player is a conventional streaming player: its layout and controls are unchanged and it sits on true black. It is always dark: its root carries `data-theme="dark"` so every token resolves to the dark set whatever the page's theme. It follows the viewer's typeface for its words (the panels, rows and notices), keeps Plex Mono for times and small labels and Plex Sans for the title, square panels and buttons, red for the played part of the scrubber and blue for focus. It uses `--radius-player` for any rounding. It has no 2px page rules on the picture itself. The panels beside or over it (options, X-Ray, episodes) are ink panels with 2px paper rules.

### Facts Lines and Rating Cells
A line of facts under a title (`2024 | 2 H 47 MIN | PG-13 | SCIENCE FICTION`) is mono uppercase with a 1px rule between parts, never a leading dot: it wraps only between parts and the rule a wrapped line would start with is clipped. On a title's page the facts over the picture are one line of mono capitals set apart by space, with the certification as an outlined badge, clipped whole facts at a time rather than wrapped. Ratings are one row of equal columns: the source's mark (a Simple Icons glyph, 18px, drawn as one flat shape and `aria-hidden`; Popcornmeter has none there, so a generic bucket stands in) and the score in Plex Sans semibold, on one line at one height. The source's name is the item's tooltip and spoken name.

### Settings Rows
Ruled sections, rows with labels in the viewer's typeface, group titles in mono capitals, square switches (ink off, blue on), square selects; footers in the viewer's typeface, muted, sentence case. **Typeface** (Appearance) is a ruled list of rows, each set in its own face with a sentence and a line about it; the chosen row is inverted and carries a check, like the current place everywhere else.

## Do's and Don'ts

### Do:
- **Do** open every tool page with the giant Archivo title and its 2px rule.
- **Do** divide tools and lists with rules (2px to open a block, 1px between rows), and browsing pages with one section space and the section title.
- **Do** show hover and the current place by inversion: blue on hover, ink on paper for current.
- **Do** keep both themes AA, and check red and blue on both grounds.
- **Do** set prose in Plex Serif, everything you press in the viewer's typeface (`--font`) and small labels and lines of figures in Plex Mono (`--font-mono`).
- **Do** keep targets at 44px or more, and a 3px blue focus ring on everything focusable.
- **Do** keep artwork square and in a 1px frame, with its facts as mono text beneath (Plex Mono whatever the typeface).
- **Do** use the tokens (`--bg --fg --red --blue --onblue --muted --faint --rule`) and let `data-theme` do the rest.

### Don't:
- **Don't** round a corner, add a shadow, a blur, a gradient or glass outside the player, the Home lead and a title's hero (and the round buttons).
- **Don't** use red or blue as decoration: red marks, blue acts, and that is all.
- **Don't** put a pill, badge or kicker on content (the Home lead's Resume is the one pill); labels are red mono text (the outlined certification badge and the lead's pill and circles are the exceptions).
- **Don't** hard-code a colour or a font: use the tokens, so both themes and the player's dark scope follow.
- **Don't** colour the current chip or tab blue: current is inverted ink.
- **Don't** use a second accent, an icon container or a card with a fill and a radius.
- **Don't** copy the reference's words, name, logo or images: Marquee keeps its own.
- **Don't** let text meet the edge of a ruled cell without padding.

## Notes

Marquee for the web is a front end for the viewer's own sources and hosts no content. The apps (SwiftUI) speak their own quiet version of it (see The Apps: One Quiet Language). The reference for this language is an index site the owner chose; only its grammar is used. Every screen has been restyled on this foundation.
