import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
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

    /// `FLOW_LIVE_DAV`: a share with the same film and episode under /Movies and /Shows.
    func testAWebDAVShare() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let address = environment["FLOW_LIVE_DAV"], let base = URL(string: address) else { throw XCTSkip("no FLOW_LIVE_DAV") }
        var config = WebDAVConfig(name: "Share", baseURL: base, username: environment["FLOW_LIVE_USER"], password: "not it", moviesPath: "/Movies", showsPath: "/Shows")
        do {
            _ = try await WebDAVClient(config: config).testConnection()
            XCTFail("a wrong password is refused")
        } catch { XCTAssertEqual(error as? FlowError, .unauthorized) }
        config.password = environment["FLOW_LIVE_PASSWORD"]
        let client = WebDAVClient(config: config)
        let entries = try await client.testConnection()
        XCTAssertGreaterThan(entries, 0)
        let film = PlaybackRequest(item: MediaItem(type: .movie, ids: ExternalIDs(tmdb: 693134), title: "Dune: Part Two", releaseDate: FlowDate.parse("2024-02-27")))
        let show = PlaybackRequest(item: MediaItem(type: .show, ids: ExternalIDs(tmdb: 1396), title: "Breaking Bad"),
                                   episode: Episode(showTMDB: 1396, season: 3, number: 7, title: "One Minute"))
        for request in [film, show] {
            let found = try await client.sources(for: request)
            XCTAssertEqual(found.count, 1, request.item.title)
            let source = try XCTUnwrap(found.first)
            var file = URLRequest(url: try XCTUnwrap(source.location.playableURL))
            for (name, value) in source.location.headers { file.setValue(value, forHTTPHeaderField: name) }
            file.setValue("bytes=0-1023", forHTTPHeaderField: "Range")
            let (_, response) = try await URLSession.shared.data(for: file)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 206, "\(request.item.title) opens")
        }
    }

    /// `FLOW_LIVE_SEERR` and `FLOW_LIVE_SEERR_KEY`: a Seerr with no Radarr or Sonarr behind it, so a request goes nowhere.
    func testSeerr() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let address = environment["FLOW_LIVE_SEERR"], let base = URL(string: address) else { throw XCTSkip("no FLOW_LIVE_SEERR") }
        do {
            try await SeerrClient(config: SeerrConfig(baseURL: base, apiKey: "not it")).verifyKey()
            XCTFail("a wrong key is refused")
        } catch { XCTAssertEqual(error.localizedDescription, "Seerr rejected that API key.") }
        let client = SeerrClient(config: SeerrConfig(baseURL: base, apiKey: environment["FLOW_LIVE_SEERR_KEY"] ?? ""))
        let status = try await client.status()
        XCTAssertFalse(status.version.isEmpty)
        try await client.verifyKey()
        for (type, id) in [(MediaType.movie, 603), (.show, 1399)] {
            let before = try await client.mediaStatus(type: type, tmdbID: id)
            XCTAssertEqual(before, .notRequested, "\(type)")
            try await client.request(type: type, tmdbID: id)
            let after = try await client.mediaStatus(type: type, tmdbID: id)
            XCTAssertNotEqual(after, .notRequested, "\(type) is asked for")
        }
    }

    /// Add-ons and playlists anyone may read.
    func testAnAddonAndAPlaylist() async throws {
        let manifest = try XCTUnwrap(URL(string: "https://caching.stremio.net/publicdomainmovies.now.sh/manifest.json"))
        let addon = AddonClient(config: AddonConfig(manifestURL: manifest, name: "Public Domain"))
        let film = PlaybackRequest(item: MediaItem(type: .movie, ids: ExternalIDs(imdb: "tt0063350"), title: "Night of the Living Dead"))
        let found = try await addon.sources(for: film)
        XCTAssertFalse(found.isEmpty, "the add-on has the film")
        let playlist = try XCTUnwrap(URL(string: "https://iptv-org.github.io/iptv/languages/tel.m3u"))
        let channels = try await M3UProvider(config: IPTVProviderConfig(name: "Telugu", kind: .m3u, url: playlist)).channels()
        XCTAssertGreaterThan(channels.count, 10)
    }

    /// `FLOW_LIVE_PLEX_TOKEN`: an account with a Plex server that may be written to, holding the same film and episode.
    func testPlex() async throws {
        guard let token = ProcessInfo.processInfo.environment["FLOW_LIVE_PLEX_TOKEN"], !token.isEmpty else { throw XCTSkip("no FLOW_LIVE_PLEX_TOKEN") }
        let id = "marquee-live-check"
        let servers = try await PlexClient.discoverServers(userToken: token, clientIdentifier: id)
        let server = try XCTUnwrap(servers.first { $0.name == "Marquee Test" }, "found among \(servers.map(\.name))")
        let config = try await PlexClient.config(for: server, clientIdentifier: id)
        let client = PlexClient(config: config, clientIdentifier: id)
        let libraries = try await client.libraries()
        XCTAssertEqual(libraries.count, 2)
        for library in libraries {
            let items = try await client.items(inLibrary: library.id, limit: 5)
            XCTAssertEqual(items.count, 1, library.name)
            let poster = try XCTUnwrap(items.first?.posterURL)
            let (picture, answer) = try await URLSession.shared.data(from: poster)
            XCTAssertEqual((answer as? HTTPURLResponse)?.statusCode, 200, "\(library.name)'s poster loads")
            XCTAssertGreaterThan(picture.count, 500)
        }
        let recent = try await client.recentlyAdded(limit: 5)
        XCTAssertFalse(recent.isEmpty)
        let found = try await client.search("Dune")
        XCTAssertFalse(found.isEmpty, "search finds the film")
        let film = PlaybackRequest(item: MediaItem(type: .movie, ids: ExternalIDs(tmdb: 693134, imdb: "tt15239678"), title: "Dune: Part Two"))
        let show = PlaybackRequest(item: MediaItem(type: .show, ids: ExternalIDs(tmdb: 1396, imdb: "tt0903747"), title: "Breaking Bad"),
                                   episode: Episode(showTMDB: 1396, season: 3, number: 7, title: "One Minute"))
        for request in [film, show] {
            let sources = try await client.sources(for: request)
            let source = try XCTUnwrap(sources.first, "\(request.item.title) is found")
            let (data, response) = try await URLSession.shared.data(from: try XCTUnwrap(source.location.playableURL))
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200, "\(request.item.title) opens")
            XCTAssertTrue(String(decoding: data.prefix(7), as: UTF8.self) == "#EXTM3U", "as a stream")
            await client.report(PlaybackReport(state: .started, source: source, positionSeconds: 0, durationSeconds: 720, sessionID: "live"))
            await client.report(PlaybackReport(state: .progress, source: source, positionSeconds: 150, durationSeconds: 720, sessionID: "live"))
            await client.report(PlaybackReport(state: .stopped, source: source, positionSeconds: 200, durationSeconds: 720, sessionID: "live"))
            let again = try await client.sources(for: request)
            XCTAssertEqual(try XCTUnwrap(again.first?.serverResumeSeconds, "\(request.item.title) keeps its place"), 200, accuracy: 2)
        }
    }

    /// `FLOW_LIVE_XTREAM`: an Xtream panel with live channels and the same film.
    func testXtream() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let address = environment["FLOW_LIVE_XTREAM"], let base = URL(string: address) else { throw XCTSkip("no FLOW_LIVE_XTREAM") }
        func panel(_ password: String?) -> IPTVProviderConfig {
            IPTVProviderConfig(name: "Panel", kind: .xtream, url: base, username: environment["FLOW_LIVE_USER"], password: password)
        }
        do {
            _ = try await XtreamClient(config: panel("not it")).accountInfo()
            XCTFail("a wrong password is refused")
        } catch { XCTAssertEqual(error as? FlowError, .unauthorized) }
        let client = XtreamClient(config: panel(environment["FLOW_LIVE_PASSWORD"]))
        let account = try await client.accountInfo()
        XCTAssertEqual(account.status, "Active")
        let channels = try await client.channels()
        XCTAssertGreaterThan(channels.count, 5)
        XCTAssertTrue(channels.contains { !$0.group.isEmpty }, "channels carry their category's name")
        var opened = false
        for channel in channels.prefix(8) where !opened {
            var request = URLRequest(url: channel.streamURL)
            request.timeoutInterval = 15
            guard let (data, response) = try? await URLSession.shared.data(for: request) else { continue }
            opened = (response as? HTTPURLResponse)?.statusCode == 200 && !data.isEmpty
        }
        XCTAssertTrue(opened, "one of the channels plays")
        _ = try await client.epg(window: Date()...Date().addingTimeInterval(7_200))
        let films = try await client.vodMovies()
        let film = try XCTUnwrap(films.first { $0.name.contains("Dune") }, "the film is listed")
        var file = URLRequest(url: try XCTUnwrap(client.movieURL(film)))
        file.setValue("bytes=0-1023", forHTTPHeaderField: "Range")
        let (_, answer) = try await URLSession.shared.data(for: file)
        XCTAssertTrue([200, 206].contains((answer as? HTTPURLResponse)?.statusCode ?? 0), "the film opens")
        _ = try await client.vodSeries()
    }
}
