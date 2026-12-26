import Foundation

/// How Flow's settings and streams are written for libmpv, the built-in player. Pure functions, so the
/// mapping is tested here and the app's player only passes the strings on.
public enum MPVOptions {
    /// Pass each header to libmpv as its own list entry so commas in values are preserved.
    public static func headerFields(_ headers: [String: String]) -> [String] {
        headers.sorted { $0.key < $1.key }
            .map { name, value in "\(name): \(value)" }
    }

    /// mpv's `volume` is a percentage: 100 is the file's own level, and each dB of boost scales it up.
    public static func volumePercent(boostDB: Int, level: Double = 1) -> Double {
        let gain = pow(10, Double(max(0, boostDB)) / 20)
        return (100 * gain * min(max(level, 0), 1)).rounded(toPlaces: 2)
    }

    /// "5.1" for six channels, "Stereo" for two; empty when the count isn't a usual layout.
    public static func channelLabel(_ count: Int) -> String {
        switch count {
        case 1: return "Mono"
        case 2: return "Stereo"
        case 3: return "2.1"
        case 4: return "4.0"
        case 5: return "5.0"
        case 6: return "5.1"
        case 7: return "6.1"
        case 8: return "7.1"
        default: return ""
        }
    }

    /// `#AARRGGBB`, the form mpv reads colours in.
    static func colour(_ rgb: (Double, Double, Double), alpha: Double = 1) -> String {
        func byte(_ v: Double) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X%02X", byte(alpha), byte(rgb.0), byte(rgb.1), byte(rgb.2))
    }

    /// How much of the picture's height Apple TV's playback controls cover, from its foot. Measured on an Apple TV: the bar
    /// alone takes a quarter, but the title and the line above it start at 29%, and lines lifted only clear of the bar ran
    /// through the title.
    public static let transportShare = 0.31

    /// Where mpv puts the last line: 100 is the bottom of the picture, and lifting by a fraction of its height moves toward 0.
    /// While the transport bar is up, lines that would be under it stand just above it; higher ones stay where they are.
    public static func subtitlePosition(_ s: SubtitleSettings, aboveTransport: Bool = false) -> Int {
        let lift = min(max(s.verticalPosition, 0), 0.9)
        return Int((100 - (aboveTransport ? max(lift, transportShare) : lift) * 100).rounded())
    }

    /// mpv's own size for a line of text and its distance from the edge, in its units: 720 to the height of the screen.
    static let subtitleLine = 38.0, subtitleMargin = 34.0

    /// Where mpv draws the lines: in the black bar under a wide film when two of them fit there, else in the picture, and never
    /// across the edge. `bar` is the bar's height as a fraction of the screen's. mpv can't be asked how tall a line came out,
    /// so this goes by the size it was given.
    public static func subtitlePlacement(_ s: SubtitleSettings, bar: Double, aboveTransport: Bool = false) -> [(String, String)] {
        let bar = bar * 720, lines = 2 * subtitleLine * s.fontScale
        let raised = aboveTransport || s.verticalPosition > 0
        let fits = !raised && bar >= lines + 16
        // Raised over the transport bar they are measured from the foot of the screen, as the bar is.
        let usesBar = bar <= 0 || fits || (aboveTransport && bar < transportShare * 720)
        return [("sub-use-margins", usesBar ? "yes" : "no"),
                ("sub-margin-y", String(Int(fits ? min(subtitleMargin, bar - lines - 6) : subtitleMargin))),
                ("sub-pos", String(subtitlePosition(s, aboveTransport: aboveTransport)))]
    }

    /// The picture's shape written a hair wider, less than a pixel. mpv reads the size of the screen it draws on only when the
    /// picture's shape changes, so after a phone turns this is what makes it look again.
    public static func nudgedAspect(width: Double, height: Double) -> String? {
        guard width >= 1, height >= 1, width.isFinite, height.isFinite else { return nil }
        return String(format: "%.9f", width / height * (1 + 1 / (width * 4)))
    }

    /// Apple TV has no Avenir Next Condensed, and a name mpv can't find comes out in Marquee's typeface. mpv looks fonts up by
    /// family, so it has to be one that is condensed throughout.
    #if os(tvOS)
    static let condensedFamily = "DIN Condensed"
    #else
    static let condensedFamily = "Avenir Next Condensed"
    #endif

    /// The viewer's subtitle look as mpv's `sub-*` options, for the subtitles mpv draws itself (the ones
    /// inside the file). Mirrors what the Apple player's text style rules and Flow's own overlay show.
    public static func subtitleOptions(_ s: SubtitleSettings) -> [(String, String)] {
        var options: [(String, String)] = []
        options.append(("sub-scale", String(format: "%.2f", s.fontScale)))
        let rgb: (Double, Double, Double) = switch s.color {
        case .white: (1, 1, 1)
        case .yellow: (1, 0.84, 0.04)
        case .cyan: (0.35, 0.78, 0.98)
        case .green: (0.2, 0.78, 0.35)
        }
        options.append(("sub-color", colour(rgb)))
        let family: String = switch s.font {
        case .system: SubtitleFont.marqueeFamily(s.weight)
        case .device: "Helvetica Neue"
        case .serif: "Georgia"
        case .monospaced: "Menlo"
        case .rounded: "Arial Rounded MT Bold"
        case .condensed: condensedFamily
        }
        options.append(("sub-font", family))
        options.append(("sub-bold", s.font != .system && (s.weight == .bold || s.weight == .heavy) ? "yes" : "no"))

        // The edge: a drop shadow is the default; an outline is a border; raised and depressed are a hard
        // shadow either side of the letter, as close as a plain outline-and-shadow style gets.
        var border = 0.0, shadow = 0.0
        var shadowColour = colour((0, 0, 0), alpha: 0.8)
        switch s.edgeStyle {
        case .dropShadow: shadow = 1.5
        case .none: break
        case .outline: border = 2.5
        case .raised: shadow = 1.2; shadowColour = colour((0, 0, 0), alpha: 0.9)
        case .depressed: shadow = 1.2; shadowColour = colour((1, 1, 1), alpha: 0.6)
        }
        options.append(("sub-border-size", String(format: "%.1f", border)))
        options.append(("sub-border-color", colour((0, 0, 0))))
        options.append(("sub-shadow-offset", String(format: "%.1f", shadow)))
        options.append(("sub-shadow-color", shadowColour))

        if s.background.drawsBox {
            options.append(("sub-border-style", "background-box"))
            options.append(("sub-back-color", colour((0, 0, 0), alpha: s.background.boxOpacity(s.backgroundOpacity))))
        } else {
            options.append(("sub-border-style", "outline-and-shadow"))
        }
        // Subtitles with their own styling keep it only when the viewer asked; otherwise the look above applies to all.
        options.append(("sub-ass-override", s.keepASSStyling ? "no" : "strip"))
        return options
    }
}

private extension Double {
    func rounded(toPlaces places: Int) -> Double {
        let factor = pow(10, Double(places))
        return (self * factor).rounded() / factor
    }
}
