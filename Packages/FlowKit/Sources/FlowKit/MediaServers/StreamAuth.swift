import Foundation

/// How a stream proves who is asking without custom request headers. AVFoundation has no public way to send arbitrary
/// headers with a stream, so media servers get their token in the URL, as each one documents, and only the User-Agent
/// travels as an option (`AVURLAssetHTTPUserAgentKey`). Anything else needs Marquee's own HTTP code (the remuxer or the
/// built-in decoder).
public enum StreamAuth {
    /// The query parameters that carry `token` for `kind`.
    /// - Jellyfin reads `ApiKey`; it reads the older `api_key` only when the server's legacy authorization is turned on
    ///   (off by default on current servers), so both are sent and older servers keep working.
    /// - Emby reads `api_key`.
    /// - Plex reads `X-Plex-Token`.
    public static func tokenParameters(kind: MediaServerKind, token: String) -> [URLQueryItem] {
        switch kind {
        case .jellyfin: return [URLQueryItem(name: "ApiKey", value: token), URLQueryItem(name: "api_key", value: token)]
        case .emby: return [URLQueryItem(name: "api_key", value: token)]
        case .plex: return [URLQueryItem(name: "X-Plex-Token", value: token)]
        }
    }

    /// `url` with `token` in its query, replacing any token parameter it already had. An empty token leaves it alone.
    public static func authorize(_ url: URL, kind: MediaServerKind, token: String) -> URL {
        guard !token.isEmpty, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        let added = tokenParameters(kind: kind, token: token)
        let names = Set(added.map { $0.name.lowercased() })
        components.queryItems = (components.queryItems ?? []).filter { !names.contains($0.name.lowercased()) } + added
        return components.url ?? url
    }

    // MARK: Artwork from a server that wants sign-in

    /// The header that lets artwork at `url` load from the signed-in server it lives on: Emby and older Jellyfin read
    /// `X-Emby-Token`, Jellyfin `Authorization`, Plex `X-Plex-Token`. Stock servers hand artwork to anyone, but some Jellyfin-compatible ones answer
    /// 401 without it. Empty for an address on no signed-in server, so a token never goes anywhere else.
    public static func artworkHeaders(for url: URL, servers: [MediaServerConfig]) -> [String: String] {
        for server in servers where server.enabled {
            guard let token = server.accessToken, !token.isEmpty, isOnServer(url, base: server.baseURL) else { continue }
            switch server.kind {
            case .plex: return ["X-Plex-Token": token]
            case .emby: return ["X-Emby-Token": token]
            // Jellyfin 12 no longer reads Emby's name for it.
            case .jellyfin: return ["X-Emby-Token": token, "Authorization": "MediaBrowser Token=\"\(token)\""]
            }
        }
        return [:]
    }

    /// Whether `url` is on the server at `base`: the same scheme, host and port, under its path (a server behind a
    /// reverse proxy at `/jellyfin` owns nothing outside it).
    public static func isOnServer(_ url: URL, base: URL) -> Bool {
        func port(_ u: URL) -> Int? { u.port ?? (u.scheme?.lowercased() == "https" ? 443 : u.scheme?.lowercased() == "http" ? 80 : nil) }
        guard let scheme = url.scheme?.lowercased(), scheme == base.scheme?.lowercased(),
              let host = url.host?.lowercased(), host == base.host?.lowercased(), port(url) == port(base) else { return false }
        let root = base.path.hasSuffix("/") ? String(base.path.dropLast()) : base.path
        return root.isEmpty || url.path == root || url.path.hasPrefix(root + "/")
    }

    // MARK: Keeping tokens out of logs

    /// Query parameters whose values are secrets, lowercased.
    static let secretParameters: Set<String> = ["apikey", "api_key", "x-plex-token", "x-emby-token", "token", "access_token", "password", "pass", "auth"]

    /// `url` as text that is safe to log or show: secret query values and any password in the address are replaced.
    public static func redacted(_ url: URL) -> String {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return redacting(url.absoluteString) }
        if components.password != nil { components.password = "redacted" }
        if let items = components.queryItems {
            components.queryItems = items.map { item in
                secretParameters.contains(item.name.lowercased()) ? URLQueryItem(name: item.name, value: "redacted") : item
            }
        }
        return components.string ?? redacting(url.absoluteString)
    }

    /// Free text (a player's log line, an error message) with any secret query value or address password replaced.
    /// A player can write hundreds of lines a second while a film opens, so the patterns are built once and a line that
    /// can't hold an address with a secret isn't searched.
    public static func redacting(_ text: String) -> String {
        var out = text
        if let secretQuery, text.contains("=") {
            out = secretQuery.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: "$1redacted")
        }
        if let addressPassword, text.contains("@") {
            out = addressPassword.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: "$1redacted@")
        }
        return out
    }

    private static let secretQuery: NSRegularExpression? = {
        let names = secretParameters.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
        return try? NSRegularExpression(pattern: "([?&;](?:\(names))=)[^&\\s\"']+", options: [.caseInsensitive])
    }()
    private static let addressPassword = try? NSRegularExpression(pattern: "(\\b[a-z][a-z0-9+.-]*://[^/\\s:@]+:)[^/\\s@]+@", options: [.caseInsensitive])

    // MARK: Headers a stream asks for

    /// What a stream's headers mean for AVFoundation: the User-Agent it can send by itself, and the rest, which only
    /// Marquee's own HTTP code can send. Basic sign-in already written into the address (a WebDAV share) is dropped,
    /// since the address carries it.
    public struct HeaderPlan: Equatable, Sendable {
        public var userAgent: String?
        public var others: [String: String]

        /// AVFoundation can open the stream by itself.
        public var avFoundationCanSend: Bool { others.isEmpty }
    }

    public static func plan(headers: [String: String], url: URL) -> HeaderPlan {
        var userAgent: String?
        var others: [String: String] = [:]
        let addressSignsIn = URLComponents(url: url, resolvingAgainstBaseURL: false).map { $0.user != nil && $0.password != nil } ?? false
        for (name, value) in headers {
            switch name.lowercased() {
            case "user-agent": userAgent = value
            case "authorization" where addressSignsIn && value.lowercased().hasPrefix("basic "): continue
            default: others[name] = value
            }
        }
        return HeaderPlan(userAgent: userAgent, others: others)
    }
}
