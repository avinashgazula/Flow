import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import FlowKit

/// Where a channel can be watched: what is asked for, of whom, and what is said when it can't be. Every address is made up.
final class ChannelResolverTests: XCTestCase {
    private func channel(_ url: String, _ link: ChannelLink?) -> Channel {
        Channel(id: "p:|One", providerID: "p", name: "One", group: "News", streamURL: URL(string: url)!, link: link)
    }

    /// A made-up provider that documents a feed for each of its channel pages.
    private let published = PublishedFeedAdapter(pageHosts: ["www.example.org"], feedHosts: ["api.example.org"], streamHosts: ["*.cdn.example.org"]) { page in
        page.path.hasPrefix("/watch/") ? URL(string: "https://api.example.org/v1/channels/\(page.lastPathComponent)") : nil
    }

    private func resolve(_ channel: Channel, _ server: StubTransport, deadline: TimeInterval = 5) async throws -> ResolvedChannel {
        try await ChannelResolver(providers: [published], fetcher: ChannelFetcher(transport: server, deadline: deadline, retryDelay: 0.01)).resolve(channel)
    }

    private func failure(_ channel: Channel, _ server: StubTransport, deadline: TimeInterval = 5) async -> ChannelResolutionError? {
        do { _ = try await resolve(channel, server, deadline: deadline); return nil } catch { return error as? ChannelResolutionError }
    }

    private let feedPage = "https://www.example.org/watch/one"

    // MARK: Streams and pages as they stand

    func testStreamsAndPagesAreAskedNothing() async throws {
        let server = StubTransport()
        for link in [nil, ChannelLink.stream] {
            let found = try await resolve(channel("http://panel.example.com/live/u/p/1.ts", link), server)
            XCTAssertEqual(found, .stream(URL(string: "http://panel.example.com/live/u/p/1.ts")!), "M3U and Xtream channels play as they always have")
        }
        let page = try await resolve(channel("https://me:secret@tv.example.com/watch", .page), server)
        XCTAssertEqual(page, .page(URL(string: "https://tv.example.com/watch")!), "a page is never told a sign-in")
        XCTAssertTrue(server.requests.isEmpty)
    }

    // MARK: Addresses that don't show what they are

    func testTheServerSaysWhatAnUnclearAddressIs() async throws {
        for (type, expected) in [("application/vnd.apple.mpegurl", true), ("application/x-mpegURL; charset=utf-8", true), ("application/dash+xml", true), ("video/mp2t", true), ("text/html; charset=utf-8", false)] {
            let server = StubTransport().on("HEAD", "/live/one", headers: ["Content-Type": type])
            let found = try await resolve(channel("https://tv.example.com/live/one", .unsure), server)
            let url = URL(string: "https://tv.example.com/live/one")!
            XCTAssertEqual(found, expected ? .stream(url) : .page(url), type)
        }
    }

    func testAnUnhelpfulTypeIsSettledByHowItStarts() async throws {
        for (body, isStream) in [("#EXTM3U\n#EXT-X-VERSION:3", true), ("<?xml version=\"1.0\"?><MPD></MPD>", true), ("<!DOCTYPE html><html>", false)] {
            let server = StubTransport().on("HEAD", "/live/one", status: 405).on("GET", "/live/one", json: body, headers: ["Content-Type": "text/plain"])
            let found = try await resolve(channel("https://tv.example.com/live/one", .unsure), server)
            let url = URL(string: "https://tv.example.com/live/one")!
            XCTAssertEqual(found, isStream ? .stream(url) : .page(url), body)
        }
        let silent = StubTransport().on(nil, "/live/one", json: "hello")
        let said = await failure(channel("https://tv.example.com/live/one", .unsure), silent)
        XCTAssertEqual(said, .nothingPublished)
    }

