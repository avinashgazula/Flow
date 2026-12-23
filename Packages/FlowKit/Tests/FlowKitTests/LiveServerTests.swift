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

    /// A server of one's own, which may be written to: `FLOW_LIVE_SERVER`, `FLOW_LIVE_KIND`, `FLOW_LIVE_USER` and
    /// `FLOW_LIVE_PASSWORD`, holding Dune: Part Two and Breaking Bad's S03E07. Never point it at one somebody watches.
    func testAServerThatMayBeWrittenTo() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let address = environment["FLOW_LIVE_SERVER"], let base = URL(string: address) else { throw XCTSkip("no FLOW_LIVE_SERVER") }
        let kind = MediaServerKind(rawValue: environment["FLOW_LIVE_KIND"] ?? "jellyfin") ?? .jellyfin
        let user = environment["FLOW_LIVE_USER"] ?? "", password = environment["FLOW_LIVE_PASSWORD"] ?? ""
        let who = try await ServerIdentity.identify(base)
        XCTAssertEqual(who.kind, kind)
        do {
            _ = try await JellyfinClient.signIn(kind: kind, baseURL: who.baseURL, username: user, password: "not it", deviceID: "live-check", deviceName: "Check")
            XCTFail("a wrong password is refused")
        } catch { XCTAssertEqual(error as? FlowError, .unauthorized) }
        let config = try await JellyfinClient.signIn(kind: kind, baseURL: who.baseURL, username: user, password: password, deviceID: "live-check", deviceName: "Check")
        let client = JellyfinClient(config: config, deviceID: "live-check")
        let libraries = try await client.libraries()
        XCTAssertEqual(libraries.count, 2)
        let film = PlaybackRequest(item: MediaItem(type: .movie, ids: ExternalIDs(tmdb: 693134, imdb: "tt15239678"), title: "Dune: Part Two"))
        let show = PlaybackRequest(item: MediaItem(type: .show, ids: ExternalIDs(tmdb: 1396, imdb: "tt0903747"), title: "Breaking Bad"),
                                   episode: Episode(showTMDB: 1396, season: 3, number: 7, title: "One Minute"))
        for request in [film, show] {
            let found = try await client.sources(for: request)
            let source = try XCTUnwrap(found.first, "\(request.item.title) is found")
            var file = URLRequest(url: try XCTUnwrap(source.location.playableURL))
            file.setValue("bytes=0-1023", forHTTPHeaderField: "Range")
            let (_, response) = try await URLSession.shared.data(for: file)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 206)
            // The place is kept, and comes back.
            await client.report(PlaybackReport(state: .started, source: source, positionSeconds: 0, durationSeconds: 720, sessionID: "live"))
            await client.report(PlaybackReport(state: .progress, source: source, positionSeconds: 40, durationSeconds: 720, sessionID: "live"))
            await client.report(PlaybackReport(state: .stopped, source: source, positionSeconds: 200, durationSeconds: 720, sessionID: "live"))
            let again = try await client.sources(for: request)
            XCTAssertEqual(try XCTUnwrap(again.first?.serverResumeSeconds, "\(request.item.title) keeps its place"), 200, accuracy: 1)
        }
        let catalogue = try await client.catalogue()
        let item = try XCTUnwrap(catalogue.first)
        try await client.setFavourite(itemID: item.itemID, true)
        let liked = try await client.favourites()
        XCTAssertEqual(liked.map(\.itemID), [item.itemID])
        try await client.setFavourite(itemID: item.itemID, false)
        let none = try await client.favourites()
        XCTAssertTrue(none.isEmpty)
    }
}
