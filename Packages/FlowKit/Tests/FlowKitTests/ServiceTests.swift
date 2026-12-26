import XCTest
@testable import FlowKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Returns canned responses keyed by URL path and records requests.
final class MockTransport: HTTPTransport, @unchecked Sendable {
    var routes: [String: (Int, String)] = [:]
    private(set) var requests: [URLRequest] = []
    private let lock = NSLock()

    private func record(_ request: URLRequest) -> (Int, String) {
        lock.lock(); defer { lock.unlock() }
        requests.append(request)
        let path = request.url?.path ?? ""
        return routes.first { path.hasSuffix($0.key) }?.value ?? (404, "{}")
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let route = record(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: route.0, httpVersion: nil, headerFields: nil)!
        return (Data(route.1.utf8), response)
    }
}

final class TMDBTests: XCTestCase {
    func testTrendingDecodingAndAuthStyle() async throws {
        let mock = MockTransport()
        mock.routes["/trending/movie/week"] = (200, """
        {"page":1,"total_pages":3,"results":[{"id":603,"title":"The Matrix","overview":"Neo","poster_path":"/p.jpg","release_date":"1999-03-31","vote_average":8.2,"genre_ids":[28,878]}]}
        """)
        let client = TMDBClient(credential: "0123456789abcdef0123456789abcdef", http: HTTPClient(transport: mock))
        let page = try await client.trending(.movie)
        XCTAssertEqual(page.items.first?.title, "The Matrix")
        XCTAssertEqual(page.items.first?.year, 1999)
        XCTAssertEqual(page.items.first?.genres.map(\.name), ["Action", "Science Fiction"])
        XCTAssertTrue(page.hasMore)
        XCTAssertTrue(mock.requests[0].url!.query!.contains("api_key=0123456789abcdef0123456789abcdef"))

        let bearer = TMDBClient(credential: String(repeating: "x", count: 200), http: HTTPClient(transport: mock))
        _ = try await bearer.trending(.movie)
        XCTAssertEqual(mock.requests[1].value(forHTTPHeaderField: "Authorization"), "Bearer " + String(repeating: "x", count: 200))
    }

    func testMovieDetailsCertificationLogoAndHomeRelease() async throws {
        let mock = MockTransport()
        mock.routes["/movie/1"] = (200, """
        {"id":1,"title":"Resident Evil","runtime":95,"release_date":"2026-09-18","status":"Released","original_language":"en","budget":80000000,"revenue":120400000,
         "production_companies":[{"id":1,"name":"Davis Entertainment"},{"id":2,"name":"Warner Bros."}],"production_countries":[{"iso_3166_1":"US","name":"United States of America"},{"iso_3166_1":"CA","name":"Canada"}],"genres":[{"id":27,"name":"Horror"}],"imdb_id":"tt1",
         "credits":{"cast":[{"id":10,"name":"Austin Abrams","character":"Bryan","order":0}],"crew":[{"id":11,"name":"Zach Cregger","job":"Director"}]},
         "videos":{"results":[{"id":"v1","name":"Teaser","key":"k1","site":"YouTube","type":"Teaser","official":true},{"id":"v2","name":"Official Trailer","key":"k2","site":"YouTube","type":"Trailer","official":true}]},
         "release_dates":{"results":[{"iso_3166_1":"CA","release_dates":[{"certification":"18A","release_date":"2026-09-18T00:00:00.000Z","type":3}]},{"iso_3166_1":"US","release_dates":[{"certification":"R","release_date":"2026-10-07T00:00:00.000Z","type":4}]}]},
         "images":{"logos":[{"file_path":"/fr.png","iso_639_1":"fr","vote_average":9},{"file_path":"/en.png","iso_639_1":"en","vote_average":5}],
          "backdrops":[{"file_path":"/named.jpg","iso_639_1":"en","vote_average":9,"vote_count":90},{"file_path":"/one-vote.jpg","iso_639_1":null,"vote_average":10,"vote_count":1},{"file_path":"/liked.jpg","iso_639_1":null,"vote_average":6,"vote_count":40},{"file_path":"/new.jpg","iso_639_1":null}]},
         "recommendations":{"results":[]},"similar":{"results":[]},
         "keywords":{"keywords":[{"id":9663,"name":"sequel"},{"id":179430,"name":"aftercreditsstinger"}]}}
        """)
        let client = TMDBClient(credential: "0123456789abcdef0123456789abcdef", region: "CA", http: HTTPClient(transport: mock))
        let detail = try await client.details(.movie, id: 1)
        XCTAssertEqual(detail.creditsScenes, CreditsScenes(duringCredits: false, afterCredits: true))
        XCTAssertEqual(detail.creditsScenes?.alert, "Stay until the end: there's a scene after the credits.")
        XCTAssertEqual(detail.item.certification, "18A")
        XCTAssertEqual(detail.item.logoPath, "/en.png")
        XCTAssertEqual(detail.stills, ["/liked.jpg", "/one-vote.jpg", "/new.jpg"], "none with the title printed on it, the best liked first")
        XCTAssertEqual(detail.item.runtimeMinutes, 95)
        XCTAssertEqual(detail.item.homeReleaseDate, FlowDate.parse("2026-10-07T00:00:00.000Z"))
        XCTAssertEqual(detail.castRow.map(\.name), ["Zach Cregger", "Austin Abrams"])
        XCTAssertEqual(detail.trailers.first?.key, "k2")
        XCTAssertEqual(detail.budget, 80_000_000)
        XCTAssertEqual(detail.revenue, 120_400_000)
        XCTAssertEqual(CompactMoney.string(detail.budget ?? 0), "$80M")
        XCTAssertEqual(CompactMoney.string(detail.revenue ?? 0), "$120.4M")
        XCTAssertEqual(detail.productionCompanies, ["Davis Entertainment", "Warner Bros."])
        XCTAssertEqual(detail.originCountries, ["US", "CA"])
        XCTAssertEqual(detail.item.status, "Released")
        XCTAssertEqual(detail.item.originalLanguage, "en")
    }

    func testShowDetailsAboutFieldsAndOldCacheStillDecodes() async throws {
        let mock = MockTransport()
        mock.routes["/tv/2"] = (200, """
        {"id":2,"name":"Severance","status":"Returning Series","origin_country":["US"],"budget":0,
         "created_by":[{"id":4,"name":"Dan Erickson","profile_path":"/d.jpg"}],"production_companies":[{"id":3,"name":"Apple Studios"}],"networks":[{"name":"Apple TV+"}]}
        """)
        let client = TMDBClient(credential: "0123456789abcdef0123456789abcdef", http: HTTPClient(transport: mock))
        let detail = try await client.details(.show, id: 2)
        XCTAssertEqual(detail.crew.map(\.name), ["Dan Erickson"])
        XCTAssertEqual(detail.crew.first?.role, "Creator")
        XCTAssertEqual(detail.item.status, "Returning Series")
        XCTAssertEqual(detail.originCountries, ["US"])
        XCTAssertEqual(detail.productionCompanies, ["Apple Studios"])
        XCTAssertNil(detail.budget)
        XCTAssertEqual(detail.networks, ["Apple TV+"])

        // Details cached before the About fields existed carry none of those keys.
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(detail)) as? [String: Any])
        for key in ["budget", "revenue", "productionCompanies", "originCountries"] { json[key] = nil }
        let old = try JSONDecoder().decode(MediaDetail.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(old.productionCompanies)
        XCTAssertEqual(old.networks, ["Apple TV+"])
    }

    func testCompactMoney() {
        XCTAssertEqual(CompactMoney.string(1_500_000_000), "$1.5B")
        XCTAssertEqual(CompactMoney.string(950_000), "$950K")
        XCTAssertEqual(CompactMoney.string(900), "$900")
    }

    func testTMDBReviewsDecoding() async throws {
        let mock = MockTransport()
        mock.routes["/movie/1/reviews"] = (200, """
        {"id":1,"page":1,"results":[
          {"id":"r1","author":"alex","author_details":{"name":"","username":"alex","rating":2.0},"content":"  Not for me.  ","created_at":"2026-09-20T10:00:00.000Z"},
          {"id":"r2","author":"","author_details":{"rating":null},"content":"Loved it","created_at":"2026-09-21T10:00:00.000Z"},
          {"id":"r3","author":"empty","author_details":{},"content":"  ","created_at":"2026-09-22T10:00:00.000Z"}]}
        """)
        let client = TMDBClient(credential: "0123456789abcdef0123456789abcdef", http: HTTPClient(transport: mock))
        let reviews = try await client.reviews(type: .movie, id: 1)
        XCTAssertEqual(reviews.map(\.id), ["tmdb:r1", "tmdb:r2"])
        XCTAssertEqual(reviews[0].author, "alex")
        XCTAssertEqual(reviews[0].text, "Not for me.")
        XCTAssertEqual(reviews[0].rating, 2)
        XCTAssertNotNil(reviews[0].date)
        XCTAssertNil(reviews[1].rating)
        XCTAssertEqual(reviews[1].author, "Anonymous")
        XCTAssertFalse(reviews[0].spoiler)
    }

    func testTraktCommentsAsReviews() async throws {
        let mock = MockTransport()
        mock.routes["/movies/tt1/comments/likes"] = (200, """
        [{"id":7,"comment":"Great, the ending is a twist.","spoiler":true,"review":true,"created_at":"2026-09-25T10:00:00.000Z","user":{"username":"sam"},"user_stats":{"rating":9}},
         {"id":8,"comment":"Fine.","spoiler":false,"created_at":"2026-09-18T10:00:00.000Z","user":{"username":"kim"}}]
        """)
        let trakt = TraktClient(clientID: "id", clientSecret: "secret", token: nil, http: HTTPClient(transport: mock))
        let reviews = try await trakt.comments(.movie, id: "tt1")
        XCTAssertEqual(reviews.map(\.author), ["sam", "kim"])
        XCTAssertEqual(reviews[0].source, .trakt)
        XCTAssertTrue(reviews[0].spoiler)
        XCTAssertEqual(reviews[0].rating, 9)
        XCTAssertNil(reviews[1].rating)
        func name(_ author: String) -> String { Review(id: "x", source: .tmdb, author: author, text: "t").byline }
        XCTAssertEqual(name("some.one@example.com"), "some.one", "an email address used as a name isn't shown")
        XCTAssertEqual(["@handle", "Film Fan @ Home"].map(name), ["@handle", "Film Fan @ Home"])
        let merged = Review.merged(reviews, [Review(id: "tmdb:x", source: .tmdb, author: "a", text: "t", date: FlowDate.parse("2026-09-20T00:00:00.000Z"))])
        XCTAssertEqual(merged.map(\.id), ["trakt:7", "tmdb:x", "trakt:8"])
    }

    func testDiscoverParametersForFutureWindow() {
        let client = TMDBClient(credential: "k")
        var q = DiscoverQuery(type: .show)
        q.genres = [16, 35]
        q.releasedFromDays = 0
        q.releasedToDays = 30
        q.sort = .newest
        let now = FlowDate.parse("2026-10-09")!
        let p = client.discoverParameters(q, page: 2, now: now)
        XCTAssertEqual(p["with_genres"] ?? nil, "16,35")
        XCTAssertEqual(p["first_air_date.gte"] ?? nil, "2026-10-09")
        XCTAssertEqual(p["first_air_date.lte"] ?? nil, "2026-11-08")
        XCTAssertEqual(p["sort_by"] ?? nil, "first_air_date.desc")
        XCTAssertTrue(q.targetsFuture)
    }
}

