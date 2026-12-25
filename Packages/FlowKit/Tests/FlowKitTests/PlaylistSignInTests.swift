import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import FlowKit

/// Playlists behind a username and password: who is told them, and who isn't.
final class PlaylistSignInTests: XCTestCase {
    /// Answers the playlist and the guide, and keeps the addresses asked for.
    private final class Server: HTTPTransport, @unchecked Sendable {
        let playlist: String
        let status: Int
        private let lock = NSLock()
        private var seen: [URL] = []
        var asked: [URL] { lock.withLock { seen } }

        init(_ playlist: String, status: Int = 200) { self.playlist = playlist; self.status = status }

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let url = request.url!
            lock.withLock { seen.append(url) }
            let body = url.path.hasSuffix(".m3u") ? playlist : "<tv></tv>"
            return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }

    private let playlist = """
    #EXTM3U x-tvg-url="https://tv.example.com/guide.xml"
    #EXTINF:-1 tvg-id="a",Same Server
    https://tv.example.com/a.m3u8
    #EXTINF:-1 tvg-id="b",Another Port
    https://TV.example.com:9443/b.ts
    #EXTINF:-1 tvg-id="c",Elsewhere
    https://cdn.example.net/c.m3u8
    #EXTINF:-1 tvg-id="d",In The Clear
    http://tv.example.com/d.m3u8
    #EXTINF:-1 tvg-id="e",Its Own
    https://other:one@tv.example.com/e.m3u8
    #EXTINF:-1 group-title="VOD",Film
    https://tv.example.com/film.mkv
    """

    private func provider(_ server: Server, url: String = "https://tv.example.com/tv.m3u", user: String? = "me", password: String? = "p@ss:w/1") -> M3UProvider {
        M3UProvider(config: IPTVProviderConfig(id: "p", name: "Attic TV", kind: .m3u, url: URL(string: url)!, username: user, password: password),
                    http: HTTPClient(transport: server))
    }

    private func login(_ url: URL) -> String? { AddressSignIn(url).map { "\($0.user)|\($0.password)" } }

    func testTheSignInGoesToThePlaylistsOwnServerAndNowhereElse() async throws {
        let server = Server(playlist)
        let list = try await provider(server).playlist()
        XCTAssertEqual(server.asked.map(login), ["me|p@ss:w/1"])
        XCTAssertEqual(list.channels.map { login($0.streamURL) }, ["me|p@ss:w/1", "me|p@ss:w/1", nil, nil, "other|one"])
        XCTAssertEqual(list.vod.map { login($0.streamURL) }, ["me|p@ss:w/1"])
    }

    func testTheGuideIsAskedForWithTheSignInToo() async throws {
        let server = Server(playlist)
        _ = try await provider(server).epg(window: Date()...Date().addingTimeInterval(3600))
        XCTAssertEqual(server.asked.map(\.path), ["/tv.m3u", "/guide.xml"])
        XCTAssertEqual(server.asked.map(login), ["me|p@ss:w/1", "me|p@ss:w/1"])
    }

    func testAnOpenPlaylistIsLeftAsItWas() async throws {
        let server = Server(playlist)
        let list = try await provider(server, user: nil, password: "").playlist()
        XCTAssertEqual(server.asked.map(\.absoluteString), ["https://tv.example.com/tv.m3u"])
        XCTAssertEqual(list.channels.first?.streamURL.absoluteString, "https://tv.example.com/a.m3u8")
    }

    func testALoginInTheAddressWorksAndMovesToItsFields() async throws {
        let server = Server(playlist)
        let pasted = "https://me:p%40ss%3Aw%2F1@tv.example.com/tv.m3u"
        let list = try await provider(server, url: pasted, user: nil, password: nil).playlist()
        XCTAssertEqual(list.channels.first.flatMap { login($0.streamURL) }, "me|p@ss:w/1")

        var config = IPTVProviderConfig(name: "TV", kind: .m3u, url: URL(string: pasted)!)
        config.takeLoginFromAddress()
        XCTAssertEqual(config.url.absoluteString, "https://tv.example.com/tv.m3u")
        XCTAssertEqual([config.username, config.password], ["me", "p@ss:w/1"])
    }

    func testARefusalSaysWhatToDoAndNeverThePassword() async {
        for (user, password, expected) in [("me", "wrong1", "refused the username or password"), (nil, nil, "add them in Settings")] as [(String?, String?, String)] {
            do {
                _ = try await provider(Server("", status: 401), user: user, password: password).channels()
                XCTFail("A refused playlist has no channels")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains(expected), error.localizedDescription)
                XCTAssertFalse(error.localizedDescription.contains("wrong1"))
            }
        }
    }

    func testOnlyItsOwnServerIsAnswered() throws {
        let signIn = try XCTUnwrap(AddressSignIn(URL(string: "https://me:x@tv.example.com/tv.m3u")))
        XCTAssertEqual(signIn.address.absoluteString, "https://tv.example.com/tv.m3u")
        XCTAssertTrue(signIn.belongs(toHost: "TV.example.com", port: 443))
        XCTAssertFalse(signIn.belongs(toHost: "tv.example.com", port: 80))
        XCTAssertFalse(signIn.belongs(toHost: "cdn.example.net", port: 443))
        XCTAssertNil(AddressSignIn(URL(string: "https://tv.example.com/tv.m3u")))
    }

    #if !canImport(FoundationNetworking)
    private final class Sender: NSObject, URLAuthenticationChallengeSender {
        func use(_ credential: URLCredential, for challenge: URLAuthenticationChallenge) {}
        func continueWithoutCredential(for challenge: URLAuthenticationChallenge) {}
        func cancel(_ challenge: URLAuthenticationChallenge) {}
    }

    func testAPlayerAskingIsAnsweredOnceAndOnlyForItsOwnServer() throws {
        let signIn = try XCTUnwrap(AddressSignIn(URL(string: "https://me:p%40ss@tv.example.com/a.m3u8")))
        func answer(_ host: String, method: String = NSURLAuthenticationMethodHTTPDigest, failures: Int = 0) -> String? {
            let space = URLProtectionSpace(host: host, port: 443, protocol: "https", realm: "tv", authenticationMethod: method)
            return signIn.answer(to: URLAuthenticationChallenge(protectionSpace: space, proposedCredential: nil, previousFailureCount: failures,
                                                                failureResponse: nil, error: nil, sender: Sender()), keeping: .none)?.password
        }
        XCTAssertEqual(answer("tv.example.com"), "p@ss")
        XCTAssertEqual(answer("tv.example.com", method: NSURLAuthenticationMethodHTTPBasic), "p@ss")
        XCTAssertNil(answer("cdn.example.net"), "a piece kept elsewhere")
        XCTAssertNil(answer("tv.example.com", failures: 1), "already refused")
        XCTAssertNil(answer("tv.example.com", method: NSURLAuthenticationMethodServerTrust), "a certificate is the system's to judge")
    }
    #endif
}
