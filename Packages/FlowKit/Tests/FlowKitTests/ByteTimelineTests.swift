import XCTest
@testable import FlowKit

final class ByteTimelineTests: XCTestCase {
    func testItStartsAsAStraightLineAndBendsToWhatItLearns() throws {
        var line = try XCTUnwrap(ByteTimeline(duration: 1000))
        XCTAssertEqual(line.fraction(for: 500), 0.5, accuracy: 0.0001)
        line.learn(time: 400, fraction: 0.5)
        XCTAssertEqual(line.fraction(for: 400), 0.5, accuracy: 0.0001)
        XCTAssertEqual(line.fraction(for: 200), 0.25, accuracy: 0.0001)
        XCTAssertEqual(line.fraction(for: 700), 0.75, accuracy: 0.0001)
        XCTAssertEqual(line.fraction(for: -5), 0)
        XCTAssertEqual(line.fraction(for: 5000), 1, accuracy: 0.0001)
    }

    func testAPlaceThatContradictsItsNeighboursIsLeftOut() throws {
        var line = try XCTUnwrap(ByteTimeline(duration: 1000))
        line.learn(time: 400, fraction: 0.5)
        let before = line
        line.learn(time: 600, fraction: 0.4)
        line.learn(time: 400, fraction: 0.45)
        line.learn(time: .nan, fraction: 0.7)
        line.learn(time: 2000, fraction: 0.9)
        XCTAssertEqual(line, before)
        XCTAssertNil(ByteTimeline(duration: 0))
        XCTAssertNil(ByteTimeline(duration: .infinity))
    }

    /// A film whose quiet scenes take a third of the room its loud ones do: every place is found in at most four tries.
    func testAnUnevenFilmIsFoundInAFewTries() throws {
        let duration = 10_629.0
        func rate(_ minute: Int) -> Double { [30, 12, 25, 38, 18, 33, 14][(minute * 5) % 7] }
        var bytes = [0.0]
        for second in 0..<Int(duration) { bytes.append(bytes[second] + rate(second / 60)) }
        let total = bytes.last!
        func time(at fraction: Double) -> Double { Double(bytes.firstIndex { $0 >= fraction * total } ?? Int(duration)) }
        for target in [60.0, 900, 5315, 7777, 10_500] {
            var line = try XCTUnwrap(ByteTimeline(duration: duration))
            var tries = 0, landed = -1.0
            while tries < 4, !ByteTimeline.isNear(landed, target: target) {
                let fraction = line.fraction(for: ByteTimeline.aim(for: target))
                landed = time(at: fraction)
                line.learn(time: landed, fraction: fraction)
                tries += 1
            }
            XCTAssertTrue(ByteTimeline.isNear(landed, target: target), "\(target): at \(landed) after \(tries)")
        }
    }
}
