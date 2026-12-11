import SwiftUI
import FlowKit
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Marquee's design tokens, the app's side of web/DESIGN.md. Paper and ink, San Francisco as Apple's apps set it (bold for
/// titles and figures, body text for reading, SF Mono for codes), the viewer's own typeface (System unless Settings says
/// otherwise) for everything you press, one colour that marks and one that acts (the theme sets them: Admit One uses its
/// ticket red for both). Both sides of a theme are first-class and follow the
/// system unless Settings → Appearance says otherwise; the player is always dark (`darkScope()`).
///
/// The language is quiet: page titles in sentence case with no rule under them, solid pills for the next action, tinted
/// pills and circles for the rest, capsule chips and segmented tracks on the theme's subtle surface, lists with a faint
/// hairline or none. Artwork rounds a little and wears no frame, only a faint edge so it never melts into the page.
/// Nothing is shadowed or glassy outside the player, and a hover, a press or the tvOS focus is shown by inversion (action
/// fill, on-action text).
enum Theme {
    /// tvOS is viewed from ten feet away; everything scales up.
    static let scale: CGFloat = Platform.isTV ? 1.9 : 1

    /// Studio is the one theme that changes shape as well as colour (web/DESIGN.md, Themes): rounder cards and artwork,
    /// controls as rounded rectangles, a blue focus ring and frosted surfaces. Read through `ThemeState`, so a view that
    /// asks redraws when the theme changes.
    static var isStudio: Bool { ThemeState.shared.choice == .studio }

    /// A labelled control or a chip: a capsule (and so an icon-only control is a circle), except in Studio, where it is a
    /// rounded rectangle at 12, so a short chip is still a capsule and an icon button is a rounded square.
    static var controlShape: AnyShape {
        isStudio ? AnyShape(RoundedRectangle(cornerRadius: 12 * scale, style: .continuous)) : AnyShape(Capsule())
    }

    enum Space {
        static let xxs: CGFloat = 4 * Theme.scale
        static let xs: CGFloat = 8 * Theme.scale
        static let s: CGFloat = 12 * Theme.scale
        static let m: CGFloat = 16 * Theme.scale
        static let l: CGFloat = 24 * Theme.scale
        static let xl: CGFloat = 32 * Theme.scale
        static let xxl: CGFloat = 48 * Theme.scale
        /// Leading/trailing page margin.
        static var gutter: CGFloat { Platform.horizontalPadding }
        /// The one gap between sections on Home, a title's page, Explore and Library. Spacing separates them; no rule.
        static var section: CGFloat { Platform.isTV ? 64 : 32 }
        /// The gap between cards side by side, in every shelf and every poster grid.
        static var card: CGFloat { Platform.isTV ? 40 : 10 }
        /// The gap between the rows of a poster grid.
        static var cardRow: CGFloat { Platform.isTV ? 48 : 20 }
    }

    /// Controls are capsules and circles, drawn with `Capsule` and `Circle`. Artwork and the tinted surfaces that hold
    /// things round by a radius, always with continuous corners. The Home lead runs edge to edge and stays square.
    enum Radius {
        static let none: CGFloat = 0
        /// The player's own panels and chips.
        static let player: CGFloat = Platform.isTV ? 18 : 10
        /// Every poster, still, episode thumbnail and backdrop card: 8 on iPhone, 10 on iPad and Mac, and 8 scaled for
        /// ten feet on Apple TV (about 15, close to tvOS's own). Apply it with `artworkShape()`, never by hand.
        /// Studio cuts artwork at 12 everywhere but Apple TV, where the usual 15 already reads as 12 from the sofa.
        static var artwork: CGFloat {
            if Platform.isTV { return 8 * Theme.scale }
            if Theme.isStudio { return 12 }
            return Platform.isPhone ? 8 : 10
        }
        static var frame: CGFloat { artwork }
        static var poster: CGFloat { artwork }
        /// The Home lead and a title page's backdrop run edge to edge, so they have no corners.
        static let hero: CGFloat = none
        /// A tinted card or a grouped list: Stats' figures, a focused Apple TV row. Studio's cards are rounder, 24.
        static var card: CGFloat { Theme.isStudio && !Platform.isTV ? 24 : 14 * Theme.scale }
        static var tile: CGFloat { card }
        /// A text field.
        static let control: CGFloat = 12 * Theme.scale
        /// The small tinted square behind a row's symbol, a channel's logo or a source's thumbnail.
        static let icon: CGFloat = 8 * Theme.scale
    }

    /// Line widths. Rows are kept apart by a faint 1px hairline (`Palette.separator`) or by space alone; artwork has only
    /// its faint edge; keyboard and tvOS focus is thicker than any of them so it is never read as a line.
    enum Rule {
        static let heavy: CGFloat = 2 * (Platform.isTV ? 1.5 : 1)
        static let thin: CGFloat = Platform.isTV ? 2 : 1
        /// The edge inside artwork (`Palette.artworkEdge`): a single pixel on a Retina screen.
        static let edge: CGFloat = Platform.isTV ? 1 : 0.5
        static let focus: CGFloat = 3 * (Platform.isTV ? 2 : 1)
    }

