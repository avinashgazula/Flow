import XCTest
@testable import FlowKit

final class PlaybackInterruptionTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000)

    func testAFilmThatWasPlayingGoesOnOnce() {
        var interruption = PlaybackInterruption()
        interruption.played()
        interruption.began(isPlaying: true, now: start)
        interruption.stopped(now: start)
        XCTAssertTrue(interruption.ended(systemOffersToResume: true))
        XCTAssertFalse(interruption.ended(systemOffersToResume: true))
    }

    func testTheSystemCanSayNo() {
        var interruption = PlaybackInterruption()
        interruption.began(isPlaying: true, now: start)
        XCTAssertFalse(interruption.ended(systemOffersToResume: false))
    }

    func testAPlayerThatStoppedAMomentBeforeCountsAsPlaying() {
        var interruption = PlaybackInterruption()
        interruption.played()
        interruption.stopped(now: start)
        interruption.began(isPlaying: false, now: start.addingTimeInterval(0.2))
        XCTAssertTrue(interruption.ended(systemOffersToResume: true))
    }

    func testAPausedFilmStaysPaused() {
        var interruption = PlaybackInterruption()
        interruption.played()
        interruption.paused()
        interruption.stopped(now: start)
        interruption.began(isPlaying: false, now: start.addingTimeInterval(0.2))
        XCTAssertFalse(interruption.ended(systemOffersToResume: true))
        // Nor when the player has yet to report that it stopped.
        interruption.played()
        interruption.paused()
        interruption.began(isPlaying: true, now: start)
        XCTAssertFalse(interruption.ended(systemOffersToResume: true))
        // Paused with the remote, which only the player knows of.
        interruption.played()
        interruption.stopped(now: start)
        interruption.began(isPlaying: false, now: start.addingTimeInterval(60))
        XCTAssertFalse(interruption.ended(systemOffersToResume: true))
    }

    func testPausingDuringTheCallHolds() {
        var interruption = PlaybackInterruption()
        interruption.began(isPlaying: true, now: start)
        interruption.paused()
        XCTAssertFalse(interruption.ended(systemOffersToResume: true))
    }
}
