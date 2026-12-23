import XCTest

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

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
        let animations = ProcessInfo.processInfo.environment["MARQUEE_UI_ANIMATIONS"] == "1"
        app.launchArguments = ["-FlowDemo", "YES", "-FlowNoRotation", "YES", "-FlowUITest", animations ? "NO" : "YES",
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
    // MARK: Home

    /// The Apple TV tab bar takes focus when the app opens (the page's default focus does not outrank it), so these
    /// tests start with one Down, which has to land on Resume.
    private func enterHome() {
        assertOneFocus("on arrival at Home")
        if focusIsOnTheTabBar { press(.down, "Down from the Home tab") }
        XCTAssertTrue(waitUntil(20) { self.element("home-lead-primary").hasFocus }, "Down from the tab bar reaches Resume, focus is on \(describeFocus())")
    }

    func testSiriRemoteOperatesNativePlaybackAndReturnsToHome() {
        enterHome()
        let home = element("home-lead-primary")
        let resuming = home.label.hasPrefix("Resume")
        remote.press(.select)
        if !resuming {
            expectExists(element("source-demo#0"), "Play opens the source picker")
            for _ in 0..<8 where !hasFocusWithin("source-demo#0") { press(.down, "Down toward the sample stream") }
            XCTAssertTrue(hasFocusWithin("source-demo#0"), "The Siri Remote reaches the sample stream")
            remote.press(.select)
        }
        XCTAssertTrue(waitUntil(15) { !self.element("source-demo#0").exists && !self.element("resume-loading").exists && !home.hasFocus },
                      "The player takes over from Home")
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        XCTAssertFalse(home.hasFocus || focusIsOnTheTabBar, "The player keeps focus away from Home")

        checkNativePlayerExtras()

        for _ in 0..<3 {
            remote.press(.menu)
            if waitUntil(5, { home.hasFocus || self.focusIsOnTheTabBar }) { break }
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
        // Sources are named by provider and resolution ("AIOStreams · 1080p"), with the release's details beneath. The
        // provider is part of the match: Home stays in the tree behind the player, and its Continue Watching card also
        // ends in "· 1080p".
        #if APP_STORE
        let alternateSourceLabel = "Living Room Server · 1080p"
        #else
        let alternateSourceLabel = "AIOStreams · 1080p"
        #endif
        let menuRow = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", alternateSourceLabel)).firstMatch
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

        // The bar's Subtitles menu ticks the subtitle that is showing. AVKit's own button ticked Off over it.
        focusTopBarItem(1)
        remote.press(.select)
        let none = app.cells.matching(NSPredicate(format: "label ENDSWITH 'Off'")).firstMatch
        expectExists(none, "Subtitles opens its list", timeout: 10)
        expectExists(playerItem("Search Subtitles"), "Search belongs to the subtitle menu", timeout: 5)
        // Choosing one closes the list; opening it again shows that one ticked.
        let choice = app.cells.matching(NSPredicate(format: "label CONTAINS 'English'")).firstMatch
        expectExists(choice, "The stream's own subtitles are in the list", timeout: 5)
        let chosenCaption = choice.label.replacingOccurrences(of: "selected, ", with: "")
        // AVKit puts the list and its controls away after eight seconds without a press, which a busy runner can take between two.
        // Down then belongs to the bare picture and opens Marquee's panel, so either is put right and the list opened again.
        let onChoice = focusedElements.matching(NSPredicate(format: "label CONTAINS 'English'")).firstMatch
        let limit = Date().addingTimeInterval(90)
        while !onChoice.exists, Date() < limit {
            if panel.exists {
                remote.press(.menu)
                _ = waitUntil(5) { !panel.exists }
            } else if !none.exists {
                focusTopBarItem(1)
                remote.press(.select)
                _ = waitUntil(5) { none.exists }
            } else {
                remote.press(.down)
            }
        }
        XCTAssertTrue(onChoice.exists, "Down reaches the stream's subtitle, focus is on \(describeFocus())")
        remote.press(.select)
        XCTAssertTrue(waitUntil(5) { !none.exists }, "Choosing a subtitle closes the list")
        focusTopBarItem(1)
        remote.press(.select)
        expectExists(none, "Subtitles opens its list again", timeout: 10)
        // The system speaks a row's tick as part of its label: "selected, English".
        let ticked = app.cells.matching(NSPredicate(format: "label BEGINSWITH 'selected, '")).firstMatch
        XCTAssertTrue(ticked.appears(within: 5), "The list ticks a row")
        XCTAssertEqual(ticked.label, "selected, \(chosenCaption)", "The list ticks the subtitle that is on")
        remote.press(.menu)
        XCTAssertTrue(waitUntil(5) { !none.exists }, "Menu closes the subtitle list")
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
            expectExists(element("source-demo#0"), "Play opens the source picker")
            for _ in 0..<8 where !hasFocusWithin("source-demo#0") { press(.down, "Down toward the sample stream") }
            XCTAssertTrue(hasFocusWithin("source-demo#0"), "The Siri Remote reaches the sample stream")
            remote.press(.select)
        }
        XCTAssertTrue(waitUntil(15) { !self.element("source-demo#0").exists && !self.element("resume-loading").exists && !home.hasFocus },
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
        resumeDuneAndComeBack()
    }

    /// An Apple TV that is slow to bring Home back still returns the remote to the card, not to the big picture's Resume.
    func testBackFromAFilmReturnsToItsCardWhenHomeIsSlowToComeBack() {
        app.terminate()
        app.launchArguments += ["-FlowSlowClose", "YES"]
        app.launch()
        enterHome()
        resumeDuneAndComeBack(patience: 15)
    }

    private func resumeDuneAndComeBack(patience: TimeInterval = 5) {
        // Dune is in progress in the sample data, in the row under the lead.
        let card = element("continue-693134")
        let onACard = NSPredicate(format: "identifier BEGINSWITH 'continue-' AND hasFocus == true")
        var presses = 0
        while app.descendants(matching: .any).matching(onACard).count == 0 && presses < 8 {
            press(.down, "Down toward Continue Watching")
            presses += 1
        }
        presses = 0
        while !hasFocusWithin("continue-693134") && presses < 6 {
            press(card.frame.midX > focusedElements.firstMatch.frame.midX ? .right : .left, "along Continue Watching toward Dune")
            presses += 1
        }
        XCTAssertTrue(hasFocusWithin("continue-693134"), "The remote reaches Dune in Continue Watching, focus is on \(describeFocus())")

        remote.press(.select)
        // A slow machine can take so long over one look that the loading screen and the first bar have both come and gone. Home
        // having lost the remote says the player took over, and the checks below that it stayed.
        XCTAssertTrue(waitUntil(30) {
            self.element("player-loading").exists || self.playerItem("Sources").exists || self.playerItem("Subtitles").exists
                || !(self.hasFocusWithin("continue-693134") || self.element("home-lead-primary").hasFocus || self.focusIsOnTheTabBar)
        }, "One Select starts playback, focus is on \(describeFocus())")
        XCTAssertFalse(element("resume-screen").exists)
        let asked = btn("Start from the Beginning")
        let sourceList = element("source-demo#0")
        RunLoop.current.run(until: Date().addingTimeInterval(4))
        XCTAssertFalse(sourceList.exists, "Resume never shows the source list")
        XCTAssertFalse(asked.exists, "The player doesn't ask again where to start")
        XCTAssertFalse(element("home-lead-primary").hasFocus || focusIsOnTheTabBar, "The player is on screen, focus is on \(describeFocus())")

        // Each Back closes one thing: the bar, Skip Intro, and the bar again when a slow stream stalls and brings it up.
        for _ in 0..<6 {
            remote.press(.menu)
            if waitUntil(patience, { self.hasFocusWithin("continue-693134") || self.element("home-lead-primary").hasFocus || self.focusIsOnTheTabBar }) { break }
        }
        XCTAssertTrue(waitUntil(patience) { self.hasFocusWithin("continue-693134") }, "Back from the film returns to the card it was chosen from, focus is on \(describeFocus())")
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
        let source = element("source-demo#0")
        expectExists(source, "Resume opens the source picker")
        XCTAssertTrue(waitUntil(15) { self.hasFocusWithin("source-demo#0") },
                      "Initial focus in SourcePicker lands on first source, focus is on \(describeFocus())")
        press(.up, "Up from first source reaches filter chips")
        let filterLabels = ["All", "Cached", "4K", "1080p", "720p", "SD", "Dolby Vision", "Under 5 GB", "AIOStreams"]
        XCTAssertTrue(filterLabels.contains { btn($0).hasFocus },
                      "Up reaches SourcePicker filter chips, focus is on \(describeFocus())")
        let allChip = btn("All")
        for _ in 0..<8 where !allChip.hasFocus { press(.left, "Left along filter chips to All") }
        XCTAssertTrue(allChip.hasFocus, "Left reaches All filter chip, focus is on \(describeFocus())")
        press(.right, "Right to quick filter chip")
        remote.press(.select)
        press(.left, "Left back to All filter chip")
        remote.press(.select)
        for _ in 0..<4 where !hasFocusWithin("source-demo#0") { press(.down, "Down back to first source row") }
        XCTAssertTrue(hasFocusWithin("source-demo#0"), "Down returns cleanly to source rows")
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
        XCTAssertTrue(waitUntil(15) { self.hasFocusWithin("source-demo#0") }, "The source picker opens on the first source, focus is on \(describeFocus())")
        remote.press(.select)
        XCTAssertTrue(waitUntil(15) { !self.element("source-demo#0").exists && !play.hasFocus }, "The player takes over from the page")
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
        app.open(try XCTUnwrap(URL(string: "flow://title/tv/1396")))
        // The page opens on the season being watched, so the episode is whichever one the remote comes to.
        let episodes = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'episode-'"))
        expectExists(episodes.firstMatch, "The show's page lists its episodes")
        let reached = episodes.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        for _ in 0..<8 where !reached.exists { press(.down, "Down toward the episodes") }
        XCTAssertTrue(reached.exists, "The remote reaches an episode, focus is on \(describeFocus())")
        let episode = reached.identifier
        remote.press(.select)
        XCTAssertTrue(waitUntil(15) { self.hasFocusWithin("source-demo#0") }, "The source picker opens on the first source, focus is on \(describeFocus())")
        remote.press(.select)
        XCTAssertTrue(waitUntil(15) { !self.element("source-demo#0").exists && !self.hasFocusWithin(episode) }, "The player takes over from the page")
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
}

/// Explore and Library: a page opened from each, and Menu back.
final class TVBrowseFocusUITests: TVFocusUITestCase {
    func testExploreTakesFocusAndOpensATitle() {
        openTab("Explore", page: btn("Filters"))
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

    func testTheRemoteReachesTheLastSportsResult() {
        let upcoming = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Upcoming")).firstMatch
        let sports = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Sports")).firstMatch
        openTab("Library", page: upcoming)
        for _ in 0..<4 where !upcoming.hasFocus && !sports.hasFocus { press(.down, "Down to the Library's pages") }
        if !sports.hasFocus { press(.right, "Right to Sports") }
        XCTAssertTrue(sports.hasFocus, "The remote reaches Sports, focus is on \(describeFocus())")
        remote.press(.select)
        XCTAssertTrue(btn("Teams").appears(within: 30), "Select on Sports opens its page")
        waitForFocusToSettle()
        // Results can't be watched, but a page on Apple TV scrolls only as far as focus can go.
        let last = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Eastvale Athletic vs Harbour City")).firstMatch
        for _ in 0..<16 where !(last.exists && last.hasFocus) { press(.down, "Down the games") }
        XCTAssertTrue(last.hasFocus, "The remote reaches the last result, focus is on \(describeFocus())")
        remote.press(.select)
        waitForFocusToSettle()
        XCTAssertTrue(last.hasFocus, "Select on a finished game stays where it is")
    }
}

/// Live TV, Search and Settings.
final class TVOtherTabsFocusUITests: TVFocusUITestCase {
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
/// sign-in's first page takes focus too. Shown over sample data (`-FlowWelcome YES`), as a server with no TMDB key.
final class TVWelcomeFocusUITests: TVFocusUITestCase {
    override var extraArguments: [String] { ["-FlowWelcome", "YES", "-FlowDemoNoTMDB", "YES"] }
    override var startsOnHome: Bool { false }

    /// The other ways in sit beside Connect on a wide screen and under it on a narrow one.
    private func moveToOtherWaysIn() -> Bool {
        let reached = { self.hasFocusWithin("welcome-account") || self.hasFocusWithin("welcome-sample") }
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

    func testSampleDataWithoutAKeyReachesHomeWithFocus() {
        expectExists(element("welcome-sample"), "the welcome screen offers the sample data")
        XCTAssertTrue(waitUntil(20) { self.element("welcome-connect").hasFocus }, "focus starts on Connect")
        XCTAssertTrue(moveToOtherWaysIn() && waitUntil(5, { self.hasFocusWithin("welcome-account") }), "the account row is next, but focus is on \(describeFocus())")
        remote.press(.down)
        XCTAssertTrue(waitUntil(10) { self.hasFocusWithin("welcome-sample") }, "then the sample data, but focus is on \(describeFocus())")
        remote.press(.select)
        let lead = element("home-lead-primary")
        expectExists(lead, "Home opens with the server's newest title as its lead")
        XCTAssertTrue(waitUntil(20) { lead.hasFocus || self.focusIsOnTheTabBar }, "focus lands on Home or its tab")
        assertOneFocus("Home without a TMDB key")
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
    override var extraArguments: [String] { ["-FlowDemoChannelCount", "200"] }

    func testNextAtBottomContinuesAtTopOfNewPage() {
        openTab("Live TV", page: btn("Guide"))
        checkBottomPager()
    }

    func testListContinuesAtTopOfNewPage() {
        openChannelList()
        checkBottomPager()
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
        XCTAssertTrue(focusedElements.firstMatch.label.contains("Station 49"), "Focus on \(describeFocus())")
    }

    func testNextKeepsFocusAndMovesThroughTheGuide() {
        openTab("Live TV", page: btn("Guide"))
        let next = btn("Next")
        XCTAssertTrue(next.appears(within: patience))
        for _ in 0..<4 where !next.hasFocus { press(.down, "Down toward Next") }
        XCTAssertTrue(next.hasFocus, "The pager is reachable from the filters, focus on \(describeFocus())")
        for label in ["49–96 of 200", "97–144 of 200", "145–192 of 200"] {
            remote.press(.select)
            XCTAssertTrue(app.staticTexts[label].firstMatch.appears(within: 10), "Expected \(label)")
            XCTAssertTrue(waitUntil(5) { next.hasFocus }, "Next keeps focus after turning, focus on \(describeFocus())")
        }
        press(.down, "Into the grid")
        for _ in 0..<13 { remote.press(.down) }
        assertOneFocus("past the first viewport")
        let focused = focusedElements.firstMatch.label
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssertTrue((157...160).contains { focused.contains("Station \($0),") },
                      "A programme beyond the first twelve rows takes focus, got \(focused)")
    }
}

/// The end of a film, reached through the screenshot tour's own steps: no need to sit through one.
final class TVEndOfFilmUITests: TVFocusUITestCase {
    override var startsOnHome: Bool { false }

    func testDownReachesDoneFromAnySuggestion() {
        app.terminate()
        app.launchArguments += ["-FlowTour", "YES"]
        app.launchEnvironment["FLOW_TOUR_ONLY"] = "player-mkv,player-suggestions"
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