    /// A colour with a light and a dark value, resolved by the system's appearance (or Settings → Appearance).
    struct Tone: Sendable {
        let light: UInt32
        let dark: UInt32
        var color: Color { Color(light: light, dark: dark) }
        #if os(iOS) || os(tvOS)
        /// For UIKit's appearance proxies (the segmented control), set again by `AppModel` when the theme changes.
        var ui: UIColor { UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) } }
        #endif
    }

    /// The tokens of the chosen theme (FlowKit's `ThemePalette`, which web/src/styles/tokens.css repeats), light then dark.
    /// Each read goes through `ThemeState`, which is `@Observable`: a view body that evaluates one is tracked by SwiftUI,
    /// so choosing another theme in Settings repaints every view that uses a colour at once, with no relaunch and no
    /// `.id` on the root (which would throw away navigation, scroll position and the player).
    enum Tones {
        private static func tone(_ token: KeyPath<ThemeTokens, UInt32>) -> Tone {
            let theme = ThemeState.shared.choice
            return Tone(light: ThemePalette.tokens(theme, dark: false)[keyPath: token],
                        dark: ThemePalette.tokens(theme, dark: true)[keyPath: token])
        }
        static var bg: Tone { tone(\.bg) }
        static var fg: Tone { tone(\.fg) }
        /// The mark: labels, numerals, progress, live.
        static var mark: Tone { tone(\.mark) }
        /// The action colour. Admit One acts in the same red it marks with; Index acts in blue, Opening Night in gold.
        static var spot: Tone { tone(\.spot) }
        static var onSpot: Tone { tone(\.onSpot) }
        static var muted: Tone { tone(\.muted) }
        static var faint: Tone { tone(\.faint) }
        static var warn: Tone { tone(\.warn) }
        static var tint1: Tone { tone(\.tint1) }
        static var tint2: Tone { tone(\.tint2) }
        static var tint3: Tone { tone(\.tint3) }
        /// Pressed action: a little deeper in light, a little paler in dark.
        static var spotPressed: Tone { tone(\.spotPressed) }
        // Older names.
        static var red: Tone { mark }
        static var blue: Tone { spot }
        static var onBlue: Tone { onSpot }
        static var bluePressed: Tone { spotPressed }
    }

    private struct PaletteEntry {
        let bg, fg, mark, spot, spotPressed, onSpot, muted, faint, warn, tint1, tint2, tint3: Color
        let focus, highlight, highlightPressed, artworkEdge, separator: Color

        init(_ theme: ThemeChoice) {
            func dynamic(_ token: KeyPath<ThemeTokens, UInt32>) -> Color {
                Color(light: ThemePalette.tokens(theme, dark: false)[keyPath: token],
                      dark: ThemePalette.tokens(theme, dark: true)[keyPath: token])
            }
            bg = dynamic(\.bg)
            fg = dynamic(\.fg)
            mark = dynamic(\.mark)
            spot = dynamic(\.spot)
            spotPressed = dynamic(\.spotPressed)
            onSpot = dynamic(\.onSpot)
            muted = dynamic(\.muted)
            faint = dynamic(\.faint)
            warn = dynamic(\.warn)
            tint1 = dynamic(\.tint1)
            tint2 = dynamic(\.tint2)
            tint3 = dynamic(\.tint3)
            let isStudio = theme == .studio
            focus = isStudio ? mark : spot
            highlight = focus
            highlightPressed = isStudio ? mark.opacity(0.85) : spotPressed
            artworkEdge = fg.opacity(0.08)
            separator = tint2
        }
    }

    private static let paletteCache: [ThemeChoice: PaletteEntry] = Dictionary(
        uniqueKeysWithValues: ThemeChoice.allCases.map { ($0, PaletteEntry($0)) }
    )

    /// The mark and the action, in the chosen theme: Admit One has one red for both, Index red and blue, Opening Night
    /// red and gold. Nothing else is coloured but artwork. The names say the role; `red` and `blue` are what they were
    /// called when those were always the two colours, and still read as mark and action.
    enum Palette {
        private static var current: PaletteEntry {
            let choice = ThemeState.shared.choice
            return paletteCache[choice] ?? paletteCache[.admitOne]!
        }

        /// Paper: every screen's background.
        static var bg: Color { current.bg }
        /// Ink: text, rules, borders, the solid button, the current tab.
        static var fg: Color { current.fg }
        /// Markers, labels, numerals, progress, live; never body text.
        static var mark: Color { current.mark }
        /// The keyboard and Apple TV focus ring: the action colour, except in Studio, which acts in ink and focuses in
        /// its blue mark.
        static var focus: Color { current.focus }
        /// The fill of whatever is hovered, focused or lit (with `onSpot` on it): the action colour, except in Studio. Its
        /// action is the ink its solid buttons are already filled with, so there a focused Resume would look unfocused;
        /// it lights in the blue mark instead.
        static var highlight: Color { current.highlight }
        static var highlightPressed: Color { current.highlightPressed }
        /// Action: links, hover and focus fills, selection, switch tracks.
        static var spot: Color { current.spot }
        static var spotPressed: Color { current.spotPressed }
        /// Text and icons on an action fill.
        static var onSpot: Color { current.onSpot }
        /// Secondary text and metadata.
        static var muted: Color { current.muted }
        /// Captions and placeholders; never body copy.
        static var faint: Color { current.faint }
        /// Degraded states: "may stutter".
        static var warn: Color { current.warn }
        /// Quiet fills for what is not there yet: tracks, skeletons, a hovered menu item. Nothing that holds
        /// content is tint-filled.
        static var tint1: Color { current.tint1 }
        static var tint2: Color { current.tint2 }
        static var tint3: Color { current.tint3 }
        /// Flat translucent ink for notices and chrome over video.
        static let overlay = Color(hex: 0x0A0A0A, opacity: 0.94)
        /// A rule or border: ink at full strength in both themes. Only the player uses it now; artwork has no frame.
        static var rule: Color { fg }
        /// The faint line just inside artwork's edge, so a black poster keeps its shape on the dark page and a white one
        /// on paper. Text colour at 8%: invisible on ordinary pictures.
        static var artworkEdge: Color { current.artworkEdge }
        /// Under a progress bar drawn on a picture: translucent dark, so the bar reads on a bright still too.
        static var artworkTrack: Color { overlay.opacity(0.5) }
        /// The faint line between the rows of a list.
        static var separator: Color { current.separator }

        // Names from before themes: the mark, the action and what sits on it.
        static var red: Color { mark }
        static var blue: Color { spot }
        static var bluePressed: Color { spotPressed }
        static var onBlue: Color { onSpot }

        // Older names, mapped onto the theme so every screen compiles while it is converted.
        static var ground: Color { bg }
        static var canvas: Color { bg }
        static var panel: Color { tint1 }
        static var elevated: Color { tint1 }
        static var surface: Color { tint1 }
        static var control: Color { tint2 }
        static var surfaceStrong: Color { tint2 }
        static var lineStrong: Color { tint3 }
        static var edge: Color { tint2 }
        static var line: Color { fg }
        static var hairline: Color { separator }
        static var text: Color { fg }
        static var textSecondary: Color { muted }
        static var textTertiary: Color { faint }
        static var print: Color { muted }
        static var error: Color { mark }
        static var gold: Color { warn }
        static var overPicture: Color { overlay }
    }

    /// Motion explains state and never decorates (web/DESIGN.md, Motion): an entrance eases out, an exit is quicker,
    /// a press is felt, and UI motion stays under 300 ms. Entrances and exits both decelerate; ease-in starts slow.
    enum Motion {
        static let hover = Animation.timingCurve(0.25, 0.1, 0.25, 1, duration: 0.12)
        static let state = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.15)
        static let exit = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.16)
        /// Something already on screen that moves.
        static let move = Animation.timingCurve(0.77, 0, 0.175, 1, duration: 0.24)
        static let enter = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.28)
        /// Critically damped Apple spring for UI settle and interruptible transitions.
        static let spring = Animation.spring(duration: 0.3, bounce: 0)
        /// Snappy zero-bounce spring for tactile press and toggle feedback.
        static let snappySpring = Animation.spring(duration: 0.2, bounce: 0)
        /// Momentum spring reserved for gesture and flick releases.
        static let momentumSpring = Animation.spring(duration: 0.35, bounce: 0.16)
        // Older names.
        static let snappy = state
        static let gentle = enter
        static let fade = state
    }

    /// The faces bundled for the Typeface settings (in Resources/Fonts, made by scripts/build-fonts.py and registered via
    /// UIAppFonts and ATSApplicationFontsPath; a missing one falls back to the system font rather than failing). Most are
    /// three static cuts, by PostScript name `<FontChoice.bundledFamily>-Regular`, `-SemiBold` and `-Bold`. Mona Sans and
    /// Zalando Sans reserve their names under their licence, so they ship as published, one variable file each, and are
    /// set to a weight through its wght axis. Everything else is San Francisco, which the system provides.
    enum Face {
        /// The variable files' own PostScript names (their default instance), for the faces shipped as published.
        static let variable: [FontChoice: String] = [.monaSans: "MonaSans-ExtraLight", .zalando: "ZalandoSans-Regular"]

        /// A static cut's PostScript name; nil for System, Mono and the variable faces.
        static func name(_ choice: FontChoice, _ weight: Font.Weight) -> String? {
            guard let family = choice.bundledFamily, variable[choice] == nil else { return nil }
            let cut = weight == .bold || weight == .heavy || weight == .black ? "Bold" : weight == .semibold ? "SemiBold" : "Regular"
            return "\(family)-\(cut)"
        }

        /// A bundled face at a weight and size, scaled with Dynamic Type relative to `style`; nil for System and Mono.
        static func font(_ choice: FontChoice, _ weight: Font.Weight, _ size: CGFloat, _ style: Font.TextStyle) -> Font? {
            if let name = name(choice, weight) { return Typeface.custom(name, size, style) }
            guard let platform = platformFont(choice, weight, size * Theme.scale) else { return nil }
            #if os(iOS)
            return Font(UIFontMetrics(forTextStyle: style.uiKit).scaledFont(for: platform))
            #else
            return Font(platform)
            #endif
        }

        private static func axisWeight(_ weight: Font.Weight) -> Double {
            weight == .bold || weight == .heavy || weight == .black ? 700 : weight == .semibold ? 600 : 400
        }

        #if canImport(UIKit)
        /// The face as UIKit draws it (the tab bar's labels).
        static func platformFont(_ choice: FontChoice, _ weight: Font.Weight, _ size: CGFloat) -> UIFont? {
            if let name = name(choice, weight) { return UIFont(name: name, size: size) }
            guard let base = variable[choice] else { return nil }
            let descriptor = UIFontDescriptor(fontAttributes: [
                .name: base,
                UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): [0x7767_6874: axisWeight(weight)],
            ])
            return UIFont(descriptor: descriptor, size: size)
        }
        #else
        static func platformFont(_ choice: FontChoice, _ weight: Font.Weight, _ size: CGFloat) -> NSFont? {
            if let name = name(choice, weight) { return NSFont(name: name, size: size) }
            guard let base = variable[choice] else { return nil }
            let descriptor = NSFontDescriptor(fontAttributes: [.name: base, .variation: [0x7767_6874: axisWeight(weight)]])
            return NSFont(descriptor: descriptor, size: size)
        }
        #endif
    }

    /// Typefaces. Marquee is set in San Francisco, as Apple's own apps are: page titles, headings, shelf titles, a title's
    /// name and big numbers in bold system type, which SF Pro Display takes over at large sizes; sentences people read
    /// (overviews, reviews, biographies) in plain system body text; and codes read character by character (the account
    /// number, the sync key, the Plex link code, a PIN) in SF Mono. The Titles setting can set the titles, headings and
    /// big numbers in a bundled face instead (`titleFace`), or follow the Typeface setting.
    ///
    /// Everything else is the *interface face*, which is the viewer's choice (System by default): buttons, rows, settings,
    /// notes, body copy, and also the small print (`label`, `micro`, `edgePrint`, `detailKey`) and the lines of figures
    /// (`facts`, `time`: the meta line under artwork, runtimes, sizes, clock times), set the way Apple's TV and Music apps
    /// set them, at a size that reads, with tabular figures so numbers line up.
    ///
    /// The choice is read through `InterfaceFace`, which is `@Observable`: every view body that evaluates one of the
    /// interface tokens below is tracked by SwiftUI, so changing the setting redraws exactly those views at once, with
    /// no `.id` on the root (which would throw away navigation, scroll position and the player). On iPhone and iPad every
    /// size follows Dynamic Type through its text style; Apple TV scales by `Theme.scale`.
    enum Typeface {
        /// A bundled face at a size, scaled with Dynamic Type relative to `style`. Only the Typeface setting's faces use it.
        static func custom(_ name: String, _ size: CGFloat, _ style: Font.TextStyle) -> Font {
            .custom(name, size: size * Theme.scale, relativeTo: style)
        }

        /// San Francisco at a size. On iPhone and iPad a size that is its text style's own (34 for `.largeTitle`, 17 for
        /// `.body`...) is that text style, so it follows Dynamic Type, its caps and the system's optical sizes exactly as
        /// Apple's apps do; any other size is scaled by the same style's metrics. The Mac and Apple TV have no Dynamic
        /// Type, so there it is a fixed size (`Theme.scale` on Apple TV).
        static func system(_ size: CGFloat, _ style: Font.TextStyle, weight: Font.Weight = .regular,
                           design: Font.Design = .default) -> Font {
            #if os(iOS)
            if size == defaultSize(of: style) { return .system(style, design: design, weight: weight) }
            var font = UIFont.systemFont(ofSize: size, weight: weight.uiKit)
            if let descriptor = font.fontDescriptor.withDesign(design.uiKit) { font = UIFont(descriptor: descriptor, size: size) }
            return Font(UIFontMetrics(forTextStyle: style.uiKit).scaledFont(for: font))
            #else
            return .system(size: size * Theme.scale, weight: weight, design: design)
            #endif
        }

        #if os(iOS)
        /// Each text style's size at the default Dynamic Type setting (Large).
        private static func defaultSize(of style: Font.TextStyle) -> CGFloat {
            switch style {
            case .largeTitle: return 34
            case .title: return 28
            case .title2: return 22
            case .title3: return 20
            case .headline, .body: return 17
            case .callout: return 16
            case .subheadline: return 15
            case .footnote: return 13
            case .caption: return 12
            case .caption2: return 11
            default: return 17
            }
        }
        #endif

        /// A name or a number set large: bold San Francisco (a title's name with no logo art, a score, a statistic).
        /// Bold San Francisco unless the Titles setting (or, with it on Same as Text, the Typeface setting) names a bundled
        /// face, which then sets it in its own cut of that weight; Mono is SF Mono.
        static func titleFace(_ size: CGFloat, _ style: Font.TextStyle, weight: Font.Weight = .bold) -> Font {
            let face = InterfaceFace.shared
            let choice = face.titleChoice ?? face.choice
            if choice == .mono { return system(size, style, weight: weight, design: .monospaced) }
            return Face.font(choice, weight, size, style) ?? system(size, style, weight: weight)
        }

        /// San Francisco at an exact size that does not follow Dynamic Type or `Theme.scale`: for type sized to fit a
        /// shape (the wordmark's ticket, initials in a circle, a channel's name in its tile), where the caller has already
        /// worked out the size.
        static func fixed(_ size: CGFloat, weight: Font.Weight = .bold, design: Font.Design = .default) -> Font {
            .system(size: size, weight: weight, design: design)
        }

        /// A code read character by character: SF Mono, semibold.
        static func code(_ size: CGFloat, _ style: Font.TextStyle) -> Font {
            system(size, style, weight: .semibold, design: .monospaced)
        }

        enum Weight { case regular, semibold }

        /// The interface face at a size. System on iPhone and iPad is the system text style whose default size is
        /// `systemStyle` (the sizes below are chosen to equal their style's), so it follows Dynamic Type, its caps and
        /// overrides exactly as the system's own controls do; the Mac and Apple TV have no Dynamic Type, so there it
        /// is a fixed size. Mono is the same in SF Mono. The bundled faces scale relative to `style`.
        static func interface(_ weight: Weight, _ size: CGFloat, _ style: Font.TextStyle, system systemStyle: Font.TextStyle? = nil,
                              choice: FontChoice = InterfaceFace.shared.choice) -> Font {
            let semibold = weight == .semibold
            // Light type on the dark paper at 13 points is thin in the system face: the contrast audit measured some chips
            // below its limit at semibold, so System's emphasis is bold.
            let systemWeight: Font.Weight = semibold ? .bold : .regular
            switch choice {
            case .system, .mono:
                let design: Font.Design = choice == .mono ? .monospaced : .default
                #if os(iOS)
                return .system(systemStyle ?? style, design: design, weight: choice == .mono && semibold ? .semibold : systemWeight)
                #else
                return .system(size: size * Theme.scale, weight: choice == .mono && semibold ? .semibold : systemWeight, design: design)
                #endif
            default:
                return Face.font(choice, semibold ? .semibold : .regular, size, style) ?? .system(size: size * Theme.scale)
            }
        }

        /// A title's name when it has no logo art (Home's lead, a title page): phones 52, iPad 72, Mac 64, Apple TV 91
        /// (48 scaled). Views that size the name to their own layout use `titleFace` with `.largeTitle`.
        static var giantSize: CGFloat { Platform.isPad ? 72 : Platform.isMac ? 64 : Platform.isTV ? 48 : 52 }
        static var giant: Font { titleFace(giantSize, .largeTitle) }
        /// A page's title (`PageTitle`): bold, in the page's own case, 34 on a phone (the system's large title), 40 on an
        /// iPad and a Mac, and 36 scaled on Apple TV.
        static var pageTitleSize: CGFloat { Platform.isPhone ? 34 : Platform.isTV ? 36 : 40 }
        static var pageTitle: Font { titleFace(pageTitleSize, .largeTitle) }
        static var display: Font { titleFace(34, .largeTitle) }
        /// A title page's name, a person's name.
        static var title: Font { titleFace(28, .title) }
        /// A section's or a row's name.
        static var heading: Font { titleFace(22, .title2) }
        static var sectionTitle: Font { heading }
        /// A shelf's title above its row (Home, Explore, Library, a title's page): bold in the shelf's own title case, the
        /// system's Title 2 on a phone as Apple's TV and Music apps set theirs, 24 on an iPad, a Mac and (scaled) Apple TV.
        static var shelfTitle: Font { titleFace(Platform.isPhone ? 22 : 24, .title2) }
        /// A list row's title (Library's pages, a channel, an episode in the calendar): the system headline, sentence case.
        static var rowTitle: Font { titleFace(17, .headline, weight: .semibold) }
        /// Buttons and anything you press: semibold, in title case.
        static var headline: Font { interface(.semibold, 15, .headline, system: .subheadline) }
        // On iPhone and iPad System sets a control at 15, not 13: the thin strokes of small light-on-dark capitals failed
        // the UI tests' contrast audit (the List chip while hovered), and 15 is the size of the system's own buttons.
        static var control: Font { interface(.semibold, 13, .subheadline, system: .subheadline) }
        /// A small control (a compact pill) where `control` would dominate.
        static var controlSmall: Font { interface(.semibold, 11, .caption2) }
        /// Small print for the rare tag that is print rather than a name (New, Live): semibold, in normal case.
        static var label: Font { interface(.semibold, 12, .caption, system: .caption) }
        /// Interface text.
        static var body: Font { interface(.regular, 15, .subheadline) }
        /// What a person types into a field: 17 on a phone, as the system sets it, which also gives the field a line tall
        /// enough to be a proper touch target.
        static var input: Font { interface(.regular, 17, .body) }
        /// Small ordinary text: notes, footers, errors, a row's second line.
        static var caption: Font { interface(.regular, 12, .caption) }
        /// A line of facts under a title or artwork ("S3 E7 · 18m left · 2160p", sizes, dates): regular at 13, a point over the
        /// caption size so it reads under artwork; tabular figures so it lines up.
        static var facts: Font { tabular(interface(.regular, 13, .footnote, system: .footnote)) }
        /// The smallest print: semibold at 12.
        static var micro: Font { interface(.semibold, 12, .caption, system: .caption) }
        /// Prose: overviews, reviews, biographies. The system's body text, whatever the Typeface setting says.
        static var reading: Font { system(17, .body) }
        static var readingStrong: Font { system(17, .body, weight: .semibold) }
        static var readingItalic: Font { system(17, .body).italic() }
        /// A time, duration or resolution that should line up with its neighbours (tabular figures).
        static var time: Font { tabular(interface(.semibold, 15, .headline, system: .subheadline)) }
        /// A big number with a label under it: ratings, stats.
        static var figure: Font { tabular(titleFace(22, .title2), InterfaceFace.shared.titleChoice ?? InterfaceFace.shared.choice) }
        /// Small print in normal case, with tabular figures.
        static var edgePrint: Font { tabular(micro) }

        /// Tabular figures, so numbers line up, except in Zalando Sans, whose tabular figures widen the space too ("1h44  left")
        /// and whose licence keeps the file from being fixed (`Face`): there figures stay proportional.
        static func tabular(_ font: Font, _ choice: FontChoice = InterfaceFace.shared.choice) -> Font {
            choice == .zalando ? font : font.monospacedDigit()
        }
        /// A title set as text when a film has no logo art, at a size the artwork gives (not scaled by `Theme.scale`).
        static func artworkTitle(_ size: CGFloat) -> Font { system(size / Theme.scale, .title, weight: .bold) }
    }
}

