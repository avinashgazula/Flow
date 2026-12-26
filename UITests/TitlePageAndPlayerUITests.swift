import XCTest

/// From a title's page to the picture and back: the page's actions, the source list, and the player with real taps on
/// its controls. The player tests play a whole film from the public demo server (long, so nothing ends while a test works).
///
/// Two classes, the page and the player, because parallel testing hands out whole classes: as one, they were the longest.
final class TitlePageUITests: FlowUITestCase {
    override func setUp() {
        super.setUp()
        let needsTwoSources = ["testResumeGoesBackToTheSource", "testAServersChip"].contains { name.contains($0) }
        // A server's own few details leave the show's page too short to scroll; TMDB's cast and similar titles make it long.
        launchSignedIn(extra: needsTwoSources ? Self.secondServer : [], tmdb: name.contains("testTheBarNamesTheShow"))
    }

    // MARK: The title page

    /// The picture is still on its way up, and the phone has only just turned.
    func testClosingWhileItOpensGoesBackToHome() {
        let card = element("continue-\(Self.film)")
        XCTAssertTrue(card.appears(within: patience), "Up Next has the film")
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.3)).tap()
        XCTAssertTrue(btn("Close Player").appears(within: patience), "there is a way out as soon as the picture has arrived")
        btn("Close Player").tap()
        XCTAssertTrue(waitUntilGone(btn("Close Player"), timeout: 10), "the player closes")
        XCTAssertFalse(btn("Close Player").appears(within: 4), "and nothing starts by itself afterwards")
        XCTAssertFalse(element("player-loading").exists, "nor is anything still loading")
        XCTAssertTrue(card.isHittable, "Home is back")
    }

    func testResumeGoesBackToTheSourceItLastPlayedFrom() {
        openFilm()
        // Nothing has played here yet, so the first time asks.
        tapTitleResume()
        chooseFirstSource()
        waitForPlayback()
        closePlayer()
        XCTAssertTrue(titlePageResume.appears(within: patience))
        tapWhenStill(titlePageResume, "Resume")
        waitForPlayback()
        XCTAssertFalse(btn("Search Again").exists, "no source list on the way")
        closePlayer()
        // The others are still one menu away.
        XCTAssertTrue(titlePageResume.appears(within: patience))
        element("detail-more-menu").tap()
        XCTAssertTrue(btn("Other Sources").appears(within: patience), "More offers the other sources")
        XCTAssertFalse(app.keyboards.firstMatch.waitForExistence(timeout: 2), "the player's shortcuts leave no keyboard behind")
        btn("Other Sources").tap()
        XCTAssertTrue(firstSource.appears(within: patience), "which opens the list")
        XCTAssertTrue(firstSource.label.hasPrefix("Resume, last played"), "with the last one on top, but it reads \(firstSource.label)")
        XCTAssertGreaterThan(sources.count, 1, "and the rest below it")
    }

    func testAMoviePageShowsItsListActionsAndTheyToggle() {
        openFilm()
        let add = btn("Add to Watchlist")
        XCTAssertTrue(reveal(add), "the film is not on the watchlist yet, so the action offers to add it")
        add.tap()
        XCTAssertTrue(btn("Remove from Watchlist").appears(within: 10), "the action turns into its opposite")
        // The button turns at once; the save behind it finishes a moment later and says so. Pressing again only then is
        // what a person does, and the page has stopped reloading its shelves by then, so the press can't land mid-redraw.
        _ = text(startingWith: "Added to Watchlist").appears(within: 10)
        btn("Remove from Watchlist").tap()
        // The toast tells a lost press apart from a removal that something undid, which look the same on the button.
        let removed = text(startingWith: "Removed from Watchlist").appears(within: 10)
        XCTAssertTrue(btn("Add to Watchlist").appears(within: patience),
                      removed ? "and back: the removal was saved, then undone" : "and back: the press never reached the button")
        openTitleMenu()
        XCTAssertTrue(btn("Mark as Watched").appears(within: 10), "an unwatched film can be marked watched")
    }

    /// The bar stays clear over the picture and names the show only once the show's own title has scrolled away.
    func testTheBarNamesTheShowOnlyOnceItsTitleHasScrolledAway() {
        // A show, whose page is long enough with TMDB's details to scroll its title away.
        // Upright, an iPad has room for all of it at once.
        if UIDevice.current.userInterfaceIdiom == .pad { turn(to: .landscapeLeft) }
        openLink("flow://title/show/\(Self.show)", expecting: titlePagePlay)
        XCTAssertTrue(titlePagePlay.appears(within: patience), "the show's page opens")
        XCTAssertTrue(seasonHeading.appears(within: patience), "with its episodes")
        let barTitle = app.navigationBars.staticTexts[Self.showTitle]
        // A title left behind from the page opening would still be there after its fade.
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        // The bar always holds its title, see-through until then, so what is asked is whether it can be seen and touched.
        XCTAssertFalse(barTitle.isHittable, "the bar is clear while the title is on the page")
        XCTAssertTrue(app.staticTexts["More Like This"].appears(within: patience), "the rest of the page is in, so there is somewhere to scroll")
        app.swipeUp()
        if #available(iOS 27.0, *) {
            // The bar slides away on the way down there (flowMinimizingToolbar) and comes back on the first move up.
            let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            // Held at the end: let go while moving, the page coasts on until Play is back, and the bar is rightly clear again.
            middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: 90)), withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        XCTAssertTrue(waitUntil(10) { barTitle.isHittable }, "scrolled down, the bar says which show this is")
        app.swipeDown()
        app.swipeDown()
        XCTAssertTrue(waitUntil(10) { !barTitle.isHittable }, "back at the top, the bar is clear again")
    }

    func testAShowPageHasItsSeasonAndItsNextEpisode() {
        openLink("flow://title/show/\(Self.show)", expecting: seasonHeading)
        XCTAssertTrue(titlePagePlay.appears(within: patience), "the show offers an episode to play")
        XCTAssertTrue(reveal(seasonHeading), "a show's page lists a season")
    }

    func testAShowsResumeButtonOpensTheSourceListForItsEpisode() {
        openLink("flow://title/show/\(Self.show)", expecting: seasonHeading)
        XCTAssertTrue(titlePagePlay.appears(within: patience), "the show offers an episode to play")
        // Which one is up to whoever used the shared server last.
        let episode = nextEpisode
        XCTAssertNotNil(episode, "and says which")
        tapWhenStill(titlePagePlay, "Play")
        XCTAssertTrue(btn("Search Again").appears(within: patience), "it opens the source list")
        XCTAssertTrue(text(startingWith: "S1 E\(episode ?? 0)").appears(within: patience), "for the episode the button named")
    }

    func testAWatchedFilmSaysSo() {
        openLink("flow://title/movie/\(Self.watchedFilm)", expecting: element("detail-more-menu"))
        openTitleMenu()
        XCTAssertTrue(btn("Mark as Unwatched").appears(within: patience),
                      "\(Self.watchedFilmTitle) is in the history, so its menu offers to take that back")
    }

    // MARK: The source list

    func testPlayOpensTheSourceListAndCloseLeavesIt() {
        openFilm()
        tapTitleResume()
        XCTAssertTrue(btn("Search Again").appears(within: patience), "the source list opens")
        XCTAssertTrue(firstSource.appears(within: patience), "the server's file is listed")
        btn("Close").tap()
        XCTAssertTrue(waitUntilGone(btn("Search Again"), timeout: 15), "Close dismisses the list")
        XCTAssertTrue(button(startingWith: "Resume").exists, "back on the title page")
    }

    func testAServersChipFiltersTheSourceList() {
        openFilm()
        tapTitleResume()
        XCTAssertTrue(waitUntil(patience) { self.sources.count == 2 }, "both servers' files are listed")
        // Each server has a chip once there are two, after All.
        let chips = app.descendants(matching: .any)["Filter Sources"].firstMatch.buttons
        XCTAssertTrue(waitUntil(10) { chips.count >= 3 }, "with a chip for each, got \(chips.allElementsBoundByIndex.map(\.label))")
        chips.element(boundBy: chips.count - 1).tap()
        XCTAssertTrue(waitUntil(10) { self.sources.count == 1 }, "a server's chip leaves only its own")
        btn("All").tap()
        XCTAssertTrue(waitUntil(10) { self.sources.count == 2 }, "All brings the other back")
    }

}

