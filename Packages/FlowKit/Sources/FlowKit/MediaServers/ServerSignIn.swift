import Foundation

/// What a person types as a server's address, made into a URL the clients can use.
public enum ServerAddress {
    /// Defaults public hostnames to HTTPS and local addresses to HTTP. Keeps reverse-proxy paths such as `/jellyfin`.
    public static func normalize(_ text: String) -> URL? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(" ") else { return nil }
        let lower = text.lowercased()
        let hasScheme = lower.hasPrefix("http://") || lower.hasPrefix("https://")
        if !hasScheme {
            guard !lower.contains("://") else { return nil }
            text = "http://" + text
        }
        while text.hasSuffix("/") { text.removeLast() }
        guard var parts = URLComponents(string: text), let url = parts.url,
              let host = url.host, !host.isEmpty, parts.user == nil, parts.password == nil else { return nil }
        if !hasScheme && !isLocal(url) { parts.scheme = "https" }
        guard parts.scheme?.lowercased() == "https" || isLocal(url) else { return nil }
        return parts.url
    }

    /// A private, link-local or `.local` address: the server is on the same network as this device.
    public static func isLocal(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        if host == "localhost" || host == "127.0.0.1" || host == "::1" || host == "[::1]" || host.hasSuffix(".local") || host.hasPrefix("192.168.") || host.hasPrefix("10.") || host.hasPrefix("169.254.") {
            return true
        }
        let parts = host.split(separator: ".").compactMap { Int($0) }
        return parts.count == 4 && parts[0] == 172 && (16...31).contains(parts[1])
    }
}

/// Why connecting to a server didn't work, in words that say what to do next. Each case is one a person can act on
/// differently, so they are kept apart rather than folded into "something went wrong".
public enum ServerSignInError: Error, Equatable, Sendable, LocalizedError {
    /// Nothing answered at the address.
    case unreachable(host: String)
    /// Something answered, but it isn't a Jellyfin, Emby or Plex server.
    case notAMediaServer
    case wrongCredentials
    /// A Quick Connect code or Plex PIN that ran out before it was approved.
    case codeExpired(MediaServerKind)
    /// Quick Connect is switched off on the server; a username and password still work.
    case quickConnectDisabled
    /// The Plex account was linked but has no servers it can reach.
    case noPlexServers
    case other(String)

    public var errorDescription: String? {
        switch self {
        case .unreachable(let host):
            return "Couldn't reach \(host). Check the address and that the server is on, and that this device is on the same network if the server is at home."
        case .notAMediaServer:
            return "Something answered at that address, but it isn't a Jellyfin, Emby or Plex server. Check the address and its port (Jellyfin usually uses 8096)."
        case .wrongCredentials:
            return "That username or password didn't work. Check them and try again."
        case .codeExpired(let kind):
            return kind == .plex
                ? "That code ran out before it was entered. Get a new code and enter it at plex.tv/link."
                : "That code ran out before it was approved. Get a new code and approve it within 10 minutes."
        case .quickConnectDisabled:
            return "Quick Connect is turned off on this server. Sign in with your username and password instead, or ask the server's owner to turn it on in Dashboard → Quick Connect."
        case .noPlexServers:
            return "Your Plex account is linked, but it has no servers. Check that your server is signed in to the same Plex account."
        case .other(let message):
            return message
        }
    }

    /// Puts an error from the network layer into the case a person can act on. `host` names the address being reached.
    public static func classify(_ error: Error, host: String) -> ServerSignInError {
        if let error = error as? ServerSignInError { return error }
        if let urlError = error as? URLError {
            // `FlowError.from` hands back codes it doesn't translate as they are, so those are settled here, never passed
            // round again. Any failure to connect means nothing usable answered at the address.
            if let translated = FlowError.from(urlError) as? FlowError { return classify(translated, host: host) }
            if urlError.code == .badServerResponse || urlError.code == .cannotParseResponse { return .notAMediaServer }
            return .unreachable(host: host)
        }
        switch error as? FlowError {
        case .offline, .timedOut, .invalidURL: return .unreachable(host: host)
        case .notFound, .decoding: return .notAMediaServer
        case .unauthorized: return .wrongCredentials
        case .http(let status, _) where status >= 500: return .other("The server at \(host) had a problem (error \(status)). Try again in a moment.")
        case .http: return .notAMediaServer
        default: return .other(error.localizedDescription)
        }
    }
}