#if os(iOS)
private extension Font.Weight {
    var uiKit: UIFont.Weight {
        switch self {
        case .ultraLight: return .ultraLight
        case .thin: return .thin
        case .light: return .light
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        case .heavy: return .heavy
        case .black: return .black
        default: return .regular
        }
    }
}

private extension Font.Design {
    var uiKit: UIFontDescriptor.SystemDesign {
        switch self {
        case .monospaced: return .monospaced
        case .rounded: return .rounded
        case .serif: return .serif
        default: return .default
        }
    }
}

private extension Font.TextStyle {
    var uiKit: UIFont.TextStyle {
        switch self {
        case .largeTitle: return .largeTitle
        case .title: return .title1
        case .title2: return .title2
        case .title3: return .title3
        case .headline: return .headline
        case .subheadline: return .subheadline
        case .callout: return .callout
        case .footnote: return .footnote
        case .caption: return .caption1
        case .caption2: return .caption2
        default: return .body
        }
    }
}
#endif

/// The viewer's typeface choice, set by `AppModel` when settings load and change. It is `@Observable` so that reading
/// it inside a view body (through `Theme.Typeface`) registers the dependency: a change redraws those views and
/// nothing else.
@Observable
final class InterfaceFace {
    static let shared = InterfaceFace()
    var choice: FontChoice = .system
    /// The Titles setting: nil follows `choice`.
    var titleChoice: FontChoice? = nil
}

