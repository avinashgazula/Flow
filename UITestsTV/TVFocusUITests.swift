import XCTest

/// A public list of Canadian channels (iptv-org's), a few hundred of them.
private let tvPlaylist = ["-FlowTestPlaylist", "https://iptv-org.github.io/iptv/countries/ca.m3u"]

/// Apple TV has no touch: everything is the focus engine and the Siri Remote's presses. These tests drive the remote
/// (`XCUIRemote`) through a short path on every tab, and after each press require that exactly one element has focus: a
/// screen where focus is lost, or two things claim it, cannot be used with a remote. Menu is pressed only on pages
/// pushed from a tab, never on a tab itself, where it would leave the app.
///
/// The tests come in three classes, by where they start, because parallel testing hands out whole classes to its clones.
class TVFocusUITestCase: XCTestCase {
    var app: XCUIApplication!
    let remote = XCUIRemote.shared
    let patience: TimeInterval = 60

    /// What a class adds to the launch, and whether it starts on Home (the welcome screen's tests don't).
    var extraArguments: [String] { [] }
    var startsOnHome: Bool { true }
    var needsTMDB: Bool { false }

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
        let animations = ProcessInfo.processInfo.environment["MARQUEE_UI_ANIMATIONS"] == "1"
        // Signed in to Jellyfin's public demo server, with a library of its own (see launchSignedIn in the iPhone's tests).
        app.launchArguments = ["-FlowTestServer", "YES", "-FlowNoTMDB", needsTMDB ? "NO" : "YES", "-FlowNoRotation", "YES", "-FlowUITest", animations ? "NO" : "YES",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + extraArguments
        app.launch()
        guard startsOnHome else { return }
        let lead = element("home-lead-primary")
        XCTAssertTrue(lead.appears(within: patience), "Home shows its lead, with Play or Resume")
        // Focus lands a moment after the page does; the tests start from where it settles. That is usually the tab bar,
        // which takes focus at launch (see `enterHome`), so waiting for the lead alone ran out its whole time in every test.
        XCTAssertTrue(waitUntil(20) { lead.hasFocus || self.focusIsOnTheTabBar }, "Focus lands on Home or its tab")
    }

    // MARK: Helpers

    @discardableResult
    func waitUntil(_ timeout: TimeInterval = 15, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        return condition()
    }

    /// An element by accessibility identifier, whatever its type. Home's lead is found by its identifiers: it turns through the
    /// top picks, whatever they are.
    func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// The first row of the source list. A server's file is known by its own id there, so it is found by how every row's starts.
    var firstSource: XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'source-'")).firstMatch
    }

    var firstSourceHasFocus: Bool {
        let row = firstSource
        return row.exists && hasFocusWithin(row.identifier)
    }

    /// Both servers have the film, and the remote stays on the row it is on when the slower one's goes in above it.
    var aSourceHasFocus: Bool {
        if firstSourceHasFocus { return true }
        return focusedElements.matching(NSPredicate(format: "identifier BEGINSWITH 'source-'")).firstMatch.exists
    }

    /// Whether an element is there for the taking. Asking a page that is still sliding in or out for `isHittable` fails the test
    /// outright, because the element has no frame yet, so that is looked at first.
    func canBePressed(_ element: XCUIElement) -> Bool {
        guard let now = try? element.snapshot(), !now.frame.isEmpty, app.frame.intersects(now.frame) else { return false }
        return element.isHittable
    }

    /// A button by its exact label, ignoring case: button styles set their words in capitals, and the spoken label follows.
    func btn(_ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label ==[c] %@", label)).firstMatch
    }

    /// A wait for an element that, when it fails, prints the whole screen to the log: a remote test cannot be looked at.
    func expectExists(_ element: XCUIElement, _ message: String, timeout: TimeInterval = 60, file: StaticString = #filePath, line: UInt = #line) {
        guard !element.appears(within: timeout) else { return }
        XCTFail("\(message)\n\(app.debugDescription)", file: file, line: line)
    }

    /// Focus lands on a table cell around a row's button or on a Menu child wrapper, so an element has focus when it, an ancestor, or a descendant does.
    func hasFocusWithin(_ identifier: String) -> Bool {
        let target = app.descendants(matching: .any).matching(identifier: identifier).firstMatch
        if target.exists {
            if target.hasFocus { return true }
            if target.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch.exists {
                return true
            }
        }
        return focusedElements.firstMatch.descendants(matching: .any).matching(identifier: identifier).firstMatch.exists
    }

    var focusedElements: XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true"))
    }

    func describeFocus() -> String {
        let all = focusedElements.allElementsBoundByIndex
        return all.isEmpty ? "nothing" : all.map { $0.debugDescription.replacingOccurrences(of: "\n", with: " ") }.joined(separator: " AND ")
    }

    /// Focus settles with an animation, so this waits for it to land on one element, then fails if it never did.
    func assertOneFocus(_ context: String, file: StaticString = #filePath, line: UInt = #line) {
        let settled = waitUntil(10) { self.focusedElements.count == 1 }
        XCTAssertTrue(settled, "\(context): exactly one element has focus, but focus is on \(describeFocus())", file: file, line: line)
    }

    /// Returns once the focused element has stayed the same for half a second (at most ten seconds).
    func waitForFocusToSettle() {
        func focused() -> String {
            let element = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch
            return element.exists ? "\(element.elementType.rawValue) \(element.label) \(element.frame)" : ""
        }
        var last = focused()
        _ = waitUntil(10) {
            Thread.sleep(forTimeInterval: 0.5)
            let now = focused()
            defer { last = now }
            return !now.isEmpty && now == last
        }
    }

    /// Returns once `element` is on screen and its frame has stayed the same for half a second (at most ten seconds).
    func waitForElementToSettle(_ element: XCUIElement) {
        var last = element.isHittable ? element.frame : .null
        _ = waitUntil(10) {
            Thread.sleep(forTimeInterval: 0.5)
            let now = element.isHittable ? element.frame : .null
            defer { last = now }
            return !now.isNull && now == last
        }
    }

    func press(_ button: XCUIRemote.Button, _ context: String, file: StaticString = #filePath, line: UInt = #line) {
        remote.press(button)
        assertOneFocus("after \(context)", file: file, line: line)
    }

    func tabItem(_ title: String) -> XCUIElement {
        let inBar = app.tabBars.buttons[title]
        return inBar.exists ? inBar : btn(title)
    }

    /// Whether the focused element is one of the tab bar's.
    var focusIsOnTheTabBar: Bool {
        app.tabBars.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).count > 0
    }

    func openChannelList() {
        openTab("Live TV", page: btn("Guide"))
        let list = btn("List")
        for _ in 0..<8 where !list.hasFocus {
            let current = focusedElements.firstMatch.frame
            if current.midY > list.frame.maxY { press(.up, "Up to the view switch") }
            else if current.midY < list.frame.minY { press(.down, "Down to the view switch") }
            else { press(.left, "Left to List") }
        }
        XCTAssertTrue(list.hasFocus, "Focus on \(describeFocus())")
        remote.press(.select)
        XCTAssertTrue(waitUntil(5) { list.isSelected }, "List must be selected before navigating channels")
    }

    /// Up until the tab bar has focus, then sideways to `title`, then down into its page.
    func openTab(_ title: String, page: XCUIElement? = nil, file: StaticString = #filePath, line: UInt = #line) {
        var presses = 0
        while !focusIsOnTheTabBar && presses < 10 {
            press(.up, "Up toward the tab bar", file: file, line: line)
            presses += 1
        }
        XCTAssertTrue(focusIsOnTheTabBar, "Up reaches the tab bar from anywhere on a page, focus is on \(describeFocus())", file: file, line: line)
        let target = tabItem(title)
        XCTAssertTrue(target.appears(within: patience), "the \(title) tab exists", file: file, line: line)
        var moves = 0
        while !target.hasFocus && moves < 10 {
            let focused = focusedElements.firstMatch
            press(focused.frame.midX < target.frame.midX ? .right : .left, "moving toward the \(title) tab", file: file, line: line)
            moves += 1
        }
        XCTAssertTrue(target.hasFocus, "the remote's left and right reach the \(title) tab", file: file, line: line)
        assertOneFocus("on the \(title) tab", file: file, line: line)
        if let page {
            expectExists(page, "\(title) shows its page", file: file, line: line)
            // A page that has only just drawn (Live TV once its channels load) is still fading in, and a Down pressed then
            // is dropped by the system: wait until it has held still on screen before going into it.
            waitForElementToSettle(page)
        }
        press(.down, "Down from the \(title) tab into its page", file: file, line: line)
        guard page != nil else { return }
        let entered = waitUntil(10) { !self.focusIsOnTheTabBar }
        XCTAssertTrue(entered, "Down leaves the tab bar for the \(title) page, focus is on \(describeFocus())", file: file, line: line)
    }
}

