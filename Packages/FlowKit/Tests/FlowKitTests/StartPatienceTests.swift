import XCTest
@testable import FlowKit

final class StartPatienceTests: XCTestCase {
    private func source(_ id: String, _ resolution: VideoResolution = .unknown, gigabytes: Double? = nil) -> StreamSource {
        var source = StreamSource(id: id, category: .addons, providerID: "p", providerName: "P", title: id, filename: "\(id).mkv",
                                  location: .url(URL(string: "https://example.com/\(id).mkv")!, headers: [:]))
        source.traits.resolution = resolution
        source.traits.sizeBytes = gigabytes.map { Int64($0 * 1_000_000_000) }
        return source
    }

    private func moves(_ waited: Int, open: Int? = 1, buffered: Double? = nil, progress: Double = 0.4, soFar: Int = 0, enabled: Bool = true, left: Int = 3) -> Bool {
        StartPatience.movesOn(waited: waited, sinceOpen: open, buffered: buffered, progress: progress, movesSoFar: soFar, tryNextEnabled: enabled, alternativesLeft: left)
    }

    func testMovesOnOnlyAfterAFairWait() {
        XCTAssertFalse(moves(24))
        XCTAssertTrue(moves(25))
        XCTAssertLessThan(StartPatience.offerAfter, StartPatience.moveOnAfter)
    }

    func testOneThatStopsRightAfterItsFirstPicturesIsNotTakenForAWorkingOne() {
        XCTAssertFalse(StartPatience.stumbled(begun: 7, played: 0.5), "a short wait at the start is ordinary")
        XCTAssertTrue(StartPatience.stumbled(begun: 8, played: 0.5))
        XCTAssertTrue(StartPatience.stumbled(begun: 20, played: 5))
        XCTAssertFalse(StartPatience.stumbled(begun: 9, played: 7), "one pause to load is not a source that can't keep up")
        // The watch ends at settledAfter, so a source that plays at full speed is never judged past it.
        XCTAssertFalse(StartPatience.stumbled(begun: 10, played: StartPatience.settledAfter))
    }

    func testOneThatNeverOpensIsLeftSooner() {
        XCTAssertFalse(moves(14, open: nil))
        XCTAssertTrue(moves(15, open: nil))
    }

    func testOneThatArrivesSlowerThanItPlaysIsLeftSooner() {
        XCTAssertFalse(moves(9, open: 7, buffered: 0), "too early to say")
        XCTAssertTrue(moves(10, open: 8, buffered: 2))
        XCTAssertFalse(moves(10, open: 8, buffered: 6), "keeping up")
        XCTAssertFalse(moves(10, open: 8, buffered: nil), "a player that can't say how much it has")
    }

    func testOneThatIsNearlyThereGetsLonger() {
        XCTAssertFalse(moves(30, progress: 0.9))
        XCTAssertTrue(moves(35, progress: 0.9))
    }

    func testStaysWithNothingElseToTryOrWhenTheViewerSaidSo() {
        XCTAssertFalse(moves(60, left: 0))
        XCTAssertFalse(moves(60, enabled: false))
    }

    func testStopsMovingWhenTheConnectionIsTheSlowPart() {
        XCTAssertTrue(moves(25, soFar: 1))
        XCTAssertFalse(moves(300, soFar: StartPatience.mostMoves))
    }

    func testAnOpenStreamThatIsStillFillingKeepsItsPlayer() {
        XCTAssertTrue(StartPatience.waitsForData(isOpen: true, isLocal: false, bufferedAhead: 4))
        XCTAssertFalse(StartPatience.waitsForData(isOpen: false, isLocal: false, bufferedAhead: 0), "never opened")
        XCTAssertFalse(StartPatience.waitsForData(isOpen: true, isLocal: false, bufferedAhead: 30), "has plenty and still won't play")
        XCTAssertFalse(StartPatience.waitsForData(isOpen: true, isLocal: true, bufferedAhead: 1), "a file on the device is never waiting for a network")
    }

    func testTheNextOneIsLighter() {
        let slow = source("slow", .uhd4k, gigabytes: 60)
        let same = source("same", .uhd4k, gigabytes: 55)
        let web = source("web", .uhd4k, gigabytes: 18)
        let small = source("small", .hd1080, gigabytes: 4)
        XCTAssertEqual(StartPatience.lighter(than: slow, among: [same, web, small])?.id, "web", "the best of the lighter ones, not the smallest")
        XCTAssertEqual(StartPatience.lighter(than: small, among: [same, web])?.id, "same", "nothing lighter: the next in the list")
        XCTAssertNil(StartPatience.lighter(than: slow, among: []))
    }

    func testWithoutSizesTheResolutionDecides() {
        let slow = source("slow", .uhd4k)
        XCTAssertEqual(StartPatience.lighter(than: slow, among: [source("a", .uhd4k, gigabytes: 40), source("b"), source("c", .hd1080)])?.id, "c")
    }

    func testTheNoticeSaysWhy() {
        XCTAssertEqual(PlayerNotices.tryingNextSource(provider: "Jellyfin", resolutionLabel: "1080p", tooSlow: true),
                       "That source was too slow, so Marquee is trying Jellyfin 1080p.")
    }
}
