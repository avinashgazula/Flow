import XCTest
@testable import FlowKit

/// Marquee's own code against real servers, which the other tests stand in for. A stand-in accepts whatever it is sent:
/// Jellyfin 12 stopped reading the header Marquee signed in with, and every test still passed.
/// Asks nothing unless `FLOW_LIVE=1`; `scripts/live-check.sh` runs it, before a release. Only reads, on Jellyfin's public demo.
final class LiveServerTests: XCTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FLOW_LIVE"] == "1", "set FLOW_LIVE=1 to ask real servers")
    }

    func testJellyfinAsReleased() async throws { try await walk("https://demo.jellyfin.org/stable") }

    /// What the next release will want.
    func testJellyfinAsItWillBe() async throws { try await walk("https://demo.jellyfin.org/unstable") }

    private func walk(_ address: String) async throws {
        let base = try XCTUnwrap(URL(string: address))
        let who = try await ServerIdentity.identify(base)
        XCTAssertEqual(who.kind, .jellyfin)
        let config = try await JellyfinClient.signIn(kind: .jellyfin, baseURL: base, username: "demo", password: "", deviceID: "live-check", deviceName: "Check")
        _ = try await JellyfinQuickConnect(baseURL: base, deviceID: "live-check", deviceName: "Check").isEnabled()
        let client = JellyfinClient(config: config, deviceID: "live-check")
        let libraries = try await client.libraries()
        XCTAssertFalse(libraries.isEmpty)
        let recent = try await client.recentlyAdded(limit: 5)
        XCTAssertFalse(recent.isEmpty)
        _ = try await client.favourites()
        let catalogue = try await client.catalogue()
        for type in [MediaType.movie, .show] {
            let title = try XCTUnwrap(catalogue.first { (entry: MediaServerItem) in entry.type == type && entry.ids.tmdb != nil }, "a \(type) to open")
            let episode = type == .show ? Episode(showTMDB: title.ids.tmdb ?? 0, season: 1, number: 1, title: "") : nil
            let sources = try await client.sources(for: PlaybackRequest(item: MediaItem(type: type, ids: title.ids, title: title.title), episode: episode))
            let file = try XCTUnwrap(sources.first?.location.playableURL, "\(title.title) has a file")
            var request = URLRequest(url: file)
            request.setValue("bytes=0-1023", forHTTPHeaderField: "Range")
            let (_, response) = try await URLSession.shared.data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 206, "\(title.title) opens")
        }
    }
}
