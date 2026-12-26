import XCTest

/// Launch, Home and the five tabs, signed in to a server. The test library has Night of the Living Dead part watched and Pioneer
/// One's second episode next, so both sit in Up Next; Home's lead turns through the server's newest titles.
final class HomeAndTabsUITests: FlowUITestCase {
    override func setUp() {
        super.setUp()
        launchSignedIn()
    }

    func testLaunchLandsOnHomeWithTheTopPickAsItsLead() {
        XCTAssertTrue(leadPrimary.appears(within: patience), "the lead offers Play (or Resume, for a pick that was started)")
        XCTAssertTrue(leadPicture.exists, "and shows the pick's picture")
        XCTAssertTrue(anyElement(startingWith: "Title 1 of").exists, "it starts on the first pick")
        // What is in progress has a row of its own.
        XCTAssertTrue(text("Up Next").exists, "Continue Watching stays in its own row")
        XCTAssertFalse(btn("See All Up Next").exists, "with no See All, as the row already has every title")
    }

    func testLeadTurnsWithASwipeAndSaysWhichOneIsShown() {
        XCTAssertTrue(anyElement(startingWith: "Title 1 of").appears(within: patience), "it starts on the first pick")
        // The picture's label ends with the time a started pick would end, which moves with the clock, so only the title
        // before the first comma is compared.
        func shownTitle() -> String { String(leadPicture.label.split(separator: ",").first ?? "") }
        let first = shownTitle()
        swipeLead(left: true)
        XCTAssertTrue(anyElement(startingWith: "Title 2 of").appears(within: 10), "a swipe left brings in the second pick")
        XCTAssertTrue(waitUntil(10) { shownTitle() != first }, "its picture is a different title's")
        swipeLead(left: false)
        XCTAssertTrue(anyElement(startingWith: "Title 1 of").appears(within: 10), "a swipe right comes back to the first")
        XCTAssertTrue(waitUntil(10) { shownTitle() == first }, "and to its title")
    }

    /// A swipe across the upper part of the window, where the lead's picture is.
    private func swipeLead(left: Bool) {
        let window = app.windows.firstMatch
        let right = window.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.25))
        let leftEdge = window.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.25))
        (left ? right : leftEdge).press(forDuration: 0.05, thenDragTo: left ? leftEdge : right)
    }

    func testUpNextListsWhatIsInProgress() {
        let film = element("continue-\(Self.film)")
        XCTAssertTrue(reveal(film), "Up Next has the film that was stopped partway")
        // The card comes first, and its length once the server has answered.
        XCTAssertTrue(waitUntil(patience) { film.label.hasPrefix(Self.filmTitle) && film.label.contains("left") }, "with the time left in its spoken label, got \(film.label)")
        XCTAssertTrue(element("continue-\(Self.show)").appears(within: patience), "and the show whose next episode is waiting")
    }

    func testThePictureOpensTheLeadsPageAndBackReturnsHome() {
        leadPicture.tap()
        XCTAssertTrue(titlePagePlay.appears(within: patience), "the pick's page offers Play or Resume")
        XCTAssertTrue(waitUntilGone(leadWatchlist), "Home is covered when the page transition ends")
        goBack()
        waitForHome()
    }

    func testPressingHomeOnATitlePageGoesBackToHome() {
        leadPicture.tap()
        XCTAssertTrue(titlePagePlay.appears(within: patience), "the pick's page offers Play or Resume")
        XCTAssertTrue(waitUntilGone(leadWatchlist), "Home is covered when the page transition ends")
        openTab("Home")
        waitForHome()
    }

    func testEachTabOpensItsScreen() {
        openTab("Explore")
        XCTAssertTrue(element("needs-tmdb").appears(within: patience), "Explore says what a TMDB key adds")

        openTab("Library")
        XCTAssertTrue(button(startingWith: "Upcoming").appears(within: patience), "Library lists its pages, Upcoming first")

        openTab("Live TV")
        XCTAssertTrue(btn("Add Provider").appears(within: patience), "Live TV, with no channels set up, offers to add some")

        openTab("Search")
        XCTAssertTrue(element("search-field").appears(within: patience), "Search has its field")

        openTab("Home")
        waitForHome()
    }

    func testTabsKeepTheirOwnPages() {
        // A page pushed on one tab stays there while another tab is used.
        leadPicture.tap()
        XCTAssertTrue(titlePagePlay.appears(within: patience))
        openTab("Library")
        XCTAssertTrue(button(startingWith: "Upcoming").appears(within: patience))
        openTab("Home")
        XCTAssertTrue(titlePagePlay.appears(within: patience), "Home still shows the page that was open")
        XCTAssertFalse(leadWatchlist.exists, "and not its root")
    }
}
