import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import FlowKit

final class LiveLineupTests: XCTestCase {
    func testLargePlaylistLoadsOnceAndKeepsEveryChannelReachable() async throws {
        let count = 11_379
        var text = "#EXTM3U x-tvg-url=\"https://example.org/guide.xml\"\n"
        for i in 1...count {
            text += """
            #EXTINF:-1 tvg-id="station-\(i)" tvg-chno=\(i) tvg-logo="https://example.org/posters/\(i).png" group-title='News, \(i % 200)' tvg-name="Télévision \(i)",Télévision \(i)
            https://example.org/live/stream/\(i).m3u8

            """
        }
        let stub = StubTransport().on("GET", "/tv.m3u", json: text).on("GET", "/guide.xml", json: "<tv/>")
        let config = IPTVProviderConfig(name: "Test", kind: .m3u, url: URL(string: "https://example.org/tv.m3u")!)
        let http = HTTPClient(transport: stub)
        let (lineup, error) = await LiveLineup.load([config], http: http)
        XCTAssertNil(error)
        XCTAssertEqual(lineup.channels.count, count)
        XCTAssertEqual(lineup.groups.count, 200)
        let found = try await lineup.filtered(group: "News, 179", favourites: [], favouritesOnly: false, search: "télévision 11379")
        XCTAssertEqual(found.visible.map(\.number), [count])
        let guide = await lineup.guide(window: Date.distantPast...Date.distantFuture, http: http)
        XCTAssertTrue(guide.complete)
        XCTAssertEqual(stub.requests.compactMap { $0.url?.path }, ["/tv.m3u", "/guide.xml"])
        let last = LiveGuidePage(count: count, index: .max, paged: true)
        let ranges = (0...last.index).map { LiveGuidePage(count: count, index: $0, paged: true).range }
        XCTAssertTrue(ranges.allSatisfy { $0.count <= 48 })
        XCTAssertEqual(ranges.flatMap { $0 }, Array(0..<count))
        XCTAssertEqual(LiveGuidePage(count: count, index: 4, paged: false).range, 0..<count)
        XCTAssertTrue(LiveGuidePage(count: 0, index: 10, paged: true).range.isEmpty)
    }

    /// iptv-org's lists name several groups at once; each is its own chip and the channel is in all of them.
    func testAChannelNamedInSeveralGroupsIsInEachOfThem() async throws {
        func channel(_ id: String, _ group: String) -> Channel {
            Channel(id: id, providerID: "p", name: id, group: group, streamURL: URL(string: "https://example.org/\(id)")!)
        }
        let lineup = LiveLineup([channel("a", "Movies"), channel("b", "General; Movies;;Music;Movies"), channel("c", ";"), channel("d", "News, Sport")])
        XCTAssertEqual(lineup.groups, ["Movies", "General", "Music", ";", "News, Sport"])
        let movies = try await lineup.filtered(group: "Movies", favourites: [], favouritesOnly: false, search: "")
        XCTAssertEqual(movies.visible.map(\.id), ["a", "b"])
        let music = try await lineup.filtered(group: "Music", favourites: [], favouritesOnly: false, search: "")
        XCTAssertEqual(music.visible.map(\.id), ["b"])
    }

    func testGroupsAreCountedAndTheRowBesideThePickerStaysShort() {
        func channel(_ id: String, _ group: String, _ language: String?) -> Channel {
            var channel = Channel(id: id, providerID: "p", name: id, group: group, streamURL: URL(string: "https://tv.test/\(id)")!)
            channel.languages = language.map { [$0] }
            return channel
        }
        let lineup = LiveLineup([channel("a", "News", "French"), channel("b", "News", "English"), channel("c", "Sports", "English")])
        XCTAssertEqual(lineup.groupCounts(in: nil), ["News": 2, "Sports": 1])
        XCTAssertEqual(lineup.groupCounts(in: "French"), ["News": 1], "a group with nothing in the language is left out")
        XCTAssertEqual(lineup.channelCount(in: "English"), 2)
        XCTAssertEqual(lineup.channelCount(in: "Welsh"), 0)

        XCTAssertEqual(LiveLineup.shortcuts(groups: ["News", "Sports"], recent: ["Sports"]), ["News", "Sports"], "a short list is all there")
        let many = (1...200).map { "Group \($0)" }
        XCTAssertEqual(LiveLineup.shortcuts(groups: many, recent: []), [])
        XCTAssertEqual(LiveLineup.shortcuts(groups: many, recent: ["Gone", "Group 9", "Group 2", "Group 3", "Group 4", "Group 5"]),
                       ["Group 9", "Group 2", "Group 3", "Group 4"], "the last few that are still in the playlist")
        XCTAssertEqual(LiveLineup.remembering("b", in: ["a", "b", "c"]), ["b", "a", "c"])
        XCTAssertEqual(LiveLineup.remembering("d", in: ["a", "b", "c"], limit: 3), ["d", "a", "b"])
    }

