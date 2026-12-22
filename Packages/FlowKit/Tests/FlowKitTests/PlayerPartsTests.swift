import XCTest
@testable import FlowKit

final class ReconnectBudgetTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_000_000)

    func testOnlyAReconnectCountsAndIsDated() {
        var budget = ReconnectBudget()
        XCTAssertNil(budget.secondsSinceLast(now: now))
        budget.apply(.init(action: .switchToBuiltIn, recoveries: 0), now: now)
        XCTAssertNil(budget.secondsSinceLast(now: now), "changing engine isn't a reconnect")
        budget.apply(.init(action: .reconnect, recoveries: 1), now: now)
        XCTAssertEqual(budget.used, 1)
        XCTAssertEqual(budget.secondsSinceLast(now: now.addingTimeInterval(30)), 30)
    }

    func testBothEnginesShareTheSameTriesAndAQuietSpellRestoresThem() {
        var budget = ReconnectBudget()
        for _ in 0..<4 {
            let decision = PlayerRouting.onBuiltInFailure(didStart: true, recoveries: budget.used, secondsSinceLastRecovery: budget.secondsSinceLast(now: now))
            XCTAssertEqual(decision.action, .reconnect)
            budget.apply(decision, now: now)
        }
        XCTAssertEqual(PlayerRouting.onBuiltInFailure(didStart: true, recoveries: budget.used, secondsSinceLastRecovery: budget.secondsSinceLast(now: now)).action, .showError)
        let later = now.addingTimeInterval(11 * 60)
        let decision = PlayerRouting.onBuiltInFailure(didStart: true, recoveries: budget.used, secondsSinceLastRecovery: budget.secondsSinceLast(now: later))
        XCTAssertEqual(decision, .init(action: .reconnect, recoveries: 1))
    }

    func testStoppingTwiceNearTheEndIsTheEnd() {
        var budget = ReconnectBudget()
        XCTAssertTrue(budget.wasCutShort(at: 600, duration: 7200))
        XCTAssertTrue(budget.wasCutShort(at: 600, duration: 7200), "a dead connection early in a film is never its end")
        XCTAssertTrue(budget.wasCutShort(at: 6600, duration: 7200))
        XCTAssertFalse(budget.wasCutShort(at: 6600, duration: 7200), "the listed length was only an estimate")
        XCTAssertFalse(budget.wasCutShort(at: 7195, duration: 7200))
        budget = ReconnectBudget()
        XCTAssertTrue(budget.wasCutShort(at: 6600, duration: 7200), "another file starts afresh")
    }
}

@MainActor
final class ScrobbleQueueTests: XCTestCase {
    private actor Service {
        private(set) var heard: [String] = []
        func hear(_ action: ScrobbleAction, _ request: PlaybackRequest, slow: Bool) async {
            if slow { try? await Task.sleep(nanoseconds: 60_000_000) }
            heard.append("\(action.rawValue) \(request.item.title)")
        }
    }

    private func film(_ id: Int, _ title: String) -> PlaybackRequest {
        PlaybackRequest(item: MediaItem(type: .movie, ids: ExternalIDs(tmdb: id), title: title))
    }

    func testASlowPauseStillArrivesBeforeTheResume() async {
        let queue = ScrobbleQueue(), service = Service(), film = film(1, "One")
        queue.handle(.played, request: film, position: 0, duration: 100, enabled: true) { action, request, _ in await service.hear(action, request, slow: false) }
        queue.handle(.paused, request: film, position: 10, duration: 100, enabled: true) { action, request, _ in await service.hear(action, request, slow: true) }
        let last = queue.handle(.played, request: film, position: 10, duration: 100, enabled: true) { action, request, _ in await service.hear(action, request, slow: false) }
        await last?.value
        let heard = await service.heard
        XCTAssertEqual(heard, ["start One", "pause One", "start One"])
    }