/// A server found at an address: what it is and what it calls itself.
public struct ServerIdentity: Hashable, Sendable {
    public var kind: MediaServerKind
    public var name: String
    /// The address that answered, which may have gained `/emby` along the way.
    public var baseURL: URL

    public init(kind: MediaServerKind, name: String, baseURL: URL) {
        self.kind = kind
        self.name = name
        self.baseURL = baseURL
    }

    /// Jellyfin calls itself "Jellyfin Server"; Emby "Emby Server" (older Emby builds send no product name at all).
    public static func kind(productName: String?, version: String?) -> MediaServerKind? {
        let product = (productName ?? "").lowercased()
        if product.contains("jellyfin") { return .jellyfin }
        if product.contains("emby") { return .emby }
        if product.isEmpty, version != nil { return .emby }
        return nil
    }

    /// Asks the address what it is: Jellyfin and Emby answer `System/Info/Public`, Plex `identity`. Emby behind a path is
    /// tried at `/emby` too. Throws a `ServerSignInError`.
    public static func identify(_ baseURL: URL, http: HTTPClient = HTTPClient()) async throws -> ServerIdentity {
        let host = baseURL.host ?? baseURL.absoluteString
        var candidates = [baseURL]
        if !baseURL.path.lowercased().hasSuffix("/emby") { candidates.append(baseURL.appendingPathComponent("emby")) }
        var firstError: Error?
        for url in candidates {
            do {
                let info = try await JellyfinClient.publicInfo(baseURL: url, http: http)
                guard let kind = kind(productName: info.ProductName, version: info.Version) else { throw ServerSignInError.notAMediaServer }
                return ServerIdentity(kind: kind, name: info.ServerName?.nonEmptyName ?? kind.displayName, baseURL: url)
            } catch {
                let classified = ServerSignInError.classify(error, host: host)
                // Nothing at all at the address: no point asking again under a path.
                if case .unreachable = classified { throw classified }
                firstError = firstError ?? classified
            }
        }
        if let plex = try? await PlexClient.identity(baseURL: baseURL, http: http) { return ServerIdentity(kind: .plex, name: plex, baseURL: baseURL) }
        throw ServerSignInError.classify(firstError ?? ServerSignInError.notAMediaServer, host: host)
    }
}

// MARK: - Jellyfin Quick Connect

/// Jellyfin's Quick Connect: the app asks for a six-digit code, the person approves it from another device already signed in
/// (Settings → Quick Connect in any Jellyfin app), and the app trades the secret behind the code for a token. Codes last 10
/// minutes. Endpoints as in Jellyfin 10.9+: `GET QuickConnect/Enabled`, `POST QuickConnect/Initiate` (a GET before 10.9),
/// `GET QuickConnect/Connect?secret=`, `POST Users/AuthenticateWithQuickConnect`.
public struct JellyfinQuickConnect: Sendable {
    public let baseURL: URL
    let deviceID: String
    let deviceName: String
    let http: HTTPClient

    /// How long Jellyfin keeps an unapproved code.
    public static let lifetime: TimeInterval = 600

    public init(baseURL: URL, deviceID: String, deviceName: String, http: HTTPClient = HTTPClient()) {
        self.baseURL = baseURL
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.http = http
    }

    /// A code waiting to be approved.
    public struct Request: Hashable, Sendable {
        public var code: String
        public var secret: String
        public var started: Date
        public init(code: String, secret: String, started: Date = Date()) {
            self.code = code
            self.secret = secret
            self.started = started
        }
        public var expires: Date { started.addingTimeInterval(JellyfinQuickConnect.lifetime) }
        /// "123 456", easier to read across a room.
        public var spokenCode: String {
            guard code.count == 6 else { return code }
            return String(code.prefix(3)) + " " + String(code.suffix(3))
        }
    }

    public enum Status: Equatable, Sendable { case waiting, approved, expired }

    struct ResultDTO: Decodable {
        var Secret: String?
        var Code: String?
        var Authenticated: Bool?
    }

    var host: String { baseURL.host ?? baseURL.absoluteString }