/// The viewer's colour theme, set by `AppModel` when settings load and change. `@Observable` for the same reason as
/// `InterfaceFace`: every colour token reads it, so a change redraws exactly the views that show a colour.
@Observable
final class ThemeState {
    static let shared = ThemeState()
    var choice: ThemeChoice = .admitOne
}

extension Color {
    /// 0xRRGGBB in sRGB.
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }

    /// A colour that is `light` on a light appearance and `dark` on a dark one.
    init(light: UInt32, dark: UInt32) {
        #if os(macOS)
        self.init(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(hex: dark) : NSColor(hex: light)
        })
        #else
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) })
        #endif
    }
}

#if os(macOS)
extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
#else
extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
#endif

extension AppearanceChoice {
    /// What to hand `preferredColorScheme`: nil follows the system. Apple TV always follows it.
    var colorScheme: ColorScheme? {
        if Platform.isTV { return nil }
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

extension View {
    /// A tab's root page title. On tvOS the tab bar already names the page, so the navigation bar
    /// (a grey title above tiny toolbar circles) is hidden and the page keeps its actions inline.
    @ViewBuilder func tabRootTitle(_ title: String) -> some View {
        #if os(tvOS)
        toolbar(.hidden, for: .navigationBar)
        #else
        navigationTitle(title)
        #endif
    }

    /// Section/page title styling with optical tracking.
    func displayTracking() -> some View { tracking(-0.4) }

    /// The player and anything that sits on video is dark in both themes: every token resolves to its dark value.
    func darkScope() -> some View { environment(\.colorScheme, .dark) }

    /// Artwork's one shape: a continuous rounded clip (`Theme.Radius.artwork`) with the faint edge inside it, so the
    /// picture, a progress bar along its foot and any badge over it are all cut by the same corners. Apply it after
    /// those overlays. `interactive` adds the pointer and focus ring, in the same shape (cards that are buttons).
    @ViewBuilder
    func artworkShape(radius: CGFloat = Theme.Radius.artwork, interactive: Bool = false) -> some View {
        if interactive {
            modifier(InteractiveArtworkShape(radius: radius))
        } else {
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            clipShape(shape)
                .overlay(shape.strokeBorder(Theme.Palette.artworkEdge, lineWidth: Theme.Rule.edge))
        }
    }

    /// A faint 1px line under a row, the divider between the rows of a list.
    func ruledRow(_ color: Color = Theme.Palette.separator) -> some View {
        overlay(alignment: .bottom) { Rectangle().fill(color).frame(height: Theme.Rule.thin) }
    }

    /// Nothing casts a shadow; depth is order. Kept so call sites read the same.
    func artworkShadow(_ strength: Double = 1) -> some View { self }

    /// Marquee has no glass: a flat panel of the quiet surface, or flat ink over video when given
    /// `Theme.Palette.overPicture`. (System bars on iOS 26 keep whatever the system draws.) Kept under its old name
    /// so every call site compiles while the screens are converted.
    func flowGlass<S: Shape>(_ shape: S, interactive: Bool = false, tint: Color? = nil) -> some View {
        background(tint ?? Theme.Palette.tint1, in: shape)
    }
}

/// See `artworkShape()`. Under the pointer the ring is the action colour; with tvOS or keyboard focus it is thicker, on
/// top of the card's lift, so focused artwork is unmistakable with no fill behind it. Animates opacity only (GPU) so
/// vector strokes never re-tessellate per frame.
private struct InteractiveArtworkShape: ViewModifier {
    let radius: CGFloat
    @Environment(\.isFocused) private var focused
    @State private var hovering = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let active = focused || hovering
        content
            .clipShape(shape)
            .overlay(shape.strokeBorder(Theme.Palette.artworkEdge, lineWidth: Theme.Rule.edge))
            .overlay {
                shape
                    .strokeBorder(focused ? Theme.Palette.focus : Theme.Palette.spot,
                                  lineWidth: focused ? Theme.Rule.focus : Theme.Rule.heavy)
                    .opacity(active ? 1 : 0)
                    .animation(Theme.Motion.snappy, value: active)
            }
            #if !os(tvOS)
            .onHover { hovering = $0 }
            #endif
    }
}

/// Used to group glass shapes so they blend; there is no glass now, so it is a plain container.
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 12
    @ViewBuilder var content: Content

