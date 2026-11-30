import XCTest
@testable import FlowKit

final class LiveStartPatienceTests: XCTestCase {
    func testAChannelThatSendsNothingIsGivenUpOnAfterEightSeconds() {
        var patience = LiveStartPatience(measured: true)
        XCTAssertFalse(patience.shouldGiveUp(after: 7.9, buffered: 0))
        XCTAssertTrue(patience.shouldGiveUp(after: 8, buffered: 0))
    }

    func testAPictureStillArrivingKeepsItWaiting() {
        var patience = LiveStartPatience(measured: true)
        XCTAssertFalse(patience.shouldGiveUp(after: 6, buffered: 0.5))
        // Eight seconds from the last time more came in, not from the start.
        XCTAssertFalse(patience.shouldGiveUp(after: 13, buffered: 0.5))
        XCTAssertTrue(patience.shouldGiveUp(after: 14, buffered: 0.5))
    }

    func testHoweverSlowlyItArrivesItIsNeverLongerThanThirtySeconds() {
        var patience = LiveStartPatience(measured: true)
        var buffered = 0.0
        var elapsed = 0.0
        while elapsed < 29.5 {
            elapsed += 0.5
            buffered += 0.1
            XCTAssertFalse(patience.shouldGiveUp(after: elapsed, buffered: buffered), "at \(elapsed) s")
        }
        XCTAssertTrue(patience.shouldGiveUp(after: 30, buffered: buffered + 0.1))
    }

    func testAPlayerThatCantSayWaitsFifteenSeconds() {
        var patience = LiveStartPatience(measured: false)
        XCTAssertFalse(patience.shouldGiveUp(after: 14.9, buffered: nil))
        XCTAssertTrue(patience.shouldGiveUp(after: 15, buffered: nil))
    }
}
