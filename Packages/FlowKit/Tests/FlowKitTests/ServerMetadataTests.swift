import XCTest
@testable import FlowKit

/// Marquee without a TMDB key: what a server's own metadata becomes (title pages, episodes, Continue Watching, Next Up), which
/// shelves can fill, and the demo server that runs it all on sample data.
final class ServerMetadataTests: XCTestCase {
    private let base = URL(string: "https://jf.example.com")!

    private func jellyfin(_ stub: StubTransport) -> JellyfinClient {
        JellyfinClient(config: MediaServerConfig(id: "srv", kind: .jellyfin, name: "Den", baseURL: base, userID: "u1", accessToken: "T"),
                       deviceID: "d", http: HTTPClient(transport: stub))
    }

    private func plex(_ stub: StubTransport) -> PlexClient {
        PlexClient(config: MediaServerConfig(id: "px", kind: .plex, name: "Plex", baseURL: URL(string: "http://10.0.0.4:32400")!, accessToken: "PT"),
                   clientIdentifier: "c", http: HTTPClient(transport: stub))
    }

    // MARK: Which metadata, which shelves

    func testWithoutAKeyServersCarryTheMetadataAndCatalogueShelvesStepAside() {
        let serverOnly = MetadataSource(hasTMDB: false, hasServers: true)
        XCTAssertTrue(serverOnly.usesServerMetadata)
        XCTAssertFalse(serverOnly.hasDiscovery)
        for kept in [BuiltInShelf.continueWatching, .nextUp, .watchlist, .favourites, .recentlyWatched, .mediaServerRecent] {
            XCTAssertTrue(serverOnly.canShow(.builtIn(kept)), "\(kept)")
        }
        for dropped in [BuiltInShelf.trendingMovies, .popularShows, .upcomingEpisodes, .becauseYouWatched, .genres, .streamingServices] {
            XCTAssertFalse(serverOnly.canShow(.builtIn(dropped)), "\(dropped)")
        }
        XCTAssertTrue(serverOnly.canShow(.mediaServerLibrary(serverID: "s", libraryID: "l")))
        XCTAssertFalse(serverOnly.canShow(.discover(DiscoverQuery(type: .movie))))

        let keyed = MetadataSource(hasTMDB: true, hasServers: true)
        XCTAssertFalse(keyed.usesServerMetadata, "with a key TMDB stays the catalogue")
        XCTAssertTrue(keyed.canShow(.builtIn(.trendingMovies)))
    }

    func testHomeWithoutAKeyLeadsWithTheServersRows() {
        let serverOnly = MetadataSource(hasTMDB: false, hasServers: true)
        let rows = serverOnly.homeShelves(ShelfConfig.defaults).map(\.source)
        XCTAssertEqual(rows, [.builtIn(.continueWatching), .builtIn(.watchlist), .builtIn(.mediaServerRecent)],
                       "catalogue rows go, switched-off rows stay off, and Recently Added comes on after the watchlist")
        XCTAssertTrue(serverOnly.homeShelves(ShelfConfig.defaults).allSatisfy(\.enabled))
        XCTAssertEqual(serverOnly.homeShelves([.builtIn(.trendingMovies)]).map(\.source), [.builtIn(.mediaServerRecent)])
        XCTAssertTrue(MetadataSource(hasTMDB: false, hasServers: false).homeShelves(ShelfConfig.defaults).allSatisfy { $0.source != .builtIn(.mediaServerRecent) })
        XCTAssertEqual(MetadataSource(hasTMDB: true, hasServers: true).homeShelves(ShelfConfig.defaults), ShelfConfig.defaults)
    }

    func testStableIDsRepeatAndStayPositive() {
        XCTAssertEqual(StableID.number("person:abc"), StableID.number("person:abc"))
        XCTAssertNotEqual(StableID.number("person:abc"), StableID.number("person:abd"))
        XCTAssertGreaterThan(StableID.number(""), 0)
    }

    // MARK: Jellyfin

