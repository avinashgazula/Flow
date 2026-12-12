import XCTest
@testable import FlowKit

final class CatalogueSourceTests: XCTestCase {
    func testArtworkUsesTheRequestedSizeAndPreservesServerLinks() {
        let sizes: [(TMDBImageSize, String)] = [
            (.posterSmall, "w185"), (.profile, "w185"), (.poster, "w342"),
            (.posterLarge, "w500"), (.logo, "w500"), (.backdrop, "w780"),
            (.backdropLarge, "w1280"), (.still, "w300"), (.original, "original")
        ]
        for (size, path) in sizes {
            XCTAssertEqual(TMDBImage.url("/art.jpg", size: size)?.absoluteString,
                           "https://image.tmdb.org/t/p/\(path)/art.jpg")
        }
        let server = "https://media.example/poster.jpg?width=750"
        XCTAssertEqual(TMDBImage.url(server, size: .poster)?.absoluteString, server)
        XCTAssertNil(TMDBImage.url("", size: .logo))
        XCTAssertNil(TMDBImage.url(nil, size: .still))
    }

    #if !APP_STORE
    func testStreamManifestRoundTripPreservesPerResourceOverrides() throws {
        let data = Data("""
        {"id":"example","name":"Example","types":["movie"],"idPrefixes":["tt"],
         "resources":["catalog","stream",{"name":"stream","types":["series"],"idPrefixes":["tvdb:"]},
                      {"name":"subtitles"}]}
        """.utf8)
        let manifest = try JSONDecoder().decode(AddonManifest.self, from: data)
        let copy = try JSONDecoder().decode(AddonManifest.self, from: JSONEncoder().encode(manifest))
        XCTAssertEqual(copy, manifest)
        XCTAssertTrue(copy.servesStreams(type: "movie", id: "tt123"))
        XCTAssertTrue(copy.servesStreams(type: "series", id: "tvdb:42"))
        XCTAssertFalse(copy.servesStreams(type: "series", id: "tt123"))
        XCTAssertFalse(copy.servesStreams(type: "movie", id: "tvdb:42"))
    }
    #endif

    func testSourceBadgesAgreeWithIndividualFormatParsers() {
        let cases = [
            "2160p.remux.hevc.truehd", "1440p.bluray.h264.dts-hd.ma", "1080i.web-dl.av1.dts",
            "720p.webrip.vp9.eac3", "480p.hdtv.xvid.ac3", "576p.cam.aac", "360p.ts.flac",
            "1080p.telecine.opus", "dvd.scr.mp3", "unknown"
        ]
        for name in cases {
            let parsed = StreamParser.parse(name)
            XCTAssertEqual(parsed.resolution, StreamParser.resolution(name), name)
            XCTAssertEqual(parsed.quality, StreamParser.quality(name), name)
            XCTAssertEqual(parsed.videoCodec, StreamParser.videoCodec(name), name)
            XCTAssertEqual(parsed.audioCodec, StreamParser.audioCodec(name), name)
        }
    }
}
