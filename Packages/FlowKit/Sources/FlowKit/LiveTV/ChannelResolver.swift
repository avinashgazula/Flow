import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// What a channel turned out to be, once it is known where it can be watched.
public enum ResolvedChannel: Equatable, Sendable {
    /// For Marquee's own player.
    case stream(URL)
    /// Only on its own web page.
    case page(URL)
}

public enum ChannelResolutionError: Error, Equatable, Sendable, LocalizedError {
    /// The address, or one it led to, isn't one Marquee opens for this channel.
    case addressNotAllowed
    /// The channel's own server wants an account.
    case signInNeeded
    /// Encrypted for the provider's own player.
    case protected
    case gone
    case unavailable(status: Int)
    /// An answer that isn't what the provider documents.
    case unreadable
    /// The provider answered and publishes no stream for this channel.
    case nothingPublished
    case tooManyRedirects
    case timedOut
    case unreachable

    public var errorDescription: String? {
        switch self {
        case .addressNotAllowed: return "This channel's address leads somewhere Marquee doesn't open. Try another channel."
        case .signInNeeded: return "This channel needs an account with its provider. Watch it in the provider's own app or website."
        case .protected: return "This channel only plays in its provider's own app or website."
        case .gone: return "This channel isn't at its address any more. The list may be out of date."
        case .unavailable: return "This channel's server has a problem right now. Try again in a moment."
        case .unreadable, .nothingPublished: return "This channel's provider isn't publishing a stream for it right now. Try again later."
        case .tooManyRedirects: return "This channel's address keeps sending Marquee somewhere else. Try another channel."
        case .timedOut: return "This channel took too long to answer. Try again in a moment."
        case .unreachable: return "Couldn't reach this channel. Check your connection, or try again in a moment."
        }
    }
}

/// Finds where one kind of channel can be watched, on this device and from what its provider publishes: a feed, or an
/// interface it documents for others to use. An adapter never takes an address out of a page's code, works out a hidden or
/// scrambled one, signs in as somebody or gets round a lock or a country limit. A channel that offers nothing else is a page.
public protocol ChannelAdapter: Sendable {
    /// Whether the channel is this adapter's, told from the channel alone: nothing is asked for to find out.
    func handles(_ channel: Channel) -> Bool
    func resolve(_ channel: Channel, using fetcher: ChannelFetcher) async throws -> ResolvedChannel
}

/// Tries the adapters in order: the first that knows the channel answers for it.
public struct ChannelResolver: Sendable {
    /// Providers with a published feed or a documented interface. Add one only with its terms read and its hosts named.
    public static let providers: [any ChannelAdapter] = []

    let adapters: [any ChannelAdapter]
    let fetcher: ChannelFetcher

    public init(providers: [any ChannelAdapter] = ChannelResolver.providers, fetcher: ChannelFetcher = ChannelFetcher()) {
        adapters = [DirectStreamAdapter()] + providers + [LinkTypeAdapter(), WebPageAdapter()]
        self.fetcher = fetcher
    }

    /// Throws `ChannelResolutionError`, or `CancellationError` when the viewer has moved on.
    public func resolve(_ channel: Channel) async throws -> ResolvedChannel {
        guard let adapter = adapters.first(where: { $0.handles(channel) }) else { throw ChannelResolutionError.addressNotAllowed }
        do {
            return try await fetcher.withinDeadline { try await adapter.resolve(channel, using: fetcher) }
        } catch let error as ChannelResolutionError {
            // Its page can still be watched when its provider's feed can't be had.
            if channel.link == .page { return .page(channel.streamURL) }
            throw error
        }
    }
}

// MARK: - Adapters

/// An address that is already a stream, as every M3U and Xtream channel is. It is played as it stands and nothing is asked for.
public struct DirectStreamAdapter: ChannelAdapter {
    public init() {}
    public func handles(_ channel: Channel) -> Bool { channel.link == nil || channel.link == .stream }
    public func resolve(_ channel: Channel, using fetcher: ChannelFetcher) async throws -> ResolvedChannel { .stream(channel.streamURL) }
}

/// A channel that is only a page.
public struct WebPageAdapter: ChannelAdapter {
    public init() {}
    public func handles(_ channel: Channel) -> Bool { channel.link == .page }
    public func resolve(_ channel: Channel, using fetcher: ChannelFetcher) async throws -> ResolvedChannel {
        guard ["http", "https"].contains(channel.streamURL.scheme?.lowercased() ?? "") else { throw ChannelResolutionError.addressNotAllowed }
        return .page(AddressSignIn(channel.streamURL)?.address ?? channel.streamURL)
    }
}