    var body: some View { content }
}

// MARK: - Buttons

/// Gives a press visible feedback without compressing the control when Reduce Motion is enabled.
struct PressFeedback: ViewModifier {
    let pressed: Bool
    var scale: CGFloat = 0.97
    var animation: Animation? = Theme.Motion.snappySpring
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .scaleEffect(pressed && !reduceMotion ? scale : 1)
            .opacity(pressed && reduceMotion ? 0.8 : 1)
            .animation(reduceMotion ? nil : animation, value: pressed)
    }
}

/// The inversion every control shares: the action colour with on-action text while hovered (Mac, iPad pointer), focused
/// (Apple TV) or keyboard-focused. Pressed adds a 0.97 scale. A labelled control is a capsule; an icon alone is a circle.
private struct QuietControl<Label: View>: View {
    enum Kind { case primary, secondary, quiet }
    let kind: Kind
    var round: Bool = false
    var compact: Bool = false
    /// Takes the whole width it is offered (a phone's Play) instead of the width of its words.
    var fillsWidth: Bool = false
    let pressed: Bool
    @ViewBuilder var label: Label
    @Environment(\.isFocused) private var focused
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    private var inverted: Bool { enabled && (focused || hovering) }

    var body: some View {
        let size = (compact ? 40 : 48) * Theme.scale
        let ink: Color = {
            if !enabled { return Theme.Palette.faint }
            if inverted { return Theme.Palette.onBlue }
            return kind == .primary ? Theme.Palette.bg : Theme.Palette.fg
        }()
        // The solid pill is ink; the others sit on the theme's quiet surface with no outline, as a title page's do.
        let fill: Color = {
            if inverted { return pressed ? Theme.Palette.highlightPressed : Theme.Palette.highlight }
            if !enabled { return kind == .quiet ? .clear : Theme.Palette.tint1 }
            switch kind {
            case .primary: return Theme.Palette.fg
            case .secondary: return Theme.Palette.tint2
            case .quiet: return pressed ? Theme.Palette.tint2 : .clear
            }
        }()
        label
            // A labelled pill always says its words: inside a Form or a toolbar the system would otherwise show a Label's
            // icon alone.
            .labelStyle(round ? AnyLabelStyle(.iconOnly) : AnyLabelStyle(.titleAndIcon))
            .font(round ? .system(size: (compact ? 15 : 17) * Theme.scale, weight: .semibold) : Theme.Typeface.control)
            .foregroundStyle(ink)
            // A word is never broken across lines ("Detail / s" on Apple TV), and long ones shrink a little.
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .fixedSize(horizontal: !round && !fillsWidth, vertical: false)
            .frame(minWidth: size, maxWidth: fillsWidth ? CGFloat.infinity : nil, minHeight: size)
            .frame(width: round ? size : nil)
            // Callers that line a quiet word up with the text above take this padding back (`-(Theme.Space.m + 2)`).
            .padding(.horizontal, round ? 0 : Theme.Space.m + 2)
            .background(fill, in: Theme.controlShape)
            .contentShape(Theme.controlShape)
            .animation(Theme.Motion.hover, value: inverted)
            .modifier(PressFeedback(pressed: pressed))
            .modifier(FocusLift(scale: 1.04, ring: false))
            #if !os(tvOS)
            .onHover { hovering = $0 }
            #endif
    }
}