    func testMovingOnStopsTheOldTitleByItsOwnRequest() async {
        let queue = ScrobbleQueue(), service = Service()
        let send: ScrobbleQueue.Send = { action, request, _ in await service.hear(action, request, slow: false) }
        queue.handle(.played, request: film(1, "One"), position: 0, duration: 100, enabled: true, send: send)
        await queue.handle(.played, request: film(2, "Two"), position: 0, duration: 100, enabled: true, send: send)?.value
        let heard = await service.heard
        XCTAssertEqual(heard, ["start One", "stop One", "start Two"])
    }

    func testNothingNewReturnsWhatIsStillOnItsWay() async {
        let queue = ScrobbleQueue(), service = Service(), film = film(1, "One")
        let send: ScrobbleQueue.Send = { action, request, _ in await service.hear(action, request, slow: true) }
        XCTAssertNil(queue.handle(.paused, request: film, position: 0, duration: 100, enabled: true, send: send))
        queue.handle(.played, request: film, position: 0, duration: 100, enabled: true, send: send)
        await queue.handle(.played, request: film, position: 1, duration: 100, enabled: true, send: send)?.value
        let heard = await service.heard
        XCTAssertEqual(heard, ["start One"])
        XCTAssertTrue(queue.take(.paused, request: film, position: 1, duration: 100, enabled: false).isEmpty, "turned off in Settings")
    }

    func testQuittingTakesThePauseWithoutQueueingIt() {
        let queue = ScrobbleQueue(), film = film(1, "One")
        _ = queue.take(.played, request: film, position: 0, duration: 100, enabled: true)
        let calls = queue.take(.backgrounded(continues: false), request: film, position: 40, duration: 100, enabled: true)
        XCTAssertEqual(calls.map(\.action), [.pause])
        XCTAssertEqual(calls.first?.percent, 40)
    }
}

@MainActor
final class UpNextCountdownTests: XCTestCase {
    private func settle(_ condition: () -> Bool) async {
        for _ in 0..<1_000 where !condition() { try? await Task.sleep(nanoseconds: 5_000_000) }
    }

    func testCountsDownOnceThenAdvances() async {
        var advanced = 0
        let countdown = UpNextCountdown(second: { await Task.yield() })
        countdown.start(from: 3) { advanced += 1 }
        countdown.start(from: 3) { advanced += 100 }
        await settle { advanced > 0 }
        XCTAssertEqual(advanced, 1)
        XCTAssertFalse(countdown.isSpent)
    }

    func testTurnedDownItStaysAwayUntilTheNextEpisode() async {
        var advanced = false
        let countdown = UpNextCountdown(second: { try? await Task.sleep(nanoseconds: 400_000_000) })
        countdown.start(from: 2) { advanced = true }
        await settle { countdown.remaining != nil }
        XCTAssertEqual(countdown.remaining, 2)
        countdown.cancel()
        XCTAssertNil(countdown.remaining)
        XCTAssertTrue(countdown.isSpent)
        countdown.start(from: 1) { advanced = true }
        try? await Task.sleep(nanoseconds: 900_000_000)
        XCTAssertFalse(advanced)
        XCTAssertNil(countdown.remaining)
        countdown.reset()
        countdown.start(from: 1) { advanced = true }
        await settle { advanced }
        XCTAssertTrue(advanced)
    }

    func testAdvancingMayResetTheCountdownWithoutCancellingItself() async {
        let countdown = UpNextCountdown(second: { await Task.yield() })
        var cancelled: Bool?
        countdown.start(from: 1) {
            countdown.reset()
            cancelled = Task.isCancelled
        }
        await settle { cancelled != nil }
        XCTAssertEqual(cancelled, false)
    }

    func testTheStillWatchingQuestionTakesTheCardsPlace() async {
        // The real clock, for one second.
        let countdown = UpNextCountdown()
        var asked = false
        countdown.start(from: 1) {
            countdown.hide()
            asked = true
        }
        await settle { countdown.remaining == 1 }
        XCTAssertEqual(countdown.remaining, 1)
        for _ in 0..<400 where !asked { try? await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(asked)
        XCTAssertNil(countdown.remaining, "the question has its place")
        XCTAssertFalse(countdown.isSpent, "and answering it may start the next one")
    }
}
