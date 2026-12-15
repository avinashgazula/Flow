import XCTest

/// The welcome screen and its server sign-in. Most of these run on sample data with the welcome screen shown over it
/// (`-FlowWelcome YES`), where the sample's pretend Jellyfin server answers at any address with "demo" in it: Quick Connect
/// approves itself, and the password is "demo". So they run on any Mac, key or no key.
final class OnboardingUITests: FlowUITestCase {
    /// Sample data with the welcome screen over it; with `serverOnly`, as a server with no TMDB key.
    @discardableResult
    private func launchWelcome(serverOnly: Bool = false, holdsCode: Bool = false) -> XCUIApplication {
        app = XCUIApplication()
        app.launchArguments = ["-FlowDemo", "YES", "-FlowWelcome", "YES", "-FlowKeepPlayerControls", "YES"]
            + (serverOnly ? ["-FlowDemoNoTMDB", "YES"] : []) + (holdsCode ? ["-FlowDemoHoldCode", "YES"] : []) + Self.commonArguments
        app.launch()
        XCTAssertTrue(element("welcome-connect").appears(within: patience), "the welcome screen leads with Connect to Your Server")
        return app
    }

    func testTheWelcomeScreenLeadsWithTheServerAndOffersTheOtherWaysIn() {
        launchWelcome()
        XCTAssertTrue(text("Marquee").exists, "the app's name")
        XCTAssertTrue(element("welcome-account").exists, "Log In to a Marquee Account")
        XCTAssertTrue(element("welcome-sample").exists, "Explore with Sample Data")
        XCTAssertFalse(element("onboarding-key").exists, "and no TMDB key is asked for")
        XCTAssertFalse(leadWatchlist.exists, "no Home in front of it")
    }

    func testConnectOffersTheThreeServers() {
        launchWelcome()
        element("welcome-connect").tap()
        for kind in ["jellyfin", "emby", "plex"] {
            XCTAssertTrue(element("connect-kind-\(kind)").appears(within: patience), "\(kind) is offered")
        }
    }

    func testJellyfinSignsInWithQuickConnectAndLandsOnHome() {
        launchWelcome(serverOnly: true)
        element("welcome-connect").tap()
        element("connect-kind-jellyfin").tap()
        let address = element("connect-address")
        XCTAssertTrue(address.appears(within: patience), "the address step")
        address.tap()
        address.typeText("demo:8096")
        element("connect-continue").tap()
        // The pretend server approves the code a moment after it's shown, as a phone would.
        XCTAssertTrue(waitUntil(patience) { self.element("connect-code").exists || self.leadWatchlist.exists }, "the code shows, or the approval has already landed")
        XCTAssertTrue(leadWatchlist.appears(within: patience), "approval signs in and Home opens")
        XCTAssertFalse(element("welcome-connect").exists, "the welcome screen is gone")
    }

    func testAWrongPasswordSaysSo() {
        // The code is never approved here, which on a busy Mac could happen before the password was chosen.
        launchWelcome(holdsCode: true)
        element("welcome-connect").tap()
        element("connect-kind-jellyfin").tap()
        let address = element("connect-address")
        XCTAssertTrue(address.appears(within: patience))
        address.tap()
        address.typeText("demo")
        element("connect-continue").tap()
        let usePassword = element("connect-use-password")
        XCTAssertTrue(usePassword.appears(within: patience), "the Quick Connect code offers a password instead")
        usePassword.tap()
        let username = element("connect-username")
        XCTAssertTrue(username.appears(within: patience), "the username and password step")
        username.tap()
        username.typeText("sam")
        let password = element("connect-password")
        password.tap()
        password.typeText("wrong")
        element("connect-sign-in").tap()
        XCTAssertTrue(text(startingWith: "That username or password didn't work").appears(within: patience), "a wrong password is said plainly")
    }

    func testAnAddressWithNothingThereSaysSo() {
        launchWelcome()
        element("welcome-connect").tap()
        element("connect-kind-emby").tap()
        let address = element("connect-address")
        XCTAssertTrue(address.appears(within: patience))
        address.tap()
        address.typeText("nothing-here.invalid")
        element("connect-continue").tap()
        XCTAssertTrue(text(startingWith: "Couldn't reach nothing-here.invalid").appears(within: patience), "an address that doesn't answer says so, and what to check")
    }

    func testSampleDataLeavesTheWelcomeScreen() {
        launchWelcome()
        element("welcome-sample").tap()
        waitForHome()
    }

    /// A real first run: no sample data and no network. Only a build with no TMDB key baked in shows it (CI has none).
    func testAFreshLaunchShowsTheWelcomeScreen() throws {
        launchFresh()
        guard element("welcome-connect").appears(within: patience) else {
            throw XCTSkip("This build has a TMDB key baked in (Config/Secrets.xcconfig), which skips the welcome screen.")
        }
        XCTAssertTrue(element("welcome-sample").exists)
    }
}

/// Sample data as a server with no TMDB key (`-FlowDemoNoTMDB YES`): Home fills from the server, a title page from the
/// server's own details, Play finds the server's copy, and Explore says calmly what a key would add.
final class NoTMDBUITests: FlowUITestCase {
    override func setUp() {
        super.setUp()
        launchDemo(extra: ["-FlowDemoNoTMDB", "YES"])
    }

    func testHomeFillsFromTheServerAndATitlePlays() {
        // Stranger Things is Next Up only on the server: the sample's own library has no history of it.
        XCTAssertTrue(element("continue-66732").appears(within: patience), "Up Next has the server's Next Up")
        XCTAssertFalse(anyElement(startingWith: "Trending").exists, "no TMDB rows")
        // Search looks through the server; its Dune: Part Two opens a page built from the server's own details.
        openTab("Search")
        let field = element("search-field")
        XCTAssertTrue(field.appears(within: patience), "Search has its field")
        field.tap()
        field.typeText("Part Two")
        let result = button(startingWith: "Dune: Part Two")
        XCTAssertTrue(result.appears(within: patience), "the server finds Dune: Part Two")
        result.tap()
        let resume = titlePageResume
        XCTAssertTrue(resume.appears(within: patience), "its page, from the server's details, offers Resume")
        // The cast comes with the server's full details, a moment after the page and its Resume button.
        XCTAssertTrue(anyElement(startingWith: "Cast").appears(within: patience), "with the server's cast")
        tapTitleResume()
        XCTAssertTrue(btn("Search Again").appears(within: patience), "the source list opens")
        let source = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "source-demo.jellyfin#")).firstMatch
        XCTAssertTrue(source.appears(within: patience), "the server's own copy is listed")
        source.tap()
        waitForPlayback()
        XCTAssertTrue(scrubber.exists || button(startingWith: "Resume from").exists, "and it plays")
    }

    func testExploreSaysWhatAKeyAdds() {
        openTab("Explore")
        XCTAssertTrue(element("needs-tmdb").appears(within: patience), "Explore shows a calm note, not an error")
        XCTAssertTrue(text(startingWith: "Trending titles and discovery").exists || anyElement(startingWith: "Explore Needs TMDB").exists)
        XCTAssertFalse(text("Couldn't Load").exists)
    }
}
