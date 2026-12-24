import XCTest
@testable import FlowKit

final class HiddenPictureTests: XCTestCase {
    /// One transport stream packet carrying a whole table.
    private func packet(_ id: Int, _ table: [UInt8]) -> [UInt8] {
        let head: [UInt8] = [0x47, 0x40 | UInt8(id >> 8), UInt8(id & 0xFF), 0x10, 0]
        return head + table + [UInt8](repeating: 0xFF, count: 188 - head.count - table.count)
    }

    private func segment(_ tracks: [(type: UInt8, description: [UInt8])]) -> [UInt8] {
        let programmes: [UInt8] = [0, 0xB0, 13, 0, 1, 0xC1, 0, 0, 0, 1, 0xE1, 0x00, 0, 0, 0, 0]
        var entries: [UInt8] = []
        for (index, track) in tracks.enumerated() {
            entries += [track.type, 0xE1, UInt8(index + 1), 0xF0, UInt8(track.description.count)] + track.description
        }
        let map: [UInt8] = [2, 0xB0, UInt8(13 + entries.count), 0, 1, 0xC1, 0, 0, 0xE1, 1, 0xF0, 0] + entries + [0, 0, 0, 0]
        return packet(0, programmes) + packet(0x100, map) + packet(0x1FFF, [])
    }

    func testAChannelWithHEVCHasAPicture() {
        XCTAssertEqual(HiddenPicture.hasPicture(segment([(0x0F, []), (0x24, [])])), true)
        XCTAssertEqual(HiddenPicture.hasPicture(segment([(0x06, [5, 4] + Array("HEVC".utf8)), (0x0F, [])])), true, "described, not numbered")
        XCTAssertEqual(HiddenPicture.hasPicture(segment([(0x02, [])])), true)
        XCTAssertEqual(HiddenPicture.hasPicture([1, 2, 3] + segment([(0x24, [])])), true, "a segment that starts mid-packet")
    }

    func testARadioStationHasNone() {
        XCTAssertEqual(HiddenPicture.hasPicture(segment([(0x0F, [])])), false)
        XCTAssertEqual(HiddenPicture.hasPicture(segment([(0x03, []), (0x06, [0x59, 0])])), false, "subtitles are not a picture")
    }

    func testFragmentsAndWhatCantBeRead() {
        let video = Array("\0\0\0\u{18}ftypiso6....moov....hdlr........vide".utf8), audio = Array("\0\0\0\u{18}ftypiso6....moov....hdlr........soun".utf8)
        XCTAssertEqual(HiddenPicture.hasPicture(video), true)
        XCTAssertEqual(HiddenPicture.hasPicture(audio), false)
        XCTAssertNil(HiddenPicture.hasPicture([]))
        XCTAssertNil(HiddenPicture.hasPicture([UInt8](repeating: 7, count: 2000)), "encrypted")
        XCTAssertNil(HiddenPicture.hasPicture(Array(segment([(0x24, [])]).prefix(188)) + packet(0x1FFF, []) + packet(0x1FFF, [])), "no programme map yet")
    }

    func testPlaylists() {
        let master = "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\n\nlow/index.m3u8\n#EXT-X-STREAM-INF:BANDWIDTH=2\nhigh.m3u8\n"
        XCTAssertEqual(HiddenPicture.firstVariant(in: master), "low/index.m3u8")
        let live = "#EXTM3U\r\n#EXT-X-TARGETDURATION:2\r\n#EXTINF:2,\r\na.ts\r\n#EXTINF:2,\r\nb.ts\r\n"
        XCTAssertNil(HiddenPicture.firstVariant(in: live))
        XCTAssertEqual(HiddenPicture.pieceToRead(in: live), "b.ts")
        XCTAssertEqual(HiddenPicture.pieceToRead(in: "#EXTM3U\n#EXT-X-MAP:URI=\"init.mp4\"\n#EXTINF:2,\na.m4s\n"), "init.mp4")
    }
}
