import Foundation

/// What Flow shares with its widgets and the Apple TV Top Shelf: a small, self-contained list
/// of titles with artwork URLs and deep links. Written by the app, read by the extensions.
struct FlowSnapshot: Codable {
    struct Item: Codable, Hashable, Identifiable {
        var id: String
        var title: String
        var subtitle: String
        /// 0...1 for something in progress; nil for Up Next or watchlist titles.
        var progress: Double?
        /// Landscape artwork (backdrop or episode still).
        var imageURL: URL?
        var posterURL: URL?
        /// Opens the title's page.
        var link: URL
        /// Starts playback straight away.
        var playLink: URL?
    }

    /// One side, light or dark, of the colour theme chosen in the app, as 0xRRGGBB. The extensions don't link FlowKit, so the
    /// app writes the colours itself. Absent in a file an older build wrote.
    struct Colors: Codable, Hashable {
        var ground: UInt32
        var paper: UInt32
        var muted: UInt32
        var mark: UInt32
        var track: UInt32

        /// Black Leather, the default theme.
        static let standard = Colors(ground: 0x161719, paper: 0xF3EFE4, muted: 0xB9B5AB, mark: 0xD9B877, track: 0x3D3E42)
    }

    var continueWatching: [Item]
    var watchlist: [Item]
    var updatedAt: Date
    /// The theme's dark side.
    var colors: Colors?
    var lightColors: Colors?
    /// Set when the app is kept light or dark whatever the system is.
    var isAlwaysDark: Bool?

    /// `group.<bundle id>`, set in each target's Info.plist so the app and extensions agree. AltStore and SideStore give the
    /// group a name of their own when they sign the app, and leave a note of it in both.
    private static var appGroups: [String] {
        let own = Bundle.main.object(forInfoDictionaryKey: "FlowAppGroup") as? String
        let signed = Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] ?? []
        return (signed + [own].compactMap { $0 }).filter { !$0.isEmpty }
    }

    private static let container: URL? = appGroups.lazy.compactMap { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) }.first

    static var fileURL: URL? { container?.appendingPathComponent("snapshot.json") }

    /// The leather, marble or cloth of the theme, cut to a widget's size by the app. No file for a theme on plain paper.
    static func groundURL(dark: Bool) -> URL? { container?.appendingPathComponent(dark ? "ground-dark.jpg" : "ground-light.jpg") }

    static func load() -> FlowSnapshot? {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(FlowSnapshot.self, from: data)
    }

    func save() {
        guard let url = Self.fileURL else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try? encoder.encode(self).write(to: url, options: .atomic)
    }
}
