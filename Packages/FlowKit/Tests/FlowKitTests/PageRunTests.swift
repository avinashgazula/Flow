import XCTest
@testable import FlowKit

final class PageRunTests: XCTestCase {
    private struct Offline: Error {}

    private func page(_ number: Int, of total: Int) -> Page<Int> { Page(items: [number * 10, number * 10 + 1], page: number, totalPages: total) }

    func testSeveralPagesComeAsOne() async throws {
        let run = try await Page<Int>.run(from: 2, count: 3) { self.page($0, of: 9) }
        XCTAssertEqual(run.items, [20, 21, 30, 31, 40, 41])
        XCTAssertEqual(run.page, 4)
        XCTAssertTrue(run.hasMore)
    }

    func testTheLastPageEndsIt() async throws {
        let run = try await Page<Int>.run(from: 2, count: 4) { self.page($0, of: 3) }
        XCTAssertEqual(run.items, [20, 21, 30, 31])
        XCTAssertFalse(run.hasMore)
    }

    func testALaterFailureKeepsWhatCame() async throws {
        let run = try await Page<Int>.run(from: 1, count: 4) { number in
            if number == 3 { throw Offline() }
            return self.page(number, of: 9)
        }
        XCTAssertEqual(run.items, [10, 11, 20, 21])
        XCTAssertEqual(run.page, 2)
        XCTAssertTrue(run.hasMore, "the page that failed is asked for again")
    }

    func testTheFirstFailureIsAFailure() async {
        do {
            _ = try await Page<Int>.run(from: 1, count: 4) { _ in throw Offline() }
            XCTFail("nothing came, so there is nothing to show")
        } catch {}
    }
}
