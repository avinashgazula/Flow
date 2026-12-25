import XCTest
@testable import FlowKit

final class ResponseCacheTests: XCTestCase {
    final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func next() -> Int { lock.withLock { value += 1; return value } }
        var count: Int { lock.withLock { value } }
    }

    func makeCache() -> ResponseCache {
        ResponseCache(store: JSONFileStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("rc-\(UUID().uuidString)")))
    }

    /// Shelves asking for the same thing at once share one fetch.
    func testConcurrentRequestsShareOneFetch() async throws {
        let cache = makeCache()
        let calls = Counter()
        let results = try await withThrowingTaskGroup(of: Int.self) { group in
            for _ in 0..<8 {
                group.addTask {
                    try await cache.cached("k", maxAge: 60) {
                        try await Task.sleep(nanoseconds: 50_000_000)
                        return calls.next()
                    }
                }
            }
            return try await group.reduce(into: [Int]()) { $0.append($1) }
        }
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(Set(results), [1])
    }

    /// An expired copy beats an error.
    func testExpiredValueReturnedWhenRefreshFails() async throws {
        let cache = makeCache()
        await cache.set("old", for: "k")
        struct Offline: Error {}
        let value = try await cache.cached("k", maxAge: 0) { () -> String in throw Offline() }
        XCTAssertEqual(value, "old")
        do {
            _ = try await cache.cached("missing", maxAge: 0) { () -> String in throw Offline() }
            XCTFail("expected the error with nothing cached")
        } catch {}
    }

    // MARK: Last time's copy first

    /// A page that would stand empty takes what was kept, and is told to ask again.
    func testSavedCopyIsAnsweredAtOnceAndSaidToBeOld() async throws {
        let cache = makeCache(), calls = Counter()
        await cache.set(0, for: "k")
        let kept = try await ResponseCache.savedFirst { try await cache.cached("k", maxAge: 0) { calls.next() } }
        XCTAssertEqual(kept.value, 0)
        XCTAssertTrue(kept.isOld)
        XCTAssertEqual(calls.count, 0, "nothing is fetched while the kept copy is shown")
        let fresh = try await cache.cached("k", maxAge: 0) { calls.next() }
        XCTAssertEqual(fresh, 1, "outside it, a copy past its age is fetched again")
    }

    func testSavedFirstFetchesWhatIsMissingAndIsNotOld() async throws {
        let cache = makeCache(), calls = Counter()
        let answer = try await ResponseCache.savedFirst { try await cache.cached("k", maxAge: 60) { calls.next() } }
        XCTAssertEqual(answer.value, 1)
        XCTAssertFalse(answer.isOld)
        let again = try await ResponseCache.savedFirst { try await cache.cached("k", maxAge: 60) { calls.next() } }
        XCTAssertEqual(again.value, 1)
        XCTAssertFalse(again.isOld, "a copy still within its age is not an old one")
    }

    func testSavedFirstLeavesOutACopyThatIsTooOld() async throws {
        let cache = makeCache(), calls = Counter()
        await cache.set(0, for: "k")
        let answer = try await ResponseCache.savedFirst(upTo: 0) { try await cache.cached("k", maxAge: 0) { calls.next() } }
        XCTAssertEqual(answer.value, 1)
        XCTAssertFalse(answer.isOld)
    }

    /// A shelf asks for several things at once, each in a task of its own: one old one among them is enough to ask again.
    func testAnOldCopyInsideATaskGroupIsNoticed() async throws {
        let cache = makeCache()
        await cache.set(1, for: "old")
        let answer = await ResponseCache.savedFirst {
            await withTaskGroup(of: Int.self) { group in
                group.addTask { (try? await cache.cached("old", maxAge: 0) { 9 }) ?? 0 }
                group.addTask { (try? await cache.cached("new", maxAge: 60) { 2 }) ?? 0 }
                return await group.reduce(0, +)
            }
        }
        XCTAssertEqual(answer.value, 3)
        XCTAssertTrue(answer.isOld)
    }
}