final class TrackingTests: XCTestCase {
    func testTraktPlaybackAndWatched() async throws {
        let mock = MockTransport()
        mock.routes["/sync/playback"] = (200, """
        [{"id":13,"progress":55.5,"paused_at":"2026-10-08T21:00:00.000Z","type":"episode","episode":{"season":4,"number":1,"title":"x","ids":{"trakt":1}},"show":{"title":"Only Murders","ids":{"trakt":2,"tmdb":107113}}},
         {"id":14,"progress":40,"paused_at":"2026-10-09T01:00:00.000Z","type":"movie","movie":{"title":"Jurassic World Rebirth","ids":{"tmdb":1234821}}}]
        """)
        mock.routes["/sync/watched/shows"] = (200, """
        [{"last_watched_at":"2026-10-01T00:00:00.000Z","show":{"ids":{"tmdb":107113}},"seasons":[{"number":1,"episodes":[{"number":1},{"number":2}]}]}]
        """)
        let trakt = TraktClient(clientID: "id", clientSecret: "secret", token: OAuthToken(accessToken: "tok"), http: HTTPClient(transport: mock))
        let progress = try await trakt.playbackProgress()
        XCTAssertEqual(progress.count, 2)
        XCTAssertEqual(progress[0].key, MediaKey(type: .movie, tmdbID: 1234821))
        XCTAssertEqual(progress[1].episode, EpisodeRef(season: 4, episode: 1))
        XCTAssertEqual(progress[1].remoteID, "13")
        XCTAssertEqual(mock.requests[0].value(forHTTPHeaderField: "Authorization"), "Bearer tok")
        XCTAssertEqual(mock.requests[0].value(forHTTPHeaderField: "trakt-api-key"), "id")

        let shows = try await trakt.watchedShows()
        XCTAssertEqual(shows.first?.watched.count, 2)
    }

    func testTraktSyncBodyGroupsEpisodesBySeason() throws {
        let show = MediaItem(type: .show, ids: ExternalIDs(tmdb: 1), title: "S")
        let body = TraktClient.syncBody(show, episodes: [EpisodeRef(season: 2, episode: 1), EpisodeRef(season: 1, episode: 3), EpisodeRef(season: 1, episode: 1)], at: nil)
        let json = String(decoding: try JSONEncoder.flow.encode(body), as: UTF8.self)
        XCTAssertEqual(json, #"{"movies":[],"shows":[{"ids":{"tmdb":1},"seasons":[{"episodes":[{"number":1},{"number":3}],"number":1},{"episodes":[{"number":1}],"number":2}]}]}"#)
    }

    func testNextUpAndContinueWatching() {
        let key = MediaKey(type: .show, tmdbID: 1)
        let state = ShowWatchState(key: key, watched: [EpisodeRef(season: 1, episode: 1), EpisodeRef(season: 1, episode: 2)])
        let aired = [EpisodeRef(season: 0, episode: 1), EpisodeRef(season: 1, episode: 1), EpisodeRef(season: 1, episode: 2), EpisodeRef(season: 1, episode: 3), EpisodeRef(season: 2, episode: 1)]
        XCTAssertEqual(state.nextUp(aired: aired), EpisodeRef(season: 1, episode: 3))
        XCTAssertEqual(ShowWatchState(key: key).nextUp(aired: aired), EpisodeRef(season: 1, episode: 1))

        let movie = MediaKey(type: .movie, tmdbID: 2)
        let entries = ContinueWatchingBuilder.build(
            progress: [PlaybackProgress(key: movie, percent: 50, updatedAt: Date(timeIntervalSince1970: 100)),
                       PlaybackProgress(key: MediaKey(type: .movie, tmdbID: 3), percent: 95, updatedAt: Date(timeIntervalSince1970: 300))],
            nextUp: [(key, EpisodeRef(season: 1, episode: 3), Date(timeIntervalSince1970: 200))]
        )
        XCTAssertEqual(entries.map(\.key), [key, movie])
        XCTAssertTrue(entries[0].isNextUp)
    }

    func testATitleTakenOutOfContinueWatchingStaysOutUntilItIsWatchedAgain() async throws {
        let show = MediaKey(type: .show, tmdbID: 6), film = MediaKey(type: .movie, tmdbID: 5)
        let removedAt = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 - 3_600).rounded())
        func after(_ seconds: TimeInterval) -> Date { removedAt.addingTimeInterval(seconds) }
        let tracker = LocalTracker(library: LocalLibrary()) { _ in }
        await tracker.recordProgress(PlaybackProgress(key: film, percent: 40, updatedAt: after(-100)), item: MediaItem(type: .movie, ids: ExternalIDs(tmdb: 5), title: "M"))
        await tracker.hideFromUpNext(show, at: removedAt)
        await tracker.hideFromUpNext(film, at: removedAt)
        let library = await tracker.library
        XCTAssertTrue(library.progress.isEmpty, "its place goes too")
        XCTAssertEqual(library.hiddenFromUpNext, [show: removedAt, film: removedAt])

        func row(watched seconds: TimeInterval) -> [MediaKey] {
            // The service still has the film's place, and the show's next episode is worked out from its history.
            ContinueWatchingBuilder.build(progress: [PlaybackProgress(key: film, percent: 40, updatedAt: after(-100))],
                                          nextUp: [(show, EpisodeRef(season: 1, episode: 3), after(seconds))],
                                          hidden: library.hiddenFromUpNext).map(\.key)
        }
        XCTAssertEqual(row(watched: -50), [])
        XCTAssertEqual(row(watched: 100), [show], "watching another episode brings it back")

