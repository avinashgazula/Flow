import XCTest

/// What differs between an iPhone and an iPad. The iPhone class is left out of the iPad run and the iPad class out of the
/// iPhone run (scripts/ui-test.sh), so nothing here is skipped at run time.

/// The player turns an iPhone to landscape and hands it back. An iPad keeps whichever way it is held.
final class PhonePlayerUITests: FlowUITestCase {
    private var window: XCUIElement { app.windows.firstMatch }

    func testThePlayerTurnsThePhoneToLandscapeAndClosingTurnsItBack() {
        launchSignedIn()
        XCTAssertLessThan(window.frame.width, window.frame.height, "the phone starts in portrait")
        openFilm()
        tapTitleResume()
        chooseFirstSource()
        waitForPlayback()
        XCTAssertTrue(waitUntil(15) { self.window.frame.width > self.window.frame.height }, "the player turns the phone to landscape")
        closePlayer()
        XCTAssertTrue(waitUntil(15) { self.window.frame.width < self.window.frame.height }, "closing the player turns it back to portrait")
        XCTAssertTrue(button(startingWith: "Resume").appears(within: patience), "on the title page again")
    }

    func testThePlayersControlsWorkInLandscape() {
        launchSignedIn()
        openFilm()
        tapTitleResume()
        chooseFirstSource()
        waitForPlayback()
        pausePlayback()
        btn("Options").tap()
        let speed = button(containing: "Speed")
        XCTAssertTrue(speed.appears(within: 10), "the options panel opens in landscape")
        // On a short screen the list scrolls: Advanced Options is the last row, and has to be reachable.
        let advanced = button(containing: "Advanced Options")
        var swipes = 0
        while !(advanced.exists && advanced.isHittable) && swipes < 6 {
            speed.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(advanced.exists && advanced.isHittable, "Advanced Options can be reached by scrolling the panel")
    }
}

/// The iPad's wide layouts: Home's lead as one wide picture with its words on a plate over the corner, a tab bar along the
/// top, and the same page and tab after the iPad is turned.
final class iPadLayoutUITests: FlowUITestCase {
    override func setUp() {
        super.setUp()
        XCUIDevice.shared.orientation = .landscapeLeft
        launchSignedIn()
    }

    func testHomesLeadRunsEdgeToEdgeFromTheTopWithItsWordsOverTheLowerLeft() {
        let resume = leadPrimary
        let backdrop = leadPicture
        XCTAssertTrue(resume.appears(within: patience), "the lead offers Play (or Resume)")
        XCTAssertTrue(backdrop.appears(within: patience), "and shows its backdrop")
        // The picture has no frame or gutter: it runs up under the top bar and to the window's right edge. A landscape iPad
        // may show the sidebar, so its left edge can be the sidebar's; it still has to take most of the window.
        let window = app.windows.firstMatch.frame
        XCTAssertGreaterThan(backdrop.frame.width, window.width * 0.6, "the picture spans the page")
        XCTAssertEqual(backdrop.frame.maxX, window.maxX, accuracy: 1, "to the window's right edge")
        XCTAssertLessThanOrEqual(backdrop.frame.minY, window.minY + 1, "and up under the top bar")
        // From 640 points the words sit at the lower left, over the fade.
        XCTAssertTrue(backdrop.frame.insetBy(dx: -1, dy: -1).contains(resume.frame), "Resume sits on the picture, not beside or under it")
        XCTAssertLessThan(resume.frame.midX, backdrop.frame.midX, "in its left half")
        XCTAssertGreaterThan(resume.frame.midY, backdrop.frame.midY, "and its lower half")
        XCTAssertTrue(leadWatchlist.frame.minX > resume.frame.maxX, "Watchlist, the round button, is beside it")
    }

    func testEveryTabIsReachableAlongTheTop() {
        for title in ["Explore", "Library", "Live TV", "Search", "Home"] {
            openTab(title)
        }
        waitForHome()
    }

    func testTurningTheiPadKeepsTheTabAndItsPage() {
        openTab("Library")
        XCTAssertTrue(button(startingWith: "Upcoming").appears(within: patience))
        turn(to: .portrait)
        XCTAssertTrue(button(startingWith: "Upcoming").appears(within: patience), "Library is still the open tab in portrait")
        tapWhenStill(button(startingWith: "Upcoming"), "the Upcoming row")
        XCTAssertTrue(anyElement(startingWith: "Release Dates Need TMDB").appears(within: patience), "its Upcoming page opens")
        turn(to: .landscapeLeft)
        XCTAssertTrue(anyElement(startingWith: "Release Dates Need TMDB").appears(within: patience), "and stays open after turning back")
        goBack(from: "Upcoming")
        XCTAssertTrue(button(startingWith: "Upcoming").appears(within: patience), "Back still leads to the Library")
    }

    func testTurningTheiPadKeepsATitlePageOpen() {
        openFilm()
        turn(to: .portrait)
        XCTAssertTrue(button(startingWith: "Resume").appears(within: patience), "the film's page survives the turn")
        turn(to: .landscapeRight)
        XCTAssertTrue(button(startingWith: "Resume").appears(within: patience), "and the turn back")
    }

    func testSettingsOpensAsALargeSheet() {
        btn("Settings").tap()
        let row = element("settings-row-general")
        XCTAssertTrue(row.appears(within: patience), "Settings opens")
        // A page-size sheet, not a narrow card: its rows are wide enough to read a title and a chevron.
        XCTAssertGreaterThan(row.frame.width, 500, "the iPad's Settings sheet is large")
    }
}
