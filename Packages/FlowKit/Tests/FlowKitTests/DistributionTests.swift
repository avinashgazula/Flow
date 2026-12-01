import XCTest
@testable import FlowKit

/// The App Store build plays only what the viewer serves themselves: no add-ons, torrents or debrid, no release-scene
/// labels, no source search for a film in cinemas, and sample data that looks like a home server.
final class DistributionTests: XCTestCase {
    let appStore = Distribution.appStore

    func testTheAppStoreBuildOffersNoAddonCategory() {
        XCTAssertEqual(appStore.sourceCategories, [.mediaServers, .webDAV, .iptv])
        XCTAssertFalse(appStore.offersAddons)
        XCTAssertEqual(appStore.visibleCategories([.addons, .iptv, .mediaServers, .webDAV]), [.iptv, .mediaServers, .webDAV])
        XCTAssertEqual(Distribution.full.sourceCategories, SourceCategory.allCases)
    }

    func testTheAppStoreBuildDropsAddonAndTorrentSourcesAndTheirProviders() async {
        let addon = source(id: "a", category: .addons, text: "AIOStreams 1080p WEB-DL")
        var torrent = source(id: "t", category: .webDAV, text: "x")
        torrent.location = .torrent(infoHash: "abc", fileIndex: nil)
        let server = source(id: "s", category: .mediaServers, text: "Dune.Part.Two.2024.1080p.BluRay.REMUX-GROUP.mkv")
        XCTAssertEqual(appStore.prepare([addon, torrent, server]).map(\.id), ["s"])
        XCTAssertEqual(Distribution.full.prepare([addon, torrent, server]).map(\.id), ["a", "t", "s"])

        // The aggregator never asks an add-on in the App Store build.
        let found = await SourceAggregator.collect([Fixed(category: .addons, sources: [addon]), Fixed(category: .mediaServers, sources: [server])],
                                                   request: PlaybackRequest(item: MediaItem(type: .movie, ids: ExternalIDs(tmdb: 1), title: "X")),
                                                   timeout: 5, distribution: appStore)
        XCTAssertEqual(found.map(\.id), ["s"])
    }

    func testTheAppStoreBuildShowsNoCinemaCaptureOrReleaseTypeLabels() {
        let names = ["Film.2024.CAM.x264.mkv", "Film.2024.HDTS.mkv", "Film.2024.TC.mkv", "Film.2024.1080p.WEB-DL.mkv",
                     "Film.2024.1080p.WEBRip.mkv", "Film.2024.1080p.BluRay.x264.mkv", "Film.2024.2160p.REMUX.mkv", "Film.2024.HDTV.mkv"]
        for name in names {
            let parsed = source(id: name, category: .webDAV, text: name)
            XCTAssertNotEqual(parsed.traits.quality, .unknown, "the parser still reads \(name)")
            XCTAssertNotNil(Distribution.full.releaseLabel(parsed.traits))
            let shown = appStore.presented(parsed)
            XCTAssertNil(appStore.releaseLabel(shown.traits), name)
            XCTAssertEqual(shown.traits.quality, .unknown, name)
            XCTAssertNil(shown.traits.releaseGroup, name)
        }
        XCTAssertFalse(appStore.sortKeys.contains(.quality))
        XCTAssertFalse(appStore.sortKeys.contains(.cached))
        XCTAssertFalse(appStore.sortKeys.contains(.seeders))
        XCTAssertFalse(appStore.titleDisplays.contains(.addonName))
    }

    func testTheAppStoreBuildIgnoresAddonSettingsWithoutDeletingThem() {
        var saved = SourceSettings()
        saved.addons = [AddonConfig(manifestURL: URL(string: "https://addon.example/manifest.json")!, name: "Some Add-on")]
        saved.sortRules = [SourceSortRule(key: .cached), SourceSortRule(key: .resolution), SourceSortRule(key: .quality)]
        saved.filters.excludeUncached = true
        saved.appearance.showRawText = true
        saved.appearance.titleDisplay = .addonName
        let inForce = appStore.sourceSettings(saved)
        XCTAssertEqual(inForce.categoryOrder, [.mediaServers, .webDAV, .iptv])
        XCTAssertEqual(inForce.sortRules.map(\.key), [.resolution])
        XCTAssertFalse(inForce.filters.excludeUncached)
        XCTAssertFalse(inForce.appearance.showRawText)
        XCTAssertEqual(inForce.appearance.titleDisplay, .provider)
        XCTAssertEqual(inForce.addons.count, 1, "kept, so a synced setup doesn't lose them on the viewer's other devices")
        XCTAssertEqual(Distribution.full.sourceSettings(saved), saved)
    }

