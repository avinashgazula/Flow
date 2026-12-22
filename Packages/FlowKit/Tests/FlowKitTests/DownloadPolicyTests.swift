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

    func testAFileIsNamedForWhatTheSourceCallsItNotForItsAddress() {
        let bare = URL(string: "https://addon.example/play/8842")!
        XCTAssertEqual(DownloadPolicy.fileExtension(url: bare, filename: "Film.2024.2160p.mkv"), "mkv")
        XCTAssertEqual(DownloadPolicy.fileExtension(url: URL(string: "https://server.example/film.MKV")!, filename: nil), "mkv")
        XCTAssertEqual(DownloadPolicy.fileExtension(url: bare, filename: "Film.2024.x265"), "mp4", "a release's codec isn't an ending")
        XCTAssertEqual(DownloadPolicy.fileExtension(url: URL(string: "https://server.example/get.php")!, filename: nil), "mp4")
    }

    func testAFinishedFileIsNamedForItsFirstBytes() {
        let matroska: [UInt8] = [0x1A, 0x45, 0xDF, 0xA3, 0, 0, 0, 0]
        let movie: [UInt8] = [0, 0, 0, 0x18] + Array("ftypisom".utf8)
        XCTAssertEqual(DownloadPolicy.fileExtension(firstBytes: matroska, named: "mp4"), "mkv")
        XCTAssertEqual(DownloadPolicy.fileExtension(firstBytes: matroska, named: "webm"), "webm")
        XCTAssertEqual(DownloadPolicy.fileExtension(firstBytes: movie, named: "mkv"), "mp4")
        XCTAssertEqual(DownloadPolicy.fileExtension(firstBytes: movie, named: "m4v"), "m4v")
        XCTAssertEqual(DownloadPolicy.fileExtension(firstBytes: [1, 2, 3], named: "avi"), "avi", "bytes that say nothing change nothing")
    }

    func testASavedFileIsOpenedForWhatItIsWhateverItIsCalled() {
        let file = URL(fileURLWithPath: "/Downloads/Film.mp4")
        XCTAssertEqual(ContainerDetector.container(firstBytes: [0x1A, 0x45, 0xDF, 0xA3], url: file, filename: "Film.mp4"), .matroska)
        XCTAssertEqual(ContainerDetector.container(firstBytes: [0, 0, 0, 0x18] + Array("ftypisom".utf8), url: URL(fileURLWithPath: "/a.mkv"), filename: nil), .native)
        XCTAssertEqual(ContainerDetector.container(firstBytes: [9, 9, 9], url: URL(fileURLWithPath: "/a.mpg"), filename: nil), .unsupported("MPEG-PS"))
        XCTAssertEqual(ContainerDetector.container(firstBytes: [], url: URL(fileURLWithPath: "/a"), filename: nil), .native)
    }

    func testAPlaylistOrAPageIsNotAFilm() {
        XCTAssertEqual(DownloadPolicy.arrival(firstBytes: Array("#EXTM3U\n#EXT-X-VERSION:3".utf8)), .playlist)
        XCTAssertEqual(DownloadPolicy.arrival(firstBytes: Array("\n <!DOCTYPE html><html>".utf8)), .page)
        XCTAssertEqual(DownloadPolicy.arrival(firstBytes: Array("{\"error\":\"expired\"}".utf8)), .page)
        XCTAssertEqual(DownloadPolicy.arrival(firstBytes: [0x1A, 0x45, 0xDF, 0xA3]), .film)
        XCTAssertEqual(DownloadPolicy.arrival(firstBytes: []), .film)
    }

    func testAFileThatWontFitSaysSoBeforeItStarts() {
        let gigabyte: Int64 = 1_073_741_824
        XCTAssertNil(DownloadPolicy.shortage(needs: 4 * gigabyte, promised: 0, free: 10 * gigabyte))
        XCTAssertNil(DownloadPolicy.shortage(needs: nil, promised: 0, free: 1))
        XCTAssertNil(DownloadPolicy.shortage(needs: 4 * gigabyte, promised: 0, free: nil))
        XCTAssertNotNil(DownloadPolicy.shortage(needs: 4 * gigabyte, promised: 7 * gigabyte, free: 10 * gigabyte), "what is on its way counts")
        XCTAssertNotNil(DownloadPolicy.shortage(needs: 10 * gigabyte, promised: 0, free: 10 * gigabyte), "never to the last byte")
    }

    func testDownloadsWaitForWiFiUntilToldOtherwise() {
        XCTAssertFalse(DownloadSettings().usesCellular)
    }
}
