import XCTest

/// Settings opens as a sheet from Home. What the Settings tests share: a launch signed in to a server and the way into the list.
class SettingsUITestCase: FlowUITestCase {
    override func setUp() {
        super.setUp()
        launchSignedIn()
    }

    func openSettings(file: StaticString = #filePath, line: UInt = #line) {
        let settings = btn("Settings")
        XCTAssertTrue(settings.appears(within: patience), "Home has a Settings button", file: file, line: line)
        settings.tap()
        XCTAssertTrue(element("settings-row-general").appears(within: patience), "the Settings list opens", file: file, line: line)
    }

    /// Opens each page from the list and comes back with its Back button. `pages` are the rows by the identifier the app
    /// gives each (`SettingsPage.rawValue`) and the title its page carries.
    func walk(_ pages: [(id: String, title: String)], file: StaticString = #filePath, line: UInt = #line) {
        openSettings(file: file, line: line)
        for page in pages {
            let row = element("settings-row-\(page.id)")
            XCTAssertTrue(reveal(row), "the \(page.title) row can be tapped", file: file, line: line)
            row.tap()
            // A page may title itself more fully than its row does ("Live TV" opens a longer name).
            let bar = app.navigationBars.matching(NSPredicate(format: "identifier CONTAINS[c] %@", page.title)).firstMatch
            XCTAssertTrue(bar.appears(within: patience), "\(page.title) opens a page whose title has that name in it", file: file, line: line)
            bar.buttons.firstMatch.tap()
            XCTAssertTrue(element("settings-row-\(page.id)").appears(within: patience), "Back returns to the list", file: file, line: line)
        }
    }
}

/// Every page in the Settings list opens and Back returns from it, in three parts of five pages. Each part is its own class
/// because parallel testing hands out whole classes: the walk was the suite's longest test, and in three it shares out.
/// Together they cover every row in the list, top to bottom.
final class SettingsFirstPagesUITests: SettingsUITestCase {
    func testGeneralToSubtitlesOpenAndBackReturns() {
        walk([("general", "General"), ("shelves", "Shelves"), ("playback", "Playback"), ("subtitles", "Subtitles")])
    }
}

final class SettingsMiddlePagesUITests: SettingsUITestCase {
    func testSourcesToMetadataOpenAndBackReturns() {
        walk([("sources", "Sources"), ("mediaServers", "Media Servers"), ("liveTV", "Live TV"), ("metadata", "Metadata")])
    }
}

final class SettingsLastPagesUITests: SettingsUITestCase {
    func testAccountToAboutOpenAndBackReturns() {
        walk([("account", "Account"), ("dataStorage", "Data & Storage"), ("about", "About")])
    }
}

/// The list as a whole: its sheet, its search, and a changed setting taking effect on the screens behind it.
final class SettingsUITests: SettingsUITestCase {
    func testSettingsOpensAsASheetAndDoneClosesIt() {
        openSettings()
        btn("Done").tap()
        XCTAssertTrue(waitUntilGone(element("settings-row-general"), timeout: 15), "Done closes the sheet")
        waitForHome()
    }

