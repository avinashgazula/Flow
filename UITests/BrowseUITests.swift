import XCTest

/// Search, Library and Sports with a server and no TMDB key. Search looks through the server; Sports asks TheSportsDB for real
/// teams and games, so what is on when a test runs is never counted on.
final class BrowseUITests: FlowUITestCase {
    override func setUp() {
        super.setUp()
        launchSignedIn()
    }

    // MARK: Search

    func testTypingASearchShowsItsResultsAndOpensOne() {
        openTab("Search")
        let field = element("search-field")
        XCTAssertTrue(field.appears(within: patience), "Search has its field")
        field.tap()
        field.typeText(Self.watchedFilmTitle)
        let result = button(startingWith: Self.watchedFilmTitle)
        XCTAssertTrue(result.appears(within: patience), "the server's \(Self.watchedFilmTitle) is among the results")
        result.tap()
        openTitleMenu()
        XCTAssertTrue(btn("Mark as Unwatched").appears(within: patience),
                      "the title's page opens, and the history says it was watched")
    }

    func testASearchWithNoMatchSaysSoAndClearEmptiesTheField() {
        openTab("Search")
        let field = element("search-field")
        XCTAssertTrue(field.appears(within: patience))
        field.tap()
        field.typeText("zzqqxx")
        XCTAssertTrue(text(startingWith: "No Results").appears(within: patience), "a query that matches nothing says so")
        btn("Clear Search").tap()
        XCTAssertTrue(waitUntilGone(text(startingWith: "No Results"), timeout: 10), "Clear Search returns to the suggestions")
        XCTAssertFalse(btn("Clear Search").exists, "and the clear button goes with the text")
    }

    // MARK: Library

    func testLibraryListsItsPagesAndEachOpens() {
        openTab("Library")
        let pages: [(row: String, head: String)] = [
            ("Upcoming", "Upcoming"), ("Sports", "Sports"), ("Stats", "Stats"), ("Downloads", "Downloads"),
        ]
        for page in pages {
            let row = button(startingWith: page.row)
            XCTAssertTrue(row.appears(within: patience), "Library lists \(page.row)")
            XCTAssertTrue(reveal(row), "\(page.row) can be tapped")
            row.tap()
            XCTAssertTrue(text(page.head).appears(within: patience), "\(page.row) opens a page headed \(page.head)")
            goBack(from: page.head)
            XCTAssertTrue(button(startingWith: "Upcoming").appears(within: patience), "Back returns to the Library")
        }
    }

    func testAFilmAddedToBothListsShowsInTheLibrary() {
        openFilm()
        let add = btn("Add to Watchlist")
        XCTAssertTrue(reveal(add))
        add.tap()
        XCTAssertTrue(btn("Remove from Watchlist").appears(within: 10), "it is on the watchlist")
        openTitleMenu()
        btn("Add to Favourites").tap()
        XCTAssertTrue(text(startingWith: "Added to Favourites").appears(within: patience), "and a favourite")
        openTab("Library")
        XCTAssertTrue(text("Continue Watching").appears(within: patience), "Library has a Continue Watching section")
        // Each list's title is its See All link; Continue Watching has none while the row already holds every title.
        XCTAssertTrue(reveal(btn("See All Watchlist")), "and a Watchlist")
        XCTAssertTrue(reveal(btn("See All Favourites")), "and Favourites")
    }

    func testHistoryListsTheWatchedTitles() {
        openTab("Library")
        let all = btn("See All Watch History")
        XCTAssertTrue(all.appears(within: patience), "Library has a Watch History section")
        XCTAssertTrue(reveal(all), "whose title opens all of it")
        all.tap()
        XCTAssertTrue(text("Watch History").appears(within: patience), "on a page of its own")
        XCTAssertTrue(button(startingWith: Self.watchedFilmTitle).appears(within: patience), "History lists the film watched two days ago")
    }

    // MARK: Sports

