import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import FlowKit

final class WriteGuardTests: XCTestCase {
    private func refuses(_ method: String, _ path: String) -> Bool {
        var request = URLRequest(url: URL(string: "https://media.example" + path)!)
        request.httpMethod = method
        return WriteGuard.refuses(request)
    }

    func testReadingAndSigningInGoThrough() {
        XCTAssertFalse(refuses("GET", "/Users/1/Items/Resume"))
        XCTAssertFalse(refuses("PROPFIND", "/films/"))
        XCTAssertFalse(refuses("POST", "/Users/AuthenticateByName"))
        XCTAssertFalse(refuses("POST", "/emby/Items/42/PlaybackInfo"))
        XCTAssertFalse(refuses("POST", "/oauth/device/code"))
    }

    func testAnythingThatLeavesAMarkIsRefused() {
        for path in ["/Sessions/Playing", "/Sessions/Playing/Progress", "/Sessions/Playing/Stopped", "/Users/1/PlayedItems/42",
                     "/Users/1/FavoriteItems/42", "/scrobble/start", "/sync/history", "/sync/ratings", "/api/v1/request", "/oauth/revoke"] {
            XCTAssertTrue(refuses("POST", path), path)
        }
        XCTAssertTrue(refuses("DELETE", "/sync/playback/7"))
        XCTAssertTrue(refuses("PUT", "/v1/account/settings"))
        XCTAssertTrue(refuses("GET", "/:/timeline"), "Plex records progress with a read")
        XCTAssertTrue(refuses("GET", "/:/scrobble"))
    }

    /// A renewed sign-in replaces the one the person's own devices are using, and this copy never hands the new one on.
    func testASignInIsNotRenewed() {
        for path in ["/oauth/token", "/oauth2/token"] {
            var request = URLRequest(url: URL(string: "https://tracker.example" + path)!)
            request.httpMethod = "POST"
            request.httpBody = Data(#"{"grant_type":"refresh_token","refresh_token":"x"}"#.utf8)
            XCTAssertTrue(WriteGuard.refuses(request), path)
            request.httpBody = Data(#"{"grant_type":"authorization_code","code":"x"}"#.utf8)
            XCTAssertFalse(WriteGuard.refuses(request), path)
        }
    }

    func testTheTestCopyCanNeverWrite() {
        XCTAssertTrue(WriteGuard.isTestCopy("com.example.flow.performance"))
        XCTAssertFalse(WriteGuard.isTestCopy("com.example.flow"))
        XCTAssertFalse(WriteGuard.isTestCopy(nil))
    }

    /// What each service calls "watched", "how far in" and "remove from history".
    func testWatchHistoryIsNeverTouched() {
        for path in ["/Users/1/PlayedItems/42", "/UserPlayedItems/42", "/Sessions/Playing/Progress", "/sync/history", "/sync/history/remove",
                     "/sync/add-to-list", "/scrobble/start", "/scrobble/pause", "/scrobble/stop", "/sync/playback"] {
            for method in ["POST", "PUT", "DELETE", "PATCH"] { XCTAssertTrue(refuses(method, path), "\(method) \(path)") }
        }
        XCTAssertTrue(refuses("GET", "/:/progress"))
        XCTAssertTrue(refuses("GET", "/:/unscrobble"))
    }

    func testItIsOffUnlessAskedFor() {
        XCTAssertFalse(WriteGuard.isOn)
    }
}
