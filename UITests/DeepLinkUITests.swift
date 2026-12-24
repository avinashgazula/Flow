import XCTest

/// `flow://` links, opened the way another app (a widget, Siri, a message) would. Each lands on the right screen.
final class DeepLinkUITests: FlowUITestCase {
    override func setUp() {
        super.setUp()
        launchSignedIn()
    }

    func testATitleLinkOpensThatTitlesPage() {
        openLink("flow://title/movie/\(Self.film)", expecting: titlePageResume)
        XCTAssertTrue(titlePageResume.appears(within: patience), "the film's page offers Resume")
        XCTAssertFalse(leadWatchlist.exists, "on top of Home")
    }

    func testATitleLinkForAShowAcceptsTvAsWellAsShow() {
        openLink("flow://title/tv/\(Self.show)", expecting: seasonHeading)
        XCTAssertTrue(titlePagePlay.appears(within: patience), "a show's page, offering its next episode")
        XCTAssertTrue(reveal(seasonHeading), "with its season")
    }

    func testATitleLinkFromAnotherTabComesToHome() {
        openTab("Library")
        XCTAssertTrue(button(startingWith: "Upcoming").appears(within: patience))
        openLink("flow://title/movie/\(Self.film)", expecting: titlePageResume)
        XCTAssertTrue(titlePageResume.appears(within: patience), "the page opens whichever tab was showing")
        XCTAssertFalse(button(startingWith: "Upcoming").exists, "and the Library is no longer on screen")
    }

    /// A short of two and a half minutes, which nobody leaves partway on the shared server.
    func testAPlayLinkOpensTheSourceListForAFilmNotStarted() {
        openLink("flow://play/movie/406956", expecting: btn("Search Again"))
        XCTAssertTrue(btn("Search Again").appears(within: patience), "the film's source list opens")
        XCTAssertTrue(firstSource.appears(within: patience), "with the server's file")
    }

    /// The film is one that was left partway, so the link carries on with it, even when it is what opened the app.
    func testAPlayLinkCarriesOnWithAFilmLeftPartway() {
        openLink("flow://play/movie/\(Self.film)", expecting: element("resume-loading"))
        XCTAssertTrue(waitUntil(patience) {
            self.btn("Close Player").exists || self.element("player-loading").exists || self.element("player-scrubber").exists
        }, "the player opens for the film")
        XCTAssertFalse(btn("Search Again").exists, "with no source list on the way")
    }

    func testAContinueLinkStartsPlaybackWithoutASecondChoice() {
        openLink("flow://continue", expecting: element("resume-loading"))
        XCTAssertTrue(waitUntil(patience) {
            self.btn("Close Player").exists || self.element("player-loading").exists || self.element("player-scrubber").exists
        }, "Continue opens the player for the most recent episode")
        XCTAssertFalse(btn("Search Again").exists)
        XCTAssertFalse(btn("Start from the Beginning").exists)
        XCTAssertFalse(element("resume-screen").exists)
    }

    func testAnUpcomingLinkOpensTheCalendar() {
        openLink("flow://upcoming", expecting: text("Upcoming"))
        XCTAssertTrue(text("Upcoming").appears(within: patience), "the Upcoming page opens")
        XCTAssertTrue(anyElement(startingWith: "Release Dates Need TMDB").appears(within: patience), "saying what it needs to list anything")
    }

    func testASearchLinkFillsTheSearchField() {
        openLink("flow://search?q=pioneer", expecting: element("search-field"))
        XCTAssertTrue(element("search-field").appears(within: patience), "the Search tab opens")
        XCTAssertEqual(element("search-field").value as? String, "pioneer", "with the query typed in")
        XCTAssertTrue(button(startingWith: Self.showTitle).appears(within: patience), "and its results")
    }

    func testASetupLinkOpensTheImportSheet() {
        openLink("flow://setup?d=bm90LWEtcmVhbC1zZXR1cA", expecting: btn("Read Setup"))
        XCTAssertTrue(btn("Read Setup").appears(within: patience), "the import sheet opens for the shared setup")
    }

    func testAnUnknownLinkIsIgnored() {
        openLink("flow://nonsense/here")
        // Nothing to wait for: the proof is that Home is still what is on screen a moment later.
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        XCTAssertTrue(leadWatchlist.exists, "Home stays as it was")
        XCTAssertFalse(btn("Read Setup").exists || btn("Search Again").exists, "and nothing opens over it")
    }
}