/// Home: where focus lands at launch, the lead's buttons and dots, and a title page opened from it.
final class TVHomeFocusUITests: TVFocusUITestCase {
    /// Two servers with the same films, for the list of sources and the player's Sources menu.
    override var extraArguments: [String] { ["-FlowSecondServer", "YES"] }

    // MARK: Home

    /// The Apple TV tab bar takes focus when the app opens (the page's default focus does not outrank it), so these
    /// tests start with one Down, which has to land on Resume.
    private func enterHome() {
        assertOneFocus("on arrival at Home")
        // Pressed while Home is still drawing itself, the system drops it.
        waitForElementToSettle(element("home-lead-primary"))
        if focusIsOnTheTabBar { press(.down, "Down from the Home tab") }
        XCTAssertTrue(waitUntil(20) { self.element("home-lead-primary").hasFocus }, "Down from the tab bar reaches Resume, focus is on \(describeFocus())")
    }

    func testSiriRemoteOperatesNativePlaybackAndReturnsToHome() {
        enterHome()
        let home = element("home-lead-primary")
        let resuming = home.label.hasPrefix("Resume")
        remote.press(.select)
        if !resuming {
            expectExists(firstSource, "Play opens the source picker")
            for _ in 0..<8 where !aSourceHasFocus { press(.down, "Down toward the server's file") }
            XCTAssertTrue(aSourceHasFocus, "The Siri Remote reaches the server's file, focus is on \(describeFocus())")
            remote.press(.select)
        }
        XCTAssertTrue(waitUntil(15) { !self.firstSource.exists && !self.element("resume-loading").exists && !home.hasFocus },
                      "The player takes over from Home")
        // Someone else on the demo server may have left the film partway, and then the player asks where to start.
        let resume = focusedElements.matching(NSPredicate(format: "label BEGINSWITH 'Resume from '")).firstMatch
        if resume.appears(within: 6) {
            remote.press(.select)
            XCTAssertTrue(waitUntil(15) { !resume.exists }, "Resume answers the question")
        }
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        XCTAssertFalse(home.hasFocus || focusIsOnTheTabBar, "The player keeps focus away from Home")

        checkNativePlayerExtras()

        for _ in 0..<3 {
            remote.press(.menu)
            // Longer than the five seconds AVKit keeps its controls up: a Back in the moment they go is lost, and asking every five
            // seconds hit that moment time after time.
            if waitUntil(8, { home.hasFocus || self.focusIsOnTheTabBar }) { break }
        }
        XCTAssertTrue(home.hasFocus || focusIsOnTheTabBar, "Back returns focus to Home")
        assertOneFocus("returning from playback")
    }

