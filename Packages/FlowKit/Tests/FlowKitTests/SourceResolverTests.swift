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