/// The player, opened from the film's page.
final class PlayerUITests: FlowUITestCase {
    override func setUp() {
        super.setUp()
        launchSignedIn()
    }

    // MARK: The player

    func testChoosingASourceStartsThePlayerWithItsControls() {
        openFilm()
        tapTitleResume()
        chooseFirstSource()
        waitForPlayback()
        showPlayerControls()
        for label in ["Close Player", "Options", "Playback Info"] {
            XCTAssertTrue(btn(label).exists, "the player has \(label)")
        }
        XCTAssertTrue(button(startingWith: "Back").exists, "and a skip back button")
        XCTAssertTrue(button(startingWith: "Forward").exists, "and a skip forward button")
        XCTAssertTrue(transport.exists, "and a play or pause button")
        XCTAssertFalse(btn("Search Again").exists, "the source list is gone")
    }

    func testPauseAndPlayChangeThePlayersState() {
        playFilmAndPause()
        guard let paused = playbackPosition()?.now else { return XCTFail("the paused player reports its position") }
        // Paused means the clock holds still.
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        let later = playbackPosition()?.now ?? -1
        XCTAssertEqual(later, paused, accuracy: 0.6, "a paused player's clock does not run")
        btn("Play").tap()
        XCTAssertTrue(btn("Pause").appears(within: 10), "Play turns the button back into Pause")
        XCTAssertTrue(waitUntil(30) { (self.playbackPosition()?.now ?? 0) > paused + 0.9 }, "playback carries on from where it stopped")
        pausePlayback()
    }