    /// The system player keeps Marquee's own actions: Sources, Subtitles and Playback Options in its top bar,
    /// and its own Info, Subtitles, Subtitle Style, Chapters and Details tabs in the info panel. Each must take focus from the remote.
    /// An item AVKit draws in its top bar or info panel: a cell in the top bar, a button for a tab, depending on the release.
    private func playerItem(_ label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ AND (elementType == %d OR elementType == %d)",
                                                               label, XCUIElement.ElementType.cell.rawValue, XCUIElement.ElementType.button.rawValue)).firstMatch
    }

    private func checkNativePlayerExtras() {
        let topBar = ["Sources", "Subtitles", "Playback Options"]
        let first = playerItem(topBar[0])
        let focusedAction = focusedElements.matching(NSPredicate(format: "label IN %@", topBar)).firstMatch
        func focusTopBarItem(_ target: Int) {
            // By the clock, not by a count of presses: on a busy machine the bar hides between one press and the next.
            let deadline = Date().addingTimeInterval(60)
            // AVKit puts a button of its own (Audio) beside ours. Up does nothing from there: the way back is along the bar.
            let neighbour = focusedElements.matching(NSPredicate(format: "label == 'Audio'")).firstMatch
            var sideways = 0
            while Date() < deadline {
                // One look for both: the bar can hide between finding the focused item and reading its label.
                if focusedAction.exists, let label = try? focusedAction.snapshot().label, let current = topBar.firstIndex(of: label) {
                    if current == target { return }
                    remote.press(current < target ? .right : .left)
                } else if neighbour.exists {
                    // Ours are to its left; should a release put them on its right, turn round.
                    remote.press(sideways < 6 ? .left : .right)
                    sideways += 1
                } else {
                    // AVKit can hide the chrome while a slow simulator gathers a snapshot.
                    // Reopen it before moving up from the scrubber into the toolbar.
                    if !first.exists { remote.press(.select) }
                    remote.press(.up)
                }
            }
            XCTFail("\(topBar[target]) takes focus in the player's top bar, focus is on \(describeFocus())")
        }

        remote.press(.select)
        expectExists(first, "the player's top bar offers Sources", timeout: 15)
        for index in topBar.indices { focusTopBarItem(index) }
        XCTAssertFalse(playerItem("Search Subtitles").exists)
        XCTAssertFalse(playerItem("What Did They Say?").exists)
        // Sources opens the same list as the source picker, and Menu closes it without leaving the film.
        focusTopBarItem(0)
        remote.press(.select)
        // Sources are named by server and resolution, and the one playing is ticked: the other server's is the one that isn't.
        let menuRow = app.cells.matching(NSPredicate(format: "label CONTAINS ' · ' AND NOT label BEGINSWITH 'selected, ' AND NOT identifier BEGINSWITH 'continue-'")).firstMatch
        expectExists(menuRow, "Sources lists this title's other sources", timeout: 10)
        remote.press(.menu)
        XCTAssertTrue(waitUntil(5) { !menuRow.exists }, "Menu closes the source list")
        XCTAssertTrue(waitUntil(5) { first.hasFocus }, "Focus returns to Sources in the top bar, focus is on \(describeFocus())")

        // Down from the top bar reaches the scrubber, and Down again opens Marquee's info panel, which comes down from the
        // top of the picture with focus on its first tab, Info. Each step right opens the next tab; only the open
        // tab's view is on screen. Info's one button, Next Episode, is there only for an episode.
        let panel = element("player-panel")
        remote.press(.down)
        // From the buttons Down still goes to the scrubber; the panel waits for a Down from there.
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertFalse(panel.exists, "Down from the top bar moves to the scrubber without opening the panel")
        remote.press(.down)
        expectExists(panel, "Down from the scrubber opens the info panel", timeout: 10)
        XCTAssertLessThan(panel.frame.minY, app.frame.height * 0.15, "The info panel hangs from the top of the picture, at \(panel.frame)")
        XCTAssertTrue(waitUntil(5) { self.element("player-panel-tab-Info").hasFocus }, "The panel opens with focus on Info, focus is on \(describeFocus())")
        for (title, focusable) in [("Info", false), ("Subtitle Style", true), ("Details", true)] {
            let tab = element("player-tab-\(title)")
            var moves = 0
            while !tab.exists && moves < 6 {
                remote.press(.right)
                moves += 1
                _ = waitUntil(3) { tab.exists }
            }
            XCTAssertTrue(tab.exists, "Right along the info panel's tabs opens \(title), focus is on \(describeFocus())")
            assertOneFocus("on the \(title) tab")
            // The panel as it really opens over the film, kept in the results for anyone checking how it reads.
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "player-panel-\(title)"
            shot.lifetime = .keepAlways
            add(shot)
            guard focusable else { continue }
            // Down moves into the tab's own buttons (a style tile or a Details card), and Up returns to the tabs.
            remote.press(.down)
            let inside = waitUntil(5) { tab.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).count > 0 }
            XCTAssertTrue(inside, "Down moves focus into the \(title) tab, focus is on \(describeFocus())")
            if title == "Subtitle Style" { checkStyleTiles(in: tab) }
            remote.press(.up)
            let back = waitUntil(10) { self.element("player-panel-tab-\(title)").hasFocus }
            XCTAssertTrue(back, "Up returns from the \(title) tab to its name among the tabs, focus is on \(describeFocus())")
        }
        // The native transport can time out while browsing a panel. After either
        // dismissal path the control must be visible or return on the first Up.
        func checkTransport() {
            if !first.appears(within: 1) { remote.press(.up) }
            expectExists(first, "AVKit controls are reachable after closing Info", timeout: 5)
            waitForFocusToSettle()
        }
        remote.press(.menu)
        XCTAssertTrue(waitUntil(5) { !panel.exists }, "Back closes the info panel")
        XCTAssertFalse(element("home-lead-primary").hasFocus || focusIsOnTheTabBar, "Closing the panel stays in the film")
        checkTransport()

        // Up from the tabs closes it as well.
        if focusedAction.exists {
            remote.press(.down)
            waitForFocusToSettle()
        }
        remote.press(.down)
        expectExists(panel, "Down opens the info panel again", timeout: 10)
        remote.press(.up)
        XCTAssertTrue(waitUntil(5) { !panel.exists }, "Up from the tabs closes the info panel")
        checkTransport()

        // The demo server's films have no subtitles, so its menu holds only the way to find some.
        focusTopBarItem(1)
        remote.press(.select)
        expectExists(playerItem("Search Subtitles"), "Search belongs to the subtitle menu", timeout: 10)
        remote.press(.menu)
        XCTAssertTrue(waitUntil(5) { !self.playerItem("Search Subtitles").exists }, "Menu closes the subtitle list")
    }

    /// A press on a tile moves it to its next choice. The font and the size are the ones people come for.
    private func checkStyleTiles(in tab: XCUIElement) {
        for name in ["Font", "Size"] {
            let tile = tab.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", name + ", ")).firstMatch
            guard tile.appears(within: 5) else { XCTFail("The style tab has a \(name) tile"); continue }
            // Down from the tabs lands on whichever tile is below, and these two are the first in their row.
            for _ in 0..<4 where !tile.hasFocus {
                remote.press(.left)
                _ = waitUntil(1) { tile.hasFocus }
            }
            for _ in 0..<4 where !tile.hasFocus {
                remote.press(.right)
                _ = waitUntil(1) { tile.hasFocus }
            }
            XCTAssertTrue(tile.hasFocus, "The remote reaches the \(name) tile, focus is on \(describeFocus())")
            let before = tile.label
            remote.press(.select)
            XCTAssertTrue(waitUntil(5) { tile.label != before }, "A press changes \(name), which still says \(before)")
        }
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "player-panel-Subtitle Style-changed"
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// A stream that won't play says so with a button focused, and Back leaves it. The player behind the
    /// message must not be the one that gets the remote.
    func testBackLeavesTheErrorScreen() {
        app.terminate()
        app.launchArguments += ["-FlowBrokenSource", "YES"]
        app.launch()
        enterHome()
        let home = element("home-lead-primary")
        let resuming = home.label.hasPrefix("Resume")
        remote.press(.select)
        if !resuming {
            expectExists(firstSource, "Play opens the source picker")
            for _ in 0..<8 where !aSourceHasFocus { press(.down, "Down toward the server's file") }
            XCTAssertTrue(aSourceHasFocus, "The Siri Remote reaches the server's file, focus is on \(describeFocus())")
            remote.press(.select)
        }
        XCTAssertTrue(waitUntil(15) { !self.firstSource.exists && !self.element("resume-loading").exists && !home.hasFocus },
                      "The player takes over from Home")
        let close = btn("Close")
        expectExists(close, "The error screen offers Close")
        XCTAssertTrue(waitUntil(10) { self.focusedElements.matching(NSPredicate(format: "label IN %@", ["Try Another Source", "Try Again", "Close"])).count > 0 },
                      "One of the error screen's buttons has focus, focus is on \(describeFocus())")
        remote.press(.menu)
        XCTAssertTrue(waitUntil(10) { !close.exists }, "Back leaves the error screen")
        XCTAssertTrue(waitUntil(10) { self.element("home-lead-primary").hasFocus || self.focusIsOnTheTabBar }, "Home has focus again, focus is on \(describeFocus())")
    }

    func testContinueWatchingResumesWithOnePress() {
        enterHome()
        resumeTheFilmAndComeBack()
    }

    /// An Apple TV that is slow to bring Home back still returns the remote to the card, not to the big picture's Resume.
    func testBackFromAFilmReturnsToItsCardWhenHomeIsSlowToComeBack() {
        app.terminate()
        app.launchArguments += ["-FlowSlowClose", "YES"]
        app.launch()
        enterHome()
        resumeTheFilmAndComeBack(patience: 15)
    }

    private func resumeTheFilmAndComeBack(patience: TimeInterval = 5) {
        // The film was stopped partway, so it is in the row under the lead.
        let card = element("continue-10331")
        let onACard = NSPredicate(format: "identifier BEGINSWITH 'continue-' AND hasFocus == true")
        var presses = 0
        while app.descendants(matching: .any).matching(onACard).count == 0 && presses < 8 {
            press(.down, "Down toward Continue Watching")
            presses += 1
        }
        presses = 0
        while !hasFocusWithin("continue-10331") && presses < 6 {
            press(card.frame.midX > focusedElements.firstMatch.frame.midX ? .right : .left, "along Continue Watching toward the film")
            presses += 1
        }
        XCTAssertTrue(hasFocusWithin("continue-10331"), "The remote reaches the film in Continue Watching, focus is on \(describeFocus())")

        remote.press(.select)
        // A slow machine can take so long over one look that the loading screen and the first bar have both come and gone. Home
        // having lost the remote says the player took over, and the checks below that it stayed.
        XCTAssertTrue(waitUntil(30) {
            self.element("player-loading").exists || self.playerItem("Sources").exists || self.playerItem("Subtitles").exists
                || !(self.hasFocusWithin("continue-10331") || self.element("home-lead-primary").hasFocus || self.focusIsOnTheTabBar)
        }, "One Select starts playback, focus is on \(describeFocus())")
        XCTAssertFalse(element("resume-screen").exists)
        let asked = btn("Start from the Beginning")
        let sourceList = firstSource
        RunLoop.current.run(until: Date().addingTimeInterval(4))
        XCTAssertFalse(sourceList.exists, "Resume never shows the source list")
        XCTAssertFalse(asked.exists, "The player doesn't ask again where to start")
        XCTAssertFalse(element("home-lead-primary").hasFocus || focusIsOnTheTabBar, "The player is on screen, focus is on \(describeFocus())")

        // Each Back closes one thing: the bar, Skip Intro, and the bar again when a slow stream stalls and brings it up.
        for _ in 0..<6 {
            remote.press(.menu)
            if waitUntil(patience, { self.hasFocusWithin("continue-10331") || self.element("home-lead-primary").hasFocus || self.focusIsOnTheTabBar }) { break }
        }
        XCTAssertTrue(waitUntil(patience) { self.hasFocusWithin("continue-10331") }, "Back from the film returns to the card it was chosen from, focus is on \(describeFocus())")
        assertOneFocus("returning from playback")
    }

    func testLaunchFocusesOneThingAndDownReachesResumeThenAcrossHome() {
        enterHome()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Title 1 of")).firstMatch.exists,
                      "The lead starts on the first pick")
        press(.right, "Right from Resume")
        XCTAssertTrue(btn("More Info").hasFocus, "Right from Resume reaches More Info, focus is on \(describeFocus())")
        press(.right, "Right from More Info, the last button, turns the lead to its second title")
        let second = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Title 2 of")).firstMatch
        expectExists(second, "Right from More Info turns the lead to the second pick", timeout: 10)
        XCTAssertTrue(btn("More Info").hasFocus, "Focus stays on More Info after the turn, focus is on \(describeFocus())")
        press(.left, "Left from More Info to Primary Play button")
        XCTAssertTrue(element("home-lead-primary").hasFocus, "Left returns focus to primary button, focus is on \(describeFocus())")
        press(.left, "Left on edge Resume turns hero back to first slide")
        let first = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Title 1 of")).firstMatch
        XCTAssertTrue(first.appears(within: 10), "Left from Resume turns carousel back to first pick")
        // The system drops a press made while the picture is still turning.
        waitForFocusToSettle()
        press(.down, "One Down from the lead goes straight to the shelves")
        XCTAssertFalse(element("home-lead-primary").hasFocus || btn("More Info").hasFocus,
                       "One Down moves directly off the hero buttons, focus is on \(describeFocus())")
        press(.down, "Down again across shelves")
        press(.up, "Up toward hero")
        press(.up, "Single Up returns to hero buttons")
    }

    func testSourcePickerFilterChipsAndDetailMoreMenuWorkWithRemote() {
        enterHome()
        press(.right, "Right to More Info")
        remote.press(.select)
        let play = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] %@ OR label BEGINSWITH[c] %@", "Play", "Resume")).firstMatch
        XCTAssertTrue(waitUntil(15) { play.hasFocus }, "Play has focus on DetailView")
        remote.press(.select)
        let source = firstSource
        expectExists(source, "Resume opens the source picker")
        XCTAssertTrue(waitUntil(15) { self.aSourceHasFocus },
                      "Initial focus in SourcePicker lands on a source, focus is on \(describeFocus())")
        // The chips come once there is something to choose between, which can be when the slower server has answered.
        expectExists(btn("All"), "The filter chips appear once both servers have answered")
        // The slower server's file can come in above the one with focus, so the first row may be a press or two away.
        for _ in 0..<4 where aSourceHasFocus { press(.up, "Up from the sources reaches filter chips") }
        XCTAssertFalse(aSourceHasFocus, "Up reaches SourcePicker filter chips, focus is on \(describeFocus())")
        let allChip = btn("All")
        for _ in 0..<8 where !allChip.hasFocus { press(.left, "Left along filter chips to All") }
        XCTAssertTrue(allChip.hasFocus, "Left reaches All filter chip, focus is on \(describeFocus())")
        press(.right, "Right to quick filter chip")
        remote.press(.select)
        press(.left, "Left back to All filter chip")
        remote.press(.select)
        for _ in 0..<4 where !aSourceHasFocus { press(.down, "Down back to the source rows") }
        XCTAssertTrue(aSourceHasFocus, "Down returns cleanly to source rows")
        remote.press(.menu)
        XCTAssertTrue(waitUntil(15) { !source.exists }, "Menu closes SourcePicker back to the title")
        assertOneFocus("back on the title after SourcePicker")

        let more = element("detail-more-menu")
        expectExists(more, "Streamlined More button appears beside Detail actions")
        for _ in 0..<4 where !hasFocusWithin("detail-more-menu") { press(.right, "Right to Detail More button") }
        XCTAssertTrue(hasFocusWithin("detail-more-menu"), "Remote reaches Detail More menu button, focus is on \(describeFocus())")
        remote.press(.select)
        let fav = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Add to Favourites")).firstMatch
        expectExists(fav, "More menu lists Favourites action")
        remote.press(.menu)
        XCTAssertTrue(waitUntil(10) { self.hasFocusWithin("detail-more-menu") || play.hasFocus }, "Menu dismisses Detail More menu cleanly")
        remote.press(.menu)
        XCTAssertTrue(btn("More Info").appears(within: 15), "Menu returns cleanly from DetailView to Home")
    }

    /// Leaving a film started from its own page puts the remote back on Play there. Focus used to fall to the tab bar, where one
    /// more Back left the app.
    func testLeavingAFilmReturnsToPlayOnItsPage() {
        enterHome()
        press(.right, "Right to More Info")
        remote.press(.select)
        let play = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] %@ OR label BEGINSWITH[c] %@", "Play", "Resume")).firstMatch
        XCTAssertTrue(waitUntil(15) { play.hasFocus }, "Play has focus on the title's page")
        remote.press(.select)
        XCTAssertTrue(waitUntil(15) { self.aSourceHasFocus }, "The source picker opens on a source, focus is on \(describeFocus())")
        remote.press(.select)
        XCTAssertTrue(waitUntil(15) { !self.firstSource.exists && !play.hasFocus }, "The player takes over from the page")
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        for _ in 0..<3 {
            remote.press(.menu)
            if waitUntil(5, { play.hasFocus || self.focusIsOnTheTabBar }) { break }
        }
        XCTAssertTrue(waitUntil(3) { play.hasFocus }, "Back returns to Play, focus is on \(describeFocus())")
        remote.press(.menu)
        XCTAssertTrue(btn("More Info").appears(within: 15), "Back again goes to Home, not out of the app")
    }

    func testLeavingAnEpisodeReturnsToItsCard() throws {
        enterHome()
        app.open(try XCTUnwrap(URL(string: "flow://title/tv/33050")))
        // The page opens on the season being watched, so the episode is whichever one the remote comes to.
        let episodes = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'episode-'"))
        expectExists(episodes.firstMatch, "The show's page lists its episodes")
        let reached = episodes.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        for _ in 0..<8 where !reached.exists { press(.down, "Down toward the episodes") }
        XCTAssertTrue(reached.exists, "The remote reaches an episode, focus is on \(describeFocus())")
        let episode = reached.identifier
        remote.press(.select)
        XCTAssertTrue(waitUntil(15) { self.aSourceHasFocus }, "The source picker opens on a source, focus is on \(describeFocus())")
        remote.press(.select)
        XCTAssertTrue(waitUntil(15) { !self.firstSource.exists && !self.hasFocusWithin(episode) }, "The player takes over from the page")
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        for _ in 0..<3 {
            remote.press(.menu)
            if waitUntil(5, { self.hasFocusWithin(episode) || self.focusIsOnTheTabBar }) { break }
        }
        XCTAssertTrue(waitUntil(3) { self.hasFocusWithin(episode) }, "Back returns to the episode, focus is on \(describeFocus())")
    }

    func testMoreInfoOpensAPageAndMenuReturnsToHome() {
        enterHome()
        remote.press(.right)
        assertOneFocus("after Right to More Info")
        XCTAssertTrue(btn("More Info").hasFocus, "More Info has focus, focus is on \(describeFocus())")
        remote.press(.select)
        XCTAssertTrue(waitUntil(30) { !self.btn("More Info").exists }, "Select on More Info opens the title's page over Home")
        assertOneFocus("on the title page")
        // The page opens on Play (or Resume), so one press of Select plays the title.
        let play = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] %@ OR label BEGINSWITH[c] %@", "Play", "Resume")).firstMatch
        XCTAssertTrue(waitUntil(15) { play.hasFocus }, "Play has focus on the title page, focus is on \(describeFocus())")
        press(.right, "Right from Play")
        XCTAssertFalse(play.hasFocus, "Right moves to the round buttons beside Play, focus is on \(describeFocus())")
        press(.left, "Left back to Play")
        // Down from the tab bar comes back to Play. It took the button nearest the tab above, which was Trailer.
        for _ in 0..<4 where !focusIsOnTheTabBar { press(.up, "Up toward the tab bar") }
        XCTAssertTrue(focusIsOnTheTabBar, "Up reaches the tab bar from the title page, focus is on \(describeFocus())")
        // A Down pressed while the tab bar is still coming in is dropped by the system.
        waitForFocusToSettle()
        press(.down, "Down from the tab bar")
        XCTAssertTrue(waitUntil(5) { play.hasFocus }, "Down from the tab bar lands on Play, focus is on \(describeFocus())")
        press(.down, "Down on the title page")
        press(.right, "Right on the title page")
        remote.press(.menu)
        XCTAssertTrue(btn("More Info").appears(within: 30), "Menu goes back to Home")
        assertOneFocus("back on Home")
        XCTAssertFalse(focusIsOnTheTabBar, "focus returns to Home's content, not the tab bar, focus is on \(describeFocus())")
    }
}

