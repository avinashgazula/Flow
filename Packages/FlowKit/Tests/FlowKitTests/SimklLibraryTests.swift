import XCTest
@testable import FlowKit

/// A sync asks Simkl what changed, and reads that alone. An app that downloads whole libraries again and again is turned off.
final class SimklLibraryTests: XCTestCase {
    private final class Kept: @unchecked Sendable { var library: SimklLibrary?; var saves = 0 }

    private let kept = Kept()

    /// As the app makes it at each launch: with what the last one kept.
    private func client(_ stub: StubTransport, token: String = "t") -> SimklClient {
        let kept = self.kept
        return SimklClient(clientID: "c", token: OAuthToken(accessToken: token), http: HTTPClient(transport: stub),
                           recall: { kept.library }, remember: { kept.library = $0; kept.saves += 1 })
    }

    private static let first = """
    {"all":"2026-12-01T00:00:00Z","settings":{"all":"s1"},"tv_shows":{"all":"a","watching":"w1","removed_from_list":"r1","playback":"p1","rated_at":"x"},
     "anime":{"playback":"p1"},"movies":{"all":"a","completed":"c1","removed_from_list":"r1","playback":"p1"},"custom_lists":{"lists":{"all":"l1"}}}
    """

    private func account() -> StubTransport {
        let stub = StubTransport().onSimklLibrary(activities: Self.first)
        stub.on("GET", "/users/settings", json: #"{"user":{"name":"alex"},"account":{"id":42}}"#)
        stub.on("GET", "/sync/all-items/shows", json: """
        {"shows":[{"status":"watching","last_watched_at":"2026-11-02T00:00:00Z","show":{"ids":{"simkl":11,"tmdb":"1399"}},
                   "seasons":[{"number":1,"episodes":[{"number":1,"watched_at":"2026-11-02T00:00:00Z"}]}]},
                  {"status":"plantowatch","show":{"ids":{"simkl":12,"tmdb":1396}}}]}
        """)
        stub.on("GET", "/sync/all-items/movies", json: #"{"movies":[{"status":"completed","last_watched_at":"2026-11-01T00:00:00Z","movie":{"ids":{"simkl":21,"tmdb":603}}}]}"#)
        return stub
    }

    private func refresh(_ simkl: SimklClient) async throws {
        async let places = simkl.playbackProgress(), films = simkl.watchedMovies(), shows = simkl.watchedShows()
        async let history = simkl.history(limit: 100), profile = simkl.profile(), list = simkl.watchlist()
        _ = try await (places, films, shows, history, profile, list)
    }

    private func asked(_ stub: StubTransport, since count: Int = 0) -> [String] { stub.requests.dropFirst(count).compactMap { $0.url?.path } }

    func testTheFirstRefreshReadsEachPartOnce() async throws {
        let stub = account()
        try await refresh(client(stub))
        XCTAssertEqual(asked(stub), ["/sync/activities", "/sync/all-items/shows", "/sync/all-items/movies", "/sync/playback", "/users/settings"])
        XCTAssertEqual(kept.library?.account, 42)
    }

    func testNothingNewIsOneRequestAlsoAfterAnotherLaunch() async throws {
        try await refresh(client(account()))
        let stub = account(), again = client(stub), saves = kept.saves
        try await refresh(again)
        XCTAssertEqual(asked(stub), ["/sync/activities"])
        XCTAssertEqual(kept.saves, saves)
        let films = try await again.watchedMovies(), shows = try await again.watchedShows(), history = try await again.history(limit: 10)
        XCTAssertEqual(films, [603])
        XCTAssertEqual(Set(shows.map(\.key.tmdbID)), [1399, 1396])
        XCTAssertEqual(history.map(\.key.tmdbID), [1399, 603])
        XCTAssertEqual(asked(stub), ["/sync/activities"], "one refresh is one look")
    }

    func testOnlyWhatMovedIsReadFromThatMomentOn() async throws {
        try await refresh(client(account()))
        let stub = account()
        stub.on("GET", "/sync/activities", json: Self.first.replacingOccurrences(of: "2026-12-01T00:00:00Z", with: "2026-12-02T00:00:00Z").replacingOccurrences(of: "w1", with: "w2"))
        stub.on("GET", "/sync/all-items/shows", query: ["date_from="], json: """
        {"shows":[{"status":"watching","show":{"ids":{"simkl":11,"tmdb":1399}},"seasons":[{"number":1,"episodes":[{"number":1},{"number":2}]}]}]}
        """)
        let simkl = client(stub), shows = try await simkl.watchedShows(), list = try await simkl.watchlist()
        XCTAssertEqual(asked(stub), ["/sync/activities", "/sync/all-items/shows"])
        XCTAssertEqual(StubTransport.query(stub.requests[1])["date_from"], "2026-12-01T00:00:00Z", "exactly as Simkl gave it")
        XCTAssertEqual(shows.first { $0.key.tmdbID == 1399 }?.watched.count, 2)
        XCTAssertEqual(list.map(\.key.tmdbID), [1396], "what didn't change is still there")
    }

    func testARatingOrAPlaceDoesNotReadTheLists() async throws {
        try await refresh(client(account()))
        let stub = account()
        stub.on("GET", "/sync/activities", json: Self.first.replacingOccurrences(of: "2026-12-01T00:00:00Z", with: "later")
            .replacingOccurrences(of: #""rated_at":"x""#, with: #""rated_at":"y""#).replacingOccurrences(of: #""playback":"p1","rated"#, with: #""playback":"p2","rated"#))
        stub.on("GET", "/sync/playback", json: #"[{"id":1,"type":"movie","progress":40,"movie":{"ids":{"tmdb":13}}}]"#)
        let places = try await client(stub).playbackProgress()
        XCTAssertEqual(places.map(\.key.tmdbID), [13])
        XCTAssertEqual(asked(stub), ["/sync/activities", "/sync/playback"])
    }

    func testATitleTakenOffTheListsLeaves() async throws {
        try await refresh(client(account()))
        let gone = Self.first.replacingOccurrences(of: "2026-12-01T00:00:00Z", with: "later").replacingOccurrences(of: #""w1","removed_from_list":"r1""#, with: #""w1","removed_from_list":"r2""#)
        let unreadable = account().on("GET", "/sync/activities", json: gone).on("GET", "/sync/all-items/shows", query: ["simkl_ids_only"], json: #"{"shows":[{"odd":1}]}"#)
        do { _ = try await client(unreadable).watchedShows(); XCTFail("expected an error") } catch {}
        XCTAssertEqual(kept.library?.shows.count, 2, "an answer that can't be read isn't an empty library")
        let stub = account().on("GET", "/sync/activities", json: gone)
        stub.on("GET", "/sync/all-items/shows", query: ["simkl_ids_only"], json: #"{"shows":[{"show":{"ids":{"simkl":11}}}]}"#)
        let shows = try await client(stub).watchedShows()
        XCTAssertEqual(shows.map(\.key.tmdbID), [1399])
        XCTAssertEqual(asked(stub), ["/sync/activities", "/sync/all-items/shows"])
    }

    func testA200ThatMakesNoSenseKeepsTheLibraryAndWhereItHadGotTo() async throws {
        try await refresh(client(account()))
        let before = kept.library
        let changed = Self.first.replacingOccurrences(of: "2026-12-01T00:00:00Z", with: "later")
            .replacingOccurrences(of: #""w1","removed_from_list":"r1""#, with: #""w2","removed_from_list":"r1""#)
            .replacingOccurrences(of: #""c1","removed_from_list":"r1","playback":"p1""#, with: #""c2","removed_from_list":"r2","playback":"p2""#)
        for nonsense in [#"{"unexpected":true}"#, #"{"error":"x"}"#, #""busy""#, "7", "[1]", #"{"shows":"x","movies":"x"}"#] {
            for path in ["/sync/activities", "/sync/all-items/shows", "/sync/all-items/movies"] {
                let stub = account().on("GET", "/sync/activities", json: changed).on("GET", path, json: nonsense)
                do { _ = try await client(stub).watchedShows(); XCTFail("\(path) took \(nonsense)") } catch {}
                XCTAssertEqual(kept.library, before, "\(path) \(nonsense)")
            }
        }
        for nonsense in [#"{"unexpected":true}"#, #""busy""#, "[1]"] {
            let stub = account().on("GET", "/sync/activities", json: changed).on("GET", "/sync/playback", json: nonsense)
            do { _ = try await client(stub).watchedShows(); XCTFail("playback took \(nonsense)") } catch {}
            XCTAssertEqual(kept.library, before)
        }
    }

    func testEachWaySimklSaysALibraryIsEmpty() async throws {
        let gone = Self.first.replacingOccurrences(of: "2026-12-01T00:00:00Z", with: "later").replacingOccurrences(of: #""c1","removed_from_list":"r1""#, with: #""c1","removed_from_list":"r2""#)
        for empty in ["null", "{}", "[]", #"{"movies":[]}"#, #"{"movies":null}"#, #"{"anime":[]}"#] {
            kept.library = nil
            try await refresh(client(account()))
            XCTAssertEqual(kept.library?.films.count, 1)
            _ = try await client(account().on("GET", "/sync/activities", json: gone).on("GET", "/sync/all-items/movies", json: empty)).watchedShows()
            XCTAssertEqual(kept.library?.films.count, 0, empty)
            XCTAssertEqual(kept.library?.shows.count, 2)
        }
    }

    func testAPartThatFailedIsAskedForAgainFromTheSameMoment() async throws {
        try await refresh(client(account()))
        let moved = Self.first.replacingOccurrences(of: "2026-12-01T00:00:00Z", with: "2026-12-02T00:00:00Z").replacingOccurrences(of: "c1", with: "c2")
        let broken = account().on("GET", "/sync/activities", json: moved).on("GET", "/sync/all-items/movies", status: 503)
        do { _ = try await client(broken).watchedMovies(); XCTFail("expected an error") } catch {}
        let stub = account().on("GET", "/sync/activities", json: moved)
        stub.on("GET", "/sync/all-items/movies", query: ["date_from="], json: #"{"movies":[{"status":"completed","movie":{"ids":{"simkl":22,"tmdb":13}}}]}"#)
        let films = try await client(stub).watchedMovies()
        XCTAssertEqual(films, [603, 13])
        XCTAssertEqual(StubTransport.query(stub.requests[1])["date_from"], "2026-12-01T00:00:00Z")
    }

    func testARenewedSignInKeepsTheLibraryAndAnotherPersonsDoesNot() async throws {
        try await refresh(client(account()))
        let renewed = account()
        _ = try await client(renewed, token: "t2").watchedShows()
        XCTAssertEqual(asked(renewed), ["/sync/activities", "/users/settings"])
        let other = account().on("GET", "/users/settings", json: #"{"account":{"id":7}}"#).on("GET", "/sync/all-items/shows", json: "null")
        let shows = try await client(other, token: "t3").watchedShows()
        XCTAssertTrue(shows.isEmpty)
        await client(other).signOut()
        XCTAssertNil(kept.library)
    }

    func testAChangeSentFromHereIsLookedForAgain() async throws {
        let stub = account().on("POST", "/sync/history"), simkl = client(stub)
        try await refresh(simkl)
        let before = stub.requests.count
        try await simkl.markWatched(MediaItem(type: .movie, ids: ExternalIDs(tmdb: 13), title: "Film"), episodes: nil, at: Date())
        _ = try await simkl.watchedMovies()
        XCTAssertEqual(asked(stub, since: before), ["/sync/history", "/sync/activities"])
    }

    func testOnceTheDaysAllowanceIsUsedNothingMoreIsAsked() async throws {
        let stub = account().on("GET", "/sync/activities", status: 429, json: #"{"error":"user_limit_exceeded"}"#, headers: ["Retry-After": "7200"])
        let simkl = client(stub)
        for _ in 0..<3 {
            do { try await refresh(simkl); XCTFail("expected an error") } catch {
                guard case FlowError.rateLimited(let wait?)? = error as? FlowError else { return XCTFail("\(error)") }
                XCTAssertGreaterThan(wait, 7000)
                XCTAssertEqual(error.localizedDescription, "Too many requests for today. Try again in 2 hours.")
            }
        }
        do { try await simkl.markWatched(MediaItem(type: .movie, ids: ExternalIDs(tmdb: 13), title: "Film"), episodes: nil, at: Date()); XCTFail("expected an error") } catch {
            XCTAssertTrue(TrackingOutbox.waits(for: error), "it is kept, and goes later")
        }
        XCTAssertEqual(stub.requests.count, 1)
    }

    func testTooMuchAtOnceIsOverInASecond() async throws {
        let stub = account().on("GET", "/sync/activities", status: 429, json: #"{"error":"rate_limit"}"#)
        let simkl = client(stub)
        do { _ = try await simkl.watchedMovies(); XCTFail("expected an error") } catch {}
        stub.on("GET", "/sync/activities", json: Self.first)
        let films = try await simkl.watchedMovies()
        XCTAssertEqual(films, [603])
    }

    func testALibraryTooLargeForOneAnswerIsReadOneListAtATime() async throws {
        let stub = account().on("GET", "/sync/all-items/shows", status: 400, json: #"{"error":"max_items","code":400,"message":"Too many episodes"}"#)
        for (list, id) in [("watching", 1), ("plantowatch", 2), ("hold", 3), ("completed", 4), ("dropped", 5)] {
            stub.on("GET", "/sync/all-items/shows/\(list)", json: #"{"shows":[{"status":"\#(list)","show":{"ids":{"simkl":\#(id),"tmdb":\#(id)}}}]}"#)
        }
        let shows = try await client(stub).watchedShows()
        XCTAssertEqual(Set(shows.map(\.key.tmdbID)), [1, 2, 3, 4, 5])
    }

    func testWhatIsKeptReadsBackTheSame() async throws {
        try await refresh(client(account()))
        let library = try XCTUnwrap(kept.library)
        XCTAssertEqual(try JSONDecoder().decode(SimklLibrary.self, from: JSONEncoder().encode(library)), library)
    }
}
