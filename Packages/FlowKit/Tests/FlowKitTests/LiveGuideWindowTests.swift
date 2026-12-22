import XCTest
@testable import FlowKit

final class LiveGuideWindowTests: XCTestCase {
    func testRapidTurnsFilteringAndDelayedLogos() async throws {
        let start = Date(timeIntervalSince1970: 1800)
        let roster = (0..<11_520).map { i in
            Channel(id: String(i), providerID: "demo", name: "Station \(i)", group: "Test",
                    streamURL: URL(string: "https://example.invalid")!, epgID: String(i))
        }
        let guide = EPG(programmes: Dictionary(uniqueKeysWithValues: roster.map { channel in
            (channel.id, [Programme(channelID: channel.id, title: channel.name, start: start, end: start.addingTimeInterval(3600))])
        }))
        var window = LiveGuideWindow()
        var prior: Channel?
        for index in [0, 1, 2, 1, 0, 239, 238, 239] {
            let page = LiveGuidePage(count: roster.count, index: index, paged: true)
            let rows = roster[page.range].prefix(12)
            window = try await window.preparing(.init(rows: rows, revision: 1, start: start, hours: 6), guide: guide)
            for var channel in rows {
                channel.logoURL = URL(string: "https://example.invalid/image")
                XCTAssertEqual(window.row(for: channel, start: start)?.programmes.first?.title, channel.name)
            }
            if let prior { XCTAssertNil(window.row(for: prior, start: start)) }
            prior = rows.first
        }
        var filtered = Array(roster.suffix(2))
        filtered[0].epgID = "0"
        let request = LiveGuideWindow.Request(rows: filtered[...], revision: 1, start: start, hours: 6)
        window = try await window.preparing(request, guide: guide)
        XCTAssertEqual(window.row(for: filtered[0], start: start)?.programmes.first?.title, roster[0].name)
        XCTAssertNil(window.row(for: filtered[1], start: start.addingTimeInterval(1800)))
    }

    func testRefreshAndAdjacentProgrammeBoundaries() async throws {
        let start = Date(timeIntervalSince1970: 3600)
        let channel = Channel(id: "1", providerID: "demo", name: "News", group: "Test",
                              streamURL: URL(string: "https://example.invalid")!, epgID: "news")
        let guide = EPG(programmes: ["news": [
            Programme(channelID: "news", title: "A", start: start.addingTimeInterval(-100), end: start.addingTimeInterval(90)),
            Programme(channelID: "news", title: "B", start: start.addingTimeInterval(90), end: start.addingTimeInterval(300))
        ]])
        func request(_ revision: Int) -> LiveGuideWindow.Request {
            .init(rows: [channel][...], revision: revision, start: start, hours: 6)
        }
        let empty = try await LiveGuideWindow().preparing(request(0), guide: EPG())
        let window = try await empty.preparing(request(1), guide: guide)
        XCTAssertEqual(window.row(for: channel, start: start)?.boundaries,
                       [start, start.addingTimeInterval(90), start.addingTimeInterval(300)])
    }
}