    func testJellyfinTitlePageComesFromTheServer() async throws {
        let stub = StubTransport()
            .on("GET", "/Users/u1/Items", query: ["AnyProviderIdEquals=tmdb.1396"], json: #"{"Items":[{"Id":"bb","Name":"Breaking Bad","Type":"Series","ProductionYear":2008,"ProviderIds":{"Tmdb":"1396"}}]}"#)
            .on("GET", "/Users/u1/Items/bb", json: """
            {"Id":"bb","Name":"Breaking Bad","Type":"Series","Overview":"A teacher turns cook.","Taglines":["Remember my name"],
             "Genres":["Drama","Crime"],"OfficialRating":"TV-MA","CommunityRating":8.9,"PremiereDate":"2008-01-20T00:00:00.0000000Z",
             "ProviderIds":{"Tmdb":"1396","Imdb":"tt0903747"},"ImageTags":{"Primary":"pt","Logo":"lt"},"BackdropImageTags":["bt"],
             "Studios":[{"Name":"AMC"}],"Status":"Ended",
             "People":[{"Name":"Vince Gilligan","Id":"p1","Type":"Director"},{"Name":"Bryan Cranston","Id":"p2","Role":"Walter White","Type":"Actor","PrimaryImageTag":"pi"},
                       {"Name":"Aaron Paul","Id":"p3","Role":"Jesse Pinkman","Type":"Actor"},{"Name":"Someone","Id":"p4","Type":"Producer"}]}
            """)
            .on("GET", "/Shows/bb/Seasons", json: #"{"Items":[{"Id":"s0","Name":"Specials","IndexNumber":0,"ChildCount":3},{"Id":"s1","Name":"Season 1","IndexNumber":1,"ChildCount":7,"ImageTags":{"Primary":"sp"}}]}"#)
        let show = MediaItem(type: .show, ids: ExternalIDs(tmdb: 1396), title: "Breaking Bad")
        let detailFound = try await jellyfin(stub).detail(for: show)
        let detail = try XCTUnwrap(detailFound)
        XCTAssertEqual(detail.item.overview, "A teacher turns cook.")
        XCTAssertEqual(detail.tagline, "Remember my name")
        XCTAssertEqual(detail.item.genres.map(\.name), ["Drama", "Crime"])
        XCTAssertEqual(detail.item.certification, "TV-MA")
        XCTAssertEqual(detail.item.ids.imdb, "tt0903747")
        XCTAssertEqual(detail.item.year, 2008)
        XCTAssertEqual(detail.cast.map(\.name), ["Bryan Cranston", "Aaron Paul"])
        XCTAssertEqual(detail.cast.first?.role, "Walter White")
        XCTAssertTrue(detail.cast.first?.profilePath?.hasPrefix("https://jf.example.com/Items/p2/Images/Primary") == true)
        XCTAssertNil(detail.cast.last?.profilePath, "no picture: initials")
        XCTAssertEqual(detail.crew.map(\.name), ["Vince Gilligan"], "producers aren't in the cast row")
        XCTAssertEqual(detail.castRow.first?.name, "Vince Gilligan")
        XCTAssertEqual(detail.seasons.map(\.number), [0, 1])
        XCTAssertEqual(detail.seasons.last?.episodeCount, 7)
        XCTAssertEqual(detail.numberOfSeasons, 1, "specials don't count")
        XCTAssertEqual(detail.networks, ["AMC"])
        XCTAssertTrue(detail.item.posterPath?.contains("/Items/bb/Images/Primary") == true)
        XCTAssertTrue(detail.item.backdropPath?.contains("/Items/bb/Images/Backdrop") == true)
        XCTAssertTrue(detail.item.logoPath?.contains("/Items/bb/Images/Logo") == true)
        XCTAssertEqual(detail.item.key, MediaKey(type: .show, tmdbID: 1396), "still matches TMDB by its provider id")
    }

    func testJellyfinEpisodesOfOneSeason() async throws {
        let stub = StubTransport()
            .on("GET", "/Users/u1/Items", json: #"{"Items":[{"Id":"bb","Name":"Breaking Bad","Type":"Series","ProviderIds":{"Tmdb":"1396"}}]}"#)
            .on("GET", "/Shows/bb/Episodes", query: ["Season=2"], json: """
            {"Items":[{"Id":"e1","Name":"Seven Thirty-Seven","Type":"Episode","IndexNumber":1,"ParentIndexNumber":2,"Overview":"o","RunTimeTicks":28200000000,
                       "PremiereDate":"2009-03-08T00:00:00.0000000Z","ImageTags":{"Primary":"x"}},
                      {"Id":"e2","Name":"Grilled","Type":"Episode","IndexNumber":2,"ParentIndexNumber":2}]}
            """)
        let episodes = try await jellyfin(stub).episodes(for: MediaItem(type: .show, ids: ExternalIDs(tmdb: 1396), title: "Breaking Bad"), season: 2)
        XCTAssertEqual(episodes.map(\.title), ["Seven Thirty-Seven", "Grilled"])
        XCTAssertEqual(episodes.first?.runtimeMinutes, 47)
        XCTAssertEqual(episodes.first?.showTMDB, 1396)
        XCTAssertEqual(episodes.first?.code, "S02E01")
        XCTAssertNotNil(episodes.first?.stillPath)
    }

    func testJellyfinResumeAndNextUpCarryTheirShows() async throws {
        let stub = StubTransport()
            .on("GET", "/Users/u1/Items/Resume", json: """
            {"Items":[{"Id":"ep","Name":"Fly","Type":"Episode","SeriesId":"bb","IndexNumber":10,"ParentIndexNumber":3,"RunTimeTicks":30000000000,
                       "UserData":{"PlaybackPositionTicks":12000000000,"LastPlayedDate":"2026-11-30T20:00:00.0000000Z"}},
                      {"Id":"m1","Name":"Dune: Part Two","Type":"Movie","ProviderIds":{"Tmdb":"693134"},"RunTimeTicks":100000000000,
                       "UserData":{"PlaybackPositionTicks":25000000000}}]}
            """)
            .on("GET", "/Users/u1/Items", query: ["Ids=bb"], json: #"{"Items":[{"Id":"bb","Name":"Breaking Bad","Type":"Series","ProviderIds":{"Tmdb":"1396"}}]}"#)
            .on("GET", "/Shows/NextUp", json: #"{"Items":[{"Id":"n","Name":"Abiquiu","Type":"Episode","SeriesId":"bb","IndexNumber":11,"ParentIndexNumber":3}]}"#)
        let client = jellyfin(stub)
        let resume = try await client.inProgress(limit: 10)
        XCTAssertEqual(resume.count, 2)
        XCTAssertEqual(resume[0].key, MediaKey(type: .show, tmdbID: 1396))
        XCTAssertEqual(resume[0].episode, EpisodeRef(season: 3, episode: 10))
        XCTAssertEqual(resume[0].percent, 40, accuracy: 0.01)
        XCTAssertNotNil(resume[0].lastPlayed)
        XCTAssertEqual(resume[1].key, MediaKey(type: .movie, tmdbID: 693134))
        XCTAssertEqual(resume[1].percent, 25, accuracy: 0.01)
        let next = try await client.nextUp(limit: 10)
        XCTAssertEqual(next.first?.episode, EpisodeRef(season: 3, episode: 11))
        XCTAssertTrue(next.first?.isNextUp == true)
    }

    // MARK: Plex

    func testPlexTitlePageAndOnDeck() async throws {
        let stub = StubTransport()
            .on("GET", "/library/all", json: #"{"MediaContainer":{"Metadata":[{"ratingKey":"55","title":"Dune: Part Two","type":"movie","year":2024,"Guid":[{"id":"tmdb://693134"}]}]}}"#)
            .on("GET", "/library/metadata/55", json: """
            {"MediaContainer":{"Metadata":[{"ratingKey":"55","type":"movie","title":"Dune: Part Two","summary":"Paul unites with the Fremen.","tagline":"Long live the fighters.",
              "year":2024,"contentRating":"PG-13","audienceRating":8.5,"duration":9960000,"originallyAvailableAt":"2024-03-01","studio":"Legendary",
              "thumb":"/library/metadata/55/thumb/1","art":"/library/metadata/55/art/1",
              "Genre":[{"tag":"Science Fiction"}],"Director":[{"tag":"Denis Villeneuve","id":9}],"Role":[{"tag":"Zendaya","role":"Chani","thumb":"https://metadata-static.plex.tv/z.jpg","id":12}],
              "Guid":[{"id":"tmdb://693134"},{"id":"imdb://tt15239678"}]}]}}
            """)
            .on("GET", "/library/onDeck", json: """
            {"MediaContainer":{"Metadata":[{"ratingKey":"e1","type":"episode","title":"Fly","index":10,"parentIndex":3,"grandparentRatingKey":"bb","viewOffset":600000,"duration":1800000,"lastViewedAt":1764500000},
                                           {"ratingKey":"e2","type":"episode","title":"Pilot","index":1,"parentIndex":1,"grandparentRatingKey":"bb"}]}}
            """)
            .on("GET", "/library/metadata/bb", json: #"{"MediaContainer":{"Metadata":[{"ratingKey":"bb","type":"show","title":"Breaking Bad","Guid":[{"id":"tmdb://1396"}]}]}}"#)
        let client = plex(stub)
        let detailFound = try await client.detail(for: MediaItem(type: .movie, ids: ExternalIDs(tmdb: 693134), title: "Dune: Part Two"))
        let detail = try XCTUnwrap(detailFound)
        XCTAssertEqual(detail.item.overview, "Paul unites with the Fremen.")
        XCTAssertEqual(detail.item.runtimeMinutes, 166)
        XCTAssertEqual(detail.item.genres.map(\.name), ["Science Fiction"])
        XCTAssertEqual(detail.item.ids.imdb, "tt15239678")
        XCTAssertEqual(detail.cast.first?.role, "Chani")
        XCTAssertEqual(detail.crew.first?.name, "Denis Villeneuve")
        XCTAssertTrue(detail.item.posterPath?.contains("X-Plex-Token=PT") == true, "Plex artwork carries the token")
        XCTAssertEqual(detail.productionCompanies, ["Legendary"])

        let resume = try await client.inProgress(limit: 5)
        XCTAssertEqual(resume.map(\.episode), [EpisodeRef(season: 3, episode: 10)])
        XCTAssertEqual(resume.first?.percent ?? 0, 33.33, accuracy: 0.1)
        let next = try await client.nextUp(limit: 5)
        XCTAssertEqual(next.map(\.episode), [EpisodeRef(season: 1, episode: 1)])
        XCTAssertEqual(next.first?.key, MediaKey(type: .show, tmdbID: 1396))
    }

    // MARK: Up Next

    func testServerProgressJoinsWhatTheTrackerHas() {
        let show = MediaServerItem(serverID: "s", itemID: "bb", type: .show, title: "Breaking Bad", ids: ExternalIDs(tmdb: 1396))
        let film = MediaServerItem(serverID: "s", itemID: "d", type: .movie, title: "Dune", ids: ExternalIDs(tmdb: 693134))
        let noKey = MediaServerItem(serverID: "s", itemID: "h", type: .movie, title: "Home Video")
        let tracked = PlaybackProgress(key: MediaKey(type: .movie, tmdbID: 693134), percent: 50)
        let (progress, nextUp) = ServerContinueWatching.merge([
            ServerProgress(title: film, positionSeconds: 10, durationSeconds: 100),
            ServerProgress(title: show, episode: EpisodeRef(season: 3, episode: 11), isNextUp: true),
            ServerProgress(title: noKey, positionSeconds: 5, durationSeconds: 10),
        ], into: [tracked], nextUp: [])
        XCTAssertEqual(progress.count, 1, "the tracker's own resume point isn't doubled, and a title with no TMDB id has no key")
        XCTAssertEqual(progress.first?.percent, 50)
        XCTAssertEqual(nextUp.map(\.1), [EpisodeRef(season: 3, episode: 11)])
        let entries = ContinueWatchingBuilder.build(progress: progress, nextUp: nextUp)
        XCTAssertEqual(entries.count, 2)
    }

    // MARK: Sample data's server

    func testDemoServerAnswersTheRealClient() async throws {
        let client = JellyfinClient(config: DemoServer.config, deviceID: "d", http: HTTPClient(transport: DemoTransport(fallback: StubTransport())))
        let libraries = try await client.libraries()
        XCTAssertEqual(libraries.map(\.type), [.movie, .show])
        let recent = try await client.recentlyAdded(limit: 5)
        XCTAssertEqual(recent.count, 5)
        XCTAssertTrue(recent.allSatisfy { $0.ids.tmdb != nil && $0.backdropURL != nil })
        let dune = MediaItem(type: .movie, ids: ExternalIDs(tmdb: 693134), title: "Dune: Part Two")
        let detailFound = try await client.detail(for: dune)
        let detail = try XCTUnwrap(detailFound)
        XCTAssertFalse(detail.cast.isEmpty)
        XCTAssertFalse(detail.item.genres.isEmpty)
        let sources = try await client.sources(for: PlaybackRequest(item: dune))
        XCTAssertEqual(sources.count, 1)
        XCTAssertEqual(sources.first?.providerName, DemoServer.name)
        let show = MediaItem(type: .show, ids: ExternalIDs(tmdb: 1396), title: "Breaking Bad")
        let showDetailFound = try await client.detail(for: show)
        let showDetail = try XCTUnwrap(showDetailFound)
        XCTAssertFalse(showDetail.seasons.isEmpty)
        let value1 = try await client.episodes(for: show, season: 1).isEmpty
        XCTAssertFalse(value1)
        let value2 = try await client.inProgress(limit: 10).isEmpty
        XCTAssertFalse(value2)
        let value3 = try await client.nextUp(limit: 10).isEmpty
        XCTAssertFalse(value3)
        let value4 = try await client.search("dune").count
        XCTAssertEqual(value4, 2)
    }

    func testDemoServerSignsInAndPointsArtworkAtTheCDN() async throws {
        let http = HTTPClient(transport: DemoTransport(fallback: StubTransport()))
        let found = try await ServerIdentity.identify(DemoServer.baseURL, http: http)
        XCTAssertEqual(found.kind, .jellyfin)
        let qc = JellyfinQuickConnect(baseURL: DemoServer.baseURL, deviceID: "d", deviceName: "n", http: http)
        let value5 = try await qc.isEnabled()
        XCTAssertTrue(value5)
        let pending = try await qc.initiate()
        XCTAssertEqual(pending.code, DemoServer.quickConnectCode)
        let waiting = try await qc.status(of: pending)
        XCTAssertEqual(waiting, .waiting, "the pretend phone takes a moment to approve")
        let config = try await qc.waitForApproval(pending, name: found.name, interval: 0.5)
        XCTAssertEqual(config.accessToken, DemoServer.token)
        do {
            _ = try await JellyfinClient.signIn(kind: .jellyfin, baseURL: DemoServer.baseURL, username: "sam", password: "nope", deviceID: "d", deviceName: "n", http: http)
            XCTFail("only the password demo works")
        } catch { XCTAssertEqual(ServerSignInError.classify(error, host: "demo"), .wrongCredentials) }

        let poster = URL(string: "https://demo.flow.invalid/jellyfin/Items/m693134/Images/Primary?tag=p")!
        XCTAssertEqual(DemoServer.artworkURL(poster)?.host, "image.tmdb.org")
        XCTAssertTrue(DemoServer.artworkURL(URL(string: "https://demo.flow.invalid/jellyfin/Items/s1396/Images/Backdrop")!)!.path.contains("w1280"))
        XCTAssertNil(DemoServer.artworkURL(URL(string: "https://example.com/Items/m1/Images/Primary")!))
        XCTAssertEqual(DemoServer.address(for: URL(string: "http://demo")!), DemoServer.baseURL)
    }
}
