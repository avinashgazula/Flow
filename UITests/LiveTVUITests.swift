import XCTest

/// Real taps (XCUITest's own touch injection) on the screens where simulator tools can't be trusted:
/// the Live TV player, which turns to landscape in a cover UIKit presents, and its overlay buttons.
/// The channels are a public list of Canadian ones, a few hundred of them, which come and go: names are read off the screen.
final class LiveTVUITests: FlowUITestCase {
    override func setUp() {
        super.setUp()
        // The overlay stays up so a found button is still there to press, except in the test of the overlay hiding.
        // That test lets it hide once on its own, then keeps it up once a tap has brought it back (the app's debug switch
        // says why: a look that comes late must not find it hidden again).
        let hides = name.contains("testTappingThePictureBringsTheOverlayBack")
        launchSignedIn(extra: Self.publicPlaylist + (hides ? ["-FlowKeepPlayerControls", "NO", "-FlowHideControlsOnce", "YES"] : []))
        openTab("Live TV")
        XCTAssertTrue(btn("Guide").appears(within: patience), "Live TV has its List and Guide switch")
    }

    /// Opens the list, which an iPad has a tap away, and returns its first channels' names.
    @discardableResult
    private func openList() -> [String] {
        btn("List").tap()
        XCTAssertTrue(channelRows.firstMatch.appears(within: patience), "the channels are listed")
        return channelRows.allElementsBoundByIndex.prefix(8).map { String($0.identifier.dropFirst("channel-".count)) }
    }

    @discardableResult
    private func openFirstChannel() -> [String] {
        let names = openList()
        channelRows.firstMatch.tap()
        XCTAssertTrue(btn("Close").appears(within: 15), "the live player opens with its overlay")
        return names
    }

    /// A group of two channels in the guide: its two columns once never agreed on a height, and the iPad froze.
    func testEveryGroupOpensInTheGuide() {
        btn("Guide").tap()
        let play = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Play '"))
        XCTAssertTrue(play.firstMatch.appears(within: patience), "the guide has its channels")
        let everything = play.firstMatch.label
        // The playlist has a score of groups, so they are on the Categories page; Business is the one with two channels.
        for group in ["Business", "News"] {
            tapWhenStill(btn("Categories"), "Categories")
            // One that was chosen before is there twice, first among the suggestions at the top.
            let option = app.buttons.matching(identifier: "filter-\(group)").firstMatch
            XCTAssertTrue(option.appears(within: patience), "\(group) is on the page of categories")
            if group == "News" { XCTAssertTrue(app.buttons.matching(identifier: "filter-Business").firstMatch.isSelected, "the one showing is ticked") }
            for _ in 0..<8 where !option.isHittable { app.swipeUp() }
            tapWhenStill(option, group)
            XCTAssertTrue(waitUntil(15) { self.btn(group).exists && self.btn(group).isSelected && play.firstMatch.exists }, "\(group) shows its channels")
        }
        // What was chosen stays beside the picker; on a phone the row slides to reach it.
        if btn("Business").frame.maxX > app.windows.firstMatch.frame.maxX { btn("News").swipeLeft() }
        tapWhenStill(btn("Business"), "Business")
        XCTAssertTrue(waitUntil(15) { self.btn("Business").isSelected }, "a group chosen before is a chip")
        if btn("All").frame.minX < 0 { btn("Business").swipeRight() }
        tapWhenStill(btn("All"), "All")
        XCTAssertTrue(waitUntil(15) { play.firstMatch.label == everything }, "All brings every channel back")
    }

    func testCloseLeavesThePlayer() {
        openFirstChannel()
        btn("Close").tap()
        XCTAssertTrue(waitUntil(10) { !self.btn("Close").exists && self.channelRows.firstMatch.exists }, "Close returns to the channel list")
        if UIDevice.current.userInterfaceIdiom == .phone {
            let window = app.windows.firstMatch
            let portrait = NSPredicate { _, _ in
                let frame = window.frame
                return frame.height > frame.width
            }
            expectation(for: portrait, evaluatedWith: nil)
            waitForExpectations(timeout: 8)
        }
    }

    func testAFirmPressOnCloseLeavesThePlayer() {
        // On a real iPhone the picture heard this tap too and hid the controls, Close with them, before the button had acted.
        // XCUITest never showed it, even on the version that had it, so this only guards what a longer press should do.
        openFirstChannel()
        btn("Close").press(forDuration: 0.35)
        XCTAssertTrue(btn("Close").waitForNonExistence(timeout: 10), "the player has closed")
        XCTAssertTrue(channelRows.firstMatch.appears(within: 10), "back at the channels")
        XCTAssertFalse(btn("Show Controls").exists, "rather than its controls hidden")
    }

    func testPlayerTurnsToLandscape() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "iPad keeps whatever way it's held")
        openFirstChannel()
        let window = app.windows.firstMatch
        let landscape = NSPredicate { _, _ in window.frame.width > window.frame.height }
        expectation(for: landscape, evaluatedWith: nil)
        waitForExpectations(timeout: 8)
    }

    func testChannelButtonsTune() {
        let names = openFirstChannel()
        XCTAssertGreaterThan(names.count, 1)
        let next = btn("Next Channel")
        XCTAssertTrue(next.appears(within: 5))
        // On a phone the player turns to landscape as it opens. A slow machine can still be turning when the buttons are
        // there to find, and a press aimed at where one was lands beside it.
        if UIDevice.current.userInterfaceIdiom == .phone {
            let window = app.windows.firstMatch
            expectation(for: NSPredicate { _, _ in window.frame.width > window.frame.height }, evaluatedWith: nil)
            waitForExpectations(timeout: 10)
        }
        var place = CGRect.null
        for _ in 0..<20 where next.frame != place {
            place = next.frame
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        }
        next.tap()
        XCTAssertTrue(app.staticTexts[names[1]].appears(within: 10), "Next Channel tunes to \(names[1])")
        btn("Previous Channel").tap()
        XCTAssertTrue(app.staticTexts[names[0]].appears(within: 10), "Previous Channel tunes back")
    }

    func testTappingThePictureBringsTheOverlayBack() {
        // The overlay hides itself after five seconds of playing. Any of these real channels can be off the air, so it is
        // the first of them that plays.
        openList()
        let close = btn("Close")
        var plays = false
        for index in 0..<8 where !plays {
            let row = channelRows.element(boundBy: index)
            guard reveal(row) else { continue }
            row.tap()
            XCTAssertTrue(close.appears(within: 15), "the live player opens with its overlay")
            plays = waitUntilGone(close, timeout: 20)
            if !plays {
                close.tap()
                XCTAssertTrue(waitUntilGone(close, timeout: 10))
            }
        }
        XCTAssertTrue(plays, "a channel plays and its overlay goes away")
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).tap()
        let shown = close.appears(within: 10)
        if !shown {
            // What the app showed and what it could see, for the next person to read.
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.lifetime = .keepAlways
            add(screenshot)
            let tree = XCTAttachment(string: app.debugDescription)
            tree.lifetime = .keepAlways
            add(tree)
        }
        XCTAssertTrue(shown, "a tap on the picture shows the overlay again")
    }
}
