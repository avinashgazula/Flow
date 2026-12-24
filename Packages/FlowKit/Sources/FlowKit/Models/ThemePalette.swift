import Foundation

/// The colour themes, as plain data: the twelve tokens of each theme's light and dark side. The app turns these into
/// colours (Flow/Design/Theme.swift) and the website into custom properties (web/src/styles/tokens.css); both are tested
/// against `testdata/contracts/themes.json`, so the two can't drift. The first four are the app icon's materials, each acting in the colour of the ticket that lies
/// on it, and Black Leather, the icon's own, is the default: Black Leather marks in brass, White Leather in saddle brown, Black Marble in its silver vein and White Marble in its
/// rose one. Matinee is clean paper, warm ink that acts and tangerine that marks. Sherbet is the pastel one, pink and lilac; Drive-In is dusk blue with headlight
/// yellow, which would read as brown on light paper, so it marks in tail-light red there; Pistachio is green with a cherry mark.
public enum ThemeChoice: String, Codable, Hashable, Sendable, CaseIterable, Identifiable {
    case blackLeather, whiteLeather, blackMarble, whiteMarble, matinee, sherbet, driveIn, pistachio

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .matinee: return "Matinee"
        case .blackLeather: return "Black Leather"
        case .whiteLeather: return "White Leather"
        case .blackMarble: return "Black Marble"
        case .whiteMarble: return "White Marble"
        case .sherbet: return "Sherbet"
        case .driveIn: return "Drive-In"
        case .pistachio: return "Pistachio"
        }
    }

    /// Whether the action colour is as good as the ink, so solid buttons are filled with it and what is lit or focused has to
    /// take the mark instead.
    public var actsInInk: Bool {
        switch self {
        case .matinee, .blackLeather, .whiteLeather, .blackMarble, .whiteMarble: return true
        case .sherbet, .driveIn, .pistachio: return false
        }
    }

    /// What its pages lie on instead of plain paper: the four themes taken from the app icons have the icon's own leather or marble, and
    /// the coloured ones the same in their colour, Drive-In the leather of a car's seats. Matinee stays plain.
    public var material: ThemeMaterial? {
        switch self {
        case .blackLeather, .whiteLeather, .driveIn: return .leather
        case .blackMarble, .whiteMarble, .sherbet, .pistachio: return .marble
        case .matinee: return nil
        }
    }

    /// An id this build doesn't know (a newer build's theme, or one of the five before December 2026) reads as the default
    /// instead of failing the whole file.
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = ThemeChoice(rawValue: raw) ?? .default
    }

    public static let `default`: ThemeChoice = .blackLeather
}

/// A theme's ground: one photographed picture that fills the screen.
public enum ThemeMaterial: Hashable, Sendable {
    case leather, marble

    /// The picture's name in the app's asset catalog, with a light and a dark side.
    public func picture(of theme: ThemeChoice) -> String {
        "Material" + theme.rawValue.prefix(1).uppercased() + theme.rawValue.dropFirst()
    }
}

/// One side (light or dark) of a theme. Colours are 0xRRGGBB.
public struct ThemeTokens: Hashable, Sendable {
    /// Paper.
    public let bg: UInt32
    /// Ink.
    public let fg: UInt32
    /// Labels, numerals, progress, live.
    public let mark: UInt32
    /// Action: links, focus and hover fills, selection, switch tracks.
    public let spot: UInt32
    public let spotPressed: UInt32
    /// Text and icons on a spot fill.
    public let onSpot: UInt32
    public let muted: UInt32
    public let faint: UInt32
    public let tint1: UInt32
    public let tint2: UInt32
    public let tint3: UInt32
    public let warn: UInt32

    /// The tokens by name, in the order the contract file lists them.
    public var all: [(name: String, value: UInt32)] {
        [("bg", bg), ("fg", fg), ("mark", mark), ("spot", spot), ("spotPressed", spotPressed), ("onSpot", onSpot),
         ("muted", muted), ("faint", faint), ("tint1", tint1), ("tint2", tint2), ("tint3", tint3), ("warn", warn)]
    }
}