    func testRepeatedStreamStillAppearsInEachCategoryAndSavedListOnce() async throws {
        let stub = StubTransport()
        stub.on("GET", "/player_api.php", query: ["action=get_live_categories"], json: #"[{"category_id":1,"category_name":"Local"},{"category_id":"2","category_name":"News"}]"#)
        stub.on("GET", "/player_api.php", query: ["action=get_live_streams"], json: #"[null,{"stream_id":"3","num":"4","category_id":1,"tv_archive":true},{"stream_id":3,"category_id":"2"}]"#)
        let config = IPTVProviderConfig(id: "test", name: "Test", kind: .xtream, url: URL(string: "https://example.org")!)
        let (lineup, error) = await LiveLineup.load([config], http: HTTPClient(transport: stub))
        XCTAssertNil(error)
        XCTAssertEqual(lineup.channels.map(\.id), ["test:3"])
        XCTAssertEqual(lineup.channels.first?.hasCatchup, true)
        XCTAssertEqual(lineup.groups, ["Local", "News"])
        let second = try await lineup.filtered(group: "News", favourites: [], favouritesOnly: false, search: "")
        XCTAssertEqual(second.visible.map(\.id), ["test:3"])
        let saved = try await lineup.filtered(group: nil, favourites: ["test:3"], favouritesOnly: true, search: "")
        XCTAssertEqual(saved.visible.map(\.id), ["test:3"])
    }
    /// The channels come before iptv-org's language list, however slow it is; the languages follow, and a lookup the
    /// viewer moved on from changes nothing.
    func testChannelsDoNotWaitForLanguages() async throws {
        let playlist = "#EXTM3U\n#EXTINF:-1 tvg-id=\"ZeeTelugu.in@SD\",Zee Telugu\nhttps://example.org/z.m3u8\n"
        let feeds = #"[{"channel":"ZeeTelugu.in","id":"SD","is_main":true,"languages":["tel"]}]"#
        let transport = SlowFeeds(playlist: playlist, feeds: feeds, delay: .milliseconds(800))
        let http = HTTPClient(transport: transport)
        let config = IPTVProviderConfig(name: "Test", kind: .m3u, url: URL(string: "https://example.org/tv.m3u")!)
        let cache = JSONFileStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))

        let started = Date()
        let (lineup, error) = await LiveLineup.load([config], http: http)
        XCTAssertNil(error)
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.5, "The channels waited for the language list")
        XCTAssertEqual(lineup.channels.map(\.name), ["Zee Telugu"])
        XCTAssertNil(lineup.channels.first?.languages)

        let named = await lineup.withLanguages(http: http, cache: cache)
        XCTAssertEqual(named?.channels.first?.languages, ["Telugu"])
        XCTAssertEqual(named?.languages, ["Telugu"])

        let fresh = JSONFileStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let cancelled = Task { await lineup.withLanguages(http: http, cache: fresh) }
        cancelled.cancel()
        let result = await cancelled.value
        XCTAssertNil(result)
    }

    func testNoLookupWhenThePlaylistSaysItsLanguages() async {
        let transport = SlowFeeds(playlist: "#EXTM3U\n#EXTINF:-1 tvg-id=\"sport.hd\" tvg-language=\"English\",Sport HD\nhttps://example.org/s.m3u8\n", feeds: "[]", delay: .zero)
        let http = HTTPClient(transport: transport)
        let config = IPTVProviderConfig(name: "Test", kind: .m3u, url: URL(string: "https://example.org/tv.m3u")!)
        let (lineup, _) = await LiveLineup.load([config], http: http)
        let cache = JSONFileStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let named = await lineup.withLanguages(http: http, cache: cache)
        XCTAssertNil(named)
        XCTAssertEqual(transport.paths, ["/tv.m3u"])
    }
}

private final class SlowFeeds: HTTPTransport, @unchecked Sendable {
    let playlist: String
    let feeds: String
    let delay: Duration
    private let lock = NSLock()
    private var seen: [String] = []
    var paths: [String] { lock.withLock { seen } }

    init(playlist: String, feeds: String, delay: Duration) {
        self.playlist = playlist
        self.feeds = feeds
        self.delay = delay
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url!
        lock.withLock { seen.append(url.path) }
        let body: String
        switch url.lastPathComponent {
        case "feeds.json":
            try await Task.sleep(for: delay)
            body = feeds
        case "languages.json": body = "[]"
        default: body = playlist
        }
        return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }

    /// Filling in languages builds the lineup again from its own channels, which used to know only the first group each.
    func testARepeatedChannelIsStillInEveryGroupOnceItsLanguageIsKnown() async throws {
        func channel(_ id: String, _ group: String, number: Int) -> Channel {
            Channel(id: id, providerID: "p", name: id, number: number, group: group, streamURL: URL(string: "https://tv.example.com/\(id)")!, languages: ["English"])
        }
        let listed = [channel("a", "Local", number: 2), channel("b", "Sport", number: 1), channel("a", "News", number: 2), channel("a", "Local;Weather", number: 2)]
        for lineup in [LiveLineup(listed), LiveLineup(LiveLineup(listed).channels), LiveLineup(LiveLineup(listed.reversed()).channels)] {
            XCTAssertEqual(lineup.channels.map(\.id), ["b", "a"], "listed once, in its place")
            XCTAssertEqual(Set(lineup.groups(in: "English")), ["Local", "News", "Weather", "Sport"])
            XCTAssertEqual(lineup.groupCounts(in: "English"), ["Local": 1, "News": 1, "Weather": 1, "Sport": 1])
            for group in ["Local", "News", "Weather"] {
                let shown = try await lineup.filtered(group: group, favourites: [], favouritesOnly: false, search: "", language: "English").visible
                XCTAssertEqual(shown.map(\.id), ["a"], group)
            }
        }
    }

