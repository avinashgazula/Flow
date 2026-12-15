import XCTest
@testable import FlowKit

final class LiveReconnectTests: XCTestCase {
    func testAPictureThatStandsStillIsFrozenEvenWhileThePlayerSaysItPlays() {
        var head = LivePlayhead()
        head.note(position: 5, at: 1)
        head.note(position: 6, at: 2)
        XCTAssertFalse(head.isFrozen(at: 13))
        head.note(position: 6.01, at: 13)
        XCTAssertTrue(head.isFrozen(at: 14))
        head.note(position: 0, at: 14)
        XCTAssertFalse(head.isFrozen(at: 25), "A feed that starts its clock again is moving")
        head.rest(at: 40)
        XCTAssertFalse(head.isFrozen(at: 50), "A pause isn't a freeze")
    }

    func testASteadyChannelIsAlwaysTriedAgain() {
        var reconnect = LiveReconnect()
        for _ in 0..<20 { XCTAssertTrue(reconnect.shouldTryAgain(afterPlaying: 600)) }
        XCTAssertTrue(reconnect.shouldTryAgain(afterPlaying: nil), "Off the air for a moment")
        XCTAssertTrue(reconnect.shouldTryAgain(afterPlaying: 5))
        XCTAssertFalse(reconnect.shouldTryAgain(afterPlaying: 5))
    }

    func testAChannelThatNeverStartsIsNotTriedAgain() {
        var reconnect = LiveReconnect()
        XCTAssertFalse(reconnect.shouldTryAgain(afterPlaying: nil))
    }

    func testTheChannelListIsTheOnesAroundTheOneThatIsOn() {
        let channels = (0..<1000).map { Channel(id: "\($0)", providerID: "p", name: "\($0)", group: "News", streamURL: URL(string: "https://example.org/\($0)")!) }
        func ids(_ id: String) -> [String] { LiveLineup.nearby(channels, to: id, limit: 10).map { $0.id } }
        XCTAssertEqual(ids("500"), (495..<505).map(String.init))
        XCTAssertEqual(ids("0"), (0..<10).map(String.init))
        XCTAssertEqual(ids("999"), (990..<1000).map(String.init))
        XCTAssertEqual(ids("gone"), (0..<10).map(String.init))
        XCTAssertEqual(LiveLineup.nearby(channels.prefix(4), to: "2", limit: 10).count, 4)
    }

    func testAGuideCutShortSaysSo() {
        let whole = "<tv><programme channel=\"a\" start=\"20260101100000 +0000\" stop=\"20260101110000 +0000\"><title>News</title></programme></tv>"
        XCTAssertFalse(XMLTVParser.parse(Data(whole.utf8)).isPartial)
        let cut = XMLTVParser.parse(Data(whole.dropLast(5).utf8))
        XCTAssertTrue(cut.isPartial)
        XCTAssertEqual(cut.programmes["a"]?.count, 1)
        var merged = EPG()
        merged.merge(cut)
        XCTAssertTrue(merged.isPartial)
    }

    func testAClockStuckWhereItBeganHasNotMoved() {
        var head = LivePlayhead()
        head.note(position: 0, at: 0)
        head.note(position: 0, at: 5)
        XCTAssertFalse(head.hasMoved)
        XCTAssertTrue(head.isFrozen(at: 12))
        head.note(position: 0.3, at: 13)
        XCTAssertTrue(head.hasMoved)
    }

    func testAPartialGuideIsFilledFromTheOlderOne() {
        func show(_ title: String, _ channel: String, _ from: Double, _ to: Double) -> Programme {
            Programme(channelID: channel, title: title, start: Date(timeIntervalSince1970: from * 3600), end: Date(timeIntervalSince1970: to * 3600))
        }
        let older = EPG(programmes: ["a": [show("Over", "a", 1, 2), show("Before", "a", 9, 10), show("Old name", "a", 10, 11), show("Between", "a", 12, 13), show("Later", "a", 14, 15)],
                                     "b": [show("Over", "b", 1, 2), show("Kept", "b", 10, 11)],
                                     "c": [show("Over", "c", 1, 2)]])
        let fresh = EPG(programmes: ["a": [show("New name", "a", 10, 11.5), show("New", "a", 13, 14)]])
        let filled = fresh.filled(from: older, since: Date(timeIntervalSince1970: 8 * 3600))
        XCTAssertEqual(filled.programmes["a"]?.map(\.title), ["Before", "New name", "Between", "New", "Later"])
        XCTAssertEqual(filled.programmes["b"]?.map(\.title), ["Kept"])
        XCTAssertNil(filled.programmes["c"])
    }
}
