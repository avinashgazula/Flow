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
        // The chips are named for the playlist's groups, in a row that scrolls sideways; Business is the one with two channels.
        for group in ["Business", "News", "All"] {
            let chip = btn(group)
            var drags = 0
            // Asking whether a chip past the end of the row can be pressed is an error, so where it is comes first.
            let window = app.windows.firstMatch.frame
            func isInReach() -> Bool { chip.exists && window.insetBy(dx: 8, dy: 0).contains(CGPoint(x: chip.frame.midX, y: chip.frame.midY)) && chip.isHittable }
            while !isInReach(), drags < 20 {
                let row = btn("Undefined").exists ? btn("Undefined") : app.buttons.matching(NSPredicate(format: "label IN %@", Self.groups)).firstMatch
                XCTAssertTrue(row.exists, "the row of groups is there")
                // Towards the start of the row for All, which is first; towards its end otherwise.
                let from = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
                    .withOffset(CGVector(dx: app.windows.firstMatch.frame.width * (group == "All" ? 0.2 : 0.8), dy: row.frame.midY))
                from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: app.windows.firstMatch.frame.width * (group == "All" ? 0.6 : -0.5), dy: 0)))
                drags += 1
            }
            XCTAssertTrue(isInReach(), "\(group) is a group")
            // The row is still gliding after a drag, and a touch then only stops it.
            tapWhenStill(chip, group)
            XCTAssertTrue(waitUntil(15) { chip.isSelected && play.firstMatch.exists }, "\(group) shows its channels")
        }
        XCTAssertTrue(waitUntil(15) { play.firstMatch.label == everything }, "All brings every channel back")
    }

    private static let groups = ["All", "Animation", "Auto", "Business", "Classic", "Comedy", "Culture", "Documentary", "Education", "Entertainment",
                                 "General", "Kids", "Legislative", "Lifestyle", "Movies", "Music", "News", "Outdoor", "Religious", "Series", "Sports"]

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
