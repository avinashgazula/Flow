import XCTest
@testable import FlowKit

final class OpeningWaitTests: XCTestCase {
    func testTheLogoKeepsLightingUpAndIsOnlyAllLitWhenTheFilmIsThere() {
        var last = 0.0
        for second in 1...30 {
            let now = OpeningWait.lit(loaded: 0.1, after: Double(second))
            XCTAssertGreaterThan(now, last, "still moving after \(second) s")
            last = now
        }
        XCTAssertLessThan(last, 0.96)
        XCTAssertEqual(OpeningWait.lit(loaded: 0.99, after: 1), 0.96)
        XCTAssertEqual(OpeningWait.lit(loaded: 1, after: 0), 1)
    }

    func testWhatHasReallyLoadedCountsWhenItIsFurther() {
        XCTAssertEqual(OpeningWait.lit(loaded: 0.7, after: 1), 0.7)
    }

    func testFactsWaitTakeTurnsAndTheLastOneStays() {
        XCTAssertNil(OpeningWait.fact(after: 3.9, count: 3))
        XCTAssertEqual([4, 8.9, 9, 14, 60].map { OpeningWait.fact(after: $0, count: 3) }, [0, 0, 1, 2, 2])
        XCTAssertNil(OpeningWait.fact(after: 60, count: 0))
    }

    func testFactsAreTheTaglineTheCastAndWhoMadeIt() {
        let film = MediaItem(type: .movie, ids: ExternalIDs(tmdb: 1), title: "Film")
        let cast = ["Ann", "Ben", "Cy", "Di"].enumerated().map { CastMember(id: $0.offset, name: $0.element, role: "", order: $0.offset) }
        let crew = [CastMember(id: 9, name: "Eve", role: "Director"), CastMember(id: 10, name: "Fay", role: "Writer")]
        XCTAssertEqual(OpeningWait.facts(MediaDetail(item: film, tagline: " Look up. ", cast: cast.reversed(), crew: crew)),
                       ["Look up.", "With Ann, Ben and Cy", "Directed by Eve"])
        XCTAssertEqual(OpeningWait.facts(MediaDetail(item: film, tagline: "", cast: [cast[0]])), ["With Ann"])
        XCTAssertEqual(OpeningWait.facts(MediaDetail(item: film)), [])
    }

    func testPicturesFollowTheArtworkAndComeBackToIt() {
        let film = MediaItem(type: .movie, ids: ExternalIDs(tmdb: 1), title: "Film", backdropPath: "/own.jpg")
        XCTAssertEqual(OpeningWait.pictures(MediaDetail(item: film, stills: ["/a.jpg", "/own.jpg", "/b.jpg"]), artwork: "/own.jpg"), ["/a.jpg", "/b.jpg", "/own.jpg"])
        XCTAssertEqual(OpeningWait.pictures(MediaDetail(item: film, stills: ["/a.jpg"]), artwork: nil), ["/a.jpg", "/own.jpg"])
        XCTAssertEqual(OpeningWait.pictures(MediaDetail(item: film, stills: ["/own.jpg"]), artwork: "/own.jpg"), [])
        XCTAssertEqual(OpeningWait.pictures(MediaDetail(item: film), artwork: "/own.jpg"), [], "details saved before there were any")
    }
}