/// Pressing the tab a page was opened from.
final class TVTabPressUITests: TVFocusUITestCase {
    func testPressingHomeOnATitlePageGoesBackToHome() {
        assertOneFocus("on arrival at Home")
        if focusIsOnTheTabBar { press(.down, "Down from the Home tab") }
        remote.press(.right)
        XCTAssertTrue(waitUntil(10) { self.btn("More Info").hasFocus }, "More Info has focus, focus is on \(describeFocus())")
        remote.press(.select)
        XCTAssertTrue(waitUntil(30) { !self.btn("More Info").exists }, "the title's page opens over Home")
        let play = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] %@ OR label BEGINSWITH[c] %@", "Play", "Resume")).firstMatch
        XCTAssertTrue(waitUntil(15) { play.hasFocus }, "Play has focus on the title page, focus is on \(describeFocus())")
        for _ in 0..<4 where !focusIsOnTheTabBar { press(.up, "Up toward the tab bar") }
        XCTAssertTrue(tabItem("Home").hasFocus, "Up reaches the Home tab, focus is on \(describeFocus())")
        waitForFocusToSettle()
        XCTAssertFalse(btn("More Info").exists, "resting on the tab leaves the page open")
        remote.press(.select)
        XCTAssertTrue(btn("More Info").appears(within: 15), "pressing Home goes back to Home")
        assertOneFocus("on Home again")
    }

    /// tvOS closes an app when Back is pressed on its tab bar, whatever is open under it: with a title's page there, Back has to
    /// close the page.
    func testBackOnTheTabBarClosesThePageAndNotTheApp() {
        assertOneFocus("on arrival at Home")
        if focusIsOnTheTabBar { press(.down, "Down from the Home tab") }
        remote.press(.right)
        XCTAssertTrue(waitUntil(10) { self.btn("More Info").hasFocus }, "More Info has focus, focus is on \(describeFocus())")
        remote.press(.select)
        XCTAssertTrue(waitUntil(30) { !self.btn("More Info").exists }, "the title's page opens over Home")
        let play = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] %@ OR label BEGINSWITH[c] %@", "Play", "Resume")).firstMatch
        XCTAssertTrue(waitUntil(15) { play.hasFocus }, "Play has focus on the title page, focus is on \(describeFocus())")
        for _ in 0..<4 where !focusIsOnTheTabBar { press(.up, "Up toward the tab bar") }
        XCTAssertTrue(tabItem("Home").hasFocus, "Up reaches the Home tab, focus is on \(describeFocus())")
        waitForFocusToSettle()
        remote.press(.menu)
        // The app still counts as being in front for a while after it has been left, so Home's own button is what tells.
        XCTAssertTrue(btn("More Info").appears(within: 15), "Back on the tab bar goes back to Home while a page is open")
        assertOneFocus("on Home again")
        for _ in 0..<4 where !focusIsOnTheTabBar { press(.up, "Up toward the tab bar") }
        waitForFocusToSettle()
        remote.press(.menu)
        XCTAssertTrue(waitUntil(20) { self.app.state != .runningForeground }, "with no page open, Back on the tab bar leaves the app as in any other")
    }
}

