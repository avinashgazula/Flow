import XCTest
@testable import FlowKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class SourceResolverTests: XCTestCase {
    private let movie = PlaybackRequest(item: MediaItem(type: .movie, ids: ExternalIDs(tmdb: 9, imdb: "tt9"), title: "Sample"))

    private func file(_ path: String, name: String = "Film.mkv", bytes: Int64 = 1000, header: String = "one") -> StreamSource {
        var traits = StreamTraits()
        traits.sizeBytes = bytes
        return StreamSource(id: "row", category: .mediaServers, providerID: "server", providerName: "Server",
                            title: "Sample", filename: name,
                            location: .url(URL(string: "https://example.org/\(path)")!, headers: ["X-User": header]), traits: traits)
    }

    private actor Provider: SourceProvider {
        nonisolated let providerID = "server", providerName = "Server"
        nonisolated let category: SourceCategory
        var calls = 0
        let files: [StreamSource]
        let failure: FlowError?

        init(_ files: [StreamSource], failure: FlowError? = nil, category: SourceCategory = .mediaServers) {
            self.files = files
            self.failure = failure
            self.category = category
        }

        func sources(for request: PlaybackRequest) async throws -> [StreamSource] {
            calls += 1
            try await Task.sleep(nanoseconds: 10_000_000)
            if let failure { throw failure }
            return files
        }
    }

    @MainActor
    func testPickerAndSwitchShareWorkAndRefreshOnlyTheChosenCut() async throws {
        let resolver = SourceResolver()
        let fresh = file("new")
        let provider = Provider([file("different", name: "Other.mkv"), file("other-cut", bytes: 999), fresh])
        let picker = resolver.updates(for: movie, providers: [provider], timeout: 1)
        let resolved = try await resolver.resolveSwitch(file("old"), for: movie, providers: [provider], timeout: 1)
        XCTAssertEqual(resolved, fresh)
        var listed = 0
        for await update in picker {
            if case .loaded(_, let files) = update { listed += files.count }
        }
        XCTAssertEqual(listed, 3)
        let again = try await resolver.resolveSwitch(fresh, for: movie, providers: [provider], timeout: 1)
        XCTAssertEqual(again, fresh)
        let calls = await provider.calls
        XCTAssertEqual(calls, 1)
    }

    /// Lists `files`, then answers every later request with `failure`.
    private actor FadingProvider: SourceProvider {
        nonisolated let providerID = "server", providerName = "Server"
        nonisolated let category = SourceCategory.mediaServers
        var calls = 0
        var files: [StreamSource]
        var failure: FlowError?

        init(_ files: [StreamSource]) { self.files = files }
        func list(_ files: [StreamSource]) { self.files = files }
        func fail(_ failure: FlowError) { self.failure = failure }

        func sources(for request: PlaybackRequest) async throws -> [StreamSource] {
            calls += 1
            if let failure { throw failure }
            return files
        }
    }

    @MainActor
    private func listed(_ files: [StreamSource]) async -> (SourceResolver, FadingProvider) {
        let resolver = SourceResolver(), provider = FadingProvider(files)
        for await _ in resolver.updates(for: movie, providers: [provider], timeout: 1) {}
        return (resolver, provider)
    }

    private func answering(_ path: String, status: Int = 206) -> StubTransport {
        StubTransport().on("GET", path, status: status, json: "ab", headers: ["Content-Range": "bytes 0-1/1000"])
    }

    @MainActor
    func testOldLinkThatStillWorksOpensWithoutAskingTheProvider() async throws {
        let link = file("link")
        let (resolver, provider) = await listed([link])
        await provider.fail(.rateLimited(retryAfter: nil))
        let resolved = try await resolver.resolveSwitch(link, for: movie, providers: [provider], timeout: 1,
                                                        transport: answering("/link"), listingLifetime: .zero)
        XCTAssertEqual(resolved, link)
        let calls = await provider.calls
        XCTAssertEqual(calls, 1, "only the listing itself")
    }

    @MainActor
    func testDeadLinkIsLookedUpAndSaysWhyWhenThatFails() async throws {
        let link = file("link"), fresh = file("fresh")
        let (resolver, provider) = await listed([link])
        let gone = answering("/link", status: 410)
        await provider.list([fresh])
        let resolved = try await resolver.resolveSwitch(link, for: movie, providers: [provider], timeout: 1, transport: gone, listingLifetime: .zero)
        XCTAssertEqual(resolved, fresh)
        await provider.fail(.unauthorized)
        do {
            _ = try await resolver.resolveSwitch(link, for: movie, providers: [provider], timeout: 1, transport: gone, listingLifetime: .zero)
            XCTFail("A dead link must not reach the player")
        } catch let failure as SourceResolutionFailure { XCTAssertEqual(failure, .credentialsRefused) }
    }

    @MainActor
    func testLinkReplacedByANewerListingMayStillBeUsed() async throws {
        let link = file("link")
        let (resolver, provider) = await listed([link])
        await provider.list([file("rotated")])
        for await _ in resolver.updates(for: movie, providers: [provider], timeout: 1) {}
        await provider.fail(.timedOut)
        let resolved = try await resolver.resolveSwitch(link, for: movie, providers: [provider], timeout: 1, transport: answering("/link"))
        XCTAssertEqual(resolved, link)
    }

    @MainActor
    func testLinkServedWholeIsKeptOnlyWhenNothingBetterTurnsUp() async throws {
        let link = file("link"), fresh = file("fresh")
        let (resolver, provider) = await listed([link])
        let whole = answering("/link", status: 200)
        await provider.list([fresh])
        let better = try await resolver.resolveSwitch(link, for: movie, providers: [provider], timeout: 1, transport: whole, listingLifetime: .zero)
        XCTAssertEqual(better, fresh)
        await provider.fail(.unauthorized)
        let kept = try await resolver.resolveSwitch(link, for: movie, providers: [provider], timeout: 1, transport: whole, listingLifetime: .zero)
        XCTAssertEqual(kept, link)
    }

    @MainActor
    func testLinkFromAnEarlierSignInIsNeverTriedAsItIs() async throws {
        let link = file("link")
        let (resolver, provider) = await listed([link])
        resolver.reset()
        await provider.fail(.unauthorized)
        let transport = answering("/link")
        do {
            _ = try await resolver.resolveSwitch(link, for: movie, providers: [provider], timeout: 1, transport: transport)
            XCTFail("The old sign-in's link must not reach the player")
        } catch let failure as SourceResolutionFailure { XCTAssertEqual(failure, .credentialsRefused) }
        XCTAssertTrue(transport.requests(path: "/link").isEmpty)
    }

    @MainActor
    func testResetCancelsOldSignInEvenWhenProviderIDIsReused() async throws {
        let resolver = SourceResolver()
        let old = file("old"), new = file("current")
        let server = Provider([old]), current = Provider([new])
        let pending = Task { try await resolver.resolveSwitch(old, for: movie, providers: [server], timeout: 1) }
        while await server.calls == 0 { await Task.yield() }
        resolver.reset()
        do {
            _ = try await pending.value
            XCTFail("An invalidated link must not reach the player")
        } catch is CancellationError {}
        let resolved = try await resolver.resolveSwitch(old, for: movie, providers: [current], timeout: 1)
        XCTAssertEqual(resolved, new)
    }

    @MainActor
    func testCancellingOneSubscriberLeavesTheOtherRunning() async throws {
        let resolver = SourceResolver()
        let source = file("current")
        let provider = Provider([source])
        let stream = resolver.updates(for: movie, providers: [provider], timeout: 1)
        let listener = Task { for await _ in stream {} }
        let second = resolver.updates(for: movie, providers: [provider], timeout: 1)
        listener.cancel()
        var listed: [StreamSource] = []
        for await update in second {
            if case .loaded(_, let files) = update { listed += files }
        }
        XCTAssertEqual(listed, [source])
        let count = await provider.calls
        XCTAssertEqual(count, 1)
    }

    @MainActor
    func testChangedHeadersAndSignInInvalidateProbe() async throws {
        let stub = StubTransport().on("GET", "/same", status: 206, json: "ab", headers: ["Content-Range": "bytes 0-1/1000"])
        let resolver = SourceResolver()
        try await resolver.check(file("same"), transport: stub)
        try await resolver.check(file("same"), transport: stub)
        try await resolver.check(file("same", header: "two"), transport: stub)
        resolver.reset()
        try await resolver.check(file("same"), transport: stub)
        XCTAssertEqual(stub.requests(path: "/same").count, 3)
    }

    func testTypedProbeFailuresAndSafeMessages() async {
        for (status, expected) in [(401, SourceResolutionFailure.credentialsRefused), (410, .expiredRedirect), (200, .unsupportedRange), (504, .timeout)] {
            let stub = StubTransport().on("GET", "/link", status: status, json: "private")
            let result = await PlayedFiles.probe(file("link"), transport: stub)
            guard case .failure(let failure) = result else { return XCTFail("Unexpected success") }
            XCTAssertEqual(failure, expected)
            XCTAssertFalse(failure.localizedDescription.contains("private"))
        }
        XCTAssertEqual(SourceResolutionFailure(FlowError.decoding("private")), .decodeFailure)
        XCTAssertEqual(SourceResolutionFailure(FlowError.notFound), .noMatches)
    }

    func testDeniedAddonIsNeverRetried() async {
        let provider = Provider([], failure: .unauthorized, category: .addons)
        var failures: [SourceResolutionFailure] = []
        for await update in SourceAggregator.stream([provider], request: movie, timeout: 1, retryEmpty: true) {
            if case .failed(_, _, let failure) = update { failures.append(failure) }
        }
        XCTAssertEqual(failures, [.credentialsRefused])
    }
}