/// An address its list says a player can open, without showing what it is. Its server says: by the type of what it sends, or
/// else by the first of it.
public struct LinkTypeAdapter: ChannelAdapter {
    public init() {}
    public func handles(_ channel: Channel) -> Bool { channel.link == .unsure }

    public func resolve(_ channel: Channel, using fetcher: ChannelFetcher) async throws -> ResolvedChannel {
        let address = channel.streamURL
        // Plenty of streams still come over http; one that starts on https has to stay there.
        let rules = AddressRules(schemes: ["https", "http"])
        var headers: [String: String] = [:]
        if let agent = channel.userAgent { headers["User-Agent"] = agent }
        var answer: ChannelFetcher.Answer?
        do {
            answer = try await fetcher.fetch(address, method: .head, headers: headers, rules: rules)
        } catch ChannelResolutionError.unavailable(let status) where [400, 405, 501].contains(status) {
            // Some servers only answer a request for the thing itself.
        }
        if answer.map({ Self.kind(type: $0.type, start: Data()) == nil }) ?? true {
            answer = try await fetcher.fetch(address, headers: headers, rules: rules)
        }
        guard let answer, let kind = Self.kind(type: answer.type, start: answer.data) else { throw ChannelResolutionError.nothingPublished }
        return kind == .page ? .page(AddressSignIn(address)?.address ?? address) : .stream(answer.signedURL)
    }

    static func kind(type: String, start: Data) -> ChannelLink? {
        if type.hasSuffix("mpegurl") || type == "application/dash+xml" || type.hasPrefix("video/") || type.hasPrefix("audio/") { return .stream }
        if type == "text/html" || type == "application/xhtml+xml" { return .page }
        let text = String(decoding: start.prefix(512), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}"))).lowercased()
        if text.hasPrefix("#extm3u") || text.contains("<mpd") { return .stream }
        if text.hasPrefix("<!doctype html") || text.hasPrefix("<html") { return .page }
        // Three packets in a row of a transport stream.
        let bytes = [UInt8](start.prefix(377))
        return bytes.count == 377 && [0, 188, 376].allSatisfy { bytes[$0] == 0x47 } ? .stream : nil
    }
}

/// A provider that publishes where its channels are, for others to read: a feed or a documented interface at hosts named here.
/// It answers with the HLS or DASH stream itself, a one-channel M3U, or JSON: {"streams": [{"url": "…", "type": "hls"}]}.
public struct PublishedFeedAdapter: ChannelAdapter {
    let pageHosts: Set<String>
    let feedHosts: Set<String>
    let streamHosts: Set<String>
    let feed: @Sendable (URL) -> URL?

    /// - Parameters:
    ///   - pageHosts: whose channels these are.
    ///   - feedHosts: where the feed may be read from, redirects included.
    ///   - streamHosts: where a stream it names may be; "*.example.com" stands for any host under it.
    ///   - feed: the feed's address for a channel's page, or nil for a page that isn't a channel.
    public init(pageHosts: Set<String>, feedHosts: Set<String>, streamHosts: Set<String>, feed: @escaping @Sendable (URL) -> URL?) {
        self.pageHosts = pageHosts
        self.feedHosts = feedHosts
        self.streamHosts = streamHosts
        self.feed = feed
    }

    public func handles(_ channel: Channel) -> Bool {
        AddressRules(hosts: pageHosts).allows(channel.streamURL) && feed(channel.streamURL) != nil
    }

    private struct Feed: Decodable {
        struct Stream: Decodable { var url: String; var type: String?; var drm: Bool? }
        var streams: [Stream]
    }

    public func resolve(_ channel: Channel, using fetcher: ChannelFetcher) async throws -> ResolvedChannel {
        guard let address = feed(channel.streamURL) else { throw ChannelResolutionError.nothingPublished }
        let answer = try await fetcher.fetch(address, headers: ["Accept": "application/json, application/vnd.apple.mpegurl, application/dash+xml"], rules: AddressRules(hosts: feedHosts))
        let text = String(decoding: answer.data, as: UTF8.self)
        if text.hasPrefix("#EXTM3U") {
            // "#EXT-X-" lines are a stream's own; without them it is a list that names one.
            if text.contains("#EXT-X-") { return .stream(answer.url) }
            guard let first = M3UParser.parse(text, providerID: channel.providerID, base: answer.url).channels.first else { throw ChannelResolutionError.nothingPublished }
            return try stream(first.streamURL)
        }
        if LinkTypeAdapter.kind(type: answer.type, start: answer.data) == .stream { return .stream(answer.url) }
        guard let feed = try? JSONDecoder().decode(Feed.self, from: answer.data) else { throw ChannelResolutionError.unreadable }
        let playable = feed.streams.filter { ["hls", "dash"].contains(($0.type ?? "hls").lowercased()) }
        guard let best = playable.first(where: { $0.drm != true && $0.type?.lowercased() != "dash" }) ?? playable.first(where: { $0.drm != true }) else {
            throw playable.isEmpty ? ChannelResolutionError.nothingPublished : .protected
        }
        guard let url = URL(string: best.url) else { throw ChannelResolutionError.unreadable }
        return try stream(url)
    }