    func testTappingTheScrubberMovesThePlayhead() {
        playFilmAndPause()
        scrubber.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).tap()
        let moved = waitUntil(15) {
            guard let position = self.playbackPosition() else { return false }
            return position.now > position.total * 0.35 && position.now < position.total * 0.65
        }
        XCTAssertTrue(moved, "a tap in the middle of the scrubber seeks to about the middle of the film, got \(String(describing: playbackPosition()))")
    }

    func testOptionsPanelOpensAndChangesTheSpeed() {
        playFilmAndPause()
        btn("Options").tap()
        let speed = button(containing: "Speed")
        XCTAssertTrue(speed.appears(within: 10), "the options panel lists Speed")
        XCTAssertTrue(speed.label.contains("Normal"), "at normal speed to begin with, got \(speed.label)")
        speed.tap()
        let faster = button(startingWith: "1.5x")
        XCTAssertTrue(faster.appears(within: 10), "the speed list offers 1.5x")
        faster.tap()
        XCTAssertTrue(waitUntil(10) { self.button(containing: "Speed").label.contains("1.5x") }, "the options panel now reads Speed 1.5x")
        btn("Options").tap()
        XCTAssertTrue(waitUntilGone(button(containing: "Speed"), timeout: 10), "tapping Options again closes the panel")
    }

    func testLockingIgnoresTouchesUntilItIsUnlocked() {
        playFilmAndPause()
        btn("Lock Controls").tap()
        XCTAssertTrue(waitUntilGone(transport, timeout: 10), "the controls go")
        XCTAssertTrue(btn("Unlock Controls").exists, "saying how to get them back")
        XCTAssertTrue(waitUntilGone(btn("Unlock Controls"), timeout: 10), "for a moment")
        let picture = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
        picture.doubleTap()
        XCTAssertTrue(btn("Unlock Controls").appears(within: 10), "a touch only offers to unlock")
        XCTAssertGreaterThanOrEqual(btn("Unlock Controls").frame.minY, app.frame.minY + 24, "clear of the screen's edge")
        XCTAssertFalse(transport.exists || btn("Close Player").exists, "and nothing else")
        btn("Unlock Controls").tap()
        XCTAssertTrue(transport.appears(within: 10), "unlocked, the controls are back")
        XCTAssertTrue(btn("Play").exists, "with the film still paused, as it was left")
        XCTAssertFalse(btn("Unlock Controls").exists)
    }

    func testClosingThePlayerReturnsToTheTitlePage() {
        playFilmAndPause()
        closePlayer()
        XCTAssertTrue(button(startingWith: "Resume").appears(within: patience), "back on the film's page, which still offers Resume")
        XCTAssertFalse(btn("Options").exists, "with the player gone")
    }

    func testAPlaceSavedInThePlayerShowsOnHome() {
        let card = element("continue-\(Self.film)")
        XCTAssertTrue(reveal(card), "Up Next has the film")
        let before = card.label
        playFilmAndPause()
        scrubber.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).tap()
        XCTAssertTrue(waitUntil(15) {
            guard let position = self.playbackPosition() else { return false }
            return position.now > position.total * 0.45
        }, "the playhead moved on to the middle")
        closePlayer()
        goBack(pressAgainIfDropped: true)
        waitForHome()
        XCTAssertTrue(reveal(card), "Up Next still has the film")
        XCTAssertTrue(waitUntil(patience) { card.label != before && card.label.contains("left") }, "with less of it left than \(before), got \(card.label)")
    }
}