        // Another device hears of it with the other removals, and one that knew the title keeps it out too.
        let wire = AccountWire.write(AccountBridge.state(library: library, sources: [:], order: nil), now: Int(Date().timeIntervalSince1970 * 1000))
        XCTAssertTrue(wire["progress"]?.contains("upnext:show:6") == true, "\(wire)")
        XCTAssertEqual(LocalLibrary().merged(with: library).hiddenFromUpNext, library.hiddenFromUpNext)
    }

    func testLocalTrackerFlows() async throws {
        let saved = SavedBox()
        let tracker = LocalTracker(library: LocalLibrary()) { saved.value = $0 }
        let movie = MediaItem(type: .movie, ids: ExternalIDs(tmdb: 5), title: "M")
        let show = MediaItem(type: .show, ids: ExternalIDs(tmdb: 6), title: "S")
        try await tracker.scrobble(.pause, request: PlaybackRequest(item: movie), percent: 40)
        let progressAfterPause = try await tracker.playbackProgress()
        XCTAssertEqual(progressAfterPause.first?.percent, 40)
        try await tracker.scrobble(.stop, request: PlaybackRequest(item: movie), percent: 95)
        let progressAfterStop = try await tracker.playbackProgress()
        XCTAssertTrue(progressAfterStop.isEmpty)
        let watchedMovies = try await tracker.watchedMovies()
        XCTAssertEqual(watchedMovies, [5])

        try await tracker.markWatched(show, episodes: [EpisodeRef(season: 1, episode: 1)], at: Date())
        let shows = try await tracker.watchedShows()
        XCTAssertEqual(shows.first?.watched, [EpisodeRef(season: 1, episode: 1)])

        try await tracker.setWatchlisted(show, true)
        let list = try await tracker.watchlist()
        XCTAssertEqual(list.map(\.key), [show.key!])
        XCTAssertEqual(saved.value?.items[show.key!.description]?.title, "S")

        let pool = (1...4).map { EpisodeRef(season: 1, episode: $0) }
        var picked = Set<EpisodeRef>()
        for _ in 0..<4 { if let p = await tracker.nextShuffle(for: show.key!, from: pool) { picked.insert(p) } }
        XCTAssertEqual(picked.count, 4, "shuffle should not repeat within a cycle")
    }

    func testMDBListRatingsParsing() throws {
        let json = try JSONDecoder().decode(JSONValue.self, from: Data("""
        {"ratings":[{"source":"imdb","value":7.6,"votes":1000},{"source":"tomatoes","value":96},{"source":"popcorn","value":91},{"source":"metacritic","value":79},{"source":"tmdb","value":73},{"source":"letterboxd","value":3.8},{"source":"trakt","value":77},{"source":"rogerebert","value":null}]}
        """.utf8))
        let r = MDBListClient.parseRatings(json)
        XCTAssertEqual(r.imdb, 7.6)
        XCTAssertEqual(r.rottenTomatoes, 96)
        XCTAssertEqual(r.popcorn, 91)
        XCTAssertEqual(r.metacritic, 79)
        XCTAssertEqual(r.tmdb, 7.3)
        XCTAssertEqual(r.letterboxd, 3.8)
        XCTAssertEqual(r.trakt, 77)
    }
}

final class SavedBox: @unchecked Sendable { var value: LocalLibrary? }

final class SourceProviderTests: XCTestCase {
    func testAddonStreams() async throws {
        let mock = MockTransport()
        mock.routes["/stream/series/tt0944947:1:2.json"] = (200, """
        {"streams":[
          {"name":"AIOStreams\\n1080p","description":"🧿 1080p\\nWEB-DL\\n🔊 AAC\\n📦 3.98 GB\\n🌎 English","url":"https://cdn.example/a.mp4","behaviorHints":{"filename":"Show.S01E02.1080p.WEB-DL.mkv","videoSize":4273492541,"bingeGroup":"aio|1080p"}},
          {"name":"Torrent","title":"4K","infoHash":"abc","fileIdx":1},
          {"name":"Empty"}
        ]}
        """)
        let config = AddonConfig(manifestURL: URL(string: "https://aio.example/u/abc/manifest.json")!, name: "AIOStreams")
        XCTAssertEqual(config.baseURL.absoluteString, "https://aio.example/u/abc")
        let client = AddonClient(config: config, http: HTTPClient(transport: mock))
        let show = MediaItem(type: .show, ids: ExternalIDs(tmdb: 1399, imdb: "tt0944947"), title: "GoT")
        let episode = Episode(showTMDB: 1399, season: 1, number: 2, title: "x")
        let sources = try await client.sources(for: PlaybackRequest(item: show, episode: episode))
        XCTAssertEqual(sources.count, 2)
        XCTAssertEqual(sources[0].traits.resolution, .hd1080)
        XCTAssertEqual(sources[0].traits.sizeBytes, 4273492541)
        XCTAssertEqual(sources[0].bingeGroup, "aio|1080p")
        XCTAssertTrue(sources[0].isPlayable)
        XCTAssertFalse(sources[1].isPlayable)
    }

    func testStreamLookupSkipsTheLocalHTTPCache() {
        let config = AddonConfig(manifestURL: URL(string: "https://aio.example/u/abc/manifest.json")!, name: "AIOStreams")
        let request = AddonClient.streamRequest(config: config, id: "tt0816692", type: "movie", timeout: 15)
        XCTAssertEqual(request.url.absoluteString, "https://aio.example/u/abc/stream/movie/tt0816692.json")
        XCTAssertEqual(request.urlRequest.cachePolicy, .reloadIgnoringLocalCacheData)
        XCTAssertEqual(HTTPRequest(.get, url: request.url).urlRequest.cachePolicy, .useProtocolCachePolicy)
    }

    func testAddonWithoutAnIMDbIdSaysItWasSkipped() async {
        let mock = MockTransport()
        let config = AddonConfig(manifestURL: URL(string: "https://aio.example/u/abc/manifest.json")!, name: "AIOStreams")
        let client = AddonClient(config: config, http: HTTPClient(transport: mock))
        let film = MediaItem(type: .movie, ids: ExternalIDs(tmdb: 1, imdb: nil), title: "New Film")
        do {
            _ = try await client.sources(for: PlaybackRequest(item: film))
            XCTFail("an add-on can't look a title up without its IMDb id")
        } catch {
            XCTAssertEqual(error.localizedDescription, "Skipped: TMDB has no IMDb id for this title yet, and stream add-ons look titles up by it.")
        }
    }

    func testManifestResourceMatching() throws {
        let manifest = try JSONDecoder().decode(AddonManifest.self, from: Data("""
        {"id":"x","name":"X","types":["movie","series"],"resources":["catalog",{"name":"stream","types":["movie","series"],"idPrefixes":["tt"]}]}
        """.utf8))
        XCTAssertTrue(manifest.servesStreams(type: "movie", id: "tt123"))
        XCTAssertFalse(manifest.servesStreams(type: "movie", id: "kitsu:1"))
        XCTAssertFalse(manifest.servesStreams(type: "tv", id: "tt123"))
    }

    func testColdSourceLookupRetriesOnlyAnEmptySearchOnce() async {
        actor Cold: SourceProvider {
            nonisolated let providerID = "cold", providerName = "Cold", category = SourceCategory.addons
            var calls = 0
            let warmAt: Int
            init(_ warmAt: Int) { self.warmAt = warmAt }
            func sources(for request: PlaybackRequest) async throws -> [StreamSource] {
                calls += 1
                guard calls >= warmAt else { return [] }
                return [StreamSource(id: "ok", category: category, providerID: providerID, providerName: providerName,
                                     title: "Sample", location: .url(URL(string: "https://example.org/video")!, headers: [:]))]
            }
        }
        for (warmAt, imdb, expected) in [(1, "tt1", 1), (2, "tt1", 2), (3, "tt1", 2), (2, nil, 1)] {
            let provider = Cold(warmAt)
            let request = PlaybackRequest(item: MediaItem(type: .movie, ids: ExternalIDs(tmdb: 1, imdb: imdb), title: "Sample"))
            var finished = 0
            var found = [String]()
            for await update in SourceAggregator.stream([provider], request: request, timeout: 1, retryEmpty: true, serverPause: 0) {
                if case .finished = update { finished += 1 }
                if case .loaded(_, let sources) = update { found += sources.map(\.id) }
            }
            let calls = await provider.calls
            XCTAssertEqual(calls, expected)
            XCTAssertEqual(found, expected >= warmAt ? ["ok"] : [])
            XCTAssertEqual(finished, 1)
        }
    }

