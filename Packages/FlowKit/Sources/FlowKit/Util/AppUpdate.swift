// The App Store updates its own build, so that one is compiled without any of this.
#if !APP_STORE
import Foundation

/// A newer Marquee than the one running. The betas are installed by hand or by a sideloading store, so nothing brings the
/// next one by itself. What is out is read from the AltStore source each release publishes (scripts/altstore-source.py).
public struct AppUpdate: Codable, Hashable, Sendable, Identifiable {
    /// The build tells one beta from the next; the version alone stays the same through all of them.
    public let build: Int
    public let tag: String
    /// The iPhone and iPad app, which is what the stores install.
    public let file: URL
    /// The oldest iOS the iPhone and iPad app runs on.
    public let minimumSystem: String?

    public var id: Int { build }

    public static let source = URL(string: "https://raw.githubusercontent.com/avinashgazula/Flow/altstore/source.json")!

    /// "Beta 58", or "Version 1.1.0" for a release that isn't a beta.
    public var name: String {
        if let range = tag.range(of: "-beta.") { return "Beta \(tag[range.upperBound...])" }
        return "Version \(tag.hasPrefix("v") ? String(tag.dropFirst()) : tag)"
    }

    /// The release's page, with the Apple TV and Mac apps too.
    public var page: URL { repository.appending(path: "releases/tag/\(tag)") }
    /// Each release carries its three apps under the same names.
    public var macFile: URL { file.deletingLastPathComponent().appending(path: "Marquee-macOS.zip") }
    /// Where GitHub answers with what the release says is new.
    public var notesRequest: URL { URL(string: "https://api.github.com/repos\(repository.path)/releases/tags/\(tag)")! }

    /// https://github.com/owner/repository/releases/download/tag/file, without the last four.
    private var repository: URL {
        file.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    public init?(build: Int, file: URL, minimumSystem: String? = nil) {
        let parts = file.pathComponents
        guard file.scheme == "https", file.host == "github.com", parts.count == 7, parts[3] == "releases", parts[4] == "download" else { return nil }
        self.build = build
        self.tag = parts[5]
        self.file = file
        self.minimumSystem = minimumSystem
    }

    /// Every build a source lists, the newest first whatever order it lists them in. Nil when it isn't a source.
    public static func all(in source: Data) -> [AppUpdate]? {
        struct Source: Decodable {
            struct App: Decodable { let versions: [Version]? }
            struct Version: Decodable { let buildVersion: String?; let downloadURL: String?; let minOSVersion: String? }
            let apps: [App]
        }
        guard let source = try? JSONDecoder().decode(Source.self, from: source) else { return nil }
        let updates = source.apps.flatMap { $0.versions ?? [] }.compactMap { version -> AppUpdate? in
            guard let build = version.buildVersion.flatMap(Int.init), let file = version.downloadURL.flatMap(URL.init(string:)) else { return nil }
            return AppUpdate(build: build, file: file, minimumSystem: version.minOSVersion)
        }
        return updates.isEmpty ? nil : updates.sorted { $0.build > $1.build }
    }

    /// The newest build, or the newest this device's system is new enough for: one that needs a later system mustn't hide the
    /// one before it. `system` is nil where the oldest system isn't known, as for the Apple TV and Mac apps.
    public static func newest(of updates: [AppUpdate], on system: OperatingSystemVersion?) -> AppUpdate? {
        updates.filter { update in system.map(update.runs) ?? true }.max { $0.build < $1.build }
    }

    /// Whether this device's system is new enough for the iPhone and iPad app.
    public func runs(on system: OperatingSystemVersion) -> Bool {
        guard let minimumSystem else { return true }
        let needed = minimumSystem.split(separator: ".").map { Int($0) ?? 0 }
        let has = [system.majorVersion, system.minorVersion, system.patchVersion]
        for index in 0..<3 {
            let need = index < needed.count ? needed[index] : 0
            if has[index] != need { return has[index] > need }
        }
        return true
    }
}

/// A line of what a release says is new.
public enum ReleaseNote: Hashable, Sendable {
    case heading(String)
    /// Text may carry Markdown's bold and code.
    case point(String)
    case text(String)

