import XCTest

/// Downloads as someone uses them, with a real file: Caminandes: Llama Drama, a film of a minute and a half (35 MB) on the public
/// demo server. A saved title plays from the device without a search, its page says so and still offers the other sources, any
/// episode can be saved, and one that has to wait says what for.
final class DownloadUITests: FlowUITestCase {
    private static let shortFilm = 253777

    private func keep(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Asks for the film from its page's menu and picks the server's file.
    private func startDownload() {
        openLink("flow://title/movie/\(Self.shortFilm)", expecting: element("detail-more-menu"))
        openTitleMenu()
        // Another test may have saved it on this simulator already.
        if waitUntil(3, { self.btn("Remove Download").exists }) {
            btn("Remove Download").tap()
            openTitleMenu()
        }
        XCTAssertTrue(btn("Download").appears(within: patience), "the menu offers to save the film")
        btn("Download").tap()
        XCTAssertTrue(firstSource.appears(within: patience), "which asks for a source")
        tapWhenStill(firstSource, "the server's file")
        XCTAssertTrue(waitUntilGone(btn("Search Again"), timeout: 15), "and the list closes")
    }

    /// The whole file, over the network.
    private func saveTheFilm() {
        startDownload()
        openTab("Library")
        let page = button(startingWith: "Downloads")
        XCTAssertTrue(reveal(page), "Library lists Downloads")
        page.tap()
        // On its way a row counts up in per cent; saved, it says only how big the film is.
        let saved = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Caminandes: Llama Drama' AND NOT label CONTAINS '%%'")).firstMatch
        XCTAssertTrue(saved.appears(within: 180), "the film arrives")
        keep("downloads-saved")
    }

    func testASavedFilmPlaysAtOnceAndStillOffersItsOtherSources() {
        launchSignedIn()
        saveTheFilm()
        openLink("flow://title/movie/\(Self.shortFilm)", expecting: element("detail-more-menu"))
        openTitleMenu()
        XCTAssertTrue(btn("Remove Download").appears(within: patience), "the menu says the film is saved")
        keep("menu-saved-film")
        btn("Other Sources").tap()
        let savedCopy = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'source-download#'")).firstMatch
        XCTAssertTrue(savedCopy.appears(within: patience), "the saved copy is in the list")
        XCTAssertTrue(waitUntil(patience) { self.sources.count > 1 }, "with the one that can be streamed")
        keep("sources-with-saved")
        savedCopy.tap()
        waitForPlayback()
        keep("playing-saved-film")
        closePlayer()
        // And the page's own button goes straight to it: no list on the way.
        tapWhenStill(titlePagePlay, "Play")
        waitForPlayback()
        XCTAssertFalse(btn("Search Again").exists, "no source list")
        closePlayer()

        // The next time the app opens there is no connection: Home leads with what is saved, and plays it.
        app.terminate()
        app.launchArguments += ["-FlowKeepProfile", "YES", "-FlowPretendOffline", "YES"]
        app.launch()
        let card = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'saved-'")).firstMatch
        XCTAssertTrue(card.appears(within: patience), "offline, Home shows the saved film")
        XCTAssertTrue(reveal(card))
        keep("home-offline")
        card.tap()
        waitForPlayback()
        closePlayer()
    }

    func testAnyEpisodeCanBeDownloaded() {
        launchSignedIn()
        openLink("flow://title/show/\(Self.show)", expecting: seasonHeading)
        XCTAssertTrue(reveal(seasonHeading), "the page lists its season")
        // Which episode the row opens at depends on what was watched on the shared server, so take one that is on the screen.
        let episodes = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "episode-1-"))
        XCTAssertTrue(reveal(episodes.firstMatch) || episodes.allElementsBoundByIndex.contains { $0.isHittable }, "the page lists its episodes")
        guard let episode = episodes.allElementsBoundByIndex.first(where: { $0.isHittable && $0.frame.minX >= 0 }) else { return XCTFail("one of them is on the screen") }
        // The card can show only its leading part on an iPhone, so the press lands there.
        episode.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.4)).press(forDuration: 1.2)
        XCTAssertTrue(btn("Download").appears(within: patience), "an episode can be saved from its own menu")
        keep("menu-episode")
        btn("Download").tap()
        XCTAssertTrue(firstSource.appears(within: patience), "which asks for a source")
        keep("choose-source-to-download")
    }

    func testADownloadThatWaitsForWiFiSaysSo() {
        launchSignedIn(extra: ["-FlowPretendMetered", "YES"])
        startDownload()
        XCTAssertTrue(anyElement(startingWith: "Caminandes: Llama Drama will download on Wi-Fi").appears(within: 10), "on a mobile connection it says it will wait")
        keep("download-waits")
    }
}