    func testSettingsSearchFindsASettingAndLandsOnItsPage() {
        openSettings()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.appears(within: patience), "Settings has a search field")
        search.tap()
        search.typeText("dolby")
        // Only the pages whose keywords mention Dolby remain.
        XCTAssertTrue(element("settings-row-playback").appears(within: patience), "Playback mentions Dolby Vision")
        XCTAssertTrue(element("settings-row-sources").exists, "so does Sources")
        XCTAssertFalse(element("settings-row-webDAV").exists, "WebDAV does not")
        XCTAssertFalse(element("settings-row-general").exists, "and neither does General")
        element("settings-row-playback").tap()
        XCTAssertTrue(app.navigationBars["Playback"].appears(within: patience), "the result opens its page")
    }

    func testSettingsSearchWithNoMatchSaysSo() {
        openSettings()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.appears(within: patience))
        search.tap()
        search.typeText("zzqqxx")
        XCTAssertTrue(text(startingWith: "No settings match").appears(within: patience), "a search that finds nothing says so")
        XCTAssertFalse(element("settings-row-general").exists)
    }

    func testAChangedSettingTakesEffectOnHome() {
        XCTAssertTrue(leadPrimary.appears(within: patience), "Home has its lead")
        XCTAssertTrue(text(startingWith: "Up Next").appears(within: patience), "and Up Next under it")
        openSettings()
        element("settings-row-general").tap()
        // The custom switch carries the toggle trait, so the system calls it a switch, not a button.
        let toggle = app.descendants(matching: .any).matching(NSPredicate(format: "label ==[c] %@", "Show Continue Watching")).firstMatch
        XCTAssertTrue(reveal(toggle), "General has Show Continue Watching")
        XCTAssertTrue(["On", "1"].contains(toggle.value as? String ?? ""), "it starts on, got \(String(describing: toggle.value))")
        toggle.tap()
        XCTAssertTrue(waitUntil(10) { ["Off", "0"].contains(toggle.value as? String ?? "") }, "a tap turns it off, and its spoken value says so")
        goBack(from: "General")
        btn("Done").tap()
        waitForHome()
        // Without Continue Watching Up Next is gone from Home, and the lead (always the top picks) is still there.
        XCTAssertTrue(waitUntilGone(text(startingWith: "Up Next"), timeout: patience), "Home no longer lists what is in progress")
        XCTAssertTrue(leadPrimary.appears(within: patience), "the lead is still there")
    }

    /// Settings sync can turn Share Diagnostics off a moment after launch. That once crashed the app at every launch, before the
    /// change was saved, so the next one began the same way.
    func testDiagnosticsTurnedOffJustAfterLaunchLeavesTheAppRunning() {
        launchSignedIn(extra: ["-FlowDiagnostics", "YES", "-FlowTestDiagnosticsOff", "YES"])
        openSettings()
        XCTAssertEqual(app.state, .runningForeground)
    }
}

/// About, in a build that believes it is an older one, so the newest release on GitHub is news to it.
final class UpdateUITests: SettingsUITestCase {
    override func setUp() {
        continueAfterFailure = false
        launchSignedIn(extra: ["-FlowInstalledBuild", "71"])
    }

    func testTheUpdateSheetStaysOpenOverSettings() {
        openSettings()
        let row = element("settings-row-about")
        XCTAssertTrue(reveal(row), "the About row can be tapped")
        row.tap()
        let news = app.buttons.matching(NSPredicate(format: "label ENDSWITH 'Is Out'")).firstMatch
        let check = btn("Check for Updates")
        XCTAssertTrue(waitUntil(patience) { news.exists || check.exists }, "About has an Updates section")
        if !news.exists { check.tap() }
        XCTAssertTrue(news.appears(within: patience), "the newer version is named")
        news.tap()
        let later = btn("Later")
        XCTAssertTrue(later.appears(within: patience), "the update opens")
        XCTAssertFalse(waitUntilGone(later, timeout: 6), "and stays open")
        later.tap()
        XCTAssertTrue(waitUntilGone(later, timeout: 15), "Later closes it")
        XCTAssertTrue(app.navigationBars["About"].exists, "with Settings still there, on the page it was opened from")
    }
}

/// Keys and passwords are dots, with an eye beside them that shows what was typed.
final class APIKeyUITests: SettingsUITestCase {
    func testASavedKeyCanBeShownAndHidden() {
        openSettings()
        let account = element("settings-row-account")
        XCTAssertTrue(reveal(account), "the Account row can be tapped")
        account.tap()
        let keys = button(startingWith: "API Keys")
        XCTAssertTrue(reveal(keys), "Account leads to the API keys")
        keys.tap()
        let field = app.secureTextFields.firstMatch
        XCTAssertTrue(field.appears(within: patience), "a key is typed unseen")
        field.tap()
        field.typeText("not-a-real-key")
        let show = btn("Show MDBList API Key")
        XCTAssertTrue(show.appears(within: 10), "a filled key offers to be shown")
        show.tap()
        let shown = app.textFields.matching(NSPredicate(format: "value == 'not-a-real-key'")).firstMatch
        XCTAssertTrue(shown.appears(within: 10), "the key can be read")
        capture("key-shown")
        btn("Hide MDBList API Key").tap()
        XCTAssertTrue(waitUntilGone(shown, timeout: 10), "and hidden again")
        capture("key-hidden")
    }

    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