    func testFollowingATeamListsItsGames() {
        openTab("Library")
        let row = button(startingWith: "Sports")
        XCTAssertTrue(row.appears(within: patience))
        XCTAssertTrue(reveal(row), "Sports can be tapped")
        row.tap()
        btn("Follow a Team").tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.appears(within: patience), "the sheet searches for teams")
        field.tap()
        field.typeText("zzqqxx")
        XCTAssertTrue(text("No teams called “zzqqxx”.").appears(within: patience), "a name nobody has says so")
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 6) + "arsenal")
        let team = btn("Arsenal")
        XCTAssertTrue(team.appears(within: patience), "a real team is found")
        XCTAssertFalse(team.isSelected)
        team.tap()
        XCTAssertTrue(waitUntil(10) { team.isSelected }, "pressing a team follows it")
        team.tap()
        XCTAssertTrue(waitUntil(10) { !team.isSelected }, "and again unfollows it")
        team.tap()
        XCTAssertTrue(waitUntil(10) { team.isSelected })
        // The keyboard's own button for search closes it, and with it the Cancel that stands in for Done on some releases.
        if btn("Close").exists, btn("Close").isHittable, !btn("Done").exists { btn("Close").tap() }
        btn("Done").tap()
        let game = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Arsenal' AND label CONTAINS ' vs '"))
        XCTAssertTrue(game.firstMatch.appears(within: patience), "the team's games are listed")
        // A result reads out its score ("Arsenal vs Everton, Yesterday, 2 to 1") and is no way to a channel.
        let result = app.buttons.matching(NSPredicate(format: "label MATCHES '.*Arsenal.*, [0-9]+ to [0-9]+'")).firstMatch
        XCTAssertTrue(result.appears(within: patience), "with its last result")
        XCTAssertFalse(result.isEnabled, "which isn't a button to a channel, as the game is over")
    }

}

/// What TMDB adds: discovery, people, trailers and release dates. It needs a key, which a build has from Config/Secrets.xcconfig (never
/// in the repository), so without one each of these is reported as skipped, not passed.
final class TMDBUITests: FlowUITestCase {
    override func setUpWithError() throws {
        launchSignedIn(tmdb: true)
        openTab("Explore")
        XCTAssertTrue(waitUntil(patience) { self.element("needs-tmdb").exists || self.btn("Filters").exists }, "Explore opens")
        if element("needs-tmdb").exists { throw XCTSkip("This build has no TMDB key (Config/Secrets.xcconfig).") }
    }

    /// The titles on Explore's posters, whatever they are today: a poster is the only button there taller than a chip.
    private func posters() -> Set<String> {
        Set(app.buttons.allElementsBoundByIndex.filter { $0.frame.height > 120 }.map(\.label))
    }

    private func waitForPosters(otherThan old: Set<String> = [], _ message: String) -> Set<String> {
        var now: Set<String> = []
        XCTAssertTrue(waitUntil(patience) { now = self.posters(); return !now.isEmpty && now.isDisjoint(with: old) }, message)
        return now
    }

    func testExploreSwitchesBetweenFilmsAndShows() {
        let films = waitForPosters("Explore starts on trending films")
        btn("TV Shows").tap()
        _ = waitForPosters(otherThan: films, "TV Shows lists other titles")
        btn("Movies").tap()
        XCTAssertTrue(waitUntil(patience) { !self.posters().isDisjoint(with: films) }, "Movies brings the films back")
    }

    func testAGenreChipFiltersTheGrid() {
        let all = waitForPosters("Explore starts on trending films")
        btn("Action").tap()
        XCTAssertTrue(waitUntil(patience) { let now = self.posters(); return !now.isEmpty && now != all }, "Action lists its own films")
        btn("All").tap()
        XCTAssertTrue(waitUntil(patience) { self.posters() == all }, "All clears the filter")
    }

    func testTheFiltersSheetOpensAndCloses() {
        btn("Filters").tap()
        XCTAssertTrue(btn("Reset").appears(within: patience), "the filters sheet opens with its Reset button")
        btn("Done").tap()
        XCTAssertTrue(waitUntilGone(btn("Reset"), timeout: 10), "Done closes it")
        XCTAssertTrue(btn("Filters").exists, "back on Explore")
    }

    func testPeopleAreFoundToo() {
        openTab("Search")
        let field = element("search-field")
        XCTAssertTrue(field.appears(within: patience))
        field.tap()
        field.typeText("Zendaya")
        XCTAssertTrue(button(startingWith: "Zendaya").appears(within: patience), "a cast member is a result")
    }

    func testTheTrailerPlaysFromMoreAndTheOthersAreARowOnThePage() {
        openLink("flow://title/movie/693134", expecting: element("detail-more-menu"))
        openTitleMenu()
        XCTAssertTrue(btn("Trailer").appears(within: patience), "More has the one trailer")
        XCTAssertFalse(btn("Trailers").exists, "and no list of them")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.2)).tap()
        XCTAssertTrue(reveal(text("Trailers & Clips"), maxSwipes: 16) || reveal(button(startingWith: "Teaser"), maxSwipes: 16), "the others are on the page")
    }

    func testUpcomingListsReleaseDates() {
        openLink("flow://upcoming", expecting: text("Upcoming"))
        XCTAssertTrue(waitUntil(patience) { self.btn("Add All to Calendar").exists || self.anyElement(startingWith: "Nothing Coming Up").exists },
                      "the page lists what is coming up for this library, or says there is nothing")
    }
}