    func testOnlyTimedOutServersRetryWithoutAnAlternative() async {
        actor Server: SourceProvider {
            nonisolated let providerID: String
            nonisolated let providerName = "Server", category = SourceCategory.mediaServers
            var calls = 0
            init(_ id: String) { providerID = id }
            func sources(for request: PlaybackRequest) async throws -> [StreamSource] {
                calls += 1
                if providerID == "denied" { throw FlowError.unauthorized }
                if providerID == "cold", calls == 1 { throw FlowError.timedOut }
                return [StreamSource(id: "ok", category: category, providerID: providerID, providerName: providerName,
                                     title: "Sample", location: .url(URL(string: "https://example.org/video")!, headers: [:]))]
            }
        }
        let request = PlaybackRequest(item: MediaItem(type: .movie, ids: ExternalIDs(tmdb: 1), title: "Sample"))
        for alternative in [false, true] {
            let cold = Server("cold"), denied = Server("denied")
            let providers = alternative ? [cold, denied, Server("ready")] : [cold, denied]
            var found = [String]()
            for await update in SourceAggregator.stream(providers, request: request, timeout: 1, retryEmpty: true, serverPause: 0) {
                if case .loaded(let id, _) = update { found.append(id) }
            }
            let retries = await cold.calls, deniedCalls = await denied.calls
            XCTAssertEqual(retries, alternative ? 1 : 2)
            XCTAssertEqual(deniedCalls, 1)
            XCTAssertEqual(found, [alternative ? "ready" : "cold"])
        }
    }

    func testAServerGetsLongerThanAnAddon() async {
        struct Slow: SourceProvider {
            var providerID: String
            var providerName = "Slow"
            var category: SourceCategory
            func sources(for request: PlaybackRequest) async throws -> [StreamSource] {
                try await Task.sleep(nanoseconds: 1_000_000_000)
                return []
            }
        }
        let request = PlaybackRequest(item: MediaItem(type: .movie, ids: ExternalIDs(tmdb: 1), title: "Sample"))
        var answered = [String](), failed = [String]()
        for await update in SourceAggregator.stream([Slow(providerID: "server", category: .mediaServers), Slow(providerID: "addon", category: .addons)],
                                                    request: request, timeout: 0.2) {
            if case .loaded(let id, _) = update { answered.append(id) }
            if case .failed(let id, _, _) = update { failed.append(id) }
        }
        XCTAssertEqual(answered, ["server"])
        XCTAssertEqual(failed, ["addon"])
    }

    func testAServerThatTimesOutGetsTwoMoreFullTries() async {
        actor Server: SourceProvider {
            nonisolated let providerID = "cold", providerName = "Server", category = SourceCategory.mediaServers
            var calls = 0
            func sources(for request: PlaybackRequest) async throws -> [StreamSource] {
                calls += 1
                throw FlowError.timedOut
            }
        }
        let server = Server()
        let request = PlaybackRequest(item: MediaItem(type: .movie, ids: ExternalIDs(tmdb: 1), title: "Sample"))
        for await _ in SourceAggregator.stream([server], request: request, timeout: 1, retryEmpty: true, serverPause: 0) {}
        let calls = await server.calls
        XCTAssertEqual(calls, 3)
    }

    func testAggregatorTimesOutSlowProviders() async {
        struct Fast: SourceProvider {
            var providerID = "fast", providerName = "Fast", category = SourceCategory.addons
            func sources(for request: PlaybackRequest) async throws -> [StreamSource] {
                [StreamSource(id: "f", category: .addons, providerID: "fast", providerName: "Fast", title: "x", location: .url(URL(string: "https://a")!, headers: [:]))]
            }
        }
        struct Slow: SourceProvider {
            var providerID = "slow", providerName = "Slow", category = SourceCategory.addons
            func sources(for request: PlaybackRequest) async throws -> [StreamSource] {
                try await Task.sleep(nanoseconds: 5_000_000_000)
                return []
            }
        }
        let request = PlaybackRequest(item: MediaItem(type: .movie, ids: ExternalIDs(tmdb: 1, imdb: "tt1"), title: "x"))
        var failed: [String] = []
        var loaded: [String] = []
        for await update in SourceAggregator.stream([Fast(), Slow()], request: request, timeout: 0.3) {
            switch update {
            case .loaded(let id, _): loaded.append(id)
            case .failed(let id, _, _): failed.append(id)
            default: break
            }
        }
        XCTAssertEqual(loaded, ["fast"])
        XCTAssertEqual(failed, ["slow"])
    }

    func testIPTVTitleMatching() {
        let item = MediaItem(type: .movie, ids: ExternalIDs(tmdb: 603), title: "The Matrix", releaseDate: FlowDate.parse("1999-03-31"))
        XCTAssertTrue(IPTVVODProvider.matches(name: "EN - The Matrix (1999)", year: nil, tmdb: nil, item: item))
        XCTAssertTrue(IPTVVODProvider.matches(name: "Anything", year: nil, tmdb: 603, item: item))
        XCTAssertFalse(IPTVVODProvider.matches(name: "The Matrix (2021)", year: nil, tmdb: nil, item: item))
    }

    func testSkipSegmentParsing() throws {
        let json = try JSONDecoder().decode(JSONValue.self, from: Data(#"{"segments":[{"type":"intro","start":30,"end":90},{"segment_type":"credits","start_ms":2500000,"end_ms":2600000},{"type":"unknown","start":1,"end":2}]}"#.utf8))
        let segments = KeyedSegmentsClient.parse(json)
        XCTAssertEqual(segments, [SkipSegment(kind: .intro, start: 30, end: 90), SkipSegment(kind: .credits, start: 2500, end: 2600)])
        XCTAssertEqual(SkipSegmentResolver.active(segments, at: 45)?.kind, .intro)
        XCTAssertNil(SkipSegmentResolver.active(segments, at: 95))
    }
}

final class ReleaseFilterTests: XCTestCase {
    let now = FlowDate.parse("2026-10-09")!

    func testQuickDecisions() {
        let future = MediaItem(type: .movie, ids: ExternalIDs(tmdb: 1), title: "F", releaseDate: FlowDate.parse("2026-12-01"))
        let old = MediaItem(type: .movie, ids: ExternalIDs(tmdb: 2), title: "O", releaseDate: FlowDate.parse("2020-01-01"))
        let recent = MediaItem(type: .movie, ids: ExternalIDs(tmdb: 3), title: "R", releaseDate: FlowDate.parse("2026-09-20"))
        let show = MediaItem(type: .show, ids: ExternalIDs(tmdb: 4), title: "S", releaseDate: FlowDate.parse("2026-10-01"))
        XCTAssertEqual(ReleaseFilter.quickDecision(future, now: now), false)
        XCTAssertEqual(ReleaseFilter.quickDecision(old, now: now), true)
        XCTAssertNil(ReleaseFilter.quickDecision(recent, now: now))
        XCTAssertEqual(ReleaseFilter.quickDecision(show, now: now), true)
    }

    func testCinemaOnlyMovieIsDropped() async {
        let cinemaOnly = MediaItem(type: .movie, ids: ExternalIDs(tmdb: 10), title: "Cinema", releaseDate: FlowDate.parse("2026-09-20"))
        let digital = MediaItem(type: .movie, ids: ExternalIDs(tmdb: 11), title: "Digital", releaseDate: FlowDate.parse("2026-09-01"))
        let filter = ReleaseFilter { id in
            if id == 10 { return [MovieRelease(country: "US", type: .theatrical, date: FlowDate.parse("2026-09-20")!)] }
            return [MovieRelease(country: "US", type: .digital, date: FlowDate.parse("2026-10-01")!)]
        }
        let kept = await filter.filter([cinemaOnly, digital], now: now)
        XCTAssertEqual(kept.map(\.title), ["Digital"])
    }

    func testAFailedLookupIsAskedAgain() async {
        actor Network { var down = true; func answer() throws -> [MovieRelease] {
            if down { down = false; throw FlowError.cancelled }
            return [MovieRelease(country: "US", type: .digital, date: FlowDate.parse("2026-10-01")!)]
        } }
        let network = Network()
        let film = MediaItem(type: .movie, ids: ExternalIDs(tmdb: 12), title: "Digital", releaseDate: FlowDate.parse("2026-09-01"))
        let filter = ReleaseFilter { _ in try await network.answer() }
        let first = await filter.isReleased(film, now: now), second = await filter.isReleased(film, now: now)
        XCTAssertFalse(first, "Nothing unreleased may show while it isn't known")
        XCTAssertTrue(second)
    }

    func testNotOutYetIsAskedAgainAndOutIsNot() async {
        actor Dates { var asked = 0; func answer() -> [MovieRelease] {
            asked += 1
            return [MovieRelease(country: "US", type: .digital, date: FlowDate.parse("2026-10-12")!)]
        } }
        let dates = Dates()
        let film = MediaItem(type: .movie, ids: ExternalIDs(tmdb: 13), title: "Soon", releaseDate: FlowDate.parse("2026-09-01"))
        let filter = ReleaseFilter { _ in await dates.answer() }
        let before = await filter.isReleased(film, now: now)
        let after = await filter.isReleased(film, now: FlowDate.parse("2026-10-13")!)
        let later = await filter.isReleased(film, now: FlowDate.parse("2026-10-14")!)
        let asked = await dates.asked
        XCTAssertFalse(before)
        XCTAssertTrue(after, "An app that is never closed has to notice a film coming out")
        XCTAssertTrue(later)
        XCTAssertEqual(asked, 2)
    }

    func testNextPartOfACollection() {
        func film(_ id: Int, _ date: String?) -> MediaItem {
            MediaItem(type: .movie, ids: ExternalIDs(tmdb: id), title: "\(id)", releaseDate: date.flatMap(FlowDate.parse))
        }
        let one = film(1, "2021-10-22"), two = film(2, "2024-03-01"), three = film(3, "2027-12-18"), undated = film(4, nil)
        // Parts arrive in any order; the next one is the earliest released after this film.
        let collection = MediaCollection(id: 9, name: "Dune", parts: [three, undated, two, one])
        XCTAssertEqual(collection.part(after: one, now: now)?.id, two.id)
        // Part Three isn't out yet, so nothing follows Part Two.
        XCTAssertNil(collection.part(after: two, now: now))
        XCTAssertNil(collection.part(after: undated, now: now))
    }
}

final class SyncTests: XCTestCase {
    func testSettingsDecodeFillsMissingKeys() throws {
        let json = #"{"general":{"accent":"red"},"metadata":{"episodeSource":"tmdb"},"futureKey":true}"#
        let settings = try SettingsCodec.decode(AppSettings.self, from: Data(json.utf8), defaults: AppSettings())
        XCTAssertEqual(settings.general.accent, .red)
        XCTAssertEqual(settings.general.startTab, .home)
        XCTAssertEqual(settings.metadata.episodeSource, .tmdb)
        XCTAssertTrue(settings.metadata.showUnreleasedTitles)
        XCTAssertEqual(settings.shelves, ShelfConfig.defaults)
    }

    func testFontChoiceDefaultsToSystemAndDecodesLegacyValuesCleanly() throws {
        let old = #"{"general":{"accent":"red"}}"#
        let settings = try SettingsCodec.decode(AppSettings.self, from: Data(old.utf8), defaults: AppSettings())
        XCTAssertEqual(settings.general.font, .system)
        XCTAssertNil(settings.general.titleFont)
        XCTAssertEqual(FontChoice.allCases, [.system])
        XCTAssertNil(FontChoice.system.bundledFamily)
        for legacy in ["system", "inter", "geist", "ioskeley", "comic-sans", "onest"] {
            let json = #"{"general":{"font":"\#(legacy)","titleFont":"specialGothic"}}"#
            let decoded = try SettingsCodec.decode(AppSettings.self, from: Data(json.utf8), defaults: AppSettings())
            XCTAssertEqual(decoded.general.font, .system, legacy)
            XCTAssertEqual(decoded.general.titleFont, .system)
        }
    }

    func testSettingsRoundTrip() throws {
        var s = AppSettings()
        s.shelves.append(ShelfConfig(title: "Anime", source: .discover({ var q = DiscoverQuery(type: .show); q.genres = [16]; return q }())))
        s.sources.addons = [AddonConfig(manifestURL: URL(string: "https://a/manifest.json")!, name: "A")]
        s.sources.providerOrder["mediaServers"] = ["b", "a"]
        let data = try SettingsCodec.encode(s)
        XCTAssertEqual(try SettingsCodec.decode(AppSettings.self, from: data, defaults: AppSettings()), s)
    }

    func testSetupShareStripsSecretsAndImportsLink() throws {
        var s = AppSettings()
        s.mediaServers.servers = [MediaServerConfig(id: "srv", kind: .jellyfin, name: "J", baseURL: URL(string: "https://j")!, userID: "u", accessToken: "secret")]
        var creds = Credentials()
        creds.tmdbAPIKey = "tmdb"
        let data = try SetupShare.export(settings: s, credentials: creds, includeSecrets: false)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("secret"))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("tmdbAPIKey"))

        let link = try SetupShare.exportLink(settings: s, credentials: creds, includeSecrets: true)
        XCTAssertTrue(link.hasPrefix("flow://setup?d="))
        let bundle = try SetupShare.importBundle(Data(link.utf8))
        XCTAssertEqual(bundle.credentials?.tmdbAPIKey, "tmdb")
        XCTAssertEqual(bundle.settings.mediaServers.servers.first?.accessToken, "secret")

        // Importing a secret-less bundle keeps the device's existing tokens and keys.
        let stripped = try SetupShare.importBundle(data)
        let (merged, mergedCreds) = SetupShare.apply(stripped, to: s, credentials: creds)
        XCTAssertEqual(merged.mediaServers.servers.first?.accessToken, "secret")
        XCTAssertEqual(mergedCreds.tmdbAPIKey, "tmdb")
    }

