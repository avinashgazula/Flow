import XCTest
@testable import FlowKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Simkl, MDBList and PublicMetaDB through a scripted transport.
final class SimklClientTests: XCTestCase {
    private let movie = MediaItem(type: .movie, ids: ExternalIDs(tmdb: 603, imdb: "tt0133093"), title: "The Matrix", releaseDate: FlowDate.parse("1999-03-31"))
    private let show = MediaItem(type: .show, ids: ExternalIDs(tmdb: 1399, tvdb: 121361), title: "Game of Thrones")

    private func client(_ stub: StubTransport, token: OAuthToken? = OAuthToken(accessToken: "AT"), clientID: String = "CID",
                        onToken: @escaping @Sendable (OAuthToken?) -> Void = { _ in }) -> SimklClient {
        SimklClient(clientID: clientID, token: token, http: HTTPClient(transport: stub), onTokenChange: onToken)
    }

    func testRequestsCarryTheClientIDAndBearerToken() async throws {
        let stub = StubTransport().onSimklLibrary().on("GET", "/users/settings", json: #"{"user":{"name":"alex","avatar":"https://a.example.com/x.png"}}"#)
        let profile = try await client(stub).profile()
        XCTAssertEqual(profile?.username, "alex")
        XCTAssertEqual(profile?.avatarURL?.absoluteString, "https://a.example.com/x.png")
        let r = try XCTUnwrap(stub.requests.first)
        XCTAssertEqual(r.value(forHTTPHeaderField: "Authorization"), "Bearer AT")
        XCTAssertEqual(r.value(forHTTPHeaderField: "simkl-api-key"), "CID")
        XCTAssertEqual(StubTransport.query(r)["client_id"], "CID")
        XCTAssertEqual(r.url?.host, "api.simkl.com")
        XCTAssertEqual(StubTransport.query(r)["app-name"], "marquee", "Simkl asks each app to say which it is")
        XCTAssertNotNil(StubTransport.query(r)["app-version"])
    }

    func testMissingCredentialsFailBeforeAnythingIsSent() async {
        let stub = StubTransport()
        do { _ = try await client(stub, clientID: "").profile(); XCTFail("expected an error") } catch {
            XCTAssertEqual(error as? FlowError, .missingCredential("Simkl client ID"))
        }
        do { _ = try await client(stub, token: nil).profile(); XCTFail("expected an error") } catch {
            XCTAssertEqual(error as? FlowError, .unauthorized)
        }
        XCTAssertTrue(stub.requests.isEmpty)
    }

    func testPinSignInStoresAndReportsTheToken() async throws {
        let stub = StubTransport()
        stub.on("GET", "/oauth/pin", json: #"{"user_code":"AB12C","verification_url":"https://simkl.com/pin/","expires_in":900,"interval":5}"#)
        stub.on("GET", "/oauth/pin/AB12C", json: #"{"result":"OK","access_token":"new-token"}"#)
        final class Box: @unchecked Sendable { var token: OAuthToken? }
        let box = Box()
        let simkl = client(stub, token: nil) { box.token = $0 }
        let code = try await simkl.startDeviceAuth()
        XCTAssertEqual(code.userCode, "AB12C")
        XCTAssertEqual(code.verificationURL.absoluteString, "https://simkl.com/pin/")
        XCTAssertEqual(code.interval, 5)
        XCTAssertNil(stub.requests[0].value(forHTTPHeaderField: "Authorization"), "the PIN request is made before there is a token")
        let token = try await simkl.pollDeviceToken(code)
        XCTAssertEqual(token.accessToken, "new-token")
        XCTAssertEqual(box.token?.accessToken, "new-token")
        await simkl.signOut()
        XCTAssertNil(box.token)
    }

    func testExpiredPinTimesOutWithoutPolling() async {
        let stub = StubTransport()
        let code = DeviceCode(deviceCode: "X", userCode: "X", verificationURL: URL(string: "https://simkl.com/pin")!, expiresIn: 0, interval: 5)
        do { _ = try await client(stub, token: nil).pollDeviceToken(code); XCTFail("expected a timeout") } catch {
            XCTAssertEqual(error as? FlowError, .timedOut)
        }
        XCTAssertTrue(stub.requests.isEmpty)
    }

    // MARK: OAuth 2.0 apps (device flow)

    private let oauth2Only = #"{"error":"unauthorized_client","code":400,"message":"This client_id is an OAuth 2.0 app: use POST \/oauth2\/device instead of \/oauth\/pin"}"#
    private let deviceStart = #"{"device_code":"dev-code-0123","user_code":"ZZ9Z-0AB1","verification_uri":"https://simkl.com/pin","verification_uri_complete":"https://simkl.com/pin?user_code=ZZ9Z-0AB1","expires_in":900,"interval":5}"#

    /// A client that never really waits, recording how long it was asked to.
    private func quick(_ stub: StubTransport, token: OAuthToken? = nil, waits: WaitLog = WaitLog(), onToken: @escaping @Sendable (OAuthToken?) -> Void = { _ in }) -> SimklClient {
        SimklClient(clientID: "CID", token: token, http: HTTPClient(transport: stub), onTokenChange: onToken, pause: { waits.add($0) })
    }

    final class WaitLog: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [TimeInterval] = []
        func add(_ v: TimeInterval) { lock.lock(); values.append(v); lock.unlock() }
        var all: [TimeInterval] { lock.lock(); defer { lock.unlock() }; return values }
    }

    private func body(_ r: URLRequest) throws -> [String: String] {
        try JSONDecoder().decode([String: String].self, from: try XCTUnwrap(r.httpBody))
    }

    func testAnOAuth2AppIsSentToTheDeviceFlow() async throws {
        let stub = StubTransport()
        stub.on("GET", "/oauth/pin", status: 400, json: oauth2Only)
        stub.on("POST", "/oauth2/device", json: deviceStart)
        let code = try await quick(stub).startDeviceAuth()
        XCTAssertEqual(code.deviceCode, "dev-code-0123")
        XCTAssertEqual(code.userCode, "ZZ9Z-0AB1")
        XCTAssertEqual(code.verificationURL.absoluteString, "https://simkl.com/pin?user_code=ZZ9Z-0AB1")
        XCTAssertEqual(code.interval, 5)
        XCTAssertTrue(SimklClient.usesDeviceFlow(code))
        XCTAssertEqual(stub.requests.map { "\($0.httpMethod ?? "") \($0.url?.path ?? "")" }, ["GET /oauth/pin", "POST /oauth2/device"])
        XCTAssertEqual(try body(stub.requests[1]), ["client_id": "CID", "scope": "media:read media:write"])
        XCTAssertNil(stub.requests[1].value(forHTTPHeaderField: "Authorization"))
    }

    func testAPinCodeIsNotMistakenForADeviceCode() {
        let pin = DeviceCode(deviceCode: "AB12C", userCode: "AB12C", verificationURL: URL(string: "https://simkl.com/pin")!, expiresIn: 900, interval: 5)
        XCTAssertFalse(SimklClient.usesDeviceFlow(pin))
    }

    func testTheSwitchAlsoWorksOnTheMessageAlone() async throws {
        let stub = StubTransport()
        stub.on("GET", "/oauth/pin", status: 400, json: #"{"message":"use POST /oauth2/device"}"#)
        stub.on("POST", "/oauth2/device", json: #"{"device_code":"dc","user_code":"U"}"#)
        let code = try await quick(stub).startDeviceAuth()
        XCTAssertEqual(code.verificationURL.absoluteString, "https://simkl.com/pin")
        XCTAssertEqual(code.expiresIn, 900)
    }

    func testAnotherPinErrorIsNotTakenForAnOAuth2App() async {
        let stub = StubTransport().on("GET", "/oauth/pin", status: 400, json: #"{"error":"invalid_request"}"#)
        do { _ = try await quick(stub).startDeviceAuth(); XCTFail("expected an error") } catch {
            XCTAssertEqual(error as? FlowError, .http(status: 400, body: #"{"error":"invalid_request"}"#))
        }
        XCTAssertEqual(stub.requests.count, 1)
    }

    func testARefusedClientIDSaysSo() async {
        let stub = StubTransport()
        stub.on("GET", "/oauth/pin", status: 400, json: oauth2Only)
        stub.on("POST", "/oauth2/device", status: 401, json: #"{"error":"invalid_client"}"#)
        do { _ = try await quick(stub).startDeviceAuth(); XCTFail("expected an error") } catch {
            XCTAssertEqual(error as? FlowError, .unsupported(SimklOAuth.clientIDRefused))
        }
    }

    func testDeviceFlowPollsUntilApprovedAndKeepsTheRefreshTokenAndExpiry() async throws {
        let stub = StubTransport()
        stub.on("GET", "/oauth/pin", status: 400, json: oauth2Only)
        stub.on("POST", "/oauth2/device", json: deviceStart)
        final class Count: @unchecked Sendable { var n = 0 }
        let count = Count()
        stub.on("POST", "/oauth2/token") { _ in
            count.n += 1
            if count.n < 3 { return (400, Data(#"{"error":"authorization_pending","error_description":"The user has not yet approved this device"}"#.utf8), [:]) }
            return (200, Data(#"{"access_token":"at","refresh_token":"rt","expires_in":3600,"token_type":"bearer"}"#.utf8), [:])
        }
        final class Box: @unchecked Sendable { var token: OAuthToken? }
        let box = Box(), waits = WaitLog()
        let simkl = quick(stub, waits: waits) { box.token = $0 }
        let code = try await simkl.startDeviceAuth()
        let token = try await simkl.pollDeviceToken(code)
        XCTAssertEqual(token.accessToken, "at")
        XCTAssertEqual(token.refreshToken, "rt")
        let expires = try XCTUnwrap(token.expiresAt)
        XCTAssertEqual(expires.timeIntervalSinceNow, 3600, accuracy: 30)
        XCTAssertEqual(box.token, token)
        XCTAssertEqual(waits.all, [5, 5])
        let poll = try XCTUnwrap(stub.requests.last)
        XCTAssertEqual(try body(poll), ["client_id": "CID", "device_code": "dev-code-0123", "grant_type": "urn:ietf:params:oauth:grant-type:device_code"])
    }

    func testDeviceFlowTokenNeedsOnlyAnAccessToken() async throws {
        let stub = StubTransport().on("POST", "/oauth2/token", json: #"{"access_token":"only"}"#)
        let code = DeviceCode(deviceCode: "dc", userCode: "U", verificationURL: URL(string: "https://simkl.com/pin")!, expiresIn: 60, interval: 5)
        let token = try await quick(stub).pollDeviceToken(code)
        XCTAssertEqual(token, OAuthToken(accessToken: "only"))
        XCTAssertEqual(SimklOAuth.token(from: Data(#"{"access_token":"x","expires_in":"120"}"#.utf8))?.expiresAt?.timeIntervalSinceNow ?? 0, 120, accuracy: 5)
        XCTAssertNil(SimklOAuth.token(from: Data(#"{"nothing":1}"#.utf8)))
    }

    func testSlowDownAddsFiveSeconds() async throws {
        let stub = StubTransport()
        final class Count: @unchecked Sendable { var n = 0 }
        let count = Count()
        stub.on("POST", "/oauth2/token") { _ in
            count.n += 1
            return count.n == 1 ? (400, Data(#"{"error":"slow_down"}"#.utf8), [:]) : (200, Data(#"{"access_token":"at"}"#.utf8), [:])
        }
        let waits = WaitLog()
        let code = DeviceCode(deviceCode: "dc", userCode: "U", verificationURL: URL(string: "https://simkl.com/pin")!, expiresIn: 60, interval: 5)
        _ = try await quick(stub, waits: waits).pollDeviceToken(code)
        XCTAssertEqual(waits.all, [10])
    }

    func testExpiredAndDeclinedCodesStopWithASentence() async {
        let code = DeviceCode(deviceCode: "dc", userCode: "U", verificationURL: URL(string: "https://simkl.com/pin")!, expiresIn: 60, interval: 5)
        for (error, words) in [("expired_token", SimklOAuth.codeExpired), ("access_denied", SimklOAuth.codeDeclined)] {
            let stub = StubTransport().on("POST", "/oauth2/token", status: 400, json: #"{"error":"\#(error)"}"#)
            do { _ = try await quick(stub).pollDeviceToken(code); XCTFail("expected an error") } catch let e {
                XCTAssertEqual(e as? FlowError, .unsupported(words))
            }
            XCTAssertEqual(stub.requests.count, 1)
        }
    }

    func testAnExpiredTokenIsRefreshedBeforeTheRequest() async throws {
        let stub = StubTransport().onSimklLibrary()
        stub.on("POST", "/oauth2/token", json: #"{"access_token":"new","expires_in":3600}"#)
        stub.on("GET", "/users/settings", json: #"{"user":{"name":"alex"}}"#)
        final class Box: @unchecked Sendable { var token: OAuthToken? }
        let box = Box()
        let old = OAuthToken(accessToken: "old", refreshToken: "rt", expiresAt: Date().addingTimeInterval(-10))
        let profile = try await quick(stub, token: old) { box.token = $0 }.profile()
        XCTAssertEqual(profile?.username, "alex")
        XCTAssertEqual(try body(stub.requests[0]), ["client_id": "CID", "grant_type": "refresh_token", "refresh_token": "rt"])
        XCTAssertEqual(stub.requests[1].value(forHTTPHeaderField: "Authorization"), "Bearer new")
        XCTAssertEqual(box.token?.accessToken, "new")
        XCTAssertEqual(box.token?.refreshToken, "rt", "an answer with no refresh token leaves the old one good")
    }

    func testATokenThatIsStillGoodOrCannotBeRefreshedIsLeftAlone() async throws {
        let stub = StubTransport().onSimklLibrary().on("GET", "/users/settings", json: #"{"user":{"name":"alex"}}"#)
        _ = try await quick(stub, token: OAuthToken(accessToken: "a", refreshToken: "rt", expiresAt: Date().addingTimeInterval(3600))).profile()
        _ = try await quick(stub, token: OAuthToken(accessToken: "b", refreshToken: nil, expiresAt: Date().addingTimeInterval(-10))).profile()
        XCTAssertEqual(stub.requests(path: "/users/settings").map { $0.value(forHTTPHeaderField: "Authorization") }, ["Bearer a", "Bearer b"])
        XCTAssertTrue(stub.requests(path: "/oauth2/token").isEmpty)
    }

    func testARefusedRefreshMeansSignedOut() async {
        for status in [400, 401] {
            let stub = StubTransport().on("POST", "/oauth2/token", status: status, json: #"{"error":"invalid_grant"}"#)
            let old = OAuthToken(accessToken: "old", refreshToken: "rt", expiresAt: Date().addingTimeInterval(-10))
            do { _ = try await quick(stub, token: old).profile(); XCTFail("expected an error") } catch {
                XCTAssertEqual(error as? FlowError, .unauthorized)
            }
            XCTAssertEqual(stub.requests.count, 1)
        }
    }

    func testPlaybackProgressSortsNewestFirstAndSkipsEntriesWithoutTMDb() async throws {
        let stub = StubTransport().onSimklLibrary().on("GET", "/sync/playback", json: """
        [{"id":"1","type":"movie","progress":42.5,"paused_at":"2026-01-01T10:00:00Z","movie":{"ids":{"tmdb":603}}},
         {"id":"2","type":"episode","progress":10,"paused_at":"2026-02-01T10:00:00Z","show":{"ids":{"tmdb":1399}},"episode":{"season":2,"number":3}},
         {"id":"3","type":"movie","progress":5,"movie":{"ids":{"imdb":"tt1"}}}]
        """)
        let progress = try await client(stub).playbackProgress()
        XCTAssertEqual(progress.map(\.remoteID), ["2", "1"])
        XCTAssertEqual(progress[0].key, MediaKey(type: .show, tmdbID: 1399))
        XCTAssertEqual(progress[0].episode, EpisodeRef(season: 2, episode: 3))
        XCTAssertEqual(progress[1].percent, 42.5)
        XCTAssertEqual(progress[1].updatedAt, FlowDate.parse("2026-01-01T10:00:00Z"))
    }

    func testRemovingAResumePointNeedsItsRemoteID() async throws {
        let stub = StubTransport().on("DELETE", "/sync/playback/77")
        let simkl = client(stub)
        try await simkl.removePlaybackProgress(PlaybackProgress(key: MediaKey(type: .movie, tmdbID: 1), percent: 5))
        XCTAssertTrue(stub.requests.isEmpty, "no remote id, nothing to delete")
        try await simkl.removePlaybackProgress(PlaybackProgress(key: MediaKey(type: .movie, tmdbID: 1), percent: 5, remoteID: "77"))
        XCTAssertEqual(stub.requests.first?.httpMethod, "DELETE")
    }

    func testHistoryMergesMoviesAndEpisodesNewestFirstWithinTheLimit() async throws {
        let stub = StubTransport().onSimklLibrary()
        stub.on("GET", "/sync/all-items/movies", json: #"{"movies":[{"status":"completed","movie":{"ids":{"tmdb":603}},"last_watched_at":"2026-03-01T00:00:00Z"},{"status":"completed","movie":{"ids":{"tmdb":1}}}]}"#)
        stub.on("GET", "/sync/all-items/shows", json: #"{"shows":[{"show":{"ids":{"tmdb":1399}},"seasons":[{"number":1,"episodes":[{"number":1,"watched_at":"2026-04-01T00:00:00Z"},{"number":2,"watched_at":"2026-02-01T00:00:00Z"}]}]}]}"#)
        let history = try await client(stub).history(limit: 2)
        XCTAssertEqual(history.map(\.watchedAt), [FlowDate.parse("2026-04-01T00:00:00Z")!, FlowDate.parse("2026-03-01T00:00:00Z")!])
        XCTAssertEqual(history[0].episode, EpisodeRef(season: 1, episode: 1))
        XCTAssertNil(history[1].episode)
    }

    func testWatchedMoviesAndShows() async throws {
        let stub = StubTransport().onSimklLibrary()
        stub.on("GET", "/sync/all-items/movies", json: """
        {"movies":[{"status":"completed","movie":{"ids":{"tmdb":603}}},{"status":"completed","movie":{"ids":{"tmdb":13}}},
                   {"status":"completed","movie":{"ids":{}}},{"status":"plantowatch","movie":{"ids":{"tmdb":7}}}]}
        """)
        stub.on("GET", "/sync/all-items/shows", json: #"{"shows":[{"show":{"ids":{"tmdb":1399}},"last_watched_at":"2026-04-01T00:00:00Z","seasons":[{"number":1,"episodes":[{"number":1},{"number":2}]},{"number":2,"episodes":[{"number":1}]}]}]}"#)
        let simkl = client(stub)
        let movies = try await simkl.watchedMovies()
        XCTAssertEqual(movies, [603, 13])
        let shows = try await simkl.watchedShows()
        XCTAssertEqual(shows.count, 1)
        XCTAssertEqual(shows[0].watched, [EpisodeRef(season: 1, episode: 1), EpisodeRef(season: 1, episode: 2), EpisodeRef(season: 2, episode: 1)])
        XCTAssertEqual(shows[0].lastWatchedAt, FlowDate.parse("2026-04-01T00:00:00Z"))
    }

    func testMarkingWatchedPostsIDsEpisodesAndTime() async throws {
        let stub = StubTransport().on("POST", "/sync/history").on("POST", "/sync/history/remove")
        let simkl = client(stub)
        let when = Date(timeIntervalSince1970: 1_700_000_000)
        try await simkl.markWatched(movie, episodes: nil, at: when)
        try await simkl.markWatched(show, episodes: [EpisodeRef(season: 1, episode: 2), EpisodeRef(season: 1, episode: 1), EpisodeRef(season: 2, episode: 5)], at: when)
        try await simkl.markUnwatched(movie, episodes: nil)

        let movieBody = StubTransport.body(stub.requests[0])
        let entry = try XCTUnwrap((movieBody["movies"] as? [[String: Any]])?.first)
        XCTAssertEqual((entry["ids"] as? [String: Any])?["tmdb"] as? Int, 603)
        XCTAssertEqual((entry["ids"] as? [String: Any])?["imdb"] as? String, "tt0133093")
        XCTAssertEqual(entry["title"] as? String, "The Matrix")
        XCTAssertEqual(entry["year"] as? Int, 1999)
        XCTAssertNotNil(entry["watched_at"])

        let showEntry = try XCTUnwrap((StubTransport.body(stub.requests[1])["shows"] as? [[String: Any]])?.first)
        let seasons = try XCTUnwrap(showEntry["seasons"] as? [[String: Any]])
        XCTAssertEqual(seasons.map { $0["number"] as? Int }, [1, 2])
        XCTAssertEqual((seasons[0]["episodes"] as? [[String: Any]])?.map { $0["number"] as? Int }, [1, 2], "episodes within a season are sorted")
        XCTAssertEqual(stub.requests[2].url?.path, "/sync/history/remove")
        XCTAssertNil((try XCTUnwrap((StubTransport.body(stub.requests[2])["movies"] as? [[String: Any]])?.first))["watched_at"])
    }

    func testScrobbleClampsProgressAndShapesMovieAndEpisodeBodies() async throws {
        let stub = StubTransport().on(nil, "")
        let simkl = client(stub)
        try await simkl.scrobble(.start, request: PlaybackRequest(item: movie), percent: 140)
        try await simkl.scrobble(.stop, request: PlaybackRequest(item: show, episode: Episode(showTMDB: 1399, season: 3, number: 9, title: "x")), percent: -5)
        XCTAssertEqual(stub.requests[0].url?.path, "/scrobble/start")
        XCTAssertEqual(StubTransport.body(stub.requests[0])["progress"] as? Double, 100)
        XCTAssertNotNil(StubTransport.body(stub.requests[0])["movie"])
        XCTAssertEqual(stub.requests[1].url?.path, "/scrobble/stop")
        let b = StubTransport.body(stub.requests[1])
        XCTAssertEqual(b["progress"] as? Double, 0)
        XCTAssertEqual((b["episode"] as? [String: Any])?["season"] as? Int, 3)
        XCTAssertEqual((b["episode"] as? [String: Any])?["number"] as? Int, 9)
        XCTAssertNotNil(b["show"])
    }

    func testWatchlistAndRatings() async throws {
        let stub = StubTransport().on("POST", "").onSimklLibrary()
        stub.on("GET", "/sync/all-items/movies", json: #"{"movies":[{"status":"plantowatch","movie":{"ids":{"tmdb":1}},"added_to_watchlist_at":"2026-01-01T00:00:00Z"}]}"#)
        stub.on("GET", "/sync/all-items/shows", json: #"{"shows":[{"status":"plantowatch","show":{"ids":{"tmdb":2}},"added_to_watchlist_at":"2026-05-01T00:00:00Z"}]}"#)
        let simkl = client(stub)
        let list = try await simkl.watchlist()
        XCTAssertEqual(list.map(\.key), [MediaKey(type: .show, tmdbID: 2), MediaKey(type: .movie, tmdbID: 1)])
        try await simkl.setWatchlisted(movie, true)
        try await simkl.setWatchlisted(movie, false)
        let sent = { stub.requests.filter { $0.httpMethod == "POST" } }
        XCTAssertEqual(sent()[0].url?.path, "/sync/add-to-list")
        XCTAssertEqual(StubTransport.body(sent()[0]).keys.sorted(), ["movies"])
        XCTAssertEqual(((StubTransport.body(sent()[0])["movies"] as? [[String: Any]])?.first)?["to"] as? String, "plantowatch")
        XCTAssertEqual(sent()[1].url?.path, "/sync/history/remove")
        try await simkl.rate(movie, rating: 15)
        try await simkl.rate(movie, rating: nil)
        XCTAssertEqual(sent()[2].url?.path, "/sync/ratings")
        XCTAssertEqual(((StubTransport.body(sent()[2])["movies"] as? [[String: Any]])?.first)?["rating"] as? Int, 10, "scores are capped at 10")
        XCTAssertEqual(sent()[3].url?.path, "/sync/ratings/remove")
    }

    func testAnEmptyReplyIsNoData() async throws {
        let stub = StubTransport().onSimklLibrary()
        let progress = try await client(stub).playbackProgress()
        XCTAssertTrue(progress.isEmpty)
    }
}

final class KeyedSyncClientTests: XCTestCase {
    private let movie = MediaItem(type: .movie, ids: ExternalIDs(tmdb: 603, imdb: "tt0133093"), title: "The Matrix")

    func testMDBListSendsTheKeyInTheQueryAndPublicMetaDBAsABearer() async throws {
        let stub = StubTransport().on("GET", "/user", json: #"{"username":"alex"}"#)
        let mdb = KeyedSyncClient.mdblist(apiKey: "K1", http: HTTPClient(transport: stub))
        let profile = try await mdb.profile()
        XCTAssertEqual(profile?.username, "alex")
        XCTAssertEqual(StubTransport.query(stub.requests[0])["apikey"], "K1")
        XCTAssertNil(stub.requests[0].value(forHTTPHeaderField: "Authorization"))
        XCTAssertEqual(stub.requests[0].url?.host, "api.mdblist.com")

        let pmdb = KeyedSyncClient.publicMetaDB(baseURL: "https://pm.example.com/", apiKey: "K2", http: HTTPClient(transport: stub))
        _ = try await pmdb.profile()
        XCTAssertEqual(stub.requests[1].value(forHTTPHeaderField: "Authorization"), "Bearer K2")
        XCTAssertEqual(stub.requests[1].url?.absoluteString, "https://pm.example.com/user")
    }

    func testProfileFallsBackToTheServiceNameWhenTheServerIsUnhappy() async throws {
        let stub = StubTransport().on("GET", "/user", status: 500, json: "")
        let profile = try await KeyedSyncClient.mdblist(apiKey: "K", http: HTTPClient(transport: stub)).profile()
        XCTAssertEqual(profile?.username, TrackerKind.mdblist.displayName)
    }

    func testBlankKeyFailsBeforeAnyRequest() async {
        let stub = StubTransport()
        do { _ = try await KeyedSyncClient.mdblist(apiKey: "", http: HTTPClient(transport: stub)).watchedMovies(); XCTFail("expected an error") } catch {
            XCTAssertEqual(error as? FlowError, .missingCredential("MDBList API key"))
        }
        XCTAssertTrue(stub.requests.isEmpty)
    }

    func testWatchedAndHistoryUnderEveryShapeTheseAPIsUse() async throws {
        let stub = StubTransport()
        stub.on("GET", "/sync/watched", json: """
        {"movies":[{"movie":{"ids":{"tmdb":603}}},{"movie":{"tmdb":13}},{"id":99}],
         "shows":[{"show":{"ids":{"tmdb":1399}},"last_watched_at":"2026-04-01T00:00:00Z","seasons":[{"number":1,"episodes":[{"number":1}]}]}],
         "episodes":[{"show":{"ids":{"tmdb":1399}},"episode":{"season":1,"number":2}},{"show":{"ids":{"tmdb":7}},"season":4,"number":4},{"show":{"ids":{}}}]}
        """)
        stub.on("GET", "/sync/history", json: """
        [{"type":"movie","movie":{"ids":{"tmdb":603}},"watched_at":"2026-01-01T00:00:00Z"},
         {"type":"episode","show":{"ids":{"tmdb":1399}},"episode":{"season":1,"number":1},"watched_at":"2026-02-01T00:00:00Z"},
         {"type":"movie","movie":{}}]
        """)
        let client = KeyedSyncClient.mdblist(apiKey: "K", http: HTTPClient(transport: stub))
        let movies = try await client.watchedMovies()
        XCTAssertEqual(movies, [603, 13, 99])
        let shows = try await client.watchedShows().sorted { $0.key.tmdbID < $1.key.tmdbID }
        XCTAssertEqual(shows.map(\.key.tmdbID), [7, 1399])
        XCTAssertEqual(shows[1].watched, [EpisodeRef(season: 1, episode: 1), EpisodeRef(season: 1, episode: 2)])
        XCTAssertEqual(shows[0].watched, [EpisodeRef(season: 4, episode: 4)])
        let history = try await client.history(limit: 50)
        XCTAssertEqual(history.count, 2)
        XCTAssertEqual(StubTransport.query(try XCTUnwrap(stub.requests("GET", path: "/sync/history").first))["limit"], "50")
        XCTAssertEqual(history[1].episode, EpisodeRef(season: 1, episode: 1))
    }

    func testWatchlistShapesAndDates() {
        let flat = AccountWire.parse(#"[{"mediatype":"show","id":5,"added_at":"2026-01-01T00:00:00Z"},{"mediatype":"movie","movie":{"ids":{"tmdb":6}},"listed_at":"2026-02-01T00:00:00Z"},{"type":"tv","show":{"ids":{"tmdb":8}}},{"nothing":1}]"#)
        let entries = KeyedSyncClient.entries(try! XCTUnwrap(flat), dateKeys: ["watchlist_at", "listed_at", "added_at"])
        XCTAssertEqual(entries.map { $0.key }, [MediaKey(type: .show, tmdbID: 5), MediaKey(type: .movie, tmdbID: 6), MediaKey(type: .show, tmdbID: 8)])
        XCTAssertEqual(entries[0].addedAt, FlowDate.parse("2026-01-01T00:00:00Z"))
        XCTAssertEqual(entries[2].addedAt, Date.distantPast)
        let grouped = AccountWire.parse(#"{"movies":[{"movie":{"ids":{"tmdb":1}}}],"shows":[{"show":{"ids":{"tmdb":2}}}]}"#)
        XCTAssertEqual(KeyedSyncClient.entries(try! XCTUnwrap(grouped), dateKeys: []).map(\.key), [MediaKey(type: .movie, tmdbID: 1), MediaKey(type: .show, tmdbID: 2)])
    }

    func testWatchlistAddNeedsATMDbIDAndPostsIt() async throws {
        let stub = StubTransport().on(nil, "")
        let client = KeyedSyncClient.mdblist(apiKey: "K", http: HTTPClient(transport: stub))
        try await client.setWatchlisted(MediaItem(type: .movie, ids: ExternalIDs(imdb: "tt1"), title: "x"), true)
        XCTAssertTrue(stub.requests.isEmpty, "without a TMDb id there is nothing to send")
        try await client.setWatchlisted(movie, true)
        try await client.setWatchlisted(movie, false)
        XCTAssertEqual(stub.requests.map { $0.url?.path }, ["/watchlist/items/add", "/watchlist/items/remove"])
        XCTAssertEqual(((StubTransport.body(stub.requests[0])["movies"] as? [[String: Any]])?.first)?["tmdb"] as? Int, 603)
    }

    func testMarkWatchedAndScrobble() async throws {
        let stub = StubTransport().on(nil, "")
        let client = KeyedSyncClient.mdblist(apiKey: "K", http: HTTPClient(transport: stub))
        try await client.markWatched(movie, episodes: nil, at: Date(timeIntervalSince1970: 0))
        try await client.markUnwatched(movie, episodes: nil)
        try await client.scrobble(.pause, request: PlaybackRequest(item: movie), percent: 250)
        XCTAssertEqual(stub.requests.map { $0.url?.path }, ["/sync/watched", "/sync/watched/remove", "/scrobble/pause"])
        XCTAssertEqual(StubTransport.body(stub.requests[2])["progress"] as? Double, 100)
        let ids = (StubTransport.body(stub.requests[2])["movie"] as? [String: Any])?["ids"] as? [String: Any]
        XCTAssertEqual(ids?["tmdb"] as? Int, 603)
        XCTAssertEqual(ids?["imdb"] as? String, "tt0133093")
    }

    func testMDBListRatingsListsAndItems() async throws {
        let stub = StubTransport()
        stub.on("GET", "/tmdb/movie/603", json: """
        {"ratings":[{"source":"imdb","value":8.7,"votes":2000000},{"source":"tomatoes","value":83.0},{"source":"popcorn","score":85},{"source":"metacritic","score":73},
                    {"source":"tmdb","value":82},{"source":"letterboxd","value":4.1},{"source":"trakt","score":87},{"source":"other","value":1},{"source":"imdb"}]}
        """)
        stub.on("GET", "/lists/user", json: #"[{"id":5,"name":"Faves","items":12},{"name":"no id"}]"#)
        stub.on("GET", "/lists/5/items", json: #"{"movies":[{"movie":{"ids":{"tmdb":603}}}],"shows":[]}"#)
        let mdb = MDBListClient(apiKey: "K", http: HTTPClient(transport: stub))
        let r = try await mdb.ratings(.movie, tmdbID: 603)
        XCTAssertEqual(r.imdb, 8.7)
        XCTAssertEqual(r.imdbVotes, 2_000_000)
        XCTAssertEqual(r.rottenTomatoes, 83)
        XCTAssertEqual(r.popcorn, 85)
        XCTAssertEqual(r.metacritic, 73)
        XCTAssertEqual(r.tmdb, 8.2, "a 0-100 score becomes 0-10")
        XCTAssertEqual(r.letterboxd, 4.1)
        XCTAssertEqual(r.trakt, 87)
        let lists = try await mdb.myLists()
        XCTAssertEqual(lists, [MDBListClient.UserList(id: 5, name: "Faves", itemCount: 12)])
        let items = try await mdb.listItems(5)
        XCTAssertEqual(items, [MediaKey(type: .movie, tmdbID: 603)])
        XCTAssertEqual(StubTransport.query(try XCTUnwrap(stub.requests("GET", path: "/lists/5/items").first))["limit"], "200")
    }
}
