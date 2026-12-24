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

    /// The dark side of the colour theme chosen in the app (a widget is always dark, over artwork), as 0xRRGGBB. The
    /// extensions don't link FlowKit, so the app writes the colours itself. Absent in a file an older build wrote.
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
    var colors: Colors?

    /// `group.<bundle id>`, set in each target's Info.plist so the app and extensions agree.
    static var appGroup: String? { Bundle.main.object(forInfoDictionaryKey: "FlowAppGroup") as? String }

    static var fileURL: URL? {
        guard let group = appGroup, !group.isEmpty,
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else { return nil }
        return container.appendingPathComponent("snapshot.json")
    }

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