    func testAFilmInCinemasShowsItsInfoInsteadOfASourceSearch() {
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertFalse(appStore.searchesSources(for: .inCinemas(since: day, digitalOn: nil)))
        XCTAssertFalse(appStore.searchesSources(for: .upcoming(on: day)))
        XCTAssertTrue(appStore.searchesSources(for: .available))
        XCTAssertTrue(appStore.searchesSources(for: .unknown), "no release data must not block a home video")
        XCTAssertTrue(Distribution.full.searchesSources(for: .inCinemas(since: day, digitalOn: nil)))
    }

    func testAppStoreSampleDataLooksLikeAHomeServer() async throws {
        let dune = PlaybackRequest(item: MediaItem(type: .movie, ids: ExternalIDs(tmdb: 693134), title: "Dune: Part Two", releaseDate: FlowDate.parse("2024-02-27")))
        let episode = Episode(showTMDB: 1396, season: 1, number: 4, title: "Cancer Man")
        let show = PlaybackRequest(item: MediaItem(type: .show, ids: ExternalIDs(tmdb: 1396), title: "Breaking Bad"), episode: episode)
        let provider = DemoSourceProvider(distribution: .appStore)
        XCTAssertEqual(provider.category, .mediaServers)
        for request in [dune, show] {
            let sources = try await provider.sources(for: request)
            XCTAssertFalse(sources.isEmpty)
            let banned = ["aiostreams", "torrentio", "debrid", "real-debrid", "torbox", "web-dl", "webrip", "bluray", "remux", "x264", "x265",
                          "ddp5", "cached", "🧿", "🎫", "📦", "⚡", "flow.sample"]
            for s in sources {
                XCTAssertTrue([SourceCategory.mediaServers, .webDAV].contains(s.category), s.id)
                XCTAssertTrue(s.isPlayable)
                XCTAssertEqual(s.location.headers, [:])
                XCTAssertNil(appStore.releaseLabel(s.traits))
                let words = [s.providerName, s.title, s.detail ?? "", s.filename ?? ""].joined(separator: " ").lowercased()
                for word in banned { XCTAssertFalse(words.contains(word), "\(s.id) says \(word): \(words)") }
                // A plain file name: words and spaces, not dots between every word.
                let file = try XCTUnwrap(s.filename)
                XCTAssertLessThanOrEqual(file.filter { $0 == "." }.count, 1, file)
            }
            XCTAssertEqual(sources.first?.filename, request.episode == nil ? "Dune Part Two (2024).mkv" : "Breaking Bad - S01E04.mkv")
            XCTAssertEqual(sources.first?.traits.resolution, .hd1080)
            XCTAssertTrue(sources.contains { $0.traits.hdr.contains("DV") }, "the sample still shows Dolby Vision")
            XCTAssertTrue(sources.contains { $0.category == .webDAV && $0.providerName == DemoSourceProvider.shareName })
            XCTAssertEqual(appStore.prepare(sources).count, sources.count, "nothing in the sample is left out of the App Store build")
        }
        // The bundled clips keep their ids, which the player checks look up.
        let ids = Set(try await provider.sources(for: dune).map(\.id))
        let fullIDs = Set(try await DemoSourceProvider().sources(for: dune).map(\.id))
        XCTAssertEqual(ids, fullIDs)
        // The full build's sample is unchanged.
        XCTAssertEqual(DemoSourceProvider().providerName, "AIOStreams")
    }

    private func source(id: String, category: SourceCategory, text: String) -> StreamSource {
        StreamSource(id: id, category: category, providerID: category.rawValue, providerName: category.displayName, title: text, filename: text,
                     location: .url(URL(string: "https://media.example/\(id.count)")!, headers: [:]), traits: StreamParser.parse(text))
    }

