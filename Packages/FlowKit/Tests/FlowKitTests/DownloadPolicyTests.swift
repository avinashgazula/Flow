import XCTest
@testable import FlowKit

final class DownloadPolicyTests: XCTestCase {
    func testProgressWithoutALengthGoesByTheListedSizeAndNeverSaysDone() {
        XCTAssertEqual(DownloadPolicy.progress(written: 50, expected: 200, listed: 100), 0.25)
        XCTAssertEqual(DownloadPolicy.progress(written: 50, expected: -1, listed: 100), 0.5)
        XCTAssertEqual(DownloadPolicy.progress(written: 150, expected: -1, listed: 100), 0.99)
        XCTAssertNil(DownloadPolicy.progress(written: 150, expected: -1, listed: nil))
        XCTAssertEqual(DownloadPolicy.amount(progress: 0.25, written: 50, total: nil), StreamParser.formatBytes(50) + " so far")
        XCTAssertEqual(DownloadPolicy.amount(progress: 0.25, written: 50, total: 3_000_000_000), "25% of " + StreamParser.formatBytes(3_000_000_000))
        XCTAssertEqual(DownloadPolicy.amount(progress: 0, written: nil, total: nil), "0%")
    }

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
        XCTAssertEqual(DownloadPolicy.arrival(firstBytes: []), .nothing)
        for message in ["{ \"error\": \"expired\" }", "{\n  \"error\": 1}", "[\n {\"a\":1}]", "{}", "Link expired", "\u{FEFF}{ \"error\": 1 }", "Datei nicht verfügbar: ü"] {
            XCTAssertEqual(DownloadPolicy.arrival(firstBytes: Array(message.utf8)), .page, message)
        }
        XCTAssertEqual(DownloadPolicy.arrival(firstBytes: Array("Größe".utf8.prefix(3))), .page, "cut through a letter")
        XCTAssertEqual(DownloadPolicy.arrival(firstBytes: Array("\n#EXTM3U\n".utf8)), .playlist)
    }

    /// The first bytes of each container the players open, none of which may be taken for a message.
    func testEveryKindOfFilmIsAFilm() {
        let films: [String: [UInt8]] = [
            "mp4": [0, 0, 0, 0x18] + Array("ftypisom".utf8), "mov without ftyp": [0, 0, 0x10, 0] + Array("moov".utf8),
            "mkv": [0x1A, 0x45, 0xDF, 0xA3], "avi": Array("RIFF".utf8) + [0x24, 0, 0, 0] + Array("AVI LIST".utf8),
            "ts": [0x47, 0x40, 0x00, 0x10, 0x00], "m2ts": [0, 0, 0, 0, 0x47, 0x40], "mpg": [0, 0, 1, 0xBA],
            "flv": Array("FLV".utf8) + [1, 5, 0, 0, 0, 9], "wmv": [0x30, 0x26, 0xB2, 0x75, 0x8E, 0x66, 0xCF, 0x11, 0xA6, 0xD9, 0x00, 0xAA], "ogg": Array("OggS".utf8) + [0, 2],
            "unknown": [9, 9, 9, 1],
        ]
        for (name, bytes) in films {
            XCTAssertEqual(DownloadPolicy.arrival(firstBytes: bytes), .film, name)
            XCTAssertNil(DownloadPolicy.afterArrival(status: 200, firstBytes: bytes, bytes: 5_000, whole: 5_000, listed: nil, finalURL: nil, attempt: 0, refreshed: false), name)
        }
    }

    func testOnlyAWholeFilmIsKept() {
        let film: [UInt8] = [0x1A, 0x45, 0xDF, 0xA3]
        func next(_ first: [UInt8], status: Int = 200, bytes: Int64, whole: Int64? = nil, refreshed: Bool = false) -> DownloadPolicy.Next? {
            DownloadPolicy.afterArrival(status: status, firstBytes: first, bytes: bytes, whole: whole, listed: nil, finalURL: nil, attempt: 0, refreshed: refreshed)
        }
        XCTAssertNil(next(film, bytes: 900))
        XCTAssertNil(next(film, status: 206, bytes: 900, whole: 900))
        XCTAssertNil(next(film, bytes: 901, whole: 900), "more than was promised is all of it")
        XCTAssertEqual(next([], bytes: 0), .freshLink)
        XCTAssertEqual(next(Array("{ \"error\": \"x\" }".utf8), bytes: 16), .freshLink)
        XCTAssertEqual(next(film, bytes: 400, whole: 900), .freshLink)
        XCTAssertEqual(next(film, status: 503, bytes: 900), .tryAgain(after: 5))
        for (first, bytes, whole) in [([], 0, nil), (Array("{ \"error\": 1 }".utf8), 14, nil), (film, 400, 900), (Array("#EXTM3U".utf8), 7, nil)] as [([UInt8], Int64, Int64?)] {
            guard case .stop = next(first, bytes: bytes, whole: whole, refreshed: true) else { return XCTFail("kept, or asked for ever") }
        }
    }

    func testTheWholeSizeIsTheServersOwnWord() {
        func size(_ status: Int, _ headers: [String: String]) -> Int64? { DownloadPolicy.wholeSize(status: status) { headers[$0] } }
        XCTAssertEqual(size(200, ["Content-Length": "900"]), 900)
        XCTAssertEqual(size(206, ["Content-Length": "500", "Content-Range": "bytes 400-899/900"]), 900, "the rest of it, not the part")
        XCTAssertNil(size(206, ["Content-Length": "500", "Content-Range": "bytes 400-899/*"]))
        XCTAssertNil(size(200, ["Content-Length": "300", "Content-Encoding": "gzip"]))
        XCTAssertNil(size(200, [:]))
    }

    func testAReportFromTheOtherConnectionIsNotAboutThisOne() {
        let wifi = DownloadPolicy.Attempt(session: "wifi", task: 1), any = DownloadPolicy.Attempt(session: "any", task: 1)
        XCTAssertTrue(DownloadPolicy.isCurrent(any, inHand: any))
        XCTAssertFalse(DownloadPolicy.isCurrent(wifi, inHand: any), "both sessions number their first task 1")
        XCTAssertFalse(DownloadPolicy.isCurrent(any, inHand: .init(session: "any", task: 2)), "from before a retry")
        XCTAssertTrue(DownloadPolicy.isCurrent(any, inHand: nil), "not picked up yet after a relaunch")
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