/// The one next action on a screen (Resume, Play, a source's Play, Continue): a solid ink pill with paper text, the
/// action colour on hover or focus.
struct PrimaryButtonStyle: ButtonStyle {
    /// A smaller button for use inside rows and panels, where the full-size one would dominate.
    var compact = false
    var fill = false

    func makeBody(configuration: Configuration) -> some View {
        QuietControl(kind: .primary, compact: compact, fillsWidth: fill, pressed: configuration.isPressed) { configuration.label }
    }
}

/// Secondary controls: a pill tinted with the theme's quiet surface, with an icon and a label (Filters, Refresh, Add All
/// to Calendar). `circle` is the icon-only button, round, as on title pages. The name is from when it was glass.
struct GlassButtonStyle: ButtonStyle {
    var circle = false
    /// Matches `PrimaryButtonStyle(compact:)`, so the two sit level in a row.
    var compact = false
    var fill = false

    func makeBody(configuration: Configuration) -> some View {
        QuietControl(kind: .secondary, round: circle, compact: compact, fillsWidth: fill, pressed: configuration.isPressed) { configuration.label }
    }
}

typealias SecondaryButtonStyle = GlassButtonStyle

/// No fill until it is pressed, hovered or focused, for small actions and icons.
struct QuietButtonStyle: ButtonStyle {
    var square = false
    var compact = true