/// Explore and Library: a page opened from each, and Menu back.
final class TVBrowseFocusUITests: TVFocusUITestCase {
    func testExploreWithoutAKeyTakesFocusOnTheWayToAddOne() {
        openTab("Explore", page: element("needs-tmdb"))
        XCTAssertTrue(waitUntil(10) { self.hasFocusWithin("needs-tmdb-settings") }, "Focus is on the button to Settings, focus is on \(describeFocus())")
    }

    func testLibraryOpensAPageAndMenuReturns() {
        let upcoming = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Upcoming")).firstMatch
        let sports = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Sports")).firstMatch
        openTab("Library", page: upcoming)
        XCTAssertFalse(btn("Refresh Library").hasFocus, "Down from the tab bar goes to the titles, not to Refresh")
        // Continue Watching comes first, then the pages in two columns, Upcoming at the top left.
        for _ in 0..<4 where !upcoming.hasFocus && !sports.hasFocus { press(.down, "Down to the Library's pages") }
        if !upcoming.hasFocus { press(.left, "Left to Upcoming") }
        XCTAssertTrue(upcoming.hasFocus, "The remote reaches Upcoming, focus is on \(describeFocus())")
        remote.press(.select)
        XCTAssertTrue(waitUntil(30) { !upcoming.exists },
                      "Select on Upcoming opens its page")
        assertOneFocus("on the page opened from Library")
        // A Menu press while the page is still sliding in is dropped by the system: wait until focus has settled.
        waitForFocusToSettle()
        XCTAssertFalse(focusIsOnTheTabBar, "Focus is inside the opened page, not the tab bar, focus is on \(describeFocus())")
        remote.press(.menu)
        XCTAssertTrue(upcoming.appears(within: 30), "Menu returns to the Library")
        assertOneFocus("back on the Library")
    }

    func testSportsOffersTeamsToFollow() {
        let upcoming = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Upcoming")).firstMatch
        let sports = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Sports")).firstMatch
        openTab("Library", page: upcoming)
        for _ in 0..<4 where !upcoming.hasFocus && !sports.hasFocus { press(.down, "Down to the Library's pages") }
        if !sports.hasFocus { press(.right, "Right to Sports") }
        XCTAssertTrue(sports.hasFocus, "The remote reaches Sports, focus is on \(describeFocus())")
        remote.press(.select)
        XCTAssertTrue(waitUntil(30) { self.btn("Follow a Team").hasFocus }, "Sports opens on the way to follow a team, focus is on \(describeFocus())")
        remote.press(.select)
        XCTAssertTrue(waitUntil(30) { !self.canBePressed(self.btn("Follow a Team")) }, "which opens the search for teams")
        assertOneFocus("on the search for teams")
        waitForFocusToSettle()
        remote.press(.menu)
        XCTAssertTrue(waitUntil(30) { self.btn("Follow a Team").hasFocus }, "Menu comes back to Sports, focus is on \(describeFocus())")
    }
}

/// Explore's titles come from TMDB, so this needs a build with a key (Config/Secrets.xcconfig); without one it is reported as skipped.
final class TVExploreFocusUITests: TVFocusUITestCase {
    override var needsTMDB: Bool { true }

