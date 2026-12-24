import Foundation

/// Remembers parsed Matroska headers (tracks, seek index, chapters) by file identity, so reopening
/// a file skips downloading its index. Debrid links change on every request, so the key is the
/// file itself: its length and a hash of its first bytes.
public actor MatroskaHeaderCache {
    public static let shared = MatroskaHeaderCache(directory: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("FlowMatroskaHeaders", isDirectory: true), writesInBackground: true)

    private let directory: URL
    private let limit: Int
    private let writesInBackground: Bool
    private var memory: [String: MatroskaHeader] = [:]
    private var pendingWrites: [String: UUID] = [:]
    /// Which file a link led to, so that what is kept of it can be used before the server has answered. Links can carry keys, so
    /// only a hash of each is kept.
    private lazy var links: [String: String] = (try? Data(contentsOf: linksFile)).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
    private var linksFile: URL { directory.appendingPathComponent("links") }

    public init(directory: URL, limit: Int = 150, writesInBackground: Bool = false) {
        self.directory = directory
        self.limit = limit
        self.writesInBackground = writesInBackground
    }

    /// Bumped whenever the parser changes what it reads, so headers parsed by older code are re-read.
    static let format = 2

    /// FNV-1a over the first 64 KB, plus the length.
    public static func key(head: [UInt8], length: Int64?) -> String {
        "v\(format)-" + String(hash(head.prefix(64 * 1024)), radix: 16) + "-" + String(length ?? 0)
    }

    private static func hash(_ bytes: some Sequence<UInt8>) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in bytes {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return hash
    }

    /// The file a link led to the last time it was opened. It may be another by now: whoever uses this checks once the server answers.
    func header(at link: URL) -> MatroskaHeader? {
        links[String(Self.hash(link.absoluteString.utf8), radix: 16)].flatMap(header(for:))
    }

    func remember(_ link: URL, as key: String) {
        let name = String(Self.hash(link.absoluteString.utf8), radix: 16)
        guard links[name] != key else { return }
        // A link whose file has been forgotten leads nowhere.
        if links.count >= limit * 2 {
            links = links.filter { memory[$0.value] != nil || FileManager.default.fileExists(atPath: directory.appendingPathComponent($0.value + ".json").path) }
        }
        links[name] = key
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(links).write(to: linksFile, options: .atomic)
    }

    public func header(for key: String) -> MatroskaHeader? {
        if let hit = memory[key] { return hit }
        let url = directory.appendingPathComponent(key + ".json")
        guard let data = try? Data(contentsOf: url), let header = try? JSONDecoder().decode(MatroskaHeader.self, from: data) else { return nil }
        memory[key] = header
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        return header
    }

    public func store(_ header: MatroskaHeader, for key: String) {
        memory[key] = header
        if writesInBackground {
            // Large cue indexes can take time to encode. Playback can begin with the in-memory header.
            let revision = UUID()
            pendingWrites[key] = revision
            Task.detached(priority: .utility) {
                let data = try? JSONEncoder().encode(header)
                await self.finishWrite(data, for: key, revision: revision)
            }
        } else if let data = try? JSONEncoder().encode(header) {
            write(data, for: key)
        }
    }

    private func finishWrite(_ data: Data?, for key: String, revision: UUID) {
        guard pendingWrites[key] == revision else { return }
        pendingWrites[key] = nil
        if let data { write(data, for: key) }
    }

    private func write(_ data: Data, for key: String) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: directory.appendingPathComponent(key + ".json"), options: .atomic)
        prune()
    }

    /// Forgets every remembered header, in memory and on disk.
    public func clear() {
        memory = [:]
        links = [:]
        pendingWrites = [:]
        try? FileManager.default.removeItem(at: directory)
    }

    /// Keeps the most recently used files.
    private func prune() {
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])
            .filter({ $0.pathExtension == "json" }), files.count > limit else { return }
        let dated = files.map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }
        for (url, _) in dated.sorted(by: { $0.1 > $1.1 }).dropFirst(limit) { try? FileManager.default.removeItem(at: url) }
    }
}