public enum ThemePalette {
    /// The tokens of a theme's light or dark side.
    public static func tokens(_ theme: ThemeChoice, dark: Bool) -> ThemeTokens {
        switch (theme, dark) {
        case (.matinee, false):
            return ThemeTokens(bg: 0xFFFFFF, fg: 0x17110D, mark: 0xC2380A, spot: 0x17110D, spotPressed: 0x3A302A, onSpot: 0xFFFFFF,
                               muted: 0x5E544D, faint: 0x6A6059, tint1: 0xF7F4F1, tint2: 0xEBE6E1, tint3: 0xDAD3CC, warn: 0x8F5A00)
        case (.matinee, true):
            return ThemeTokens(bg: 0x0E0B09, fg: 0xFBF6F1, mark: 0xFF8552, spot: 0xFBF6F1, spotPressed: 0xDCD3CB, onSpot: 0x17110D,
                               muted: 0xB3A89F, faint: 0x958A81, tint1: 0x1A1613, tint2: 0x26211D, tint3: 0x39322C, warn: 0xF5B83D)
        case (.blackLeather, false):
            return ThemeTokens(bg: 0xF3EFE5, fg: 0x1A1A1C, mark: 0x755312, spot: 0x1E1E21, spotPressed: 0x3F4044, onSpot: 0xF7F4EC,
                               muted: 0x55524A, faint: 0x5D5A51, tint1: 0xEAE5D8, tint2: 0xDED8C8, tint3: 0xCAC3B0, warn: 0x9A3D00)
        case (.blackLeather, true):
            return ThemeTokens(bg: 0x161719, fg: 0xF3EFE4, mark: 0xD9B877, spot: 0xF0ECE1, spotPressed: 0xD3CEC0, onSpot: 0x1A1A1C,
                               muted: 0xB9B5AB, faint: 0x9A978E, tint1: 0x1F2023, tint2: 0x2B2C30, tint3: 0x3D3E42, warn: 0xF2A35A)
        case (.whiteLeather, false):
            return ThemeTokens(bg: 0xFCF9F2, fg: 0x221C16, mark: 0x9C4716, spot: 0x221C16, spotPressed: 0x453B32, onSpot: 0xFCF9F2,
                               muted: 0x5F564B, faint: 0x675E53, tint1: 0xF4EFE4, tint2: 0xE9E2D4, tint3: 0xD8CFBD, warn: 0x8A5A00)
        case (.whiteLeather, true):
            return ThemeTokens(bg: 0x1E1915, fg: 0xF8F3E9, mark: 0xE8A470, spot: 0xF2EEE3, spotPressed: 0xD8D1C1, onSpot: 0x221C16,
                               muted: 0xBFB3A4, faint: 0xA09484, tint1: 0x29231D, tint2: 0x362F27, tint3: 0x4B4238, warn: 0xF3BF5A)
        case (.blackMarble, false):
            return ThemeTokens(bg: 0xF2F3F5, fg: 0x15161A, mark: 0x3D5379, spot: 0x17181C, spotPressed: 0x3A3D45, onSpot: 0xF5F6F8,
                               muted: 0x4D525C, faint: 0x565B66, tint1: 0xE7E9ED, tint2: 0xD9DDE3, tint3: 0xC2C8D1, warn: 0x96480A)
        case (.blackMarble, true):
            return ThemeTokens(bg: 0x0B0C10, fg: 0xF1F3F6, mark: 0xB3C4DF, spot: 0xF0ECE1, spotPressed: 0xD2CFC6, onSpot: 0x17181C,
                               muted: 0xADB3BF, faint: 0x8C929F, tint1: 0x14161C, tint2: 0x1F222A, tint3: 0x31353F, warn: 0xF4B35E)
        case (.whiteMarble, false):
            return ThemeTokens(bg: 0xFDFDFC, fg: 0x1C1C1E, mark: 0x984B3A, spot: 0x1E1E21, spotPressed: 0x424246, onSpot: 0xFFFFFF,
                               muted: 0x58585A, faint: 0x616163, tint1: 0xF3F2F0, tint2: 0xE7E5E2, tint3: 0xD4D1CC, warn: 0x8A5800)
        case (.whiteMarble, true):
            return ThemeTokens(bg: 0x1B1C1E, fg: 0xF6F6F3, mark: 0xE9B3A3, spot: 0xF4F4F1, spotPressed: 0xD5D5D0, onSpot: 0x1C1C1E,
                               muted: 0xB9B9B7, faint: 0x9B9B99, tint1: 0x26272A, tint2: 0x323337, tint3: 0x46474C, warn: 0xF2C062)
        case (.sherbet, false):
            return ThemeTokens(bg: 0xFFF6FA, fg: 0x3A1230, mark: 0x7D3CCB, spot: 0xC01F74, spotPressed: 0x9C165D, onSpot: 0xFFFFFF,
                               muted: 0x77405F, faint: 0x824A6A, tint1: 0xFFE9F3, tint2: 0xFFD8E8, tint3: 0xF8BFD8, warn: 0xA04500)
        case (.sherbet, true):
            return ThemeTokens(bg: 0x1D1220, fg: 0xFFEEF6, mark: 0xCDB4FF, spot: 0xFFB0D3, spotPressed: 0xFFC9E1, onSpot: 0x3A1230,
                               muted: 0xD6B6CB, faint: 0xB592AA, tint1: 0x2A1B2E, tint2: 0x38263D, tint3: 0x4E3755, warn: 0xFFC27A)
        case (.driveIn, false):
            return ThemeTokens(bg: 0xF5F8FF, fg: 0x0D1A33, mark: 0xC4281C, spot: 0x1F55C4, spotPressed: 0x17439D, onSpot: 0xFFFFFF,
                               muted: 0x4A5673, faint: 0x55617D, tint1: 0xE9EFFC, tint2: 0xD9E3F8, tint3: 0xC0CFEF, warn: 0xA8330C)
        case (.driveIn, true):
            return ThemeTokens(bg: 0x0A1122, fg: 0xEFF4FF, mark: 0xFFC555, spot: 0x9CC0FF, spotPressed: 0xBDD5FF, onSpot: 0x0A1122,
                               muted: 0xA9B6D3, faint: 0x8795B6, tint1: 0x131C31, tint2: 0x1D2840, tint3: 0x2D3B59, warn: 0xFF9A62)
        case (.pistachio, false):
            return ThemeTokens(bg: 0xF8FBF1, fg: 0x16200C, mark: 0xA83359, spot: 0x3C6B16, spotPressed: 0x2D5310, onSpot: 0xFFFFFF,
                               muted: 0x505C42, faint: 0x5C684D, tint1: 0xEDF3E0, tint2: 0xDFE9CB, tint3: 0xC9D8AB, warn: 0x964F00)
        case (.pistachio, true):
            return ThemeTokens(bg: 0x10160C, fg: 0xF3F9E9, mark: 0xFF9DB5, spot: 0xB9E07A, spotPressed: 0xD0EE9E, onSpot: 0x16200C,
                               muted: 0xB2BFA1, faint: 0x919E7F, tint1: 0x1A2214, tint2: 0x253019, tint3: 0x36452A, warn: 0xFFB454)
        }
    }