    func testExploreTakesFocusAndOpensATitle() throws {
        openTab("Explore")
        XCTAssertTrue(waitUntil(patience) { self.element("needs-tmdb").exists || self.btn("Filters").exists }, "Explore opens")
        if element("needs-tmdb").exists { throw XCTSkip("This build has no TMDB key (Config/Secrets.xcconfig).") }
        // The films come from TMDB: a Down pressed before they are there has nowhere to go.
        waitForElementToSettle(btn("Filters"))
        if focusIsOnTheTabBar { press(.down, "Down into Explore once it has its films") }
        XCTAssertTrue(waitUntil(10) { !self.focusIsOnTheTabBar }, "Down goes into Explore, focus is on \(describeFocus())")
        press(.right, "Right on Explore")
        press(.down, "Down on Explore")
        press(.down, "Down again on Explore")
        remote.press(.select)
        XCTAssertTrue(waitUntil(30) { !self.btn("Filters").exists }, "Select on a poster opens its page")
        assertOneFocus("on the title page from Explore")
        remote.press(.menu)
        XCTAssertTrue(btn("Filters").appears(within: 30), "Menu returns to Explore")
        assertOneFocus("back on Explore")
    }
}

/// Live TV, Search and Settings.
final class TVOtherTabsFocusUITests: TVFocusUITestCase {
    override var extraArguments: [String] { tvPlaylist }

    func testLiveTVTakesFocus() {
        openTab("Live TV", page: btn("Guide"))
        press(.right, "Right on Live TV")
        press(.down, "Down on Live TV")
        press(.down, "Down again on Live TV")
        press(.up, "Up on Live TV")
    }

    func testLiveTVListMovesDownItsChannels() {
        openChannelList()
        for step in 1...4 { press(.down, "Down the channel list, \(step)") }
    }

    func testSearchTakesFocus() {
        // Search's field lives in the tab bar itself on Apple TV, so Down need not leave it: one thing must hold focus.
        openTab("Search")
        press(.right, "Right on Search")
    }

    func testSettingsOpensAPageAndMenuReturns() {
        let general = app.descendants(matching: .any).matching(identifier: "settings-row-general").firstMatch
        openTab("Settings", page: general)
        // Focus enters the list below its first rows: go up to General, which is the top of the list of pages.
        var presses = 0
        while !hasFocusWithin("settings-row-general") && presses < 10 {
            press(.up, "Up through Settings")
            presses += 1
        }
        XCTAssertTrue(hasFocusWithin("settings-row-general"), "Up reaches the General row, focus is on \(describeFocus())")
        remote.press(.select)
        XCTAssertTrue(waitUntil(30) { !general.exists }, "Select opens the General page")
        assertOneFocus("on the General page")
        press(.down, "Down on the General page")
        remote.press(.menu)
        XCTAssertTrue(general.appears(within: 30), "Menu returns to the Settings list")
        assertOneFocus("back on the Settings list")
    }

    func testPlaybackAudioLanguageSelectsAndFallbackCancels() {
        let general = "settings-row-general"
        let playback = "settings-row-playback"
        openTab("Settings", page: element(general))
        for _ in 0..<10 {
            if hasFocusWithin(general) { break }
            press(.up, "Up to General")
        }
        func downTo(_ identifier: String, limit: Int) {
            for _ in 0..<limit {
                if hasFocusWithin(identifier) { return }
                press(.down, "Down to \(identifier)")
            }
            XCTAssertTrue(hasFocusWithin(identifier), "Cannot reach \(identifier), focus is on \(describeFocus())")
        }
        downTo(playback, limit: 4)
        remote.press(.select)
        XCTAssertTrue(waitUntil { !self.canBePressed(self.element(playback)) })
        waitForFocusToSettle()

        let language = "settings-audio-language"
        let fallback = "settings-audio-fallback"
        downTo(language, limit: 28)
        remote.press(.select)
        expectExists(element(language + "-en"), "Audio Language shows English")
        waitForFocusToSettle()
        downTo(language + "-en", limit: 2)
        let languageScreen = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        languageScreen.name = "audio-language"
        languageScreen.lifetime = .keepAlways
        add(languageScreen)
        remote.press(.select)
        XCTAssertTrue(waitUntil { self.hasFocusWithin(language) }, "Selection returns to the Audio Language row")
        let row = element(language)
        XCTAssertTrue(waitUntil { row.label.contains("English") || row.value as? String == "English" },
                      "The chosen language is visible on Playback")

        downTo(fallback, limit: 2)
        remote.press(.select)
        expectExists(element(fallback + "-default"), "Audio Fallback offers None")
        expectExists(element(fallback + "-en"), "Audio Fallback lists languages")
        waitForFocusToSettle()
        remote.press(.menu)
        XCTAssertTrue(waitUntil { self.hasFocusWithin(fallback) }, "Back cancels and returns to Audio Fallback")
        remote.press(.menu)
        XCTAssertTrue(waitUntil { self.hasFocusWithin(playback) }, "Back returns to Playback in Settings")
    }

    /// The Settings row that has focus, by its identifier ("settings-row-general"), or nil when focus is elsewhere.
    private var focusedSettingsRow: String? {
        let rows = NSPredicate(format: "identifier BEGINSWITH 'settings-row-'")
        let focused = focusedElements.firstMatch
        guard focused.exists else { return nil }
        if focused.identifier.hasPrefix("settings-row-") { return focused.identifier }
        let inside = focused.descendants(matching: .any).matching(rows).firstMatch
        return inside.exists ? inside.identifier : nil
    }

    func testEverySettingsPageReturnsToTheListWithMenu() {
        // Menu on any page pushed from Settings goes back to the list: never out of the app, whichever page it is.
        let general = element("settings-row-general")
        openTab("Settings", page: general)
        var presses = 0
        while !hasFocusWithin("settings-row-general") && presses < 10 {
            press(.up, "Up through Settings")
            presses += 1
        }
        var visited: [String] = []
        while let row = focusedSettingsRow, !visited.contains(row), visited.count < 30 {
            visited.append(row)
            remote.press(.select)
            XCTAssertTrue(waitUntil(30) { !self.canBePressed(self.element(row)) }, "Select opens \(row)")
            waitForFocusToSettle()
            remote.press(.menu)
            XCTAssertEqual(app.state, .runningForeground, "Menu on \(row) stays in the app")
            XCTAssertTrue(waitUntil(30) { self.hasFocusWithin(row) }, "Menu on \(row) returns to its row, but focus is on \(describeFocus())")
            remote.press(.down)
            waitForFocusToSettle()
        }
        XCTAssertGreaterThan(visited.count, 8, "Down went through the Settings pages: \(visited)")
    }

    func testCategoryRowsCanBeReadUnderTheRemote() {
        // tvOS 27 drew a focused menu row's words white on its white platter.
        openTab("Settings", page: element("settings-row-general"))
        for _ in 0..<12 where !hasFocusWithin("settings-row-general") { press(.up, "Up to General") }
        for _ in 0..<12 where !hasFocusWithin("settings-row-sources") { press(.down, "Down to Sources") }
        remote.press(.select)
        XCTAssertTrue(waitUntil { !self.canBePressed(self.element("settings-row-sources")) }, "Sources opens")
        waitForFocusToSettle()
        var read = 0
        var seen: [String] = []
        for _ in 0..<8 {
            press(.down, "Down the Sources page")
            waitForFocusToSettle()
            let focused = focusedElements.firstMatch
            guard focused.exists else { continue }
            let words = ([focused.label] + focused.descendants(matching: .any).allElementsBoundByIndex.map(\.label)).filter { !$0.isEmpty }
            seen.append(words.first ?? "?")
            guard let name = words.first(where: { word in ["Media Servers", "WebDAV", "IPTV / VOD", "Add-ons"].contains { word.hasPrefix($0) } }) else { continue }
            let picture = focused.screenshot()
            let attachment = XCTAttachment(screenshot: picture)
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
            XCTAssertGreaterThan(darkShare(of: picture), 0.005, "\(name) has dark words on its light platter")
            read += 1
        }
        XCTAssertGreaterThan(read, 2, "the remote went through the categories, but saw \(seen)")
    }