    func testCloudPushPullMerge() throws {
        let store = InMemoryKeyValueStore()
        let cloud = CloudSync(store: store)
        var settings = AppSettings()
        settings.general.accent = .purple
        var library = LocalLibrary()
        let key = MediaKey(type: .movie, tmdbID: 1)
        library.progress = [PlaybackProgress(key: key, percent: 20, updatedAt: Date(timeIntervalSince1970: 10))]
        library.watchlist = [ListEntry(key: key)]
        try cloud.push(settings: settings, library: library, includeLibrary: true)
        XCTAssertGreaterThan(cloud.usedBytes, 0)

        var otherDevice = LocalLibrary()
        otherDevice.progress = [PlaybackProgress(key: key, percent: 60, updatedAt: Date(timeIntervalSince1970: 20))]
        let (pulledSettings, merged) = CloudSync.apply(cloud.pull(), settings: AppSettings(), library: otherDevice)
        XCTAssertEqual(pulledSettings.general.accent, .purple)
        XCTAssertEqual(merged.progress.first?.percent, 60, "newest progress wins")
        XCTAssertEqual(merged.watchlist.map(\.key), [key])

        let status = cloud.status(settings: settings, library: library)
        XCTAssertEqual(status.first { $0.domain == .playbackProgress }?.cloudCount, 1)
    }

    /// A setting changed just before the app closed hasn't gone up yet, and the next launch pulls the copy from before it.
    func testAPullDoesNotUndoASettingChangedAfterItWentUp() throws {
        let cloud = CloudSync(store: InMemoryKeyValueStore())
        var old = AppSettings()
        old.general.themeChoice = .sherbet
        try cloud.push(settings: old, library: LocalLibrary(), includeLibrary: true)
        let wentUp = try XCTUnwrap(cloud.pull().settingsUpdatedAt)

        var here = old
        here.general.themeChoice = .blackMarble
        let waiting = cloud.pull().keepingSettings(changedAt: wentUp.addingTimeInterval(60))
        XCTAssertEqual(CloudSync.apply(waiting, settings: here, library: LocalLibrary()).0.general.themeChoice, .blackMarble)
        XCTAssertNotNil(waiting.progress, "what was watched still comes in")

        // Changed on another device after this one: the newer choice wins.
        let newer = cloud.pull().keepingSettings(changedAt: wentUp.addingTimeInterval(-60))
        XCTAssertEqual(CloudSync.apply(newer, settings: here, library: LocalLibrary()).0.general.themeChoice, .sherbet)
        // Nothing waiting, as on every ordinary launch.
        XCTAssertEqual(CloudSync.apply(cloud.pull().keepingSettings(changedAt: nil), settings: here, library: LocalLibrary()).0.general.themeChoice, .sherbet)
        // Nothing in iCloud yet.
        XCTAssertNil(CloudSync(store: InMemoryKeyValueStore()).pull().keepingSettings(changedAt: wentUp).settings)
    }

    /// Watching something sends the library up. It must not take this device's settings with it, over what another has chosen.
    func testAnUploadOfTheLibraryLeavesAnotherDevicesSettingsAlone() throws {
        let cloud = CloudSync(store: InMemoryKeyValueStore())
        var other = AppSettings()
        other.general.themeChoice = .whiteLeather
        // The first upload carries settings either way, or a new device would find none.
        try cloud.push(settings: other, library: LocalLibrary(), includeLibrary: true, includeSettings: false)
        XCTAssertEqual(cloud.pull().settings?.general.themeChoice, .whiteLeather)

        var library = LocalLibrary()
        library.watchlist = [ListEntry(key: MediaKey(type: .movie, tmdbID: 1))]
        try cloud.push(settings: AppSettings(), library: library, includeLibrary: true, includeSettings: false)
        XCTAssertEqual(cloud.pull().settings?.general.themeChoice, .whiteLeather)
        XCTAssertEqual(cloud.pull().library?.watchlist.count, 1)
        try cloud.push(settings: AppSettings(), library: library, includeLibrary: true, includeSettings: true)
        XCTAssertEqual(cloud.pull().settings?.general.themeChoice, .blackLeather)
    }