    func testRedirectsAreFollowedOnlyWhereTheyMayLead() async throws {
        let good = StubTransport().on("HEAD", "/go", status: 302, headers: ["Location": "https://cdn.example.net/a.m3u8"])
            .on("HEAD", "/a.m3u8", headers: ["Content-Type": "application/x-mpegurl"])
        let found = try await resolve(channel("https://me:secret@tv.example.com/go", .unsure), good)
        XCTAssertEqual(found, .stream(URL(string: "https://cdn.example.net/a.m3u8")!))
        XCTAssertEqual(good.requests.map { $0.value(forHTTPHeaderField: "Authorization") != nil }, [true, false], "the sign-in stays with its own server")

        for location in ["http://cdn.example.net/a.m3u8", "https://192.168.1.1/a.m3u8", "https://[fd00::1]/a.m3u8", "https://router/a.m3u8", "file:///etc/hosts", "https://a:b@cdn.example.net/a.m3u8"] {
            let server = StubTransport().on("HEAD", "/go", status: 302, headers: ["Location": location])
            let said = await failure(channel("https://tv.example.com/go", .unsure), server)
            XCTAssertEqual(said, .addressNotAllowed, location)
            XCTAssertEqual(server.requests.count, 1, "nothing is asked of \(location)")
        }
        let round = StubTransport().on("HEAD", "/go", status: 302, headers: ["Location": "/go"])
        let said = await failure(channel("https://tv.example.com/go", .unsure), round)
        XCTAssertEqual(said, .tooManyRedirects)
        XCTAssertEqual(round.requests.count, 5)
    }

    func testRefusalsAreToldApart() async {
        for (status, expected) in [(401, ChannelResolutionError.signInNeeded), (403, .signInNeeded), (451, .protected), (404, .gone), (410, .gone), (500, .unavailable(status: 500))] {
            let server = StubTransport().on(nil, "/live/one", status: status)
            let said = await failure(channel("https://tv.example.com/live/one", .unsure), server)
            XCTAssertEqual(said, expected)
            XCTAssertEqual(server.requests.count, 1, "a refusal isn't argued with")
        }
    }

    func testABusyServerIsAskedTwiceAndNoMore() async throws {
        let busy = StubTransport().on(nil, "/live/one", status: 503)
        let said = await failure(channel("https://tv.example.com/live/one", .unsure), busy)
        XCTAssertEqual(said, .unavailable(status: 503))
        XCTAssertEqual(busy.requests.count, 2)
        let gone = StubTransport()
        gone.fail("/live/one")
        let offline = await failure(channel("https://tv.example.com/live/one", .unsure), gone)
        XCTAssertEqual(offline, .unreachable)
        XCTAssertEqual(gone.requests.count, 2)
    }

    func testASlowServerIsGivenUpOnAndALeftChannelStops() async throws {
        let slow = StubTransport()
        slow.stall("/live/one", for: 30)
        let began = Date()
        let said = await failure(channel("https://tv.example.com/live/one", .unsure), slow, deadline: 0.2)
        XCTAssertEqual(said, .timedOut)
        XCTAssertLessThan(Date().timeIntervalSince(began), 5)

        let left = Task { try await resolve(channel("https://tv.example.com/live/one", .unsure), slow, deadline: 30) }
        try await Task.sleep(nanoseconds: 50_000_000)
        left.cancel()
        do { _ = try await left.value; XCTFail("a channel that was left has no answer") } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
    }

    // MARK: A provider's published feed

    func testAPublishedFeedNamesTheStream() async throws {
        let stream = URL(string: "https://a.cdn.example.org/one.m3u8")!
        for body in [#"{"streams":[{"url":"https://a.cdn.example.org/one.mpd","type":"dash"},{"url":"https://a.cdn.example.org/one.m3u8","type":"hls"}]}"#,
                     "#EXTM3U\n#EXTINF:-1,One\nhttps://a.cdn.example.org/one.m3u8"] {
            let found = try await resolve(channel(feedPage, .page), StubTransport().on("GET", "/v1/channels/one", json: body))
            XCTAssertEqual(found, .stream(stream))
        }
        let itself = try await resolve(channel(feedPage, .page), StubTransport().on("GET", "/v1/channels/one", json: "#EXTM3U\n#EXT-X-VERSION:3\nseg.ts"))
        XCTAssertEqual(itself, .stream(URL(string: "https://api.example.org/v1/channels/one")!), "the feed can be the stream")
    }