    /// The transport answers from another address than was asked, as after a redirect.
    private struct Redirecting: HTTPTransport {
        let to: URL
        let text: String
        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            (Data(text.utf8), HTTPURLResponse(url: to, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
    }

    func testAddressesAreReadAgainstWhereThePlaylistWasInTheEnd() async throws {
        let http = HTTPClient(transport: Redirecting(to: URL(string: "https://cdn.example.net/v2/list.m3u")!, text: "#EXTM3U x-tvg-url=\"guide.xml\"\n#EXTINF:-1,One\none.m3u8\n#EXTINF:-1,Two\nhttps://tv.example.com/two.m3u8"))
        let config = IPTVProviderConfig(name: "T", kind: .m3u, url: URL(string: "https://tv.example.com/list")!, username: "reader", password: "made-up")
        let playlist = try await M3UProvider(config: config, http: http).playlist()
        XCTAssertEqual(playlist.epgURL?.absoluteString, "https://cdn.example.net/v2/guide.xml")
        XCTAssertEqual(playlist.channels.map(\.streamURL.absoluteString), ["https://cdn.example.net/v2/one.m3u8", "https://reader:made-up@tv.example.com/two.m3u8"],
                       "only the playlist's own server is told the login")
    }

    func testAPlaylistsHeadersAreSentWithTheStream() throws {
        func channel(_ attributes: String, _ lines: String = "") throws -> Channel {
            try XCTUnwrap(M3UParser.parse("#EXTM3U\n#EXTINF:-1 \(attributes),One\n\(lines)https://tv.example.com/one.m3u8", providerID: "p").channels.first)
        }
        XCTAssertEqual(try channel(#"http-user-agent="Box/1" http-referrer="https://site.example.com/watch?c=1""#).streamHeaders,
                       ["User-Agent": "Box/1", "Referer": "https://site.example.com/watch?c=1"])
        XCTAssertEqual(try channel(#"http-referrer="https://a.example.com/""#, "#EXTVLCOPT:http-referrer=https://b.example.com/\n").referrer, "https://b.example.com/")
        XCTAssertEqual(try channel(#"referer="https://reader:made-up@site.example.com/x#top""#).referrer, "https://site.example.com/x", "never a login")
        for wrong in ["javascript:alert(1)", "site", "file:///etc/passwd", "https://a.example.com/\u{7}", ""] {
            XCTAssertNil(try channel("http-referrer=\"\(wrong)\"").referrer, wrong)
        }
        XCTAssertNil(try channel("http-user-agent=\"\(String(repeating: "a", count: 2000))\"").userAgent)
        XCTAssertEqual(try channel("").streamHeaders, [:])
    }

    func testAChannelThatWantsAReferrerStartsInThePlayerThatCanSendIt() {
        let url = URL(string: "https://tv.example.com/one.m3u8")!
        XCTAssertEqual(LiveStreamURL.playbackCandidates(for: url), [.native(url), .builtIn(url)])
        XCTAssertEqual(LiveStreamURL.playbackCandidates(for: url, needsReferrer: true), [.builtIn(url), .native(url)])
    }

    func testASavedGuideBelongsToTheLoginItCameWith() {
        func provider(_ user: String?, _ password: String?, query: String = "", id: String = "p") -> IPTVProviderConfig {
            IPTVProviderConfig(id: id, name: "T", kind: .xtream, url: URL(string: "https://tv.example.com/get.php\(query)")!, username: user, password: password)
        }
        let a = provider("a", "made-up-1")
        XCTAssertFalse(LiveGuideCache.signInChanged(from: [a], to: [a]))
        XCTAssertTrue(LiveGuideCache.signInChanged(from: [a], to: [provider("b", "made-up-1")]))
        XCTAssertTrue(LiveGuideCache.signInChanged(from: [a], to: [provider("a", "made-up-2")]))
        XCTAssertTrue(LiveGuideCache.signInChanged(from: [provider(nil, nil, query: "?password=1")], to: [provider(nil, nil, query: "?password=2")]))
        XCTAssertFalse(LiveGuideCache.signInChanged(from: [a], to: [a, provider("c", "x", id: "q")]), "another provider is no change of login")
        XCTAssertFalse(LiveGuideCache.signInChanged(from: [a], to: []))
        XCTAssertNotEqual(LiveGuideCache.name(for: [a], signIns: 0), LiveGuideCache.name(for: [a], signIns: 1))
        XCTAssertEqual(LiveGuideCache.name(for: [a], signIns: 1), LiveGuideCache.name(for: [provider("b", "other", query: "?password=2")], signIns: 1), "a login never shapes the name")
    }
}