    /// An older build's settings name a theme the old way. They come in without undoing the one chosen here.
    func testSettingsFromAnOlderBuildLeaveTheThemeAlone() throws {
        let store = InMemoryKeyValueStore()
        let cloud = CloudSync(store: store)
        var theirs = AppSettings()
        theirs.general.showPosterTitles.toggle()
        try cloud.push(settings: theirs, library: LocalLibrary(), includeLibrary: false)
        let key = CloudDomain.settings.key
        let written = String(decoding: try XCTUnwrap(store.data(forKey: key)), as: UTF8.self)
        store.set(Data(written.replacingOccurrences(of: "\"themeChoice\"", with: "\"theme\"").utf8), forKey: key)

        var here = AppSettings()
        here.general.themeChoice = .driveIn
        let after = CloudSync.apply(cloud.pull(), settings: here, library: LocalLibrary()).0
        XCTAssertEqual(after.general.themeChoice, .driveIn)
        XCTAssertEqual(after.general.showPosterTitles, theirs.general.showPosterTitles)
    }
}

final class SourceSafetyTests: XCTestCase {
    func testRejectsExecutablesAndArchives() {
        XCTAssertTrue(SourceSafety.isUnsafeFileName("Primetime 2026.1080p.HQ Pre.Multi.AAC 2.0.x264.exe"))
        XCTAssertTrue(SourceSafety.isUnsafeFileName("Movie.2026.2160p.mkv.scr"))
        XCTAssertTrue(SourceSafety.isUnsafeFileName("Movie.2026.1080p.WEB-DL.rar"))
        XCTAssertFalse(SourceSafety.isUnsafeFileName("Lanterns.2026.S01E08.1080p.x265-ELiTE.mkv"))
        XCTAssertFalse(SourceSafety.isUnsafeFileName("The Shawshank Redemption"))
        XCTAssertFalse(SourceSafety.isUnsafeFileName("Mr. Robot"))
    }
}

/// Runs only when FLOW_JF_URL, FLOW_JF_USER and FLOW_JF_PASS are set: exercises the Jellyfin client against a real server.
final class LiveJellyfinTests: XCTestCase {
    func testAgainstServer() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let raw = env["FLOW_JF_URL"], let base = URL(string: raw), let user = env["FLOW_JF_USER"], let pass = env["FLOW_JF_PASS"] else {
            throw XCTSkip("no live server")
        }
        let config = try await JellyfinClient.signIn(kind: .jellyfin, baseURL: base, username: user, password: pass, deviceID: "flow-live-test", deviceName: "Flow Tests")
        let client = JellyfinClient(config: config, deviceID: "flow-live-test")
        print("server:", config.name, "remote:", config.isRemote)
        let libraries = try await client.libraries()
        print("libraries:", libraries.map { "\($0.name) (\($0.type.map { "\($0)" } ?? "mixed"))" })
        let catalogue = try await client.catalogue()
        print("catalogue:", catalogue.count, "movies:", catalogue.filter { $0.type == .movie }.count, "shows:", catalogue.filter { $0.type == .show }.count)
        XCTAssertFalse(catalogue.isEmpty, "library-wide listing falls back to per-library queries")
        XCTAssertFalse(catalogue.contains { SourceSafety.isUnsafeFileName($0.title) })
        let recent = try await client.recentlyAdded(limit: 10)
        print("recently added:", recent.map(\.title))
        let found = try await client.search("shawshank")
        print("search:", found.map { "\($0.title) \($0.year.map(String.init) ?? "") \($0.ids.imdb ?? "")" })

        let movie = MediaItem(type: .movie, ids: ExternalIDs(tmdb: 278, imdb: "tt0111161"), title: "The Shawshank Redemption", releaseDate: FlowDate.parse("1994-09-23"))
        let sources = try await client.sources(for: PlaybackRequest(item: movie))
        print("movie sources:", sources.count)
        for s in sources.prefix(9) {
            let host = s.location.playableURL?.host ?? "-"
            print("  ", s.traits.resolution.label, s.traits.hdr, s.traits.audioCodec ?? "-", s.traits.sizeBytes.map { String(format: "%.1f GB", Double($0) / 1e9) } ?? "-", "→", host)
        }
        XCTAssertFalse(sources.isEmpty)

        let show = MediaItem(type: .show, ids: ExternalIDs(tmdb: 1396, imdb: "tt0903747"), title: "Breaking Bad", releaseDate: FlowDate.parse("2008-01-20"))
        let episode = Episode(showTMDB: 1396, season: 1, number: 1, title: "Pilot")
        let episodeSources = try await client.sources(for: PlaybackRequest(item: show, episode: episode))
        print("episode sources:", episodeSources.count, episodeSources.prefix(3).map { "\($0.traits.resolution.label) → \($0.location.playableURL?.host ?? "-")" })
    }
}

final class JellyfinQueryTests: XCTestCase {
    func testEmptyGlobalQuerySearchesViewsConcurrentlyAndRetriesTransientErrors() async throws {
        actor Views: HTTPTransport {
            var calls: [String: Int] = [:]
            var active = 0
            var peak = 0
            func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
                let url = request.url!
                var status = 200
                var body = #"{"Items":[]}"#
                if url.lastPathComponent == "Views" {
                    body = #"{"Items":[{"Id":"a"},{"Id":"b"},{"Id":"c"},{"Id":"d"},{"Id":"e"}]}"#
                } else if let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "ParentId" })?.value {
                    calls[id, default: 0] += 1
                    active += 1
                    peak = max(peak, active)
                    defer { active -= 1 }
                    try await Task.sleep(nanoseconds: 10_000_000)
                    if id == "a", calls[id] == 1 { status = 503 }
                    else if id == "c" { status = 403 }
                    else { body = #"{"Items":[{"Id":"\#(id)"}]}"# }
                }
                return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
            }
        }
        let views = Views()
        let config = MediaServerConfig(kind: .jellyfin, name: "Test", baseURL: URL(string: "https://jf.example")!, userID: "u", accessToken: "t")
        let client = JellyfinClient(config: config, deviceID: "d", http: HTTPClient(transport: views))
        let result = try await client.queryItems(["Recursive": "true", "Limit": "3"])
        let peak = await views.peak
        let calls = await views.calls
        XCTAssertEqual(peak, 3)
        XCTAssertEqual(calls, ["a": 2, "b": 1, "c": 1, "d": 1, "e": 1])
        XCTAssertEqual(result.Items.map(\.Id), ["a", "b", "d"])
    }
}

final class JellyfinNamingTests: XCTestCase {
    func testFileNamedItemsGetCleanTitles() {
        let config = MediaServerConfig(kind: .jellyfin, name: "Test", baseURL: URL(string: "https://jf.example")!, userID: "u", accessToken: "t")
        let client = JellyfinClient(config: config, deviceID: "d")
        let named = JellyfinClient.ItemDTO(Id: "1", Name: "Resident Evil (2026) WEBDL-1080p.mp4", kind: "Movie")
        let item = client.serverItem(named)
        XCTAssertEqual(item?.title, "Resident Evil")
        XCTAssertEqual(item?.year, 2026)
        XCTAssertNil(client.serverItem(JellyfinClient.ItemDTO(Id: "2", Name: "Primetime 2026.1080p.HQ Pre.Multi.AAC 2.0.x264.exe", kind: "Movie")))
    }

    func testAnAddOnLinkTakesItsFileNameFromTheLinkOrTheDescription() {
        // A plain file keeps its own name.
        XCTAssertEqual(JellyfinClient.fileName(path: "/media/Movies/Dune (2021).mkv", name: nil), "Dune (2021).mkv")
        // An opaque add-on link that names its file.
        XCTAssertEqual(JellyfinClient.fileName(path: "https://addon.example.com/playback/x1y2z3?name=Dune+2021.1080p.mkv", name: nil),
                       "Dune 2021.1080p.mkv")
        // An opaque link without one: the add-on's description gives it after 📄, on its own line or after " | ".
        XCTAssertEqual(JellyfinClient.fileName(path: "https://addon.example.com/playback/x1y2z3",
                                               name: "[RD⚡] Addon 1080p\n📄 Dune 1080.mkv\n🌎"), "Dune 1080.mkv")
        XCTAssertEqual(JellyfinClient.fileName(path: "https://addon.example.com/playback/x1y2z3",
                                               name: "[RD⚡] Addon 1080p | 📄 Dune 1080.mkv | 🌎"), "Dune 1080.mkv")
        // Nothing to go on.
        XCTAssertNil(JellyfinClient.fileName(path: "https://addon.example.com/playback/x1y2z3", name: "Addon 1080p"))
        // A code with a dot in it is no name, wherever the dot falls; the description's own line still is.
        let code = "T-" + String(repeating: "aB3_x", count: 20) + ".IvmXHnscLHyGoCrxmk"
        XCTAssertNil(JellyfinClient.fileName(path: "https://addon.example.com/playback/" + code, name: "Addon 1080p"))
        XCTAssertEqual(JellyfinClient.fileName(path: "https://addon.example.com/playback/" + code, name: "Addon\n📄 Dune.2021.mkv"), "Dune.2021.mkv")
        XCTAssertEqual(JellyfinClient.fileName(path: "/media/" + String(repeating: "a", count: 40) + ".mkv", name: nil), String(repeating: "a", count: 40) + ".mkv")
    }
}