    func testAPageIsWatchedAsAPageWhenItsFeedCantBeUsed() async throws {
        let page = ResolvedChannel.page(URL(string: feedPage)!)
        for (status, body) in [(200, #"{"streams":[]}"#), (200, "<html>"), (200, #"{"streams":[{"url":"https://a.cdn.example.org/one.m3u8","drm":true}]}"#),
                               (200, #"{"streams":[{"url":"https://elsewhere.example.net/one.m3u8"}]}"#), (200, #"{"streams":[{"url":"http://a.cdn.example.org/one.m3u8"}]}"#), (403, "{}"), (404, "{}")] {
            let found = try await resolve(channel(feedPage, .page), StubTransport().on("GET", "/v1/channels/one", status: status, json: body))
            XCTAssertEqual(found, page, "\(status) \(body)")
        }
        let moved = StubTransport().on("GET", "/v1/channels/one", status: 302, headers: ["Location": "https://elsewhere.example.net/feed"])
        let found = try await resolve(channel(feedPage, .page), moved)
        XCTAssertEqual(found, page)
        XCTAssertEqual(moved.requests.count, 1, "a feed isn't followed to a host its provider wasn't named with")
    }

    func testOnlyTheProvidersOwnPagesAreItsAdapters() {
        for (url, own) in [(feedPage, true), ("https://www.example.org/about", false), ("http://www.example.org/watch/one", false), ("https://www.example.org:8443/watch/one", false),
                           ("https://www.example.org.example.net/watch/one", false), ("https://me:x@www.example.org/watch/one", false)] {
            XCTAssertEqual(published.handles(channel(url, .page)), own, url)
        }
        XCTAssertTrue(AddressRules(hosts: ["*.example.org"]).allows(URL(string: "https://a.example.org/x")!))
        XCTAssertFalse(AddressRules(hosts: ["*.example.org"]).allows(URL(string: "https://badexample.org/x")!))
        XCTAssertFalse(AddressRules(hosts: ["*.example.org"]).allows(URL(string: "https://example.org/x")!))
    }

    // MARK: The list itself

    func testAW3UListOpensFromTheSamePlaceAsAnM3UAndItsPagesAreNotToldThePassword() async throws {
        let json = #"\#u{FEFF} {"groups":[{"name":"News","stations":[{"name":"Stream","url":"https://tv.example.com/a.m3u8"},{"name":"Page","url":"https://tv.example.com/watch"},{"name":"Other","url":"https://cdn.example.net/b.m3u8"},{"name":"Film","url":"https://tv.example.com/film.mkv"}]}]}"#
        let config = IPTVProviderConfig(id: "p", name: "Attic", kind: .m3u, url: URL(string: "https://tv.example.com/list")!, username: "me", password: "x")
        let provider = M3UProvider(config: config, http: HTTPClient(transport: StubTransport().on("GET", "/list", json: json)))
        let list = try await provider.playlist()
        XCTAssertEqual(list.channels.map { "\($0.name) \(AddressSignIn($0.streamURL) != nil)" }, ["Stream true", "Page false", "Other false"])
        XCTAssertEqual(list.vod.map(\.name), ["Film"])
        XCTAssertFalse(W3UParser.looksLikeOne(Data("#EXTM3U\n".utf8)))
    }

    func testAListNestedWithoutEndStops() throws {
        let deep = String(repeating: #"{"name":"G","groups":["#, count: 60) + #"{"stations":[{"name":"Deep","url":"https://tv.example.com/a.m3u8"}]}"# + String(repeating: "]}", count: 60)
        XCTAssertEqual(try W3UParser.parse(Data(deep.utf8), providerID: "p").channels.count, 0)
    }

    // MARK: The page, once it is open

    func testAPageStaysOnItsOwnSite() {
        let site = URL(string: "https://www.example.org/watch/one")!
        func decide(_ url: String, main: Bool = true, tapped: Bool = false, opened: Bool = true) -> WebChannelRules.Decision {
            WebChannelRules.decide(URL(string: url)!, site: site, isMainFrame: main, wasTapped: tapped, hasOpened: opened)
        }
        XCTAssertEqual(decide("https://example.org/watch/two", tapped: true), .open)
        XCTAssertEqual(decide("https://live.example.org/"), .open)
        XCTAssertEqual(decide("https://elsewhere.example.net/", tapped: true), .browser)
        XCTAssertEqual(decide("https://elsewhere.example.net/"), .refuse, "a page can't move the viewer elsewhere by itself")
        XCTAssertEqual(decide("https://badexample.org/"), .refuse)
        XCTAssertEqual(decide("https://player.example.net/embed", main: false), .open, "a player the page holds")
        XCTAssertEqual(decide("https://login.example.net/", opened: false), .open, "on the way to the first page")
        XCTAssertEqual(decide("http://www.example.org/", opened: false), .refuse)
        for url in ["itms-apps://example", "tel:123", "file:///etc/hosts", "flow://settings"] {
            XCTAssertEqual(decide(url, tapped: true), .refuse, url)
            XCTAssertEqual(decide(url, main: false), .refuse, url)
        }
    }
}
