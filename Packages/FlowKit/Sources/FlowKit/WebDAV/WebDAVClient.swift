import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

public struct WebDAVEntry: Codable, Hashable, Sendable, Identifiable {
    public var href: String
    public var name: String
    public var isDirectory: Bool
    public var size: Int64?
    public var modified: Date?
    public var contentType: String?
    public var id: String { href }

    public static let videoExtensions: Set<String> = ["mkv", "mp4", "m4v", "avi", "mov", "ts", "m2ts", "webm", "wmv", "mpg"]
    public var isVideo: Bool { !isDirectory && Self.videoExtensions.contains((name as NSString).pathExtension.lowercased()) }
}

/// Minimal WebDAV client (PROPFIND) plus a filename matcher that turns a share into a source.
public struct WebDAVClient: SourceProvider {
    public let config: WebDAVConfig
    let http: HTTPClient
    let directoryCache: DirectoryCache

    public init(config: WebDAVConfig, http: HTTPClient = HTTPClient()) {
        self.config = config
        self.http = http
        directoryCache = http.transport is URLSessionTransport ? .shared : DirectoryCache()
    }

    public var providerID: String { config.id }
    public var providerName: String { config.name }
    public var category: SourceCategory { .webDAV }

    var authHeaders: [String: String] {
        guard let user = config.username, let pass = config.password else { return [:] }
        let encoded = Data("\(user):\(pass)".utf8).base64EncodedString()
        return ["Authorization": "Basic \(encoded)"]
    }

