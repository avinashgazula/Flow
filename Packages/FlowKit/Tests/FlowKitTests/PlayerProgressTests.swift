import XCTest
@testable import FlowKit

final class PlayerProgressTests: XCTestCase {
    func testFailedJumpEventuallyFollowsTheMovingClock() {
        var place = PendingSourceSwitch(position: 150, duration: 600)
        XCTAssertFalse(place.accepts(0))
        XCTAssertFalse(place.accepts(0))
        XCTAssertFalse(place.accepts(1.9))
        XCTAssertTrue(place.accepts(2))
    }

    func testAnIncompatibleFileOnlyStartsOverForItsOwnAttempt() {
        var place = PendingSourceSwitch(position: 150, duration: 600)
        place.incompatible()
        XCTAssertTrue(place.accepts(0))
        place.beginAttempt()
        XCTAssertFalse(place.accepts(0))
        XCTAssertTrue(place.accepts(145))
        XCTAssertEqual(place.duration, 600)
    }

    func testSaveOutcomeTable() {
        struct Row { let name: String; let position: Double; let duration: Double; let finished: Bool; let threshold: Double; let expected: PlayerProgress.SaveOutcome }
        let rows = [
            Row(name: "halfway keeps a resume point", position: 3600, duration: 7200, finished: false, threshold: 90, expected: .progress(percent: 50)),
            Row(name: "a finished viewing is watched wherever the playhead is", position: 10, duration: 7200, finished: true, threshold: 90, expected: .watched),
            Row(name: "reaching the threshold is watched", position: 6480, duration: 7200, finished: false, threshold: 90, expected: .watched),
            Row(name: "just under the threshold keeps a resume point", position: 6479, duration: 7200, finished: false, threshold: 90, expected: .progress(percent: 6479.0 / 7200 * 100)),
            Row(name: "a lower threshold counts sooner", position: 3600, duration: 7200, finished: false, threshold: 50, expected: .watched),
            Row(name: "exactly one percent is too little", position: 72, duration: 7200, finished: false, threshold: 90, expected: .ignore),
            Row(name: "just over one percent is kept", position: 73, duration: 7200, finished: false, threshold: 90, expected: .progress(percent: 73.0 / 7200 * 100)),
            Row(name: "nothing watched is ignored", position: 0, duration: 7200, finished: false, threshold: 90, expected: .ignore),
            Row(name: "an unknown length saves nothing", position: 600, duration: 0, finished: false, threshold: 90, expected: .ignore),
            Row(name: "an unknown length saves nothing even when finished", position: 600, duration: 0, finished: true, threshold: 90, expected: .ignore),
            Row(name: "a playhead past the end is capped and watched", position: 8000, duration: 7200, finished: false, threshold: 90, expected: .watched),
            Row(name: "a threshold of 100 needs the very end", position: 7200, duration: 7200, finished: false, threshold: 100, expected: .watched),
            Row(name: "a threshold of 100 keeps a place just before it", position: 7199, duration: 7200, finished: false, threshold: 100, expected: .progress(percent: 7199.0 / 7200 * 100)),
        ]
        for row in rows {
            XCTAssertEqual(PlayerProgress.saveOutcome(position: row.position, duration: row.duration, finished: row.finished, watchedThresholdPercent: row.threshold), row.expected, row.name)
        }
    }

    func testPercentsAndStopPosition() {
        XCTAssertTrue(PlayerProgress.isWaitingAtTheEnd(position: 11.9, duration: 12))
        XCTAssertFalse(PlayerProgress.isWaitingAtTheEnd(position: 9, duration: 12), "still something to fetch")
        XCTAssertFalse(PlayerProgress.isWaitingAtTheEnd(position: 9, duration: 0), "a channel has no end")
        XCTAssertFalse(PlayerProgress.isWaitingAtTheEnd(position: 9, duration: .infinity))
        XCTAssertEqual(PlayerProgress.percent(position: 30, duration: 120), 25)
        XCTAssertEqual(PlayerProgress.percent(position: 30, duration: 0), 0)
        XCTAssertEqual(PlayerProgress.percent(position: 130, duration: 100), 130, "the live percent is not capped")
        XCTAssertEqual(PlayerProgress.stopPercent(position: 130, duration: 100), 100, "the stop report is capped")
        XCTAssertEqual(PlayerProgress.stopPercent(position: 30, duration: 0), 0)
        XCTAssertEqual(PlayerProgress.stopPercent(position: 50, duration: 200), 25)
        XCTAssertEqual(PlayerProgress.stopPosition(completed: true, currentTime: 90, duration: 100), 100, "completed counts as the end")
        XCTAssertEqual(PlayerProgress.stopPosition(completed: true, currentTime: 105, duration: 100), 105)
        XCTAssertEqual(PlayerProgress.stopPosition(completed: false, currentTime: 90, duration: 100), 90)
        XCTAssertEqual(PlayerProgress.stopPosition(completed: true, currentTime: 90, duration: 0), 90)
    }

