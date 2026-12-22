import XCTest

/// Downloads as someone uses them: a saved title plays from the device without a search, its page says so and still offers the
/// other sources, any episode can be saved, and one that has to wait says what for.
final class DownloadUITests: FlowUITestCase {
    override func setUp() {
        super.setUp()
        launchDemo(extra: ["-FlowDemoDownloads", "YES", "-FlowPretendOffline", name.contains("Offline") ? "YES" : "NO"])
    }

    private func keep(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testASavedFilmPlaysAtOnceAndStillOffersItsOtherSources() {
        openLink("flow://title/movie/693134", expecting: element("detail-more-menu"))
        element("detail-more-menu").tap()
        XCTAssertTrue(btn("Remove Download").appears(within: patience), "the menu says the film is saved")
        keep("menu-saved-film")
        btn("Other Sources").tap()
        XCTAssertTrue(element("source-download#test-693134").appears(within: patience), "the saved copy is in the list")
        XCTAssertTrue(element("source-demo#0").appears(within: patience), "with the sources that can be streamed")
        keep("sources-with-saved")
        element("source-download#test-693134").tap()
        waitForPlayback()
        keep("playing-saved-film")
        closePlayer()
        // And the page's own button goes straight to it: no list on the way.
        XCTAssertTrue(titlePageResume.appears(within: patience))
        tapWhenStill(titlePageResume, "Resume")
        waitForPlayback()
        XCTAssertFalse(btn("Search Again").exists, "no source list")
        closePlayer()
    }

    func testAnyEpisodeCanBeDownloaded() {
        openLink("flow://title/show/1396", expecting: element("detail-more-menu"))
        // The row opens at the episode to carry on with, which is the saved one: the first of the season is off to its left.
        let saved = app.buttons.matching(NSPredicate(format: "identifier == 'episode-3-7' AND label CONTAINS 'downloaded'")).firstMatch
        XCTAssertTrue(reveal(saved), "the saved episode says so")
        keep("episodes-with-saved")
        // The next card shows only its leading part on an iPhone, so the press lands there.
        element("episode-3-8").coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.4)).press(forDuration: 1.2)
        XCTAssertTrue(btn("Download").appears(within: patience), "an episode can be saved from its own menu")
        keep("menu-episode")
        btn("Download").tap()
        XCTAssertTrue(element("source-demo#0").appears(within: patience), "which asks for a source")
        keep("choose-source-to-download")
    }

    func testADownloadThatWaitsForWiFiSaysSo() {
        openTab("Library")
        let page = button(startingWith: "Downloads")
        XCTAssertTrue(reveal(page), "Library lists Downloads")
        page.tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Waiting for Wi-Fi'")).firstMatch.appears(within: patience))
        keep("downloads-waiting")
    }

    func testOfflineHomeLeadsWithWhatIsSavedAndPlaysIt() {
        let card = element("saved-test-693134")
        XCTAssertTrue(card.appears(within: patience), "Home shows the saved film")
        XCTAssertTrue(reveal(card))
        keep("home-offline")
        card.tap()
        waitForPlayback()
        closePlayer()
    }
}
