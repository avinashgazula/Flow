import XCTest

/// The welcome screen and its server sign-in, from a first run with nothing set up. The sign-ins are to Jellyfin's public demo
/// server, whose account is "demo" with no password: a code is approved there by the test, as a phone that is signed in would.
final class OnboardingUITests: FlowUITestCase {
    private static let server = "https://demo.jellyfin.org/stable"

    private func launchWelcome() {
        launchFresh()
        XCTAssertTrue(element("welcome-connect").appears(within: patience), "the welcome screen leads with Connect to Your Server")
    }

    /// To the page with the code.
    private func connectToJellyfin() {
        launchWelcome()
        element("welcome-connect").tap()
        element("connect-kind-jellyfin").tap()
        let address = element("connect-address")
        XCTAssertTrue(address.appears(within: patience), "the address step")
        address.tap()
        address.typeText(Self.server)
        element("connect-continue").tap()
        XCTAssertTrue(element("connect-code").appears(within: patience), "the code shows")
    }

    /// Approves `code` from another device signed in to the same account.
    private func approve(_ code: String) async throws {
        func send(_ path: String, _ body: [String: String]? = nil, token: String? = nil) async throws -> Data {
            var request = URLRequest(url: try XCTUnwrap(URL(string: Self.server + path)))
            request.httpMethod = "POST"
            request.setValue("MediaBrowser Client=\"Marquee Tests\", Device=\"Test Runner\", DeviceId=\"marquee-test-runner\", Version=\"1.0\""
                             + (token.map { ", Token=\"\($0)\"" } ?? ""), forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if let body { request.httpBody = try JSONEncoder().encode(body) }
            let (data, response) = try await URLSession.shared.data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200, "the demo server answers \(path)")
            return data
        }
        struct SignedIn: Decodable { var AccessToken: String }
        let session = try JSONDecoder().decode(SignedIn.self, from: try await send("/Users/AuthenticateByName", ["Username": "demo", "Pw": ""]))
        _ = try await send("/QuickConnect/Authorize?code=\(code)", token: session.AccessToken)
    }

    func testTheWelcomeScreenLeadsWithTheServerAndOffersTheOtherWaysIn() {
        launchWelcome()
        XCTAssertTrue(text("Marquee").exists, "the app's name")
        XCTAssertTrue(element("welcome-account").exists, "Log In to a Marquee Account")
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
        connectToJellyfin()
        // Spoken a digit at a time, so only the digits count.
        let code = element("connect-code").label.filter(\.isNumber)
        XCTAssertEqual(code.count, 6, "a code of six digits, got \(element("connect-code").label)")
        // Waited for here, not with an async test: XCTest starts those off the main thread, where the app can't be launched.
        let approved = expectation(description: "the other device approves the code")
        Task {
            do { try await approve(code) } catch { XCTFail("approving the code: \(error.localizedDescription)") }
            approved.fulfill()
        }
        wait(for: [approved], timeout: patience)
        XCTAssertTrue(leadWatchlist.appears(within: patience), "approval signs in and Home opens")
        XCTAssertFalse(element("welcome-connect").exists, "the welcome screen is gone")
    }

    func testAWrongPasswordSaysSo() {
        connectToJellyfin()
        let usePassword = element("connect-use-password")
        XCTAssertTrue(usePassword.appears(within: patience), "the Quick Connect code offers a password instead")
        usePassword.tap()
        let username = element("connect-username")
        XCTAssertTrue(username.appears(within: patience), "the username and password step")
        username.tap()
        username.typeText("nobody-by-this-name")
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

}

/// A server and no TMDB key: Home fills from the server, a title page from the server's own details, Play finds the server's
/// copy, and Explore says calmly what a key would add.
final class NoTMDBUITests: FlowUITestCase {
    override func setUp() {
        super.setUp()
        launchSignedIn()
    }

    func testHomeFillsFromTheServerAndATitlePlays() {
        XCTAssertTrue(element("continue-\(Self.film)").appears(within: patience), "Up Next has the film that was stopped partway")
        XCTAssertFalse(anyElement(startingWith: "Trending").exists, "no TMDB rows")
        // Search looks through the server, and what it finds opens a page built from the server's own details.
        openTab("Search")
        let field = element("search-field")
        XCTAssertTrue(field.appears(within: patience), "Search has its field")
        field.tap()
        field.typeText("Living Dead")
        let result = button(startingWith: Self.filmTitle)
        XCTAssertTrue(result.appears(within: patience), "the server finds \(Self.filmTitle)")
        result.tap()
        XCTAssertTrue(titlePageResume.appears(within: patience), "its page, from the server's details, offers Resume")
        // The cast comes with the server's full details, a moment after the page and its Resume button.
        XCTAssertTrue(anyElement(startingWith: "Cast").appears(within: patience), "with the server's cast")
        tapTitleResume()
        chooseFirstSource()
        waitForPlayback()
        XCTAssertTrue(scrubber.exists, "and it plays")
    }

    func testExploreSaysWhatAKeyAdds() {
        openTab("Explore")
        XCTAssertTrue(element("needs-tmdb").appears(within: patience), "Explore shows a calm note, not an error")
        XCTAssertTrue(text(startingWith: "Trending titles and discovery").exists || anyElement(startingWith: "Explore Needs TMDB").exists)
        XCTAssertFalse(text("Couldn't Load").exists)
    }
}
