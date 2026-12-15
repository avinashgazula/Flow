import XCTest
@testable import FlowKit

/// The cases in fixtures/shared, which the website's tests check too (web/src/lib/shared.fixtures.test.ts).
final class SharedFixtureTests: XCTestCase {
    private func load<T: Decodable>(_ name: String, as: T.Type = T.self) throws -> T {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("fixtures/shared/\(name).json"))
        return try JSONDecoder().decode(T.self, from: data)
    }

    func testDurations() throws {
        struct Case: Decodable { let minutes: Int; let text: String }
        for c in try load("durations", as: [Case].self) {
            XCTAssertEqual(Reel.compactDuration(minutes: c.minutes), c.text)
        }
    }

    func testChannelGroups() throws {
        struct Case: Decodable { let group: String; let groups: [String] }
        for c in try load("channel-groups", as: [Case].self) {
            let channel = Channel(id: "c", providerID: "p", name: "c", group: c.group, streamURL: URL(string: "https://example.com/c")!)
            XCTAssertEqual(channel.groups, c.groups, c.group)
        }
    }

    func testM3U() throws {
        struct Expected: Decodable { let name, group, streamURL: String; let epgID: String?; let languages: [String]? }
        struct Case: Decodable { let name, text: String; let channels: [Expected] }
        for c in try load("m3u", as: [Case].self) {
            let channels = M3UParser.parse(c.text, providerID: "p").channels
            XCTAssertEqual(channels.map(\.name), c.channels.map(\.name), c.name)
            for (got, want) in zip(channels, c.channels) {
                XCTAssertEqual(got.group, want.group, c.name)
                XCTAssertEqual(got.streamURL.absoluteString, want.streamURL, c.name)
                XCTAssertEqual(got.epgID, want.epgID, c.name)
                XCTAssertEqual(got.languages, want.languages, c.name)
            }
        }
    }

    func testXtreamLiveStreams() throws {
        struct Case: Decodable { let name: String; let body: JSONValue; let ids: [String]; let signedOut: Bool }
        for c in try load("xtream-live-streams", as: [Case].self) {
            let data = try JSONEncoder().encode(c.body)
            let live = try JSONDecoder().decode(XtreamClient.LiveStreams.self, from: data)
            XCTAssertEqual(live.rows.compactMap(\.id), c.ids, c.name)
            XCTAssertEqual(live.isSignedOut, c.signedOut, c.name)
        }
    }

    func testNewEpisode() throws {
        struct Case: Decodable { let name: String; let airedDaysAgo: Int; let watched: Bool; let isNew: Bool }
        let now = Date()
        for c in try load("new-episode", as: [Case].self) {
            let episode = Episode(showTMDB: 1, season: 1, number: 2, title: "", airDate: now.addingTimeInterval(-Double(c.airedDaysAgo) * 86400))
            let watched: Set<EpisodeRef> = c.watched ? [episode.ref] : []
            XCTAssertEqual(episode.isNew(watched: watched, now: now), c.isNew, c.name)
        }
    }
}