    /// A configured path ("/Movies") relative to the share's base URL.
    func url(forPath path: String) -> URL {
        var base = config.baseURL.absoluteString
        if base.hasSuffix("/") { base.removeLast() }
        let encoded = path.split(separator: "/").map {
            String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0)
        }.joined(separator: "/")
        return URL(string: base + "/" + encoded) ?? config.baseURL
    }

    /// An href from a PROPFIND response: absolute path on the host, or a full URL.
    func url(forHref href: String) -> URL {
        URL(string: href, relativeTo: config.baseURL)?.absoluteURL ?? config.baseURL
    }

    public func list(_ path: String) async throws -> [WebDAVEntry] {
        try await list(at: url(forPath: path))
    }

    public func list(at target: URL) async throws -> [WebDAVEntry] {
        let body = #"<?xml version="1.0" encoding="utf-8"?><d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/><d:getcontentlength/><d:getlastmodified/><d:getcontenttype/><d:displayname/></d:prop></d:propfind>"#
        var headers = authHeaders
        headers["Depth"] = "1"
        headers["Content-Type"] = "application/xml"
        headers["Accept"] = "application/xml"
        let request = HTTPRequest(.propfind, url: target, headers: headers, body: Data(body.utf8))
        let (data, _) = try await http.data(request, acceptStatus: 200..<300)
        let requestedPath = target.path
        return try WebDAVParser.listing(data).filter { entry in
            let p = url(forHref: entry.href).path
            return p.trimmingCharacters(in: CharacterSet(charactersIn: "/")) != requestedPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }
    }

    public func testConnection() async throws -> Int {
        try await list("/").count
    }

    /// Recursively collects video files under `path` up to `depth` levels.
    public func videos(under path: String, depth: Int = 3) async throws -> [WebDAVEntry] {
        try await videos(at: url(forPath: path), depth: depth)
    }

    fileprivate struct Folder: Sendable {
        let url: URL
        let depth: Int
    }

    fileprivate struct Listing: Sendable {
        var files: [WebDAVEntry] = []
        var failed: [Folder] = []
        var firstError: Error?
    }

    /// Coalesce Play and Detail lookups. Cancel a crawl when its last viewer leaves. A cleared
    /// crawl cannot repopulate the cache or finish a new request for the same share.
    actor DirectoryCache {
        static let shared = DirectoryCache()
        fileprivate struct Key: Hashable {
            let share: String
            let user: String?
            let url: URL
            let depth: Int
        }
        private struct Request {
            let task: Task<Void, Never>
            var waiters: [UUID: CheckedContinuation<Listing, Error>]
        }
        private var entries: [Key: (expires: Date, listing: Listing)] = [:]
        private var inflight: [Key: Request] = [:]

        fileprivate func get(key: Key, fetch: @Sendable @escaping (Listing?) async throws -> Listing) async throws -> Listing {
            try Task.checkCancellation()
            let now = Date()
            entries = entries.filter { $0.value.expires > now }
            let cached = entries[key]
            if let cached, cached.listing.failed.isEmpty { return cached.listing }
            let id = UUID()
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    if inflight[key] != nil {
                        inflight[key]?.waiters[id] = continuation
                        return
                    }
                    let task = Task {
                        let result: Result<Listing, Error>
                        do { result = .success(try await fetch(cached?.listing)) }
                        catch { result = .failure(error) }
                        guard !Task.isCancelled, let request = inflight.removeValue(forKey: key) else { return }
                        if case .success(let listing) = result {
                            entries[key] = (cached?.expires ?? Date().addingTimeInterval(300), listing)
                        }
                        for waiter in request.waiters.values { waiter.resume(with: result) }
                    }
                    inflight[key] = Request(task: task, waiters: [id: continuation])
                }
            } onCancel: {
                Task { await self.cancel(key, id: id) }
            }
        }

        private func cancel(_ key: Key, id: UUID) {
            guard let waiter = inflight[key]?.waiters.removeValue(forKey: id) else { return }
            waiter.resume(throwing: CancellationError())
            if inflight[key]?.waiters.isEmpty == true { inflight.removeValue(forKey: key)?.task.cancel() }
        }

        func clear() {
            entries.removeAll()
            for request in inflight.values {
                request.task.cancel()
                for waiter in request.waiters.values { waiter.resume(throwing: CancellationError()) }
            }
            inflight.removeAll()
        }
    }

    public static func clearDirectoryCache() async {
        await DirectoryCache.shared.clear()
    }

    public func videos(at target: URL, depth: Int = 3) async throws -> [WebDAVEntry] {
        try await matchingVideos(at: target, depth: depth, requireComplete: true) { _ in true }
    }

    /// A failed branch is retried on the next lookup without re-reading successful siblings.
    /// A known match can still play. Never report "no sources" after an incomplete search.
    private func matchingVideos(at target: URL, depth: Int, requireComplete: Bool = false,
                                matching: (WebDAVEntry) -> Bool) async throws -> [WebDAVEntry] {
        let key = DirectoryCache.Key(share: config.id, user: config.username, url: target, depth: depth)
        let listing = try await directoryCache.get(key: key) { previous in
            try await crawl(root: Folder(url: target, depth: depth), previous: previous)
        }
        let matches = listing.files.filter(matching)
        if let error = listing.firstError, requireComplete || matches.isEmpty { throw error }
        return matches
    }

    /// One queue across all levels bounds concurrent requests even for deeply nested collections.
    private func crawl(root: Folder, previous: Listing?) async throws -> Listing {
        var listing = Listing(files: previous?.files ?? [])
        var queue = previous?.failed ?? [root]
        var seen = Set(queue.map(\.url))
        var next = 0
        var active = 0
        try await withThrowingTaskGroup(of: (Folder, Result<[WebDAVEntry], Error>).self) { group in
            while next < queue.count || active > 0 {
                try Task.checkCancellation()
                while next < queue.count && active < 6 {
                    let folder = queue[next]
                    next += 1
                    active += 1
                    group.addTask {
                        do { return (folder, .success(try await list(at: folder.url))) }
                        catch { return (folder, .failure(error)) }
                    }
                }
                guard let (folder, result) = try await group.next() else { break }
                active -= 1
                switch result {
                case .success(let entries):
                    for entry in entries {
                        if entry.isVideo { listing.files.append(entry) }
                        if entry.isDirectory && folder.depth > 0 {
                            let child = url(forHref: entry.href)
                            if seen.insert(child).inserted {
                                queue.append(Folder(url: child, depth: folder.depth - 1))
                            }
                        }
                    }
                case .failure(let error):
                    if folder.url == root.url { throw error }
                    listing.failed.append(folder)
                    if listing.firstError == nil { listing.firstError = error }
                }
            }
        }
        return listing
    }

    public func fileURL(_ entry: WebDAVEntry) -> URL {
        var url = self.url(forHref: entry.href)
        // Embed credentials so AVPlayer can authenticate without custom headers.
        if let user = config.username, let pass = config.password, var c = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            c.user = user
            c.password = pass
            url = c.url ?? url
        }
        return url
    }

    public func sources(for request: PlaybackRequest) async throws -> [StreamSource] {
        let item = request.item
        let matches: [WebDAVEntry]
        if let episode = request.episode {
            let showDirs = try await list(config.showsPath).filter(\.isDirectory)
            let target = StreamParser.normalizeTitle(item.title)
            let dir = showDirs.first { StreamParser.titleAndYear(from: $0.name).title == target }
                ?? showDirs.first { StreamParser.normalizeTitle($0.name).hasPrefix(target) }
            guard let dir else { return [] }
            matches = try await matchingVideos(at: url(forHref: dir.href), depth: 2) { StreamParser.episodeRef(in: $0.name) == episode.ref }
        } else {
            matches = try await matchingVideos(at: url(forPath: config.moviesPath), depth: 2) { WebDAVMatcher.matchesMovie($0, title: item.title, originalTitle: item.originalTitle, year: item.year) }
        }
        return matches.map { entry in
            var traits = StreamParser.parse(entry.name)
            traits.sizeBytes = entry.size ?? traits.sizeBytes
            traits.isCached = true
            return StreamSource(id: "\(config.id)#\(entry.href)", category: .webDAV, providerID: config.id, providerName: config.name,
                                title: entry.name, detail: entry.href.removingPercentEncoding, filename: entry.name,
                                location: .url(fileURL(entry), headers: authHeaders), traits: traits)
        }
    }
}

