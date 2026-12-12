import XCTest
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
}
