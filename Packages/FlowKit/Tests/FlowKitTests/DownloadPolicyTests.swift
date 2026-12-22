import XCTest
@testable import FlowKit

final class DownloadPolicyTests: XCTestCase {
    func testAnExpiredLinkIsReplacedOnce() {
        for status in [401, 403, 404, 410] {
            XCTAssertEqual(DownloadPolicy.afterStatus(status, attempt: 0, refreshed: false), .freshLink)
            guard case .stop = DownloadPolicy.afterStatus(status, attempt: 0, refreshed: true) else { return XCTFail("\(status) asked forever") }
        }
    }

    func testABusyServerIsAskedAgainMoreAndMoreSlowlyThenLeft() {
        let waits = (0..<4).map { DownloadPolicy.afterStatus(503, attempt: $0, refreshed: false) }
        XCTAssertEqual(waits, [.tryAgain(after: 5), .tryAgain(after: 20), .tryAgain(after: 45), .tryAgain(after: 80)])
        guard case .stop = DownloadPolicy.afterStatus(503, attempt: 4, refreshed: false) else { return XCTFail("never stops") }
        guard case .stop(let message) = DownloadPolicy.afterStatus(418, attempt: 0, refreshed: false) else { return XCTFail("a refusal isn't retried") }
        XCTAssertTrue(message.contains("418"))
    }

    func testADroppedConnectionCarriesOnButAFullDiskDoesNot() {
        XCTAssertEqual(DownloadPolicy.afterError(URLError(.networkConnectionLost), attempt: 0), .tryAgain(after: 5))
        XCTAssertEqual(DownloadPolicy.afterError(CocoaError(.fileReadUnknown), attempt: 1), .tryAgain(after: 20))
        for code in [URLError.Code.cannotWriteToFile, .unsupportedURL, .serverCertificateUntrusted] {
            guard case .stop = DownloadPolicy.afterError(URLError(code), attempt: 0) else { return XCTFail("\(code)") }
        }
        guard case .stop = DownloadPolicy.afterError(URLError(.timedOut), attempt: 4) else { return XCTFail("never stops") }
    }

    func testOnlyWhatTheSystemDroppedIsStartedAgain() {
        XCTAssertEqual(DownloadPolicy.orphans(underWay: ["a", "b", "c"], running: ["b"]), ["a", "c"])
    }

    func testAShortExpiredVideoIsNotTheFilm() {
        XCTAssertTrue(DownloadPolicy.isSlate(bytes: 900_000, expected: 4_000_000_000, finalURL: nil))
        XCTAssertFalse(DownloadPolicy.isSlate(bytes: 3_999_000_000, expected: 4_000_000_000, finalURL: nil))
    }
}
