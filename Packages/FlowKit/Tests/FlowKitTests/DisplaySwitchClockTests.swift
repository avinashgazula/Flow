import XCTest
@testable import FlowKit

final class DisplaySwitchClockTests: XCTestCase {
    func testAChangeHoldsFromTheAskingToItsEnd() {
        var clock = DisplaySwitchClock()
        XCTAssertTrue(clock.isSwitching(requested: 10, now: 10.02), "asked for, but not reported yet")
        clock.begin(at: 10.05)
        XCTAssertTrue(clock.isSwitching(requested: 10, now: 12.9))
        clock.end()
        XCTAssertFalse(clock.isSwitching(requested: 10, now: 12.95))
    }

    func testNothingToChangeIsOverQuickly() {
        XCTAssertFalse(DisplaySwitchClock().isSwitching(requested: 10, now: 10.3))
    }

    /// Leaving one film and opening another: two starts and only one end.
    func testOverlappingChangesEndTogether() {
        var clock = DisplaySwitchClock()
        clock.begin(at: 1)
        clock.begin(at: 3)
        XCTAssertTrue(clock.isSwitching(requested: 2.9, now: 4))
        clock.end()
        XCTAssertFalse(clock.isSwitching(requested: 2.9, now: 6))
        XCTAssertTrue(clock.isSwitching(requested: 20, now: 20.1))
        XCTAssertFalse(clock.isSwitching(requested: 20, now: 20.3), "the missing end is forgotten")
    }

    func testAnEndAndAStartAtTheSameMomentIsStillChanging() {
        var clock = DisplaySwitchClock()
        clock.begin(at: 1)
        clock.end()
        clock.begin(at: 4)
        XCTAssertTrue(clock.isSwitching(requested: 3.9, now: 5))
    }

    func testAChangeThatNeverEndsLetsGo() {
        var clock = DisplaySwitchClock()
        clock.begin(at: 1)
        XCTAssertFalse(clock.isSwitching(requested: 0.9, now: 5.1))
    }
}
