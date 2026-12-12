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

    func testItIsOffUnlessAskedFor() {
        XCTAssertFalse(WriteGuard.isOn)
    }
}
