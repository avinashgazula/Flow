import XCTest
@testable import FlowKit

final class FolderShelfTests: XCTestCase {
    private func provider(_ id: Int, _ name: String, logo: String? = "/logo.jpg") -> WatchProvider {
        WatchProvider(providerId: id, providerName: name, logoPath: logo, displayPriority: id)
    }

    func testResolveKeepsFeaturedOrderWithRegionLogosAndDropsMissingServices() {
        let available = [provider(15, "Hulu", logo: "/hulu.jpg"), provider(8, "Netflix", logo: "/nf.jpg"), provider(2, "Apple TV")]
        let services = StreamingServices.resolve(available: available)
        XCTAssertEqual(services.map(\.name), ["Netflix", "Hulu"])
        XCTAssertEqual(services.map(\.logoPath), ["/nf.jpg", "/hulu.jpg"])
    }

    func testResolveFollowsAnAliasAndKeepsTheFriendlyName() {
        let services = StreamingServices.resolve(available: [provider(119, "Amazon Prime Video")])
        XCTAssertEqual(services, [StreamingService(id: 119, name: "Prime Video", logoPath: "/logo.jpg")])
    }

    func testResolveFallsBackToNamesWhenTheRegionListIsEmpty() {
        let services = StreamingServices.resolve(available: [])
        XCTAssertEqual(services.count, 8)
        XCTAssertTrue(services.allSatisfy { $0.logoPath == nil })
        XCTAssertEqual(services.first?.id, 8)
    }

    func testQueriesTargetTheProviderAndGenre() {
        let query = StreamingService(id: 337, name: "Disney+").query(region: "GB", type: .show)
        XCTAssertEqual(query.watchProviders, [337])
        XCTAssertEqual(query.watchRegion, "GB")
        XCTAssertEqual(query.type, .show)
        XCTAssertEqual(GenreTile.featured[0].query.genres, [28])
        XCTAssertEqual(GenreTile.featured[0].query.type, .movie)
    }

    func testFolderShelvesAreBuiltInAndOnByDefault() {
        XCTAssertEqual(BuiltInShelf.streamingServices.title, "Streaming Services")
        XCTAssertEqual(BuiltInShelf.genres.title, "Genres")
        XCTAssertTrue(BuiltInShelf.genres.isFolder)
        XCTAssertFalse(BuiltInShelf.popularMovies.isFolder)
        let last = ShelfConfig.defaults.suffix(2)
        XCTAssertEqual(last.map(\.source), [.builtIn(.streamingServices), .builtIn(.genres)])
        XCTAssertTrue(last.allSatisfy(\.enabled))
    }

    func testAServiceAndAGenreAskTMDBForTheirOwnTitles() async throws {
        let transport = MockTransport()
        transport.routes = ["/discover/movie": (200, #"{"page":1,"total_pages":1,"total_results":0,"results":[]}"#)]
        let tmdb = TMDBClient(credential: "key", http: HTTPClient(transport: transport))
        _ = try await tmdb.discover(StreamingService(id: 8, name: "Netflix").query(region: "GB"))
        _ = try await tmdb.discover(GenreTile.featured[0].query)
        let asked = transport.requests.map { $0.url?.query ?? "" }
        XCTAssertTrue(asked[0].contains("with_watch_providers=8") && asked[0].contains("watch_region=GB"), asked[0])
        XCTAssertTrue(asked[1].contains("with_genres=28"), asked[1])
    }
}