    func request(_ method: HTTPMethod, _ path: String, query: [String: String?] = [:]) -> HTTPRequest {
        let items = query.compactMap { k, v in v.map { URLQueryItem(name: k, value: $0) } }
        return HTTPRequest(method, url: baseURL.appendingPathComponent(path), query: items,
                           headers: ["X-Emby-Authorization": JellyfinClient.authHeader(deviceID: deviceID, deviceName: deviceName, token: nil)], timeout: 10)
    }

    public func isEnabled() async throws -> Bool {
        do {
            let (data, _) = try await http.data(request(.get, "QuickConnect/Enabled"))
            return Self.parseEnabled(data)
        } catch FlowError.notFound {
            // A server too old to have Quick Connect.
            return false
        } catch FlowError.unauthorized {
            // A server that won't say before sign-in (some Jellyfin-compatible servers answer 401 here): the password
            // still works, and nobody has typed one yet, so this is never "wrong password".
            return false
        } catch {
            throw ServerSignInError.classify(error, host: host)
        }
    }

    /// The endpoint answers a bare `true` or `false`.
    static func parseEnabled(_ data: Data) -> Bool {
        String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "true"
    }

    /// Asks for a code. 401 is how the server says Quick Connect is off.
    public func initiate() async throws -> Request {
        do {
            let result: ResultDTO
            do {
                result = try await http.json(ResultDTO.self, request(.post, "QuickConnect/Initiate"))
            } catch FlowError.http(let status, _) where status == 405 {
                result = try await http.json(ResultDTO.self, request(.get, "QuickConnect/Initiate"))
            }
            guard let code = result.Code, let secret = result.Secret else { throw ServerSignInError.notAMediaServer }
            return Request(code: code, secret: secret)
        } catch FlowError.unauthorized {
            throw ServerSignInError.quickConnectDisabled
        } catch {
            throw ServerSignInError.classify(error, host: host)
        }
    }

    /// Whether the code has been approved. A secret the server no longer knows has run out.
    public func status(of pending: Request, now: Date = Date()) async throws -> Status {
        do { return try await ask(pending, now: now) } catch { throw ServerSignInError.classify(error, host: host) }
    }

    private func ask(_ pending: Request, now: Date) async throws -> Status {
        do {
            let result = try await http.json(ResultDTO.self, request(.get, "QuickConnect/Connect", query: ["secret": pending.secret]))
            if result.Authenticated == true { return .approved }
            return now >= pending.expires ? .expired : .waiting
        } catch FlowError.notFound {
            return .expired
        } catch FlowError.unauthorized {
            throw ServerSignInError.quickConnectDisabled
        }
    }

    /// Trades an approved code for a signed-in server.
    public func authenticate(_ pending: Request, kind: MediaServerKind = .jellyfin, name: String?) async throws -> MediaServerConfig {
        struct Body: Encodable { var Secret: String }
        var r = request(.post, "Users/AuthenticateWithQuickConnect")
        try r.setJSONBody(Body(Secret: pending.secret))
        do {
            let response = try await http.json(JellyfinClient.AuthResponse.self, r)
            return JellyfinClient.config(kind: kind, name: name, baseURL: baseURL, response: response)
        } catch FlowError.notFound {
            throw ServerSignInError.codeExpired(kind)
        } catch {
            throw ServerSignInError.classify(error, host: host)
        }
    }

    /// Waits for the code to be approved, asking every `interval` seconds, then signs in.
    public func waitForApproval(_ pending: Request, name: String?, interval: TimeInterval = 3) async throws -> MediaServerConfig {
        var wait = CodeWait(interval: interval)
        while true {
            try Task.checkCancellation()
            var answer = Status.waiting
            do {
                answer = try await ask(pending, now: Date())
                wait.answered()
            } catch {
                do { try wait.failed(error) } catch { throw ServerSignInError.classify(error, host: host) }
                // Its ten minutes run out whether or not the server can be asked.
                if Date() >= pending.expires { answer = .expired }
            }
            switch answer {
            case .approved: return try await authenticate(pending, name: name)
            case .expired: throw ServerSignInError.codeExpired(.jellyfin)
            case .waiting: try await Task.sleep(nanoseconds: UInt64(wait.interval * 1_000_000_000))
            }
        }
    }
}

extension String {
    var nonEmptyName: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
