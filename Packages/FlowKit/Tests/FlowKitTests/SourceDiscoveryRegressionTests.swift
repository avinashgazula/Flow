import XCTest
@testable import FlowKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class SourceDiscoveryRegressionTests: XCTestCase {
    /// Delay by address to make the order of responses independent of task creation order.
    private actor Transport: HTTPTransport {
        let stub: StubTransport
        var delay: [String: Duration]
        private(set) var peak = 0
        private(set) var active = 0

        init(_ stub: StubTransport, delay: [String: Duration] = [:]) {
            self.stub = stub
            self.delay = delay
        }

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            active += 1
            peak = max(peak, active)
            defer { active -= 1 }
            if let host = request.url?.host, let duration = delay[host] { try await Task.sleep(for: duration) }
            return try await stub.send(request)
        }

        func respondImmediately() { delay = [:] }
    }

    private func connect(local: Duration, remote: Duration, localFails: Bool = false) async throws -> MediaServerConfig {
        let stub = StubTransport().on("GET", "/identity") { request in
            let failed = localFails && request.url?.host == "local.example"
            return (failed ? 503 : 200, Data(), [:])
        }
        let transport = Transport(stub, delay: ["local.example": local, "remote.example": remote])
        let server = PlexClient.DiscoveredServer(name: "Den", machineID: "m1", accessToken: "T", connections: [
            .init(uri: URL(string: "https://relay.example")!, local: false, relay: true),
            .init(uri: URL(string: "https://remote.example")!, local: false, relay: false),
            .init(uri: URL(string: "https://local.example")!, local: true, relay: false),
        ])
        return try await PlexClient.config(for: server, clientIdentifier: "cid", http: HTTPClient(transport: transport))
    }

    func testPlexPrefersLocalAndDirectOverFasterFallbacks() async throws {
        let nearby = try await connect(local: .milliseconds(15), remote: .milliseconds(5))
        XCTAssertEqual(nearby.baseURL.host, "local.example")
        XCTAssertFalse(nearby.isRemote)
        let away = try await connect(local: .milliseconds(5), remote: .milliseconds(15), localFails: true)
        XCTAssertEqual(away.baseURL.host, "remote.example")
        XCTAssertTrue(away.isRemote)
    }

    func testPlexDoesNotWaitForAnUnresponsiveLocalAddress() async throws {
        let result = try await connect(local: .seconds(5), remote: .milliseconds(5))
        XCTAssertEqual(result.baseURL.host, "remote.example")
    }

    private func client(_ transport: HTTPTransport) -> WebDAVClient {
        WebDAVClient(config: WebDAVConfig(name: "NAS", baseURL: URL(string: "https://nas.example/")!),
                     http: HTTPClient(transport: transport))
    }

    private func listing(_ paths: [String]) -> String {
        let rows = paths.map { "<d:response><d:href>\($0)</d:href></d:response>" }.joined()
        return "<d:multistatus xmlns:d=\"DAV:\">\(rows)</d:multistatus>"
    }

    func testWebDAVBoundsConcurrentRequestsAcrossLevelsWithoutSkippingFolder401() async throws {
        let stub = StubTransport().on("PROPFIND", "", json: listing([]))
        stub.on("PROPFIND", "/Movies", json: listing((1...401).map { "/Movies/\($0)/" }))
        stub.on("PROPFIND", "/Movies/401", json: listing(["/Movies/401/More/"]))
        stub.on("PROPFIND", "/Movies/401/More", json: listing(["/Movies/401/More/Heat.mkv"]))
        let transport = Transport(stub, delay: ["nas.example": .milliseconds(1)])
        let dav = client(transport)
        async let first = dav.videos(under: "/Movies")
        async let second = dav.videos(under: "/Movies")
        let (left, right) = try await (first, second)
        XCTAssertEqual(left.map(\.name), ["Heat.mkv"])
        XCTAssertEqual(left, right)
        XCTAssertEqual(stub.requests.count, 403, "concurrent callers should share one crawl")
        let peak = await transport.peak
        XCTAssertLessThanOrEqual(peak, 6)
    }

    func testWebDAVPartialResultsKeepKnownMatchesAndRetryOnlyMissingBranches() async throws {
        let stub = StubTransport().on("PROPFIND", "/Movies", json: listing(["/Movies/A/", "/Movies/B/"]))
        stub.on("PROPFIND", "/Movies/A", json: listing(["/Movies/A/Heat.mkv"]))
        stub.on("PROPFIND", "/Movies/B", status: 503)
        let dav = client(stub)
        let heat = PlaybackRequest(item: MediaItem(type: .movie, ids: ExternalIDs(), title: "Heat"))
        let dune = PlaybackRequest(item: MediaItem(type: .movie, ids: ExternalIDs(), title: "Dune"))
        let available = try await dav.sources(for: heat)
        XCTAssertEqual(available.map(\.filename), ["Heat.mkv"])
        do {
            _ = try await dav.sources(for: dune)
            XCTFail("an incomplete scan must not be reported as no matches")
        } catch {
            guard case FlowError.http(503, _) = error else { return XCTFail("Unexpected error: \(error)") }
        }
        stub.on("PROPFIND", "/Movies/B", json: listing(["/Movies/B/Dune.mkv"]))
        let restored = try await dav.sources(for: dune)
        XCTAssertEqual(restored.map(\.filename), ["Dune.mkv"])
        let all = try await dav.videos(under: "/Movies", depth: 2)
        XCTAssertEqual(Set(all.map(\.name)), ["Heat.mkv", "Dune.mkv"])
        XCTAssertEqual(stub.requests(path: "/Movies").count, 1)
        XCTAssertEqual(stub.requests(path: "/Movies/A").count, 1)
        XCTAssertEqual(stub.requests(path: "/Movies/B").count, 3)
    }

    func testWebDAVRejectsTruncatedListingAndDoesNotCacheIt() async throws {
        let stub = StubTransport().on("PROPFIND", "/Movies", json: String(listing(["/Movies/A.mkv"]).dropLast(16)))
        let dav = client(stub)
        do {
            _ = try await dav.videos(under: "/Movies")
            XCTFail("truncated XML must fail")
        } catch {
            guard case FlowError.decoding = error else { return XCTFail("Unexpected error: \(error)") }
        }
        stub.on("PROPFIND", "/Movies", json: listing(["/Movies/A.mkv", "/Movies/B.mkv"]))
        let videos = try await dav.videos(under: "/Movies")
        XCTAssertEqual(videos.count, 2)
    }

    func testWebDAVClearCancelsOldWorkAndStartsFresh() async throws {
        let stub = StubTransport().on("PROPFIND", "/Movies", json: listing(["/Movies/Heat.mkv"]))
        let transport = Transport(stub, delay: ["nas.example": .seconds(5)])
        let dav = client(transport)
        let old = Task { try await dav.videos(under: "/Movies") }
        try await withTimeout(2) {
            while await transport.active == 0 { try await Task.sleep(for: .milliseconds(1)) }
        }
        await dav.directoryCache.clear()
        await transport.respondImmediately()
        let fresh = try await dav.videos(under: "/Movies")
        XCTAssertEqual(fresh.map(\.name), ["Heat.mkv"])
        do {
            _ = try await old.value
            XCTFail("the old scan must be cancelled")
        } catch is CancellationError {}
        XCTAssertEqual(stub.requests.count, 1)
    }
}