    func testAClockThatIsNotANumberIsNeverAFinishedViewing() {
        func save(_ position: Double, of duration: Double, finished: Bool = false) -> PlayerProgress.SaveOutcome {
            PlayerProgress.saveOutcome(position: position, duration: duration, finished: finished, watchedThresholdPercent: 90)
        }
        for odd in [Double.nan, .infinity, -.infinity] {
            XCTAssertEqual(save(odd, of: 100), .ignore)
            XCTAssertEqual(save(50, of: odd), .ignore)
            XCTAssertEqual(save(50, of: odd, finished: true), .ignore)
            XCTAssertEqual(PlayerProgress.percent(position: odd, duration: 100), 0)
            XCTAssertEqual(PlayerProgress.stopPercent(position: odd, duration: 100), 0)
            XCTAssertEqual(PlayerProgress.stopPercent(position: 50, duration: odd), 0)
            XCTAssertEqual(PlayerProgress.stopPosition(completed: false, currentTime: odd, duration: 100), 0)
            XCTAssertEqual(PlayerProgress.stopPosition(completed: true, currentTime: odd, duration: 100), 100)
            XCTAssertEqual(PlayerProgress.stopPosition(completed: true, currentTime: 50, duration: odd), 50)
            XCTAssertTrue(PlayerProgress.wasCutShort(at: odd, duration: 100, lastCut: nil))
            XCTAssertEqual(PlayerProgress.endOfStream(didStart: true, currentTime: .nan, sleepEndsWithItem: false, hasUpNext: true, autoPlayNext: true, hasSuggestions: false), .unexpected)
        }
        XCTAssertEqual(save(.nan, of: 100, finished: true), .watched, "the player said so itself")
    }

    func testAClipShorterThanARealViewingCanStillFinish() {
        func end(_ time: Double, of duration: Double) -> PlayerProgress.EndOfStream {
            PlayerProgress.endOfStream(didStart: true, currentTime: time, duration: duration, sleepEndsWithItem: false, hasUpNext: true, autoPlayNext: true, hasSuggestions: false)
        }
        XCTAssertEqual(end(3.9, of: 4), .advance)
        XCTAssertEqual(end(1, of: 4), .unexpected)
        XCTAssertEqual(end(4, of: 2700), .unexpected, "a film that gave up at once")
    }

    func testIntervals() {
        XCTAssertFalse(PlayerProgress.reportIsDue(secondsSinceLastReport: 10))
        XCTAssertTrue(PlayerProgress.reportIsDue(secondsSinceLastReport: 10.01))
        XCTAssertFalse(PlayerProgress.hasPlayedLongEnough(59.9))
        XCTAssertTrue(PlayerProgress.hasPlayedLongEnough(60))
    }

    func testSeeksStayInsideTheStream() {
        XCTAssertEqual(PlayerProgress.clampedSeekTarget(-20, duration: 100), 0)
        XCTAssertEqual(PlayerProgress.clampedSeekTarget(50, duration: 100), 50)
        XCTAssertEqual(PlayerProgress.clampedSeekTarget(150, duration: 100), 100)
        XCTAssertEqual(PlayerProgress.clampedSeekTarget(150, duration: 0), 150, "no length known: no upper bound")
        XCTAssertEqual(PlayerProgress.clampedSeekTarget(-1, duration: 0), 0)
    }

    func testEndOfStreamTable() {
        func end(started: Bool = true, time: Double = 2700, sleep: Bool = false, next: Bool = false, auto: Bool = true, suggestions: Bool = false) -> PlayerProgress.EndOfStream {
            PlayerProgress.endOfStream(didStart: started, currentTime: time, sleepEndsWithItem: sleep, hasUpNext: next, autoPlayNext: auto, hasSuggestions: suggestions)
        }
        XCTAssertEqual(end(started: false), .unexpected)
        XCTAssertEqual(end(time: 5), .unexpected, "five seconds is not a viewing")
        XCTAssertEqual(end(time: 5.1), .finishAndClose)
        XCTAssertEqual(end(started: false, time: 0, sleep: true, next: true), .unexpected, "the error check comes before the sleep timer")
        XCTAssertEqual(end(sleep: true, next: true), .finishAndClose, "the sleep timer stops the chain")
        XCTAssertEqual(end(sleep: true, suggestions: true), .finishAndClose)
        XCTAssertEqual(end(next: true), .advance)
        XCTAssertEqual(end(next: true, suggestions: true), .advance, "an episode has Up Next, not suggestions")
        XCTAssertEqual(end(next: true, auto: false), .finishAndClose, "auto-play off: stop after the episode")
        XCTAssertEqual(end(next: true, auto: false, suggestions: true), .finishAndClose, "pinned: with Up Next present suggestions never show")
        XCTAssertEqual(end(suggestions: true), .showSuggestions)
        XCTAssertEqual(end(auto: false, suggestions: true), .showSuggestions, "a film ends on suggestions whatever auto-play says")
        XCTAssertEqual(end(), .finishAndClose)
    }

    func testLeavingBeforeTheStreamReachesYourPlaceKeepsIt() {
        XCTAssertEqual(PlayerProgress.place(seekingTo: nil, openingAt: 2144, clock: 0), 2144, "0:00 is only where the clock starts")
        XCTAssertEqual(PlayerProgress.place(seekingTo: 2200, openingAt: 2144, clock: 0), 2200, "a newer seek wins")
        XCTAssertEqual(PlayerProgress.place(seekingTo: nil, openingAt: nil, clock: 90), 90)
    }

    func testAStreamThatStopsShortOfItsLengthIsNotFinished() {
        func cut(_ place: Double, of duration: Double, last: Double? = nil) -> Bool { PlayerProgress.wasCutShort(at: place, duration: duration, lastCut: last) }
        XCTAssertTrue(cut(66, of: 420))
        XCTAssertTrue(cut(6600, of: 7200), "ten minutes left is not the end")
        XCTAssertFalse(cut(7100, of: 7200), "the length can be a little longer than the picture")
        XCTAssertFalse(cut(7200, of: 7200))
        XCTAssertFalse(cut(66, of: 0), "no length known: the stream's word is all there is")
        XCTAssertFalse(cut(66, of: .infinity))
        XCTAssertFalse(cut(6600, of: 7200, last: 6601), "the same place twice, near the end: the length was wrong")
        XCTAssertTrue(cut(6600, of: 7200, last: 3000), "another drop elsewhere")
        XCTAssertTrue(cut(3000, of: 7200, last: 3000), "half a file is never a finished viewing")
    }
}
