import XCTest
@testable import FlowKit

final class TrackingOutboxTests: XCTestCase {
    private actor Service {
        private(set) var heard: [PendingUpdate.Change] = []
        private var failures: [Error]
        init(failing failures: [Error] = []) { self.failures = failures }
        func hear(_ update: PendingUpdate) throws {
            if !failures.isEmpty { throw failures.removeFirst() }
            heard.append(update.change)
        }
    }

    private let film = MediaItem(type: .movie, ids: ExternalIDs(tmdb: 1), title: "Film")
    private let show = MediaItem(type: .show, ids: ExternalIDs(tmdb: 2), title: "Show")
    private let first = EpisodeRef(season: 1, episode: 1), second = EpisodeRef(season: 1, episode: 2)

    private func makeStore() -> JSONFileStore {
        let store = JSONFileStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        addTeardownBlock { try? FileManager.default.removeItem(at: store.directory) }
        return store
    }

    func testChangesSurviveARelaunchAndGoInOrder() async {
        let store = makeStore(), service = Service()
        let before = TrackingOutbox(store: store)
        await before.add(.init(.watched(episodes: [first]), of: show, for: "trakt"))
        await before.add(.init(.watchlist(true), of: film, for: "trakt"))
        await before.add(.init(.rating(8), of: film, for: "simkl"))
        let after = TrackingOutbox(store: store)
        let refusal = await after.send(for: ["trakt"]) { try await service.hear($0) }
        XCTAssertNil(refusal)
        let heard = await service.heard, left = await after.pending
        XCTAssertEqual(heard, [.watched(episodes: [first]), .watchlist(true)])
        XCTAssertEqual(left.map(\.service), ["simkl"], "another service's stays for it")
        _ = await after.send(for: ["simkl"]) { try await service.hear($0) }
        XCTAssertFalse(store.contains("tracking-outbox"))
    }

    func testTheLatestWordOnTheSameThingWins() async {
        let outbox = TrackingOutbox(store: nil)
        await outbox.add(.init(.watched(episodes: nil), of: film, for: "trakt"))
        await outbox.add(.init(.watched(episodes: [first]), of: show, for: "trakt"))
        await outbox.add(.init(.unwatched(episodes: nil), of: film, for: "trakt"))
        await outbox.add(.init(.favourite(true), of: film, for: "trakt"))
        await outbox.add(.init(.favourite(false), of: film, for: "trakt"))
        await outbox.add(.init(.watched(episodes: [second]), of: show, for: "trakt"))
        let pending = await outbox.pending
        XCTAssertEqual(pending.map(\.change), [.watched(episodes: [first]), .unwatched(episodes: nil), .favourite(false), .watched(episodes: [second])])
    }

    func testNoConnectionKeepsEverythingAndARefusalIsDropped() async {
        let outbox = TrackingOutbox(store: nil)
        await outbox.add(.init(.watchlist(true), of: film, for: "trakt"))
        await outbox.add(.init(.watchlist(true), of: show, for: "trakt"))
        let away = Service(failing: [FlowError.offline("No connection")])
        _ = await outbox.send(for: ["trakt"]) { try await away.hear($0) }
        var left = await outbox.pending
        XCTAssertEqual(left.count, 2)
        let fussy = Service(failing: [FlowError.http(status: 422, body: nil)])
        let refusal = await outbox.send(for: ["trakt"]) { try await fussy.hear($0) }
        XCTAssertEqual(refusal as? FlowError, .http(status: 422, body: nil))
        left = await outbox.pending
        XCTAssertTrue(left.isEmpty)
        let heard = await fussy.heard
        XCTAssertEqual(heard.count, 1, "the one after it still goes")
    }

    func testSigningOutForgetsWhatWaitedForThatService() async {
        let store = makeStore(), outbox = TrackingOutbox(store: store)
        await outbox.add(.init(.rating(8), of: film, for: "trakt"))
        await outbox.add(.init(.rating(8), of: film, for: "simkl"))
        await outbox.forget("trakt")
        await outbox.forget("mdblist")
        let left = await TrackingOutbox(store: store).pending
        XCTAssertEqual(left.map(\.service), ["simkl"])
    }

    func testOnlyNotNowWaits() {
        for error in [FlowError.offline(""), .timedOut, .rateLimited(retryAfter: 3), .unauthorized, .http(status: 503, body: nil), .http(status: 429, body: nil)] as [Error] + [URLError(.notConnectedToInternet), CancellationError()] {
            XCTAssertTrue(TrackingOutbox.waits(for: error), "\(error)")
        }
        for error in [FlowError.http(status: 404, body: nil), .notFound, .unsupported(""), .decoding("")] {
            XCTAssertFalse(TrackingOutbox.waits(for: error), "\(error)")
        }
    }

    func testOldChangesAreForgottenAndTheListStaysShort() async {
        let outbox = TrackingOutbox(store: nil), now = Date()
        await outbox.add(.init(.rating(5), of: film, for: "trakt", at: now.addingTimeInterval(-70 * 86_400)))
        for id in 10..<(10 + TrackingOutbox.limit + 5) {
            await outbox.add(.init(.watchlist(true), of: MediaItem(type: .movie, ids: ExternalIDs(tmdb: id), title: ""), for: "trakt", at: now))
        }
        let pending = await outbox.pending
        XCTAssertEqual(pending.count, TrackingOutbox.limit)
        XCTAssertEqual(pending.first?.item.ids.tmdb, 15)
    }

    func testChangesLieOverAnOlderAnswer() {
        let at = Date(timeIntervalSince1970: 500)
        let pending: [PendingUpdate] = [
            .init(.watched(episodes: nil), of: film, for: "trakt", at: at), .init(.watched(episodes: [second]), of: show, for: "trakt", at: at),
            .init(.unwatched(episodes: [first]), of: show, for: "trakt", at: at), .init(.watchlist(true), of: film, for: "trakt", at: at),
            .init(.favourite(false), of: show, for: "trakt", at: at), .init(.rating(3), of: film, for: "trakt", at: at),
        ]
        var movies: Set<Int> = [7]
        var shows = [show.key!: ShowWatchState(key: show.key!, watched: [first], lastWatchedAt: Date(timeIntervalSince1970: 100))]
        pending.apply(toMovies: &movies, shows: &shows)
        XCTAssertEqual(movies, [1, 7])
        XCTAssertEqual(shows[show.key!]?.watched, [second])
        XCTAssertEqual(shows[show.key!]?.lastWatchedAt, at)
        XCTAssertEqual(pending.apply(to: [show.key!], favourites: false), [film.key!, show.key!])
        XCTAssertEqual(pending.apply(to: [show.key!], favourites: true), [])
        var none: Set<Int> = [1]
        [PendingUpdate(.unwatched(episodes: nil), of: film, for: "trakt")].apply(toMovies: &none, shows: &shows)
        XCTAssertTrue(none.isEmpty)
    }
}
