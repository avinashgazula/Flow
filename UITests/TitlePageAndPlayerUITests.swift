import XCTest

/// From a title's page to the picture and back: the page's actions, the source list, and the player with real taps on
/// its controls. The player tests play Apple's first public sample stream (long, so nothing ends while a test works), which
/// needs the network, as the sample data's artwork does; they are marked by `chooseBundledSample`.
///
/// Two classes, the page and the player, because parallel testing hands out whole classes: as one, they were the longest.
final class TitlePageUITests: FlowUITestCase {
    override func setUp() {
        super.setUp()
        launchDemo()
    }

    // MARK: The title page

    /// The picture is still on its way up, and the phone has only just turned.
    func testClosingWhileItOpensGoesBackToHome() {
        let card = element("continue-693134")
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
        openDune()
        // Nothing has played here yet, so the first time asks.
        tapTitleResume()
        chooseBundledSample()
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
        XCTAssertTrue(element("source-demo#0").appears(within: patience), "which opens the list")
        XCTAssertTrue(element("source-demo#0").label.hasPrefix("Resume, last played"), "with the last one on top, but it reads \(element("source-demo#0").label)")
        XCTAssertTrue(element("source-demo#1").exists, "and the rest below it")
    }

    func testTheTrailerPlaysFromMoreAndTheOthersAreARowOnThePage() {
        openDune()
        element("detail-more-menu").tap()
        XCTAssertTrue(btn("Trailer").appears(within: patience), "More has the one trailer")
        XCTAssertFalse(btn("Trailers").exists, "and no list of them")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.2)).tap()
        let teaser = button(startingWith: "Teaser, Teaser")
        XCTAssertTrue(reveal(teaser), "the others are on the page, without the film's own name in theirs")
    }

    func testAMoviePageShowsItsListActionsAndTheyToggle() {
        openDune()
        let add = btn("Add to Watchlist")
        XCTAssertTrue(reveal(add), "Dune is not on the watchlist yet, so the action offers to add it")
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

    /// The bar stays clear over the picture and names the film only once the film's own title has scrolled away.
    func testTheBarNamesTheFilmOnlyOnceItsTitleHasScrolledAway() {
        openDune()
        let barTitle = app.navigationBars.staticTexts["Dune: Part Two"]
        // A title left behind from the page opening would still be there after its fade.
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        // The bar always holds its title, see-through until then, so what is asked is whether it can be seen and touched.
        XCTAssertFalse(barTitle.isHittable, "the bar is clear while the title is on the page")
        app.swipeUp()
        if #available(iOS 27.0, *) {
            // The bar slides away on the way down there (flowMinimizingToolbar) and comes back on the first move up.
            let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: 90)))
        }
        XCTAssertTrue(waitUntil(10) { barTitle.isHittable }, "scrolled down, the bar says which film this is")
        app.swipeDown()
        app.swipeDown()
        XCTAssertTrue(waitUntil(10) { !barTitle.isHittable }, "back at the top, the bar is clear again")
    }

    func testAShowPageHasASeasonMenuAndItsResumeEpisode() {
        openLink("flow://title/show/1396", expecting: titlePageResume)
        XCTAssertTrue(titlePageResume.appears(within: patience), "Breaking Bad offers Resume")
        XCTAssertTrue(reveal(control("Season")), "a show's page has a Season menu")
    }

    func testAShowsResumeButtonOpensTheSourceListForItsEpisode() {
        let resume = titlePageResume
        openLink("flow://title/show/1396", expecting: resume)
        XCTAssertTrue(resume.appears(within: patience), "Breaking Bad offers Resume")
        tapTitleResume()
        XCTAssertTrue(btn("Search Again").appears(within: patience), "Resume opens the source list")
        XCTAssertTrue(text(startingWith: "S3 E").appears(within: patience), "for the episode the sample library left off at, season 3")
    }

    func testAWatchedFilmSaysSo() {
        openLink("flow://title/movie/872585", expecting: element("detail-more-menu"))
        openTitleMenu()
        XCTAssertTrue(btn("Mark as Unwatched").appears(within: patience),
                      "Oppenheimer is in the sample history, so its menu offers to take that back")
    }

    // MARK: The source list

    func testPlayOpensTheSourceListAndCloseLeavesIt() {
        openDune()
        tapTitleResume()
        XCTAssertTrue(btn("Search Again").appears(within: patience), "the source list opens")
        XCTAssertTrue(element("source-demo#0").appears(within: patience), "the demo add-on lists its first source")
        XCTAssertTrue(element("source-demo#1").exists, "and its second")
        btn("Close").tap()
        XCTAssertTrue(waitUntilGone(btn("Search Again"), timeout: 15), "Close dismisses the list")
        XCTAssertTrue(button(startingWith: "Resume").exists, "back on the title page")
    }

    func testResolutionChipFiltersTheSourceList() {
        openDune()
        tapTitleResume()
        XCTAssertTrue(element("source-demo#0").appears(within: patience), "sources are listed")
        // demo#0 is 1080p WEB-DL, demo#3 is 720p WEBRip.
        let chip = btn("720p")
        XCTAssertTrue(chip.appears(within: patience), "a 720p chip is offered")
        chip.tap()
        XCTAssertTrue(waitUntilGone(element("source-demo#0"), timeout: 10), "the 1080p source is filtered out")
        XCTAssertTrue(element("source-demo#3").exists, "the 720p source stays")
        btn("All").tap()
        XCTAssertTrue(element("source-demo#0").appears(within: 10), "All brings the rest back")
    }

}

