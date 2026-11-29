import XCTest
@testable import FlowKit

final class StreamDetailsTests: XCTestCase {
    private func value(_ rows: [StreamDetail], _ label: String) -> String? {
        rows.first { $0.label == label }?.value
    }

    func testDolbyVisionProfileEightOneVideo() {
        var v = MatroskaTrack(number: 1, kind: .video)
        v.codecID = "V_MPEGH/ISO/HEVC"
        v.width = 3840
        v.height = 2160
        v.defaultDuration = 41_708_333 // 23.976 fps
        v.colour = MatroskaColour(matrix: 9, transfer: 16, primaries: 9)
        // dvcC: version 1.0, profile 8 level 6 (profile << 1 | level >> 5, level low bits << 3 | rpu | el | bl), compatibility 1.
        v.dolbyVision = [1, 0, 8 << 1, (6 << 3) | 0b101, 1 << 4]
        let rows = StreamDetails.video(v)
        XCTAssertEqual(value(rows, "Codec"), "HEVC")
        XCTAssertEqual(value(rows, "Resolution"), "3840 × 2160")
        XCTAssertEqual(value(rows, "Frame Rate"), "23.976 fps")
        XCTAssertEqual(value(rows, "Dynamic Range"), "Dolby Vision")
        XCTAssertEqual(value(rows, "Bit Depth"), "10-bit")
        XCTAssertEqual(value(rows, "Colour"), "BT.2020 · PQ (HDR10)")
        XCTAssertEqual(value(rows, "Dolby Vision"), "Profile 8.1 · Level 6")
    }

    func testPlainSDRVideoLeavesOutWhatTheFileDoesNotSay() {
        var v = MatroskaTrack(number: 1, kind: .video)
        v.codecID = "V_MPEG4/ISO/AVC"
        v.width = 1920
        v.height = 1080
        let rows = StreamDetails.video(v)
        XCTAssertEqual(value(rows, "Dynamic Range"), "SDR")
        XCTAssertNil(value(rows, "Frame Rate"))
        XCTAssertNil(value(rows, "Colour"))
        XCTAssertNil(value(rows, "Bit Depth"))
        XCTAssertNil(value(rows, "Dolby Vision"))
    }

    func testWholeFrameRate() {
        var v = MatroskaTrack(number: 1, kind: .video)
        v.defaultDuration = 41_666_667
        XCTAssertEqual(StreamDetails.frameRate(v), "24 fps")
    }

    func testAtmosAudio() {
        var a = MatroskaTrack(number: 2, kind: .audio)
        a.codecID = "A_EAC3"
        a.channels = 6
        a.sampleRate = 48000
        a.language = "eng"
        let rows = StreamDetails.audio(a, isAtmos: true)
        XCTAssertEqual(value(rows, "Codec"), "Dolby Digital Plus · Atmos")
        XCTAssertEqual(value(rows, "Channels"), "5.1")
        XCTAssertEqual(value(rows, "Sample Rate"), "48.0 kHz")
        XCTAssertEqual(value(rows, "Language"), "English")
    }
}

final class AudioBadgeTests: XCTestCase {
    func testPlusAndAtmosAreSeparateBadges() {
        XCTAssertEqual(StreamParser.audioBadges("Show.S01E07.2160p.WEB.DDP5.1.Atmos.DV.H.265-RAWR.mkv"), ["DD+", "Atmos"])
        XCTAssertEqual(StreamParser.audioBadges("Film.2160p.BluRay.TrueHD.7.1.Atmos.mkv"), ["TrueHD", "Atmos"])
        XCTAssertEqual(StreamParser.audioBadges("Film.1080p.DTS-HD.MA.mkv"), ["DTS-HD MA"])
        XCTAssertEqual(StreamParser.audioBadges("Film.1080p.x264"), [])
    }
}
