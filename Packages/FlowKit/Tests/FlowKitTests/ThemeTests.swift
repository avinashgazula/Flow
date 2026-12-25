import XCTest
@testable import FlowKit

final class ThemeTests: XCTestCase {
    func testThemeDefaultsToBlackLeatherAndRoundTrips() throws {
        // Settings from before Black Leather was the default: whatever theme they name, everyone starts on it once.
        let old = #"{"general":{"accent":"red","theme":"sherbet"}}"#
        var settings = try SettingsCodec.decode(AppSettings.self, from: Data(old.utf8), defaults: AppSettings())
        XCTAssertEqual(settings.general.themeChoice, .blackLeather)
        XCTAssertEqual(ThemeChoice.default, .blackLeather)
        XCTAssertEqual(ThemeChoice.allCases.map(\.rawValue), ["blackLeather", "whiteLeather", "blackMarble", "whiteMarble", "matinee", "sherbet", "lavender", "pistachio", "peach", "driveIn"])
        XCTAssertEqual(ThemeChoice.allCases.map(\.title), ["Black Leather", "White Leather", "Black Marble", "White Marble", "Matinee", "Sherbet", "Lavender", "Pistachio", "Peach", "Drive-In"])
        for choice in ThemeChoice.allCases {
            XCTAssertEqual(choice.id, choice.rawValue)
            settings.general.themeChoice = choice
            let data = try SettingsCodec.encode(settings)
            let back = try SettingsCodec.decode(AppSettings.self, from: data, defaults: AppSettings())
            XCTAssertEqual(back.general.themeChoice, choice)
        }
        // A theme from a newer build, or one that has gone, reads as the default and leaves the rest of the file, the old accent included, intact.
        let unknown = #"{"general":{"accent":"red","themeChoice":"openingNight"}}"#
        let decoded = try SettingsCodec.decode(AppSettings.self, from: Data(unknown.utf8), defaults: AppSettings())
        XCTAssertEqual(decoded.general.themeChoice, .blackLeather)
        XCTAssertEqual(decoded.general.accent, .red)
    }

    func testTheOldAccentStillDecodesAndEncodes() throws {
        var settings = AppSettings()
        settings.general.accent = .purple
        let data = try SettingsCodec.encode(settings)
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("\"accent\""))
        XCTAssertEqual(try SettingsCodec.decode(AppSettings.self, from: data, defaults: AppSettings()).general.accent, .purple)
    }

    func testHexAndContrastHelpers() {
        XCTAssertEqual(ThemePalette.hex(0xC9120A), "#c9120a")
        XCTAssertEqual(ThemePalette.hex(0x000001), "#000001")
        XCTAssertEqual(ThemePalette.contrast(0x000000, 0xFFFFFF), 21, accuracy: 0.01)
        XCTAssertEqual(ThemePalette.contrast(0x777777, 0x777777), 1, accuracy: 0.001)
        // The pair's order doesn't matter.
        XCTAssertEqual(ThemePalette.contrast(0xC9120A, 0xF4F1EA), ThemePalette.contrast(0xF4F1EA, 0xC9120A), accuracy: 0.0001)
    }

    func testEveryPairTheDesignUsesMeetsAAInEveryThemeOnBothSides() {
        for theme in ThemeChoice.allCases {
            for dark in [false, true] {
                let tokens = ThemePalette.tokens(theme, dark: dark)
                let byName = Dictionary(uniqueKeysWithValues: tokens.all.map { ($0.name, $0.value) })
                for pair in ThemePalette.requiredPairs {
                    let ratio = ThemePalette.contrast(byName[pair.foreground]!, byName[pair.background]!)
                    XCTAssertGreaterThanOrEqual(ratio, pair.minimum,
                        "\(theme.rawValue) \(dark ? "dark" : "light"): \(pair.foreground) on \(pair.background) is \(ratio), needs \(pair.minimum)")
                }
            }
        }
    }

    /// Solid buttons are filled with the action colour. Where that is as good as ink, what is lit takes the mark instead, so the
    /// flag has to be true for exactly the themes whose action can't be told from their ink.
    func testThemesThatActInInkSaySo() {
        for theme in ThemeChoice.allCases {
            let near = [false, true].allSatisfy { dark in
                let tokens = ThemePalette.tokens(theme, dark: dark)
                return ThemePalette.contrast(tokens.spot, tokens.fg) < 1.2
            }
            XCTAssertEqual(theme.actsInInk, near, theme.rawValue)
        }
    }

    func testBlendMovesPaperTowardsInk() {
        XCTAssertEqual(ThemePalette.blend(0xFFFFFF, over: 0x000000, by: 0), 0x000000)
        XCTAssertEqual(ThemePalette.blend(0xFFFFFF, over: 0x000000, by: 1), 0xFFFFFF)
        XCTAssertEqual(ThemePalette.blend(0xFF8000, over: 0x000000, by: 0.5), 0x804000)
    }

    /// On Apple TV a focused control is solid ink. The main button and the current choice rest on a grey that must read, and
    /// must never be mistaken for focus.
    func testARestingSolidReadsAndNeverLooksFocused() {
        for theme in ThemeChoice.allCases {
            for dark in [false, true] {
                let tokens = ThemePalette.tokens(theme, dark: dark)
                let solid = ThemePalette.blend(tokens.fg, over: tokens.bg, by: ThemePalette.restingSolid)
                XCTAssertGreaterThanOrEqual(ThemePalette.contrast(tokens.fg, solid), 4.5, "\(theme) dark \(dark)")
                XCTAssertGreaterThanOrEqual(ThemePalette.contrast(solid, tokens.tint2), 1.3, "\(theme) dark \(dark) against other buttons")
            }
        }
    }

    /// A theme whose picture is missing would lie on plain paper without a word, so each is looked for in the app's own catalog.
    func testEveryThemeOnAMaterialHasItsPicture() throws {
        let assets = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Flow/Resources/Assets.xcassets")
        for theme in ThemeChoice.allCases {
            guard let material = theme.material else { XCTAssertEqual(theme, .matinee, "only Matinee is plain"); continue }
            let picture = assets.appendingPathComponent(material.picture(of: theme) + ".imageset")
            for side in ["light.heic", "dark.heic"] {
                XCTAssertTrue(FileManager.default.fileExists(atPath: picture.appendingPathComponent(side).path), "\(theme.title) has no \(side)")
            }
        }
        XCTAssertEqual(ThemeChoice.driveIn.material, .leather)
        XCTAssertEqual(ThemeChoice.sherbet.material, .boucle)
    }
}

extension Contracts {
    /// The shared palettes (testdata/contracts/themes.json): the same file the website's tokens are checked against.
    static func themes(_ c: ContractCase) throws -> JSONValue {
        switch c.op {
        case "choices":
            return .array(ThemeChoice.allCases.map { .object(["id": .string($0.rawValue), "title": .string($0.title)]) })
        case "palette":
            guard let id = c.input["theme"]?.string, let theme = ThemeChoice(rawValue: id), let side = c.input["side"]?.string else {
                throw ContractUnavailable(reason: "unknown theme")
            }
            let tokens = ThemePalette.tokens(theme, dark: side == "dark")
            return .object(Dictionary(uniqueKeysWithValues: tokens.all.map { ($0.name, JSONValue.string(ThemePalette.hex($0.value))) }))
        default: throw ContractUnavailable(reason: "unknown op \(c.op ?? "nil")")
        }
    }
}