    /// How much of the middle of a picture is dark, from 0 to 1: a focused row is light, so what is dark is its words.
    private func darkShare(of screenshot: XCUIScreenshot) -> Double {
        guard let image = screenshot.image.cgImage else { return 0 }
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height)
        guard let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return 0 }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var dark = 0, all = 0
        for y in height * 3 / 10..<height * 7 / 10 {
            for x in width * 4 / 100..<width * 30 / 100 { all += 1; if pixels[y * width + x] < 90 { dark += 1 } }
        }
        return Double(dark) / Double(max(all, 1))
    }

    func testAPageOfTextTakesFocusAndMenuReturnsFromIt() {
        // A page that only shows text (Open Source Licences, under About) once had nothing to focus: the remote couldn't
        // scroll it and Menu went to tvOS, out of the app. Its text now takes focus, and Menu goes back to About.
        let general = element("settings-row-general")
        openTab("Settings", page: general)
        var presses = 0
        while !hasFocusWithin("settings-row-about") && presses < 30 {
            press(.down, "Down to About")
            presses += 1
        }
        XCTAssertTrue(hasFocusWithin("settings-row-about"), "Down reaches About, but focus is on \(describeFocus())")
        remote.press(.select)
        let licences = app.cells["Open Source Licences"]
        presses = 0
        while !(licences.exists && licences.hasFocus) && presses < 20 {
            remote.press(.down)
            // Asked too soon, the row says it hasn't focus yet, and the next press goes past it.
            waitForFocusToSettle()
            presses += 1
        }
        XCTAssertTrue(licences.hasFocus, "Down reaches Open Source Licences, but focus is on \(describeFocus())")
        remote.press(.select)
        XCTAssertTrue(waitUntil(30) { !self.canBePressed(licences) }, "Select opens the licences")
        waitForFocusToSettle()
        XCTAssertTrue(focusedElements.firstMatch.exists, "Something on the licences page has focus")
        remote.press(.down)
        waitForFocusToSettle()
        remote.press(.menu)
        XCTAssertEqual(app.state, .runningForeground, "Menu on the licences stays in the app")
        XCTAssertTrue(waitUntil(30) { self.canBePressed(licences) }, "Menu returns to About, but focus is on \(describeFocus())")
    }
}

/// The welcome screen with the remote: focus starts on Connect to Your Server, the other ways in are a press down, and the
/// sign-in's first page takes focus too. A first run, with nothing set up.
final class TVWelcomeFocusUITests: TVFocusUITestCase {
    override var extraArguments: [String] { ["-FlowSignedOut", "YES"] }
    override var startsOnHome: Bool { false }

    /// The other ways in sit beside Connect on a wide screen and under it on a narrow one.
    private func moveToOtherWaysIn() -> Bool {
        let reached = { self.hasFocusWithin("welcome-account") }
        remote.press(.right)
        if waitUntil(5, reached) { return true }
        remote.press(.down)
        return waitUntil(5, reached)
    }

    func testFocusStartsOnConnectAndReachesEveryWayIn() {
        let connect = element("welcome-connect")
        expectExists(connect, "the welcome screen leads with Connect to Your Server")
        XCTAssertTrue(waitUntil(20) { connect.hasFocus }, "focus starts on Connect, but is on \(describeFocus())")
        assertOneFocus("Welcome")
        XCTAssertTrue(moveToOtherWaysIn(), "the remote reaches the other ways in, but focus is on \(describeFocus())")
        assertOneFocus("Welcome, other ways in")
        remote.press(.left)
        if !waitUntil(5, { connect.hasFocus }) { remote.press(.up) }
        XCTAssertTrue(waitUntil(10) { connect.hasFocus }, "and back to Connect, but focus is on \(describeFocus())")
        remote.press(.select)
        expectExists(element("connect-kind-jellyfin"), "Connect opens the choice of server")
        XCTAssertTrue(waitUntil(10) { self.hasFocusWithin("connect-kind-jellyfin") }, "focus lands on the first server, but is on \(describeFocus())")
        assertOneFocus("Choose a server")
        remote.press(.menu)
        XCTAssertTrue(waitUntil(15) { connect.exists && connect.hasFocus }, "Menu closes the sign-in and Connect has focus again")
    }

    func testAccountLoginCanUseAnExistingAccountServer() {
        XCTAssertTrue(waitUntil(20) { self.element("welcome-connect").hasFocus })
        XCTAssertTrue(moveToOtherWaysIn())
        XCTAssertTrue(waitUntil(5) { self.hasFocusWithin("welcome-account") })
        remote.press(.select)

        expectExists(element("account-login-number"), "Log In opens the account form", timeout: 15)
        let changeServer = element("account-use-another-server")
        if changeServer.exists {
            for _ in 0..<4 where !hasFocusWithin("account-use-another-server") {
                remote.press(.up)
                waitForFocusToSettle()
            }
            XCTAssertTrue(hasFocusWithin("account-use-another-server"), "The remote reaches the alternate server option")
            remote.press(.select)
            expectExists(element("account-alternate-server"), "The address is editable with a default server configured", timeout: 15)
        } else {
            expectExists(element("account-server-field"), "The address is editable when the build has no server configured", timeout: 15)
        }
    }
}

final class TVGuidePagingUITests: TVFocusUITestCase {
    override var extraArguments: [String] { tvPlaylist }

    func testNextAtBottomContinuesAtTopOfNewPage() {
        openTab("Live TV", page: btn("Guide"))
        checkBottomPager()
    }

    func testListContinuesAtTopOfNewPage() {
        openChannelList()
        checkBottomPager()
    }

    private var rows: XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Play ' OR identifier BEGINSWITH 'channel-'"))
    }

    private func checkBottomPager() {
        let top = element("pager-top-next")
        XCTAssertTrue(top.appears(within: patience))
        for _ in 0..<4 where !top.hasFocus { press(.down, "Down toward Next") }
        XCTAssertTrue(top.hasFocus)
        for _ in 0..<49 { remote.press(.down) }
        let bottom = element("pager-bottom-next")
        XCTAssertTrue(waitUntil(5) { bottom.hasFocus }, "At the bottom, focus on \(describeFocus())")
        remote.press(.select)
        XCTAssertTrue(waitUntil(8) { top.hasFocus }, "Back at the top, focus on \(describeFocus())")
        press(.down, "Into the first new row")
        // The rows are named for their channels, in the guide ("Play CPAC") and in the list; the first on the page is the one. In the
        // guide focus can also land beside the channel, on what it shows ("CPAC, No guide information").
        let first = rows.firstMatch
        let name = first.exists && first.label.hasPrefix("Play ") ? String(first.label.dropFirst(5)) : nil
        let tile = app.buttons.matching(NSPredicate(format: "identifier == 'guide-tile' AND hasFocus == true")).firstMatch
        let besideIt = name.map { tile.exists && tile.label.hasPrefix($0 + ", ") } ?? false
        XCTAssertTrue((first.exists && first.hasFocus) || besideIt, "The first of the new channels has focus, not \(describeFocus())")
    }

    func testNextKeepsFocusAndMovesThroughTheGuide() {
        openTab("Live TV", page: btn("Guide"))
        let next = btn("Next")
        XCTAssertTrue(next.appears(within: patience))
        for _ in 0..<4 where !next.hasFocus { press(.down, "Down toward Next") }
        XCTAssertTrue(next.hasFocus, "The pager is reachable from the filters, focus on \(describeFocus())")
        // "1–48 of 270": how many there are is up to the list.
        let place = app.staticTexts.matching(NSPredicate(format: "label MATCHES '[0-9,]+–[0-9,]+ of [0-9,]+'")).firstMatch
        XCTAssertTrue(place.label.hasPrefix("1–48 of "), "The first page of the guide, got \(place.label)")
        for start in ["49–96", "97–144", "145–192"] {
            remote.press(.select)
            XCTAssertTrue(waitUntil(10) { place.label.hasPrefix("\(start) of ") }, "Expected \(start), got \(place.label)")
            XCTAssertTrue(waitUntil(5) { next.hasFocus }, "Next keeps focus after turning, focus on \(describeFocus())")
        }
        press(.down, "Into the grid")
        let bottom = element("pager-bottom-next")
        // Channels with a guide and channels without lie among each other, and Down goes from each to the one below.
        for row in 1...13 {
            press(.down, "Down to row \(row)")
            XCTAssertFalse(bottom.exists && bottom.hasFocus, "Down from row \(row) skipped the rest of the page")
        }
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.lifetime = .keepAlways
        add(shot)
        let onAChannel = rows.matching(NSPredicate(format: "hasFocus == true")).firstMatch.exists
            || app.buttons.matching(NSPredicate(format: "identifier == 'guide-tile' AND hasFocus == true")).firstMatch.exists
        XCTAssertTrue(onAChannel, "A channel beyond the first twelve rows takes focus, got \(describeFocus())")
    }
}