final class PlayableAudioRankingTests: XCTestCase {
    func testSourcesLedByDTSComeLast() {
        func source(_ id: String, _ text: String) -> StreamSource {
            StreamSource(id: id, category: .addons, providerID: "a", providerName: "A", title: text, location: .url(URL(string: "https://x.test/\(id)")!, headers: [:]),
                         traits: StreamParser.parse(text, nil))
        }
        let sources = [
            source("remux", "1080p BLURAY REMUX\nDTS-HD MA • DD\n12.6 GB"),
            source("truehd", "2160p REMUX\nTrueHD Atmos 7.1\n60 GB"),
            source("web", "1080p WEB-DL\nDD+\n6.5 GB"),
            source("aac", "720p WEBRip\nAAC 2.0\n1.2 GB"),
        ]
        var settings = SourceSettings()
        XCTAssertEqual(SourceRanker.rank(sources, settings: settings, resolutionCap: .uhd4k).map(\.id), ["web", "aac", "remux", "truehd"])
        XCTAssertEqual(SourceRanker.rank(sources, settings: settings, resolutionCap: .uhd4k, decodesLosslessAudio: true).map(\.id),
                       ["remux", "truehd", "web", "aac"], "Flow decodes DTS and TrueHD itself: no reason to demote them")
        settings.preferPlayableAudio = false
        XCTAssertEqual(SourceRanker.rank(sources, settings: settings, resolutionCap: .uhd4k).map(\.id), ["remux", "truehd", "web", "aac"])
    }

    func testAV1LastWhereItCantBeDecoded() {
        func source(_ id: String, _ text: String) -> StreamSource {
            StreamSource(id: id, category: .addons, providerID: "a", providerName: "A", title: text, location: .url(URL(string: "https://x.test/\(id)")!, headers: [:]),
                         traits: StreamParser.parse(text, nil))
        }
        let sources = [source("av1", "2160p WEB-DL AV1\nOpus"), source("hevc", "2160p WEB-DL HEVC\nDD+"), source("h264", "1080p WEB-DL x264\nAAC")]
        let settings = SourceSettings()
        XCTAssertEqual(SourceRanker.rank(sources, settings: settings, resolutionCap: .uhd4k).map(\.id), ["av1", "hevc", "h264"])
        XCTAssertEqual(SourceRanker.rank(sources, settings: settings, resolutionCap: .uhd4k, decodesAV1: false).map(\.id), ["hevc", "h264", "av1"])
    }
}

final class ChapterSkipTests: XCTestCase {
    func testAnimeChapters() {
        let chapters: [(title: String, start: Double)] = [("Prologue", 0), ("Opening", 95), ("Part A", 185), ("Part B", 800), ("Ending", 1290), ("Preview", 1380)]
        let segments = SkipSegmentResolver.fromChapters(chapters, duration: 1420)
        XCTAssertEqual(segments.map(\.kind), [.intro, .credits, .preview])
        XCTAssertEqual(segments.first?.start, 95)
        XCTAssertEqual(segments.first?.end, 185)
        XCTAssertEqual(segments.last?.end, 1420)
    }

    func testNamesAndLimits() {
        XCTAssertEqual(SkipSegmentResolver.kind(ofChapter: "Opening Credits"), .intro)
        XCTAssertEqual(SkipSegmentResolver.kind(ofChapter: "End Credits"), .credits)
        XCTAssertEqual(SkipSegmentResolver.kind(ofChapter: "Previously on..."), .recap)
        XCTAssertEqual(SkipSegmentResolver.kind(ofChapter: "OP"), .intro)
        XCTAssertNil(SkipSegmentResolver.kind(ofChapter: "Introduction"))
        XCTAssertNil(SkipSegmentResolver.kind(ofChapter: "Chapter 02"))
        // An "intro" chapter half an hour long is a mislabelled chapter, not an intro.
        XCTAssertTrue(SkipSegmentResolver.fromChapters([("Intro", 0), ("Main", 1800)], duration: 3600).isEmpty)
    }
}

final class LiveStreamURLTests: XCTestCase {
    func testCandidates() {
        let ts = URL(string: "http://panel.test:8080/live/user/pass/1234.ts?token=x")!
        XCTAssertEqual(LiveStreamURL.candidates(for: ts).map(\.absoluteString),
                       ["http://panel.test:8080/live/user/pass/1234.m3u8?token=x", ts.absoluteString])
        let bare = URL(string: "http://panel.test:8080/user/pass/1234")!
        XCTAssertEqual(LiveStreamURL.candidates(for: bare).map(\.absoluteString), [bare.absoluteString, bare.absoluteString + ".m3u8"])
        let hls = URL(string: "https://cdn.test/channel/index.m3u8")!
        XCTAssertEqual(LiveStreamURL.candidates(for: hls), [hls])
        let page = URL(string: "https://cdn.test/watch")!
        XCTAssertEqual(LiveStreamURL.candidates(for: page), [page])
    }

    func testPlaybackCandidatesKeepTheOriginalTransportStreamForTheBuiltInEngine() {
        let ts = URL(string: "https://panel.test/live/1234.ts?token=x")!
        let hls = URL(string: "https://panel.test/live/1234.m3u8?token=x")!
        XCTAssertEqual(LiveStreamURL.playbackCandidates(for: ts), [.native(hls), .builtIn(ts), .builtIn(hls)])
        XCTAssertEqual(LiveStreamURL.playbackCandidates(for: hls), [.native(hls), .builtIn(hls)])
        let rtsp = URL(string: "rtsp://camera.test/channel")!
        XCTAssertEqual(LiveStreamURL.playbackCandidates(for: rtsp), [.builtIn(rtsp)])
    }
}

final class ExternalPlayerTests: XCTestCase {
    let stream = URL(string: "https://cdn.test/play/Movie (2024).mkv?token=a&b=1")!

    func testLinksMatchWhatEachAppExpects() {
        // The stream URL already has %20 for the space; as a query value that becomes %2520.
        let encoded = "https%3A%2F%2Fcdn.test%2Fplay%2FMovie%2520(2024).mkv%3Ftoken%3Da%26b%3D1"
        XCTAssertEqual(ExternalPlayer.infuse.launchURL(for: stream)?.absoluteString, "infuse://x-callback-url/play?url=\(encoded)")
        XCTAssertEqual(ExternalPlayer.infuse.launchURL(for: stream, position: 754.6, filename: "Movie (2024).mkv")?.absoluteString,
                       "infuse://x-callback-url/play?url=\(encoded)&position=754&filename=Movie%20(2024).mkv")
        XCTAssertEqual(ExternalPlayer.vlc.launchURL(for: stream)?.absoluteString, "vlc-x-callback://x-callback-url/stream?url=\(encoded)")
        XCTAssertEqual(ExternalPlayer.outplayer.launchURL(for: URL(string: "https://cdn.test/a.mkv")!)?.absoluteString, "outplayer://cdn.test/a.mkv")
        XCTAssertEqual(ExternalPlayer.vidHub.launchURL(for: stream)?.absoluteString, "open-vidhub://x-callback-url/open?url=\(encoded)")
        XCTAssertEqual(ExternalPlayer.cineUltra.launchURL(for: stream)?.absoluteString, "cineultra://playback?url=\(encoded)")
        XCTAssertEqual(ExternalPlayer.moonPlayer.launchURL(for: URL(string: "https://cdn.test/a.mkv")!)?.absoluteString, "moonplayer://open?url=https://cdn.test/a.mkv")
        XCTAssertEqual(ExternalPlayer.iina.launchURL(for: stream)?.absoluteString, "iina://weblink?url=\(encoded)")
        XCTAssertNil(ExternalPlayer.none.launchURL(for: stream))
    }

    func testPlayersPerPlatform() {
        XCTAssertEqual(ExternalPlayer.available(on: .iOS).map(\.title),
                       ["Built-in Player", "Infuse", "VLC", "Outplayer", "SenPlayer", "VidHub", "CineUltra", "Moon Player"])
        XCTAssertEqual(ExternalPlayer.available(on: .macOS).map(\.title), ["Built-in Player", "Infuse", "VidHub", "IINA", "mpv"])
    }
}

