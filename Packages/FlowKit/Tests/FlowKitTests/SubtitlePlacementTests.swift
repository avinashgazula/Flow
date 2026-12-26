import XCTest
@testable import FlowKit

/// Lines under a wide film stand in the black bar or in the picture, never across the edge between them.
final class SubtitlePlacementTests: XCTestCase {
    private func bar(_ width: Double, _ height: Double, on screen: (Double, Double) = (1920, 1080)) -> Double {
        SubtitlePlacement.bar(pictureWidth: width, pictureHeight: height, screenWidth: screen.0, screenHeight: screen.1)
    }

    func testTheBarUnderAPicture() {
        XCTAssertEqual(bar(3840, 1600), 140, accuracy: 0.1)
        XCTAssertEqual(bar(3840, 2160), 0)
        XCTAssertEqual(bar(1920, 1079), 0, "rounding is no bar")
        XCTAssertEqual(bar(1440, 1080), 0, "a narrow film has its bars at the sides")
        XCTAssertEqual(bar(0, 0), 0, "not known yet")
    }

    /// Apple TV's usual place is a twelfth of the screen up, which is where a 2.4:1 film's edge runs through the words.
    func testNothingStandsAcrossTheEdge() {
        for shape in [1.85, 2.0, 2.2, 2.35, 2.39, 2.4, 2.76] {
            let bar = bar(shape * 1000, 1000)
            for block in [54.0, 108, 162] {
                for (raise, floor) in [(0.0, 0.0), (54, 0), (200, 0), (0, 335)] {
                    let foot = SubtitlePlacement.inset(standard: 90, raise: raise, atLeast: floor, block: block, reserve: 108, bar: bar, screenHeight: 1080)
                    XCTAssertTrue(foot >= bar || foot + block <= bar, "\(shape):1, \(block) tall, raised \(raise), at least \(floor): \(foot)")
                    XCTAssertGreaterThanOrEqual(foot, 20, "off the edge of the screen")
                    XCTAssertGreaterThanOrEqual(foot, floor)
                }
            }
        }
    }

    func testOneLineAndTwoChooseTheSameSide() {
        func foot(_ block: Double, bar: Double) -> Double {
            SubtitlePlacement.inset(standard: 90, block: block, reserve: 108, bar: bar, screenHeight: 1080)
        }
        XCTAssertEqual(foot(54, bar: 140), 76, "just under the picture")
        XCTAssertEqual(foot(108, bar: 140), 22)
        XCTAssertGreaterThan(foot(54, bar: 130), 130, "one line would fit, but two wouldn't")
        XCTAssertGreaterThan(foot(108, bar: 130), 130)
        XCTAssertEqual(foot(54, bar: 0), 90, "a film that fills the screen is as it was")
    }

    func testTheBuiltInPlayerChoosesASideToo() {
        func options(_ bar: Double, raised: Double = 0, scale: Double = 1, controls: Double = 0, upright: Bool = false) -> [String] {
            var settings = SubtitleSettings()
            settings.verticalPosition = raised
            settings.fontScale = scale
            return MPVOptions.subtitlePlacement(settings, bar: bar, controls: controls, upright: upright).map(\.1)
        }
        XCTAssertEqual(options(0), ["yes", "34", "100"], "as mpv has it")
        XCTAssertEqual(options(140 / 1080), ["yes", "11", "100"], "two lines fit in the bar")
        XCTAssertEqual(options(140 / 1080, scale: 1.5), ["no", "34", "100"], "larger ones don't")
        XCTAssertEqual(options(21 / 1080), ["no", "34", "100"])
        XCTAssertEqual(options(140 / 1080, raised: 0.1), ["no", "34", "90"], "raised by the viewer, from the picture's own foot")
        XCTAssertEqual(options(140 / 1080, controls: MPVOptions.transportShare), ["yes", "34", "69"], "over Apple TV's transport bar")
        // iPhone and iPad, with controls that reach 120 points up.
        XCTAssertEqual(options(0, controls: 0.25), ["yes", "34", "75"])
        XCTAssertEqual(options(2.4 / 402, controls: 0.25), ["yes", "34", "75"], "a phone on its side")
        XCTAssertEqual(options(203 / 1032, controls: 0.07), ["no", "34", "100"], "two lines over the controls would cross the edge, so they go up into the picture")
        XCTAssertEqual(options(300 / 1032, controls: 0.07), ["yes", "34", "93"], "room over the controls in a taller bar")
        XCTAssertEqual(options(0.4, upright: true), ["no", "34", "100"], "held upright, on the picture")
        XCTAssertEqual(options(0.4, controls: 0.09, upright: true), ["no", "34", "100"], "which the controls don't reach")
    }
}