    private func stream(_ url: URL) throws -> ResolvedChannel {
        guard AddressRules(hosts: streamHosts).allows(url) else { throw ChannelResolutionError.addressNotAllowed }
        return .stream(url)
    }
}

// MARK: - Asking

/// Which addresses may be asked for on a channel's behalf.
public struct AddressRules: Sendable {
    var schemes: Set<String> = ["https"]
    /// nil allows any host.
    var hosts: Set<String>?

    public init(schemes: Set<String> = ["https"], hosts: Set<String>? = nil) {
        self.schemes = schemes
        self.hosts = hosts
    }

    public func allows(_ url: URL) -> Bool {
        guard schemes.contains(url.scheme?.lowercased() ?? ""), let host = url.host?.lowercased(), !host.isEmpty else { return false }
        guard let hosts else { return true }
        // A provider named by its host is that host on its usual port, and is told no name or password.
        guard url.port == nil || url.port == 443, AddressSignIn(url) == nil else { return false }
        return hosts.contains { $0.hasPrefix("*.") ? host.hasSuffix($0.dropFirst()) && host.count >= $0.count : host == $0 }
    }

    /// Where a redirect may lead: an address allowed on its own, never from https to http, and never from the internet into
    /// the viewer's own network.
    func allowsRedirect(from: URL, to: URL) -> Bool {
        guard allows(to), AddressSignIn(to) == nil else { return false }
        if from.scheme?.lowercased() == "https", to.scheme?.lowercased() != "https" { return false }
        return Self.isOnThisNetwork(from) || !Self.isOnThisNetwork(to)
    }

    static func isOnThisNetwork(_ url: URL) -> Bool {
        if ServerAddress.isLocal(url) { return true }
        let host = (url.host ?? "").lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]."))
        // fc, fd and fe80 are the private ranges of IPv6; a name with no dot is only known on the viewer's own network.
        if host.contains(":") { return host.hasPrefix("::") || host.hasPrefix("fc") || host.hasPrefix("fd") || host.hasPrefix("fe80") }
        return !host.contains(".") || host.hasPrefix("127.") || host.hasPrefix("0.") || [".localhost", ".internal", ".lan", ".home.arpa"].contains { host.hasSuffix($0) }
    }
}

/// Asks for small things on a channel's behalf: a few tries, a few redirects, each checked, and a limit on the whole of it.
public struct ChannelFetcher: Sendable {
    public struct Answer: Sendable {
        public var url: URL
        /// The content type, lowercased, without its parameters.
        public var type: String
        public var data: Data
        /// The address with the sign-in it was opened with, for the player to use again.
        var signedURL: URL
    }

    let transport: HTTPTransport
    let attempts: Int, redirects: Int
    let requestTimeout: TimeInterval, deadline: TimeInterval, retryDelay: TimeInterval

    public init(transport: HTTPTransport = BoundedTransport(), attempts: Int = 2, redirects: Int = 4, requestTimeout: TimeInterval = 8,
                deadline: TimeInterval = 15, retryDelay: TimeInterval = 0.5) {
        self.transport = transport
        self.attempts = attempts
        self.redirects = redirects
        self.requestTimeout = requestTimeout
        self.deadline = deadline
        self.retryDelay = retryDelay
    }