/// Shows that are done with, however each service says so.
final class FinishedShowTests: XCTestCase {
    private let show = MediaKey(type: .show, tmdbID: 7)
    private func at(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: 1_000_000 + seconds) }
    private func place(_ season: Int, _ episode: Int, _ seconds: TimeInterval) -> PlaybackProgress {
        PlaybackProgress(key: show, episode: EpisodeRef(season: season, episode: episode), percent: 80, updatedAt: at(seconds))
    }

    func testAPlaceIsLeftBehindOnceItsEpisodeOrALaterOneIsWatched() {
        let state = ShowWatchState(key: show, watched: [EpisodeRef(season: 1, episode: 1), EpisodeRef(season: 1, episode: 3)], lastWatchedAt: at(10_000))
        XCTAssertTrue(ContinueWatchingBuilder.isLeftBehind(place(1, 3, 5_000), show: state, movieWatchedAt: nil), "watched since")
        XCTAssertTrue(ContinueWatchingBuilder.isLeftBehind(place(1, 3, 10_300), show: state, movieWatchedAt: nil), "saved moments after the mark")
        XCTAssertTrue(ContinueWatchingBuilder.isLeftBehind(place(1, 2, 5_000), show: state, movieWatchedAt: nil), "skipped past")
        XCTAssertFalse(ContinueWatchingBuilder.isLeftBehind(place(1, 4, 5_000), show: state, movieWatchedAt: nil), "still to be seen")
        XCTAssertFalse(ContinueWatchingBuilder.isLeftBehind(place(1, 3, 20_000), show: state, movieWatchedAt: nil), "a second viewing")
        XCTAssertFalse(ContinueWatchingBuilder.isLeftBehind(place(1, 3, 5_000), show: nil, movieWatchedAt: nil))
        let over = ShowWatchState(key: show, lastWatchedAt: at(10_000), isOver: true)
        XCTAssertTrue(ContinueWatchingBuilder.isLeftBehind(place(1, 4, 5_000), show: over, movieWatchedAt: nil))
        let film = PlaybackProgress(key: MediaKey(type: .movie, tmdbID: 1), percent: 85, updatedAt: at(0))
        XCTAssertTrue(ContinueWatchingBuilder.isLeftBehind(film, show: nil, movieWatchedAt: at(100)))
        XCTAssertFalse(ContinueWatchingBuilder.isLeftBehind(film, show: nil, movieWatchedAt: at(-5_000)), "seen before, and started again")
        XCTAssertFalse(ContinueWatchingBuilder.isLeftBehind(film, show: nil, movieWatchedAt: nil))
    }

    func testAShowThatIsOverHasNoNextEpisode() {
        let aired = [EpisodeRef(season: 1, episode: 1), EpisodeRef(season: 1, episode: 2)]
        XCTAssertNil(ShowWatchState(key: show, isOver: true).nextUp(aired: aired))
        XCTAssertEqual(ShowWatchState(key: show, watched: [aired[0]], isOver: false).nextUp(aired: aired), aired[1])
    }

    func testSimklSaysWhichShowsAreOver() async throws {
        let stub = StubTransport().onSimklLibrary().on("GET", "/sync/all-items/shows", json: """
        {"shows":[{"status":"completed","last_watched_at":"2026-12-01T10:00:00Z","show":{"ids":{"tmdb":"1"}}},
                  {"status":"dropped","show":{"ids":{"tmdb":"2"}}},{"status":"hold","show":{"ids":{"tmdb":"3"}}},
                  {"status":"watching","show":{"ids":{"tmdb":"4"}},"seasons":[{"number":1,"episodes":[{"number":1}]}]},{"show":{"ids":{"tmdb":"5"}}}]}
        """)
        let client = SimklClient(clientID: "c", token: OAuthToken(accessToken: "t"), http: HTTPClient(transport: stub))
        let over = Dictionary(uniqueKeysWithValues: try await client.watchedShows().map { ($0.key.tmdbID, $0.isOver) })
        XCTAssertEqual(over, [1: true, 2: true, 3: true, 4: false, 5: nil])
    }

    func testTraktsDroppedShowsAreOverUntilWatchedAgain() async throws {
        let stub = StubTransport()
        stub.on("GET", "/sync/watched/shows", json: """
        [{"last_watched_at":"2026-11-01T10:00:00.000Z","show":{"title":"A","ids":{"trakt":1,"tmdb":1}},"seasons":[{"number":1,"episodes":[{"number":1}]}]},
         {"last_watched_at":"2026-12-10T10:00:00.000Z","show":{"title":"B","ids":{"trakt":2,"tmdb":2}},"seasons":[{"number":1,"episodes":[{"number":1}]}]},
         {"last_watched_at":"2026-11-01T10:00:00.000Z","show":{"title":"C","ids":{"trakt":3,"tmdb":3}},"seasons":[{"number":1,"episodes":[{"number":1}]}]}]
        """)
        stub.on("GET", "/users/hidden/dropped", json: """
        [{"hidden_at":"2026-12-01T10:00:00.000Z","type":"show","show":{"title":"A","ids":{"trakt":1,"tmdb":1}}},
         {"hidden_at":"2026-12-01T10:00:00.000Z","type":"show","show":{"title":"B","ids":{"trakt":2,"tmdb":2}}}]
        """)
        let client = TraktClient(clientID: "c", clientSecret: "s", token: OAuthToken(accessToken: "t"), http: HTTPClient(transport: stub))
        let over = Dictionary(uniqueKeysWithValues: try await client.watchedShows().map { ($0.key.tmdbID, $0.isOver) })
        XCTAssertEqual(over, [1: true, 2: nil, 3: nil], "B was picked up again, and the list of hidden shows that failed changes nothing")
    }
}

/// Simkl's favourites, as its documentation of December 2026 shows them.
final class SimklFavouriteTests: XCTestCase {
    private func client(_ stub: StubTransport) -> SimklClient {
        SimklClient(clientID: "c", token: OAuthToken(accessToken: "t"), http: HTTPClient(transport: stub))
    }

    func testFavouritesComeFromTheFavouriteListsAlone() async throws {
        let stub = StubTransport().onSimklLibrary()
        stub.on("GET", "/users/settings", json: #"{"user":{"name":"A"},"account":{"id":42}}"#)
        stub.on("GET", "/lists/user/42", json: """
        {"lists":[{"id":1,"type":"favorite","media_type":"movies","updated_at":"2026-12-01T00:00:00Z"},{"id":2,"type":"favorite","media_type":"tv"},
                  {"id":3,"type":"regular","media_type":"tv"},{"id":4,"type":"favorite","media_type":"anime"}]}
        """)
        stub.on("GET", "/lists/1", json: #"{"items":[{"ids":{"tmdb":"693134"}},{"ids":{"simkl_id":9}}]}"#)
        stub.on("GET", "/lists/2", json: #"{"items":[{"ids":{"tmdb":"1396"}}]}"#)
        stub.on("GET", "/lists/4", json: #"{"items":[{"anime_type":"movie","ids":{"tmdb":"129"}},{"anime_type":"tv","ids":{"tmdb":"1429"}}]}"#)
        let keys = try await client(stub).favourites().map(\.key)
        XCTAssertEqual(keys, [MediaKey(type: .movie, tmdbID: 693134), MediaKey(type: .show, tmdbID: 1396), MediaKey(type: .movie, tmdbID: 129), MediaKey(type: .show, tmdbID: 1429)])
    }

    func testAFreeAccountIsToldWhy() async {
        let stub = StubTransport().onSimklLibrary()
        stub.on("GET", "/users/settings", json: #"{"account":{"id":42}}"#)
        stub.on("GET", "/lists/user/42", json: #"{"lists":[{"id":1,"type":"favorite","media_type":"movies"}]}"#)
        stub.on("GET", "/lists/1", json: #"{"message":"Custom list items are available to Simkl PRO and VIP members only."}"#)
        stub.on("POST", "/lists/favorites", status: 403, json: #"{"error":"premium_only"}"#)
        stub.on("POST", "/lists/favorites/remove", status: 403, json: #"{"error":"insufficient_scope"}"#)
        let film = MediaItem(type: .movie, ids: ExternalIDs(tmdb: 1), title: "Film")
        do { _ = try await client(stub).favourites(); XCTFail("expected an error") } catch { XCTAssertEqual(error as? FlowError, .unsupported(SimklClient.favouritesNeedPro)) }
        do { try await client(stub).setFavourite(film, true); XCTFail("expected an error") } catch { XCTAssertEqual(error as? FlowError, .unsupported(SimklClient.favouritesNeedPro)) }
        do { try await client(stub).setFavourite(film, false); XCTFail("expected an error") } catch { XCTAssertTrue(error.localizedDescription.contains("Sign in to Simkl again")) }
    }

    func testAFavouriteIsSentWithItsIds() async throws {
        let stub = StubTransport().on("POST", "/lists/favorites", json: "{}")
        try await client(stub).setFavourite(MediaItem(type: .show, ids: ExternalIDs(tmdb: 1396), title: "Breaking Bad"), true)
        let sent = StubTransport.body(try XCTUnwrap(stub.requests.first))
        XCTAssertEqual((sent["shows"] as? [[String: Any]])?.count, 1)
    }
}