/// The end of a film, reached through the screenshot tour's own steps: no need to sit through one.
final class TVEndOfFilmUITests: TVFocusUITestCase {
    override var needsTMDB: Bool { true }

    /// What to watch next comes from TMDB.
    func testDownReachesDoneFromAnySuggestion() throws {
        openTab("Explore")
        XCTAssertTrue(waitUntil(patience) { self.element("needs-tmdb").exists || self.btn("Filters").exists }, "Explore opens")
        if element("needs-tmdb").exists { throw XCTSkip("This build has no TMDB key (Config/Secrets.xcconfig).") }
        app.terminate()
        app.launchArguments += ["-FlowTour", "YES"]
        app.launchEnvironment["FLOW_TOUR_ONLY"] = "player,player-suggestions"
        app.launchEnvironment["FLOW_TOUR_DWELL"] = "12"
        app.launch()
        let done = btn("Done")
        XCTAssertTrue(done.appears(within: 90), "the film ends on Because You Watched")
        // The first film, then the third, which has nothing straight under it.
        press(.right, "Right to the second film")
        press(.right, "Right to the third film")
        XCTAssertFalse(done.hasFocus)
        press(.down, "Down from the third film")
        XCTAssertTrue(waitUntil(5) { done.hasFocus }, "Down reaches Done, focus is on \(describeFocus())")
        press(.up, "Up from Done")
        XCTAssertFalse(done.hasFocus, "and Up goes back to the films")
    }
}

/// The end of an episode in Apple's player: the credits begin 15 seconds in (-FlowTestCredits), and the countdown is a minute long, so
/// an episode that has changed was changed by the press and not by the countdown.
class TVNextEpisodeUITests: TVFocusUITestCase {
    override var extraArguments: [String] { ["-FlowTestCredits", "15"] }

    func testOnePressOnTheCreditsStartsTheNextEpisode() throws {
        app.open(try XCTUnwrap(URL(string: "flow://title/tv/33050")))
        let episodes = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'episode-'"))
        expectExists(episodes.firstMatch, "The show's page lists its episodes")
        let reached = episodes.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        for _ in 0..<8 where !reached.exists { press(.down, "Down toward the episodes") }
        XCTAssertTrue(reached.exists, "The remote reaches an episode, focus is on \(describeFocus())")
        remote.press(.select)
        XCTAssertTrue(waitUntil(15) { self.aSourceHasFocus }, "The source picker opens on a source, focus is on \(describeFocus())")
        remote.press(.select)
        // Someone else on the demo server may have left the episode partway, and then the player asks where to start.
        let resume = focusedElements.matching(NSPredicate(format: "label BEGINSWITH 'Resume from '")).firstMatch
        let offer = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Next Episode'")).firstMatch
        let shown = waitUntil(patience) {
            if resume.exists {
                self.remote.press(.select)
                _ = self.waitUntil(10) { !resume.exists }
            }
            return offer.exists
        }
        XCTAssertTrue(shown, "The next episode is offered as the credits begin\n\(app.debugDescription)")
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Skip Credits'")).firstMatch.exists, "and Skip Credits isn't")
        remote.press(.select)
        XCTAssertTrue(waitUntil(15) { self.element("player-loading").exists }, "One press starts the next episode, focus is on \(describeFocus())")
    }
}

/// The same in Marquee's own player.
final class TVNextEpisodeBuiltInUITests: TVNextEpisodeUITests {
    override var extraArguments: [String] { super.extraArguments + ["-FlowPlayerEngine", "universal"] }
}

/// Presses the remote the way someone browsing does, for the app to log which frames came late (`FrameLog`). It checks nothing and
/// asks the app nothing on the way, since each question holds up its main thread, so it only runs when it is asked for:
/// MARQUEE_TIMING=1 in the test runner's environment, on a real Apple TV with a copy of the app of its own.
final class TVRemoteTimingUITests: XCTestCase {
    private struct LeftTheApp: Error {}

    func testBrowsing() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["MARQUEE_TIMING"] == "1", "Timing runs are asked for with MARQUEE_TIMING=1")
        let app = XCUIApplication(), remote = XCUIRemote.shared
        app.launchArguments = ["-FlowTestServer", "YES", "-FlowNoRotation", "YES", "-FlowFrameLog", "YES", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
            + (environment["MARQUEE_ARGUMENTS"]?.split(separator: " ").map(String.init) ?? [])
        app.launch()
        // Closed however the walk ends, so nothing is left running on the owner's television.
        defer { app.terminate() }
        Thread.sleep(forTimeInterval: 8)
        /// Only while the app is in front: once Back has left it, every press after that is on the owner's own Home Screen, where
        /// Select opens whatever is there.
        func press(_ button: XCUIRemote.Button, _ times: Int) throws {
            for _ in 0..<times {
                guard app.state == .runningForeground else { throw LeftTheApp() }
                remote.press(button)
                Thread.sleep(forTimeInterval: 0.15)
            }
            Thread.sleep(forTimeInterval: 0.8)
        }
        // MARQUEE_WALK=short goes straight to Explore and opens three titles, for finding a cause; the numbers come from the whole walk.
        let short = environment["MARQUEE_WALK"] == "short"
        if environment["MARQUEE_WALK"] == "deep" {
            // A long way down Explore, along a row now and then, as when looking for something to watch.
            try press(.up, 2); try press(.right, 1)
            Thread.sleep(forTimeInterval: 2)
            for _ in 0..<5 {
                // Held, the way a list is hurried through: focus then moves many times a second.
                for button in [XCUIRemote.Button.down, .down, .up] {
                    guard app.state == .runningForeground else { throw LeftTheApp() }
                    remote.press(button, forDuration: 2.5)
                    Thread.sleep(forTimeInterval: 0.6)
                }
                try press(.right, 2)
            }
            Thread.sleep(forTimeInterval: 6)
            return
        }
        // Home's rows, along one of them, and back to the top.
        if short {
            try press(.up, 2)
        } else {
            try press(.down, 6); try press(.right, 8); try press(.left, 8); try press(.down, 6); try press(.right, 8); try press(.up, 14)
        }
        // Explore is the next tab.
        try press(.right, 1)
        Thread.sleep(forTimeInterval: 2)
        if !short {
            try press(.down, 7); try press(.right, 5); try press(.down, 7); try press(.left, 5); try press(.up, 16)
        }
        try press(.down, 5)
        // Five titles' pages, down and up again, and Back.
        for _ in 0..<(short ? 3 : 5) {
            try press(.select, 1)
            Thread.sleep(forTimeInterval: 2.5)
            try press(.down, 5); try press(.right, 3); try press(.up, 5)
            // Off the tab bar, should Up have reached it: Back on the bar leaves the app.
            try press(.down, 1)
            try press(.menu, 1)
            Thread.sleep(forTimeInterval: 1)
            try press(.right, 1)
        }
        // The log is written every five seconds.
        Thread.sleep(forTimeInterval: 7)
    }
}