    /// How much ink is mixed into the paper for a solid button at rest on Apple TV, where solid ink itself means focused.
    public static let restingSolid = 0.24

    /// `over` moved towards `colour` by a fraction from 0 to 1, channel by channel.
    public static func blend(_ colour: UInt32, over: UInt32, by fraction: Double) -> UInt32 {
        func channel(_ shift: UInt32) -> UInt32 {
            let a = Double((over >> shift) & 0xFF), b = Double((colour >> shift) & 0xFF)
            return UInt32((a + (b - a) * min(1, max(0, fraction))).rounded()) << shift
        }
        return channel(16) | channel(8) | channel(0)
    }

    /// `#rrggbb`, lowercase, as the contract file and the website write it.
    public static func hex(_ value: UInt32) -> String {
        String(format: "#%06x", value & 0xFFFFFF)
    }

    /// WCAG relative luminance of an 0xRRGGBB colour.
    public static func luminance(_ value: UInt32) -> Double {
        func channel(_ shift: UInt32) -> Double {
            let c = Double((value >> shift) & 0xFF) / 255
            return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
    }

    /// WCAG contrast ratio of two colours, 1 to 21.
    public static func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        let x = luminance(a), y = luminance(b)
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    /// Every text or mark and the paper it sits on, with the least contrast WCAG AA allows: 4.5 for text, 3 for large
    /// text and the parts of controls. The design only puts these pairs together.
    public static let requiredPairs: [(foreground: String, background: String, minimum: Double)] = [
        ("fg", "bg", 4.5), ("fg", "tint1", 4.5),
        ("muted", "bg", 4.5), ("muted", "tint1", 4.5), ("muted", "tint2", 4.5),
        ("faint", "bg", 4.5), ("faint", "tint1", 4.5),
        ("mark", "bg", 4.5), ("mark", "tint1", 4.5), ("mark", "tint2", 3),
        ("spot", "bg", 4.5), ("spot", "tint1", 4.5), ("spot", "tint2", 3),
        ("onSpot", "spot", 4.5), ("onSpot", "spotPressed", 4.5),
        ("warn", "bg", 4.5),
        ("spotPressed", "bg", 3),
        ("bg", "mark", 4.5),
    ]
}
