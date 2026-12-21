import XCTest
@testable import FlowKit

final class PlayedFilesTests: XCTestCase {
    private let film = PlaybackRequest(item: MediaItem(type: .movie, ids: ExternalIDs(tmdb: 1), title: "Sample"))

    private func source(_ filename: String? = "Sample.mkv", url: String = "https://example.org/d/sample.mkv", provider: String = "srv", size: Int64? = nil, group: String? = nil) -> StreamSource {
        var traits = StreamTraits()
        traits.sizeBytes = size
        return StreamSource(id: "1", category: .mediaServers, providerID: provider, providerName: "Server", title: "Sample", filename: filename,
                            location: .url(URL(string: url)!, headers: [:]), traits: traits, serverResumeSeconds: 900, bingeGroup: group)
    }

    func testTheSameFileComesBackWithoutTheServersOldPlace() {
        var files = PlayedFiles()
        files.store(source(), for: film)
        let found = files.source(for: film, remembered: LastSource(source()))
        XCTAssertEqual(found?.filename, "Sample.mkv")
        XCTAssertNil(found?.serverResumeSeconds)
    }

    func testAnotherChoiceMadeSinceWins() {
        var files = PlayedFiles()
        files.store(source(), for: film)
        XCTAssertNil(files.source(for: film, remembered: LastSource(source("Other.mkv"))))
        XCTAssertNil(files.source(for: film, remembered: LastSource(source(provider: "else"))))
        XCTAssertNil(files.source(for: film, remembered: nil))
    }

    func testTheNextEpisodesFileFollowsTheReleaseBeingWatched() {
        var files = PlayedFiles()
        files.store(source("E2.mkv", group: "a"), for: film, isUpcoming: true)
        XCTAssertNotNil(files.source(for: film, remembered: LastSource(source("E1.mkv", group: "a"))))
        XCTAssertNil(files.source(for: film, remembered: LastSource(source("E1.mkv", group: "b"))))
    }

    func testTranscodesAndOldFilesAreNotKept() {
        var files = PlayedFiles()
        files.store(source(url: "https://example.org/Videos/1/master.m3u8"), for: film)
        XCTAssertNil(files.source(for: film, remembered: LastSource(source())))
        files.store(source(), for: film, now: Date(timeIntervalSinceNow: -8 * 24 * 3600))
        XCTAssertNil(files.source(for: film, remembered: LastSource(source())))
    }

    func testResumeProbeRequiresTheTwoRequestedBytes() async {
        for (body, range, expected) in [
            ("a", "bytes 0-1/1000", false), ("abc", "bytes 0-1/1000", false),
            ("ab", "bytes 5-6/1000", false), ("ab", "bytes 0-1/1", false),
            ("ab", "bytes 0-1/foo/5000", false), ("ab", "BYTES 0-1/*", true)
        ] {
            let stub = StubTransport()
            stub.on("GET", "/d/sample.mkv", status: 206, json: body, headers: ["Content-Range": range])
            let available = await PlayedFiles.stillAnswers(source(), transport: stub)
            XCTAssertEqual(available, expected, range)
        }
    }

    func testALinkIsOnlyTrustedWhenItStillLeadsToTheFilm() async {
        let gigabytes: Int64 = 8_000_000_000
        for (status, range, expected) in [(206, "bytes 0-1/8000000000", true), (206, "bytes 0-1/2000000", false), (403, "", false), (200, "", false)] {
            let stub = StubTransport()
            stub.on("GET", "/d/sample.mkv", status: status, json: "ab", headers: ["Content-Range": range])
            let answers = await PlayedFiles.stillAnswers(source(size: gigabytes), transport: stub)
            XCTAssertEqual(answers, expected, "\(status) \(range)")
        }
    }
}
