import XCTest
@testable import FlowKit

final class PlaybackTimelineTests: XCTestCase {
    func testOldEngineCannotFinishOrMoveTheNewSource() {
        var state = PlaybackTimeline()
        let old = state.attempt
        XCTAssertTrue(state.tick(120, attempt: old, playing: true))
        state.changeSource(duration: 600)
        state.beginAttempt()
        XCTAssertEqual(state.reportingDuration(12), 600)
        XCTAssertEqual(state.loaded(duration: 600).jump, 120)
        XCTAssertFalse(state.canFinish(attempt: state.attempt, started: true))
        XCTAssertFalse(state.tick(599, attempt: old, playing: true))
        XCTAssertFalse(state.tick(121, attempt: state.attempt, playing: false))
        XCTAssertTrue(state.tick(121, attempt: state.attempt, playing: true))
        XCTAssertFalse(state.canFinish(attempt: old, started: true))
        XCTAssertTrue(state.canFinish(attempt: state.attempt, started: true))
        XCTAssertEqual(state.reportingDuration(601), 601)
        state.resetTitle()
        XCTAssertFalse(state.tick(122, attempt: old, playing: true))
        XCTAssertEqual(state.position, 0)
    }

    func testRetryDuringOpeningAndManualSeek() {
        var state = PlaybackTimeline()
        state.beginJump(52)
        XCTAssertFalse(state.tick(0, attempt: state.attempt, playing: true))
        state.beginAttempt()
        XCTAssertEqual(state.loaded(duration: 600).jump, 52)
        state.beginJump(52)
        state.seek(to: 18, userInitiated: true)
        XCTAssertNil(state.openingJump)
        XCTAssertFalse(state.tick(50, attempt: state.attempt, playing: true))
        state.beginAttempt()
        XCTAssertEqual(state.position, 18)
        XCTAssertEqual(state.loaded(duration: 600).jump, 18)
        state.seek(to: 18, userInitiated: false)
        state.endSeek(at: 17)
        XCTAssertEqual(state.clock, 17)
        XCTAssertFalse(state.tick(.nan, attempt: state.attempt, playing: true))
        XCTAssertFalse(state.tick(-1, attempt: state.attempt, playing: true))
    }

    func testStartupMeasurementsRequireExplicitOptIn() throws {
        XCTAssertNil(PlaybackStartup.enabled(environment: [:]))
        let trace = try XCTUnwrap(PlaybackStartup.enabled(environment: ["FLOW_PERF_DIAG": "1"]))
        trace.mark(.clockMoving)
    }

    /// Nothing to compare: these only write to the log. Measuring a read of nothing at all must not trip over its numbers.
    func testNotesOnReadsCanBeWritten() {
        PlaybackStartup.note(read: 0..<0, bytes: 0, status: 206, since: .now, measuring: true)
        PlaybackStartup.note(read: 1_048_576..<Int64.max, bytes: 65536, status: 206, since: .now, measuring: true)
        PlaybackStartup.note("not measuring", measuring: false)
    }

    func testOnlyFirstTimingForEachStageIsReported() {
        let delivered = expectation(description: "one sample")
        delivered.assertForOverFulfill = true
        let trace = PlaybackStartup { stage, ms in
            XCTAssertGreaterThanOrEqual(ms, 0)
            if stage == .firstMediaBytes { delivered.fulfill() }
            XCTAssertNotEqual(stage, .playing)
        }
        trace.mark(.opening)
        trace.mark(.firstMediaBytes)
        trace.mark(.firstMediaBytes)
        trace.mark(.cancelled)
        trace.mark(.playing)
        wait(for: [delivered], timeout: 1)
    }
}