    func makeBody(configuration: Configuration) -> some View {
        QuietControl(kind: .quiet, round: square, compact: compact, pressed: configuration.isPressed) { configuration.label }
    }
}

/// A filter chip (a genre, a channel group, a resolution): a capsule on the quiet surface in sentence case; the current
/// one is solid ink, and hover or focus is the action colour.
struct FilterChipStyle: ButtonStyle {
    var current = false

    func makeBody(configuration: Configuration) -> some View {
        FilterChipBody(configuration: configuration, current: current)
    }
}

private struct FilterChipBody: View {
    let configuration: ButtonStyleConfiguration
    let current: Bool
    @Environment(\.isFocused) private var focused
    @State private var hovering = false

    var body: some View {
        let lit = focused || hovering
        let fill = lit ? Theme.Palette.highlight : current ? Theme.Palette.fg : Theme.Palette.tint2
        let ink = lit ? Theme.Palette.onBlue : current ? Theme.Palette.bg : Theme.Palette.fg
        configuration.label
            .font(Theme.Typeface.control)
            .foregroundStyle(ink)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, Theme.Space.m)
            .frame(minHeight: 36 * Theme.scale)
            .background(fill, in: Theme.controlShape)
            .contentShape(Theme.controlShape)
            .animation(Theme.Motion.hover, value: lit)
            .modifier(PressFeedback(pressed: configuration.isPressed))
            .modifier(FocusLift(scale: 1.04, ring: false))
            #if !os(tvOS)
            .onHover { hovering = $0 }
            #endif
    }
}

/// A segmented control (Movies | TV Shows, List | Guide): one capsule track on the quiet surface, the current segment a
/// solid ink pill inside it. Sentence case, semibold. On Apple TV each segment takes focus and lights in the action
/// colour.
struct SegmentedTabs<Value: Hashable>: View {
    let options: [(value: Value, title: String)]
    @Binding var selection: Value

    var body: some View {
        // At the largest text sizes a long set (This Year | Last 30 Days | All Time) can be wider than a phone: then the
        // track scrolls sideways rather than run off the page.
        ViewThatFits(in: .horizontal) {
            track
            ScrollView(.horizontal, showsIndicators: false) { track }
        }
    }

    private var track: some View {
        HStack(spacing: 2 * Theme.scale) {
            ForEach(options.indices, id: \.self) { index in
                let option = options[index]
                Button(option.title) { selection = option.value }
                    .buttonStyle(SegmentStyle(current: selection == option.value))
                    .accessibilityAddTraits(selection == option.value ? .isSelected : [])
            }
        }
        .padding(3 * Theme.scale)
        .background(Theme.Palette.tint2, in: Theme.controlShape)
        .animation(Theme.Motion.snappySpring, value: selection)
    }
}

private struct SegmentStyle: ButtonStyle {
    let current: Bool
    func makeBody(configuration: Configuration) -> some View {
        SegmentBody(configuration: configuration, current: current)
    }
}

private struct SegmentBody: View {
    let configuration: ButtonStyleConfiguration
    let current: Bool
    @Environment(\.isFocused) private var focused
    @State private var hovering = false

    var body: some View {
        let lit = focused || hovering
        let fill: Color = lit ? Theme.Palette.highlight : current ? Theme.Palette.fg : .clear
        configuration.label
            .font(Theme.Typeface.control)
            .foregroundStyle(lit ? Theme.Palette.onBlue : current ? Theme.Palette.bg : Theme.Palette.fg)
            .lineLimit(1)
            // A segment never truncates ("TV Sho…"): the track takes the room its words need.
            .fixedSize()
            .padding(.horizontal, Theme.Space.m)
            .frame(minHeight: 34 * Theme.scale)
            .background(fill, in: Theme.controlShape)
            .contentShape(Theme.controlShape)
            .animation(Theme.Motion.hover, value: lit)
            .modifier(PressFeedback(pressed: configuration.isPressed, animation: nil))
            .modifier(FocusLift(scale: 1.04, ring: false))
            #if !os(tvOS)
            .onHover { hovering = $0 }
            #endif
    }
}

/// A list row: a faint hairline under it, and the whole row lights in the action colour while pressed, hovered or focused.
struct RowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        RowBody(configuration: configuration)
    }
}

private struct RowBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.isFocused) private var focused
    @State private var hovering = false

    var body: some View {
        let lit = focused || hovering || configuration.isPressed
        configuration.label
            .foregroundStyle(lit ? Theme.Palette.onBlue : Theme.Palette.fg)
            .padding(.vertical, Theme.Space.s)
            .padding(.horizontal, Theme.Space.xs)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(lit ? Theme.Palette.highlight : Color.clear, in: RoundedRectangle(cornerRadius: Theme.Radius.icon + 2, style: .continuous))
            .contentShape(Rectangle())
            .ruledRow(lit ? .clear : Theme.Palette.separator)
            .animation(lit ? nil : Theme.Motion.hover, value: lit)
            #if !os(tvOS)
            .onHover { hovering = $0 }
            #endif
    }
}

/// A row's leading symbol in a small rounded square tinted with the quiet surface, as Settings and Library's lists show
/// it. `lit` turns it to on-action for a row in the action colour (`lit`, or a `BrowseRowStyle` row's `rowLit`).
struct RowIcon: View {
    let systemName: String
    var lit = false
    var side: CGFloat = 32
    @Environment(\.rowLit) private var rowLit

    var body: some View {
        let on = lit || rowLit
        Image(systemName: systemName)
            .font(.system(size: side * 0.47 * Theme.scale, weight: .semibold))
            .foregroundStyle(on ? Theme.Palette.highlight : Theme.Palette.fg)
            .frame(width: side * Theme.scale, height: side * Theme.scale)
            .background(on ? Theme.Palette.onBlue : Theme.Palette.tint2, in: RoundedRectangle(cornerRadius: Theme.Radius.icon, style: .continuous))
            .accessibilityHidden(true)
    }
}

