import XCTest
@testable import FlowKit

/// IntroDB and PublicMetaDB as they really answer (checked live, October 2026). The answers are the
/// website's test fixtures (web/src/features/player/segments.test.ts), so both code bases read them alike.
final class SkipSegmentServiceTests: XCTestCase {
    static let introDBAnswer = """
    {"imdb_id":"tt0944947","media_type":"tv","is_movie":false,"season":1,"episode":1,
     "intro":{"start_sec":437,"end_sec":531,"start_ms":437000,"end_ms":531000,"confidence":1},
     "recap":null,
     "outro":{"start_sec":3631.5,"end_sec":3699.5,"start_ms":3631500,"end_ms":3699500},
     "post_credits":null,"no_intro":false}
    """

    static let publicMetaDBAnswer = """
    {"items":[
      {"source":"physical","intro_start_ms":1000,"intro_end_ms":61000,"credits_start_ms":3000000,"credits_end_ms":3100000,"recap_start_ms":null,"recap_end_ms":null},
      {"source":"streaming","intro_start_ms":0,"intro_end_ms":62000,"credits_start_ms":null,"credits_end_ms":null,"preview_start_ms":3100000,"preview_end_ms":3120000}
     ],"total":2}
    """

    func json(_ text: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    let film = PlaybackRequest(item: MediaItem(type: .movie, ids: ExternalIDs(tmdb: 693134, imdb: "tt15239678"), title: "Dune: Part Two"))
    let episode = PlaybackRequest(
        item: MediaItem(type: .show, ids: ExternalIDs(tmdb: 1399, imdb: "tt0944947"), title: "Game of Thrones"),
        episode: Episode(showTMDB: 1399, season: 1, number: 1, title: "Winter Is Coming"))

    // MARK: Parsing

    func testIntroDBAnswer() throws {
        XCTAssertEqual(KeyedSegmentsClient.parse(try json(Self.introDBAnswer)), [
            SkipSegment(kind: .intro, start: 437, end: 531),
            SkipSegment(kind: .credits, start: 3631.5, end: 3699.5),
        ])
    }

    func testIntroDBPostCreditsIsASceneAndNotSkippable() throws {
        let answer = try json(#"{"outro":{"start_sec":3600,"end_sec":3650},"post_credits":{"start_sec":3660,"end_sec":3700}}"#)
        let parsed = KeyedSegmentsClient.parse(answer)
        XCTAssertEqual(parsed, [SkipSegment(kind: .credits, start: 3600, end: 3650), SkipSegment(kind: .scene, start: 3660, end: 3700)])
        XCTAssertNil(SkipSegmentResolver.active(parsed, at: 3670))
    }

    func testIntroDBRecapAndNullsAndBackwardsRanges() throws {
        let answer = try json(#"{"intro":null,"recap":{"start_sec":2,"end_sec":40},"outro":{"start_sec":900,"end_sec":800}}"#)
        XCTAssertEqual(KeyedSegmentsClient.parse(answer), [SkipSegment(kind: .recap, start: 2, end: 40)])
    }

    func testPublicMetaDBFlatRecordsStreamingCutFirst() throws {
        XCTAssertEqual(KeyedSegmentsClient.parse(try json(Self.publicMetaDBAnswer)), [
            SkipSegment(kind: .intro, start: 0, end: 62),
            SkipSegment(kind: .credits, start: 3000, end: 3100),
            SkipSegment(kind: .preview, start: 3100, end: 3120),
        ])
    }

    func testOlderShapesStillParse() throws {
        XCTAssertEqual(KeyedSegmentsClient.parse(try json(#"[{"type":"Opening","start":10,"end":70},{"kind":"ending","startMs":2400000,"endMs":2500000}]"#)), [
            SkipSegment(kind: .intro, start: 10, end: 70),
            SkipSegment(kind: .credits, start: 2400, end: 2500),
        ])
        XCTAssertEqual(KeyedSegmentsClient.parse(try json(#"{"data":{"intro":{"start":10,"end":70},"recap":{"start":5,"end":3}}}"#)), [
            SkipSegment(kind: .intro, start: 10, end: 70),
        ])
    }

    func testAnswersThatAreNotSegmentsGiveNothing() throws {
        for text in ["null", "\"no\"", "3", "{}", "[]", #"{"error":"Invalid query params."}"#, #"{"message":"File not found.","status":404,"data":{}}"#] {
            XCTAssertEqual(KeyedSegmentsClient.parse(try json(text)), [], text)
        }
    }

    // MARK: Requests

    private func items(_ request: HTTPRequest) -> [String: String] {
        Dictionary(request.query.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
    }

    func testIntroDBRequestForAnEpisode() throws {
        let client = KeyedSegmentsClient.introDB(baseURL: "https://api.introdb.app/", apiKey: "")
        let request = try XCTUnwrap(client.lookup(for: episode))
        XCTAssertEqual(request.url.absoluteString, "https://api.introdb.app/segments")
        XCTAssertEqual(items(request), ["imdb_id": "tt0944947", "season": "1", "episode": "1"])
        XCTAssertNil(request.headers["X-API-Key"], "reading needs no key")
    }

    func testIntroDBRequestForAFilmSendsTheKeyWhenThereIsOne() throws {
        let client = KeyedSegmentsClient.introDB(baseURL: "https://api.introdb.app", apiKey: "k")
        let request = try XCTUnwrap(client.lookup(for: film))
        XCTAssertEqual(items(request), ["imdb_id": "tt15239678", "is_movie": "true"])
        XCTAssertEqual(request.headers["X-API-Key"], "k")
    }

    func testIntroDBNeedsAnIMDbIdAndAnEpisodeNumber() throws {
        let client = KeyedSegmentsClient.introDB(baseURL: "https://api.introdb.app")
        let noIMDb = PlaybackRequest(item: MediaItem(type: .movie, ids: ExternalIDs(tmdb: 1), title: "x"))
        XCTAssertNil(try client.lookup(for: noIMDb))
        XCTAssertNil(try client.lookup(for: PlaybackRequest(item: episode.item)))
    }

    func testPublicMetaDBRequests() throws {
        let client = KeyedSegmentsClient.publicMetaDB(baseURL: "https://publicmetadb.com", apiKey: "secret")
        let show = try XCTUnwrap(client.lookup(for: episode))
        XCTAssertEqual(show.url.absoluteString, "https://publicmetadb.com/api/external/skips")
        XCTAssertEqual(items(show), ["tmdb_id": "1399", "media_type": "tv", "season": "1", "episode": "1"])
        XCTAssertEqual(show.headers["Authorization"], "Bearer secret")
        let movie = try XCTUnwrap(client.lookup(for: film))
        XCTAssertEqual(items(movie), ["tmdb_id": "693134", "media_type": "movie"])
    }

    func testIntroDBEndToEndWithoutAKey() async throws {
        let mock = MockTransport()
        mock.routes["/segments"] = (200, Self.introDBAnswer)
        let client = KeyedSegmentsClient.introDB(baseURL: "https://api.introdb.app", http: HTTPClient(transport: mock))
        let segments = try await client.segments(for: episode)
        XCTAssertEqual(segments.map(\.kind), [.intro, .credits])
        XCTAssertEqual(mock.requests.first?.url?.path, "/segments")
    }

    func testPublicMetaDBEndToEndAndItsKeyIsRequired() async throws {
        let mock = MockTransport()
        mock.routes["/api/external/skips"] = (200, Self.publicMetaDBAnswer)
        let client = KeyedSegmentsClient.publicMetaDB(baseURL: "https://publicmetadb.com", apiKey: "k", http: HTTPClient(transport: mock))
        let segments = try await client.segments(for: episode)
        XCTAssertEqual(segments.map(\.kind), [.intro, .credits, .preview])
        XCTAssertEqual(mock.requests.first?.value(forHTTPHeaderField: "Authorization"), "Bearer k")

        let keyless = KeyedSegmentsClient.publicMetaDB(baseURL: "https://publicmetadb.com", apiKey: "", http: HTTPClient(transport: mock))
        do {
            _ = try await keyless.segments(for: episode)
            XCTFail("PublicMetaDB needs a key")
        } catch {}
    }

    // MARK: Base URLs

    func testNewDefaultBaseURLs() {
        let account = AccountSettings()
        XCTAssertEqual(account.introDBBaseURL, "https://api.introdb.app")
        XCTAssertEqual(account.publicMetaDBBaseURL, "https://publicmetadb.com")
    }

    func testSavedOldDefaultsMigrateThroughTheCodec() throws {
        let saved = #"{"account":{"publicMetaDBBaseURL":"https://api.publicmetadb.com/v1","introDBBaseURL":"https://api.introdb.app/v1/","scrobble":false}}"#
        let decoded = try SettingsCodec.decode(AppSettings.self, from: Data(saved.utf8), defaults: AppSettings()).migrated()
        XCTAssertEqual(decoded.account.publicMetaDBBaseURL, "https://publicmetadb.com")
        XCTAssertEqual(decoded.account.introDBBaseURL, "https://api.introdb.app")
        XCTAssertFalse(decoded.account.scrobble)
    }

    func testACustomBaseURLIsLeftAlone() throws {
        var settings = AppSettings()
        settings.account.introDBBaseURL = "https://introdb.example.net/v1"
        settings.account.publicMetaDBBaseURL = "https://pmdb.example.net"
        XCTAssertEqual(settings.migrated(), settings)
    }

    func testSettingsSavedBeforeTheseFieldsExistedGetTheNewDefaults() throws {
        let decoded = try SettingsCodec.decode(AppSettings.self, from: Data(#"{"account":{}}"#.utf8), defaults: AppSettings()).migrated()
        XCTAssertEqual(decoded.account.introDBBaseURL, "https://api.introdb.app")
    }
}

/// Who is asked for what, and scenes in the credits.
final class SkipAroundScenesTests: XCTestCase {
    private struct Fixed: SkipSegmentProvider {
        let name = "fixed"
        let answer: [SkipSegment]
        func segments(for request: PlaybackRequest) async throws -> [SkipSegment] { answer }
    }

    private let film = PlaybackRequest(item: MediaItem(type: .movie, ids: ExternalIDs(tmdb: 1), title: "Film"))
    private let episode = PlaybackRequest(item: MediaItem(type: .show, ids: ExternalIDs(tmdb: 1), title: "Show"),
                                          episode: Episode(showTMDB: 1, season: 1, number: 1, title: "One"))

    private func source(_ segments: [SkipSegment]) -> StreamSource {
        StreamSource(id: "s", category: .mediaServers, providerID: "p", providerName: "Server", title: "File", location: .url(URL(string: "https://x")!, headers: [:]), segments: segments)
    }

    func testEachKindComesFromTheFirstThatKnowsIt() async {
        let intro = SkipSegment(kind: .intro, start: 10, end: 70), credits = SkipSegment(kind: .credits, start: 2700, end: 2760)
        let other = Fixed(answer: [SkipSegment(kind: .intro, start: 12, end: 75), credits])
        let both = await SkipSegmentResolver.resolve(source: source([intro]), providers: [other], request: episode)
        XCTAssertEqual(both, [intro, credits], "the server's intro, and the credits it knew nothing of")
        let enough = await SkipSegmentResolver.resolve(source: source([intro, credits]), providers: [Fixed(answer: [SkipSegment(kind: .recap, start: 0, end: 9)])], request: episode)
        XCTAssertEqual(enough, [intro, credits], "nothing left to ask for")
        let scene = SkipSegment(kind: .scene, start: 7300, end: 7360)
        let filmed = await SkipSegmentResolver.resolve(source: source([SkipSegment(kind: .credits, start: 7000, end: 7400)]), providers: [Fixed(answer: [scene])], request: film)
        XCTAssertEqual(filmed.map(\.kind), [.credits, .scene, .credits], "a film's scene is asked for even when its credits are known")
    }

    func testSkippingTheCreditsStopsAtTheScene() throws {
        let parts = SkipSegmentResolver.aroundScenes([SkipSegment(kind: .credits, start: 7000, end: 7600), SkipSegment(kind: .scene, start: 7200, end: 7260)])
        XCTAssertEqual(parts, [SkipSegment(kind: .credits, start: 7000, end: 7200), SkipSegment(kind: .scene, start: 7200, end: 7260), SkipSegment(kind: .credits, start: 7260, end: 7600)])
        XCTAssertEqual(SkipSegmentResolver.active(parts, at: 7100)?.end, 7200)
        XCTAssertNil(SkipSegmentResolver.active(parts, at: 7230), "nothing offers to skip the scene")
        XCTAssertEqual(SkipSegmentResolver.active(parts, at: 7300)?.end, 7600)
        XCTAssertEqual(SkipSegmentResolver.moveOnStart(parts), 7260, "the next episode waits for the scene")
        XCTAssertEqual(SkipSegmentResolver.creditsStart(parts), 7000)
    }

    /// As IntroDB times The Avengers: the scene comes first, and the credits it knows of after it.
    func testASceneBeforeTheCreditsIsAnnouncedInTime() {
        let parts = SkipSegmentResolver.aroundScenes([SkipSegment(kind: .credits, start: 8155, end: 8574), SkipSegment(kind: .scene, start: 8107, end: 8155)])
        XCTAssertEqual(parts.count, 2)
        XCTAssertEqual(SkipSegmentResolver.creditsStart(parts), 8087)
        XCTAssertEqual(SkipSegmentResolver.moveOnStart(parts), 8155)
        XCTAssertNil(SkipSegmentResolver.moveOnStart(SkipSegmentResolver.aroundScenes([SkipSegment(kind: .credits, start: 100, end: 200), SkipSegment(kind: .scene, start: 180, end: 200)])),
                     "a scene that ends the episode leaves the countdown to the end")
        XCTAssertNil(SkipSegmentResolver.creditsStart([]))
    }

    /// Breaking Bad's pilot as IntroDB times it, against a ten-minute sample of it.
    func testTimesOfALongerCutAreLeftOut() {
        let intro = SkipSegment(kind: .intro, start: 5, end: 25), credits = SkipSegment(kind: .credits, start: 3_400, end: 3_460)
        XCTAssertEqual(SkipSegmentResolver.fitting([intro, credits], duration: 600), [intro])
        XCTAssertNil(SkipSegmentResolver.moveOnStart(SkipSegmentResolver.fitting([intro, credits], duration: 600)), "so the countdown goes by the end")
        XCTAssertEqual(SkipSegmentResolver.fitting([credits], duration: 3_450).first?.end, 3_450, "and one that runs over stops with the file")
        XCTAssertEqual(SkipSegmentResolver.fitting([credits], duration: 0), [credits], "nothing is known of the length yet")
        XCTAssertEqual(SkipSegmentResolver.fitting([credits], duration: .infinity), [credits])
    }

    func testCreditsAreSkippedByThemselvesOnlyWhenNoSceneCouldBeMissed() {
        let scene = SkipSegment(kind: .scene, start: 1, end: 2)
        XCTAssertTrue(CreditsScenes(duringCredits: false, afterCredits: true).hidesAScene(timed: []))
        XCTAssertFalse(CreditsScenes(duringCredits: false, afterCredits: true).hidesAScene(timed: [scene]))
        XCTAssertTrue(CreditsScenes(duringCredits: true, afterCredits: true).hidesAScene(timed: [scene]), "one of the two is still unaccounted for")
        XCTAssertFalse(CreditsScenes(duringCredits: false, afterCredits: false).hidesAScene(timed: []))
        XCTAssertEqual(UpNextTiming.skipBehaviour(kind: .scene, intro: .automatic, recap: .automatic, credits: .automatic, creditsHideAScene: false), .off)
    }
}
