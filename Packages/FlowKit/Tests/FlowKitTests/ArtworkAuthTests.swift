import XCTest
@testable import FlowKit

final class ArtworkAuthTests: XCTestCase {
    private let jellyfin = MediaServerConfig(id: "j", kind: .jellyfin, name: "Home", baseURL: URL(string: "https://media.example.com")!, accessToken: "tok-j")
    private let proxied = MediaServerConfig(id: "e", kind: .emby, name: "Den", baseURL: URL(string: "https://example.org/emby")!, accessToken: "tok-e")
    private let plex = MediaServerConfig(id: "p", kind: .plex, name: "Plex", baseURL: URL(string: "http://192.168.1.20:32400")!, accessToken: "tok-p")

    func testArtworkOnASignedInServerCarriesItsToken() {
        let servers = [jellyfin, proxied, plex]
        XCTAssertEqual(StreamAuth.artworkHeaders(for: URL(string: "https://media.example.com/Items/1/Images/Primary?tag=1")!, servers: servers), ["X-Emby-Token": "tok-j", "Authorization": "MediaBrowser Token=\"tok-j\""])
        XCTAssertEqual(StreamAuth.artworkHeaders(for: URL(string: "https://MEDIA.example.com:443/Items/1/Images/Backdrop")!, servers: servers), ["X-Emby-Token": "tok-j", "Authorization": "MediaBrowser Token=\"tok-j\""],
                       "the default port and the host's case don't make it another server")
        XCTAssertEqual(StreamAuth.artworkHeaders(for: URL(string: "https://example.org/emby/Items/2/Images/Primary")!, servers: servers), ["X-Emby-Token": "tok-e"])
        XCTAssertEqual(StreamAuth.artworkHeaders(for: URL(string: "http://192.168.1.20:32400/library/metadata/5/thumb/1")!, servers: servers), ["X-Plex-Token": "tok-p"])
    }

    func testATokenNeverGoesAnywhereElse() {
        let servers = [jellyfin, proxied, plex]
        for other in ["https://image.tmdb.org/t/p/w500/a.jpg", "http://media.example.com/Items/1/Images/Primary", "https://media.example.com:8920/Items/1",
                      "https://example.org/embyx/Items/2", "https://example.org/Items/2", "https://evil.media.example.com/Items/1",
                      "http://192.168.1.20:8096/Items/1"] {
            XCTAssertEqual(StreamAuth.artworkHeaders(for: URL(string: other)!, servers: servers), [:], other)
        }
        var off = jellyfin
        off.enabled = false
        XCTAssertEqual(StreamAuth.artworkHeaders(for: URL(string: "https://media.example.com/Items/1/Images/Primary")!, servers: [off]), [:], "a server that's turned off")
        var signedOut = jellyfin
        signedOut.accessToken = nil
        XCTAssertEqual(StreamAuth.artworkHeaders(for: URL(string: "https://media.example.com/Items/1/Images/Primary")!, servers: [signedOut]), [:])
    }
}