    public func fetch(_ address: URL, method: HTTPMethod = .get, headers: [String: String] = [:], rules: AddressRules) async throws -> Answer {
        let signIn = AddressSignIn(address)
        var url = signIn?.address ?? address
        guard rules.allows(url) else { throw ChannelResolutionError.addressNotAllowed }
        for _ in 0...redirects {
            // The sign-in goes to the server it was given for and not to one that server names.
            let own = signIn.flatMap { s in s.belongs(toHost: url.host ?? "", port: url.port ?? (url.scheme?.lowercased() == "https" ? 443 : 80)) ? s : nil }
            var headers = headers
            if let own { headers["Authorization"] = own.basicHeader }
            let (data, response) = try await send(HTTPRequest(method, url: url, headers: headers, timeout: requestTimeout).urlRequest)
            switch response.statusCode {
            case 200..<300:
                let type = (response.value(forHTTPHeaderField: "Content-Type") ?? "").split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? ""
                return Answer(url: url, type: type, data: data, signedURL: own.map { AddressSignIn.adding(user: $0.user, password: $0.password, to: url) } ?? url)
            case 301, 302, 303, 307, 308:
                guard let location = response.value(forHTTPHeaderField: "Location"), let next = URL(string: location, relativeTo: url)?.absoluteURL,
                      rules.allowsRedirect(from: url, to: next) else { throw ChannelResolutionError.addressNotAllowed }
                url = next
            case 401, 403, 407: throw ChannelResolutionError.signInNeeded
            case 451: throw ChannelResolutionError.protected
            case 404, 410: throw ChannelResolutionError.gone
            case let status: throw ChannelResolutionError.unavailable(status: status)
            }
        }
        throw ChannelResolutionError.tooManyRedirects
    }

    /// One request, asked again only when the server was busy or the connection dropped.
    private func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        var attempt = 1
        while true {
            try Task.checkCancellation()
            do {
                let (data, response) = try await transport.send(request)
                if ![502, 503, 504].contains(response.statusCode) || attempt >= attempts { return (data, response) }
            } catch {
                try Task.checkCancellation()
                if error is CancellationError || error as? FlowError == .cancelled || (error as? URLError)?.code == .cancelled { throw CancellationError() }
                if attempt >= attempts {
                    let late = error as? FlowError == .timedOut || (error as? URLError)?.code == .timedOut
                    throw late ? ChannelResolutionError.timedOut : .unreachable
                }
            }
            try await Task.sleep(nanoseconds: UInt64(retryDelay * Double(attempt) * 1_000_000_000))
            attempt += 1
        }
    }

    /// The viewer is waiting, so everything a channel takes has one limit, however many requests it is.
    func withinDeadline<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask(operation: work)
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(deadline * 1_000_000_000))
                throw ChannelResolutionError.timedOut
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw CancellationError() }
            return first
        }
    }
}

/// Requests that follow no redirect, keep and send no cookies or saved sign-ins, and stop after the first part of an answer: a
/// live stream has no end, and what it is shows at its start.
public struct BoundedTransport: HTTPTransport {
    let limit: Int

    public init(limit: Int = 256 * 1024) { self.limit = limit }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let load = Load(limit: limit)
        return try await withTaskCancellationHandler { try await load.run(request) } onCancel: { load.finish(.failure(CancellationError())) }
    }

    private final class Load: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private let limit: Int
        private let lock = NSLock()
        private var continuation: CheckedContinuation<(Data, HTTPURLResponse), Error>?
        private var outcome: Result<(Data, HTTPURLResponse), Error>?
        private var session: URLSession?
        private var data = Data()
        private var response: HTTPURLResponse?

        init(limit: Int) { self.limit = limit }

        func run(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            try await withCheckedThrowingContinuation { continuation in
                let settings = URLSessionConfiguration.ephemeral
                settings.httpCookieAcceptPolicy = .never
                settings.httpShouldSetCookies = false
                settings.urlCredentialStorage = nil
                settings.urlCache = nil
                let session = URLSession(configuration: settings, delegate: self, delegateQueue: nil)
                lock.lock()
                // Cancelled before it began.
                if let outcome { lock.unlock(); session.invalidateAndCancel(); return continuation.resume(with: outcome) }
                self.continuation = continuation
                self.session = session
                lock.unlock()
                session.dataTask(with: request).resume()
            }
        }

        func finish(_ result: Result<(Data, HTTPURLResponse), Error>) {
            lock.lock()
            guard outcome == nil else { return lock.unlock() }
            outcome = result
            let (waiting, open) = (continuation, session)
            continuation = nil
            session = nil
            lock.unlock()
            open?.invalidateAndCancel()
            waiting?.resume(with: result)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            finish(.success((Data(), response)))
            completionHandler(nil)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
            self.response = response as? HTTPURLResponse
            completionHandler(.allow)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            self.data.append(data.prefix(limit - self.data.count))
            if self.data.count >= limit, let response { finish(.success((self.data, response))) }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            if let error { return finish(.failure(error)) }
            finish(response.map { .success((data, $0)) } ?? .failure(URLError(.badServerResponse)))
        }
    }
}