/// The player, opened from Dune's page with the long sample stream.
final class PlayerUITests: FlowUITestCase {
    override func setUp() {
        super.setUp()
        launchDemo()
    }

    // MARK: The player

    func testChoosingASourceStartsThePlayerWithItsControls() {
        openDune()
        tapTitleResume()
        chooseBundledSample()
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
        playDuneAndPause()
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
        playDuneAndPause()
        scrubber.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).tap()
        let moved = waitUntil(15) {
            guard let position = self.playbackPosition() else { return false }
            return position.now > position.total * 0.35 && position.now < position.total * 0.65
        }
        XCTAssertTrue(moved, "a tap in the middle of the scrubber seeks to about the middle of the 12-second clip, got \(String(describing: playbackPosition()))")
    }

    func testOptionsPanelOpensAndChangesTheSpeed() {
        playDuneAndPause()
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
        playDuneAndPause()
        btn("Lock Controls").tap()
        XCTAssertTrue(waitUntilGone(transport, timeout: 10), "the controls go")
        XCTAssertTrue(btn("Unlock Controls").exists, "saying how to get them back")
        XCTAssertTrue(waitUntilGone(btn("Unlock Controls"), timeout: 10), "for a moment")
        let picture = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
        picture.doubleTap()
        XCTAssertTrue(btn("Unlock Controls").appears(within: 10), "a touch only offers to unlock")
        XCTAssertFalse(transport.exists || btn("Close Player").exists, "and nothing else")
        btn("Unlock Controls").tap()
        XCTAssertTrue(transport.appears(within: 10), "unlocked, the controls are back")
        XCTAssertTrue(btn("Play").exists, "with the film still paused, as it was left")
        XCTAssertFalse(btn("Unlock Controls").exists)
    }

    func testClosingThePlayerReturnsToTheTitlePage() {
        playDuneAndPause()
        closePlayer()
        XCTAssertTrue(button(startingWith: "Resume").appears(within: patience), "back on Dune's page, which still offers Resume")
        XCTAssertFalse(btn("Options").exists, "with the player gone")
    }

    func testAPlaceSavedInThePlayerShowsOnHome() {
        // What is in progress is Up Next's (the lead turns through the top picks only), newest first: Breaking Bad leads it.
        XCTAssertTrue(reveal(upNextCard("Breaking Bad")), "Up Next has Breaking Bad")
        XCTAssertTrue(upNextCard("Breaking Bad").frame.minX < upNextCard("Dune: Part Two").frame.minX, "ahead of Dune at first")
        playDuneAndPause()
        scrubber.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).tap()
        XCTAssertTrue(waitUntil(15) { (self.playbackPosition()?.now ?? 0) > 3 }, "the playhead moved into the clip")
        closePlayer()
        goBack(pressAgainIfDropped: true)
        waitForHome()
        XCTAssertTrue(reveal(upNextCard("Dune: Part Two")), "Up Next has Dune, with the time left")
        XCTAssertTrue(waitUntil(patience) { self.upNextCard("Dune: Part Two").frame.minX < self.upNextCard("Breaking Bad").frame.minX },
                      "Dune, played last, now comes first in Up Next")
    }

    /// An Up Next card: its spoken label starts with the title and says how much is left. The lead's picture can say the
    /// same (a top pick that was started), so it is left out.
    private func upNextCard(_ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@ AND identifier != %@", title, "left",
                                         "home-lead-picture")).firstMatch
    }
}