    private struct Fixed: SourceProvider {
        let category: SourceCategory
        let sources: [StreamSource]
        var providerID: String { category.rawValue }
        var providerName: String { category.displayName }
        func sources(for request: PlaybackRequest) async throws -> [StreamSource] { sources }
    }
}

final class StreamAuthTests: XCTestCase {
    let base = URL(string: "https://media.example/Videos/1/stream.mkv?static=true")!

    func testEachServerGetsItsTokenInTheAddressUnderItsOwnName() {
        let jellyfin = query(StreamAuth.authorize(base, kind: .jellyfin, token: "T"))
        XCTAssertEqual(jellyfin["ApiKey"], "T")
        XCTAssertEqual(jellyfin["api_key"], "T", "for servers with legacy authorization still on")
        XCTAssertEqual(jellyfin["static"], "true")
        let emby = query(StreamAuth.authorize(base, kind: .emby, token: "T"))
        XCTAssertEqual(emby["api_key"], "T")
        XCTAssertNil(emby["ApiKey"])
        let plex = query(StreamAuth.authorize(base, kind: .plex, token: "T"))
        XCTAssertEqual(plex["X-Plex-Token"], "T")
        XCTAssertEqual(StreamAuth.authorize(base, kind: .plex, token: ""), base)
    }

    func testAuthorizingTwiceReplacesTheOldToken() {
        let once = StreamAuth.authorize(base, kind: .jellyfin, token: "OLD")
        let twice = StreamAuth.authorize(once, kind: .jellyfin, token: "NEW")
        let items = URLComponents(url: twice, resolvingAgainstBaseURL: false)!.queryItems!
        XCTAssertEqual(items.filter { $0.name == "ApiKey" }.map(\.value), ["NEW"])
        XCTAssertEqual(items.filter { $0.name == "api_key" }.map(\.value), ["NEW"])
    }

    func testTokensAndPasswordsAreRedactedFromLogs() {
        let url = URL(string: "https://user:secret@media.example/Videos/1/stream.mkv?static=true&ApiKey=abc123&api_key=abc123&X-Plex-Token=p1")!
        let shown = StreamAuth.redacted(url)
        for secret in ["abc123", "p1", "secret"] { XCTAssertFalse(shown.contains(secret), shown) }
        XCTAssertTrue(shown.contains("static=true"))
        XCTAssertTrue(shown.contains("media.example/Videos/1/stream.mkv"))

        let line = "[ffmpeg] https: HTTP error 401 for https://u:pw@nas.local/a.mkv?X-Plex-Token=zzz&b=1 and http://h/x?ApiKey=k9"
        let clean = StreamAuth.redacting(line)
        for secret in ["zzz", "k9", ":pw@"] { XCTAssertFalse(clean.contains(secret), clean) }
        XCTAssertTrue(clean.contains("b=1"))
        XCTAssertTrue(clean.contains("HTTP error 401"))
    }

    func testOnlyTheUserAgentGoesToAVFoundationAndAddressSignInNeedsNoHeader() {
        let plain = StreamAuth.plan(headers: [:], url: base)
        XCTAssertTrue(plain.avFoundationCanSend)
        XCTAssertNil(plain.userAgent)

        let iptv = StreamAuth.plan(headers: ["User-Agent": "VLC/3.0"], url: base)
        XCTAssertEqual(iptv.userAgent, "VLC/3.0")
        XCTAssertTrue(iptv.avFoundationCanSend)

        let share = URL(string: "https://me:pw@nas.example/Movies/Film.mkv")!
        let webDAV = StreamAuth.plan(headers: ["Authorization": "Basic bWU6cHc="], url: share)
        XCTAssertTrue(webDAV.avFoundationCanSend, "the address already signs in")

        let proxied = StreamAuth.plan(headers: ["Referer": "https://site.example", "user-agent": "X"], url: base)
        XCTAssertFalse(proxied.avFoundationCanSend)
        XCTAssertEqual(proxied.others, ["Referer": "https://site.example"])
        XCTAssertEqual(proxied.userAgent, "X")
        XCTAssertFalse(StreamAuth.plan(headers: ["Authorization": "Bearer t"], url: share).avFoundationCanSend)
    }

    private func query(_ url: URL) -> [String: String] {
        (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).reduce(into: [:]) { $0[$1.name] = $1.value }
    }
}