public enum WebDAVMatcher {
    public static func matchesMovie(_ entry: WebDAVEntry, title: String, originalTitle: String?, year: Int?) -> Bool {
        // Try the file name, then its parent folder ("Movie (2020)/movie.mkv").
        let parent = ((entry.href.removingPercentEncoding ?? entry.href) as NSString).deletingLastPathComponent
        let candidates = [entry.name, (parent as NSString).lastPathComponent]
        let wanted = Set([title, originalTitle].compactMap { $0 }.map(StreamParser.normalizeTitle))
        return candidates.contains { name in
            let parsed = StreamParser.titleAndYear(from: name)
            guard wanted.contains(parsed.title) else { return false }
            guard let year, let fileYear = parsed.year else { return true }
            return abs(year - fileYear) <= 1
        }
    }
}

/// Parses a DAV:multistatus response, tolerant of namespace prefixes.
final class WebDAVParser: NSObject, XMLParserDelegate {
    private var entries: [WebDAVEntry] = []
    private var current: [String: String] = [:]
    private var isCollection = false
    private var text = ""
    private lazy var dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter
    }()

    static func parse(_ data: Data) -> [WebDAVEntry] {
        (try? listing(data)) ?? []
    }

    static func listing(_ data: Data) throws -> [WebDAVEntry] {
        let delegate = WebDAVParser()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = delegate
        guard parser.parse(), parser.parserError == nil else {
            throw FlowError.decoding("The server sent an incomplete folder listing.")
        }
        return delegate.entries
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let name = Self.local(elementName)
        if name == "response" { current = [:]; isCollection = false }
        if name == "collection" { isCollection = true }
        text = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let name = Self.local(elementName)
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch name {
        case "href", "getcontentlength", "getlastmodified", "getcontenttype", "displayname":
            if !value.isEmpty { current[name] = value }
        case "response":
            guard let href = current["href"] else { return }
            let decoded = href.removingPercentEncoding ?? href
            let trimmed = decoded.hasSuffix("/") ? String(decoded.dropLast()) : decoded
            let name = current["displayname"] ?? (trimmed as NSString).lastPathComponent
            let modified = current["getlastmodified"].flatMap { dateFormatter.date(from: $0) }
            entries.append(WebDAVEntry(href: href, name: name, isDirectory: isCollection || href.hasSuffix("/"), size: current["getcontentlength"].flatMap { Int64($0) },
                                       modified: modified, contentType: current["getcontenttype"]))
        default: break
        }
        text = ""
    }

    static func local(_ name: String) -> String {
        (name.split(separator: ":").last.map(String.init) ?? name).lowercased()
    }
}