extension View {
    /// A text field as the quiet language draws it: a rounded field on the quiet surface, outlined in the action colour
    /// while it has focus. Apple TV draws its own capsule field, which lights when focused, so there it is left alone.
    @ViewBuilder
    func quietField(focused: Bool = false) -> some View {
        #if os(tvOS)
        self
        #else
        padding(.horizontal, Theme.Space.s + 2)
            .frame(minHeight: 44 * Theme.scale)
            .background(Theme.Palette.tint1, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                .strokeBorder(focused ? Theme.Palette.focus : Theme.Palette.tint2, lineWidth: focused ? 2 : 1))
        #endif
    }

    /// A tinted card with no border, for figures and grouped facts (Stats).
    func quietCard(padding: CGFloat = Theme.Space.m) -> some View {
        self.padding(padding)
            .background(Theme.Palette.tint1, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }
}

/// A small pill that states a fact about a row rather than acting (a source's 1080p, 4K): the quiet surface, semibold.
struct PillBadge: View {
    let text: String
    var strong = false

    init(_ text: String, strong: Bool = false) {
        self.text = text
        self.strong = strong
    }

    var body: some View {
        Text(text)
            .font(Theme.Typeface.controlSmall.monospacedDigit())
            .foregroundStyle(strong ? Theme.Palette.bg : Theme.Palette.fg)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, Theme.Space.xs)
            .padding(.vertical, 3 * Theme.scale)
            .background(strong ? Theme.Palette.fg : Theme.Palette.tint2, in: Theme.controlShape)
    }
}

/// A type-erased label style, so a control can choose one at run time.
struct AnyLabelStyle: LabelStyle {
    private let make: (Configuration) -> AnyView
    init<S: LabelStyle>(_ style: S) { make = { AnyView(style.makeBody(configuration: $0)) } }
    func makeBody(configuration: Configuration) -> some View { make(configuration) }
}

// MARK: - Page pieces

/// The name of a section above its list, as `SectionHeader` sets a shelf's: bold system type in title case, ink. For
/// places that already sit on the gutter (SectionHeader pads itself).
struct SectionLabel: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(Theme.Typeface.shelfTitle)
            .foregroundStyle(Theme.Palette.fg)
            .lineLimit(1)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A faint hairline between blocks, where space alone is not enough. `thin` is kept so call sites read the same; both
/// are the one hairline now.
struct RuleLine: View {
    var thin = false
    var body: some View {
        Rectangle().fill(Theme.Palette.separator).frame(height: Theme.Rule.thin)
            .accessibilityHidden(true)
    }
}

/// A page's head: its title in bold system type, in the page's own case ("Explore", "Watch History", a person's name), with
/// no rule under it, and an optional small muted note after it when it says something useful ("6 titles").
struct PageTitle: View {
    let title: String
    var note: String?

    init(_ title: String, note: String? = nil) {
        self.title = title
        self.note = note
    }

    var body: some View {
        HStack(alignment: .lastTextBaseline, spacing: Theme.Space.s) {
            Text(title)
                .font(Theme.Typeface.pageTitle)
                .foregroundStyle(Theme.Palette.fg)
                .lineLimit(2)
                .minimumScaleFactor(0.6)
                .accessibilityAddTraits(.isHeader)
            if let note {
                Text(note)
                    .font(Theme.Typeface.body)
                    .foregroundStyle(Theme.Palette.muted)
                    .lineLimit(1)
                    .contentTransition(.numericText())
                    .layoutPriority(-1)
            }
            Spacer(minLength: 0)
        }
    }
}

/// The wordmark: an admit-one ticket, as in the app icon. A square-cornered ticket in the mark red, MARQUEE across it in
/// bold system type with open tracking, a notch cut into each short end, a column of perforation dots and, on the stub,
/// a ring with an ink centre. The notches and dots are real holes, so whatever is behind shows through. Sized by `size`
/// (the font size, as on the website: the ticket is 1.5 em tall); `color` is the lettering and the ring (on-blue, the
/// text colour on a solid mark).
struct Wordmark: View {
    var size: CGFloat = 28
    var color: Color = Theme.Palette.onBlue

    var body: some View {
        let em = size * Theme.scale
        let stub = 1.7 * em
        let tracking = 0.2 * 0.72 * em
        Text("MARQUEE")
            .font(Theme.Typeface.fixed(0.72 * em))
            .tracking(tracking)
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize()
            .padding(.leading, 0.85 * em)
            // The tracking leaves space after the last letter; take it back so the word sits centred in its field.
            .padding(.trailing, stub + 0.55 * em - tracking)
            .frame(height: 1.5 * em)
            .background {
                GeometryReader { proxy in
                    Rectangle()
                        .fill(Theme.Palette.red)
                        .mask {
                            ZStack {
                                Rectangle()
                                ZStack {
                                    Circle().frame(width: 0.54 * em, height: 0.54 * em)
                                        .position(x: 0, y: proxy.size.height / 2)
                                    Circle().frame(width: 0.54 * em, height: 0.54 * em)
                                        .position(x: proxy.size.width, y: proxy.size.height / 2)
                                    ForEach(0..<8, id: \.self) { index in
                                        Circle().frame(width: 0.1 * em, height: 0.1 * em)
                                            .position(x: proxy.size.width - stub, y: (CGFloat(index) + 0.5) * proxy.size.height / 8)
                                    }
                                }
                                .blendMode(.destinationOut)
                            }
                            .compositingGroup()
                        }
                }
            }
            .overlay(alignment: .trailing) {
                Circle()
                    .fill(color)
                    .frame(width: 0.64 * em, height: 0.64 * em)
                    .overlay { Circle().fill(Color(red: 0.04, green: 0.04, blue: 0.04)).frame(width: 0.34 * em, height: 0.34 * em) }
                    .padding(.trailing, stub / 2 - 0.32 * em)
            }
            .fixedSize()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Marquee")
    }
}