    /// The notes out of GitHub's answer, without their own title and without how to install, which the app says itself.
    public static func notes(inRelease data: Data) -> [ReleaseNote] {
        struct Release: Decodable { let body: String? }
        guard let body = (try? JSONDecoder().decode(Release.self, from: data))?.body else { return [] }
        var notes: [ReleaseNote] = []
        for line in body.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) }) where !line.isEmpty {
            if line.hasPrefix("#") {
                let title = line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
                if title == "Installing" || title == "What's Changed" { break }
                if !title.hasPrefix("What's new") { notes.append(.heading(title)) }
            } else if line.hasPrefix("- ") {
                notes.append(.point(String(line.dropFirst(2))))
            } else if line.hasPrefix("**"), line.hasSuffix("**"), line.count > 4, !line.dropFirst(2).dropLast(2).contains("**") {
                notes.append(.heading(String(line.dropFirst(2).dropLast(2))))
            } else {
                notes.append(.text(line))
            }
        }
        return notes
    }

    public struct Group: Hashable, Sendable {
        public var title: String?
        public var lines: [String]
    }

    /// The lines under the heading they belong to. `atMost` splits a long run, as a remote moves from one group to the next
    /// and can't scroll within one taller than the screen.
    public static func grouped(_ notes: [ReleaseNote], atMost limit: Int = .max) -> [Group] {
        notes.reduce(into: []) { groups, note in
            switch note {
            case .heading(let title): groups.append(Group(title: title, lines: []))
            case .point(let line), .text(let line):
                if let last = groups.last, last.lines.count < limit { groups[groups.count - 1].lines.append(line) } else { groups.append(Group(title: nil, lines: [line])) }
            }
        }
    }
}

/// When to look for a new version, and whether to say anything about it. Kept on the device: each has its own Marquee.
public struct UpdateReminder: Codable, Hashable, Sendable {
    public var looksByItself = true
    public var lastLooked: Date?
    public var skippedBuild: Int?

    public init() {}

    /// Once a day. A clock put back doesn't stop it for good.
    public func isDue(at now: Date) -> Bool {
        guard looksByItself else { return false }
        guard let lastLooked else { return true }
        return abs(now.timeIntervalSince(lastLooked)) >= 24 * 60 * 60
    }

    /// Whether to bring it up unasked.
    public func announces(_ update: AppUpdate, installed: Int) -> Bool {
        update.build > installed && update.build != skippedBuild
    }
}

/// The apps on an iPhone or iPad that sign and install Marquee, and how each is handed a new version.
public enum UpdateStore: String, CaseIterable, Sendable, Identifiable {
    case altStore, sideStore, flareStore

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .altStore: return "AltStore"
        case .sideStore: return "SideStore"
        case .flareStore: return "FlareStore"
        }
    }

    /// What it answers to, the likeliest first: AltStore Classic has had both names.
    public var schemes: [String] {
        switch self {
        case .altStore: return ["altstore-classic", "altstore"]
        case .sideStore: return ["sidestore"]
        case .flareStore: return ["flarestore"]
        }
    }

    /// Whether it is handed the app itself. The others are handed Marquee's source, and list the update under it.
    public var takesFile: Bool { self == .flareStore }

    public func link(for update: AppUpdate, scheme: String) -> URL? {
        guard !takesFile else { return URL(string: "\(scheme)://downloadApp=\(update.file.absoluteString)") }
        var link = URLComponents()
        link.scheme = scheme
        link.host = "source"
        link.queryItems = [URLQueryItem(name: "url", value: AppUpdate.source.absoluteString)]
        return link.url
    }
}
#endif
