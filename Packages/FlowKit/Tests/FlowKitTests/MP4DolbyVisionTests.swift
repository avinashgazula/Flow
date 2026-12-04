import XCTest
@testable import FlowKit

final class MP4DolbyVisionTests: XCTestCase {
    func testCorrectsSingleLayerBluRayMetadataInFrontAndTailMovieBoxes() async throws {
        let movie = videoMovie()
        for leadingBytes in [[], MP4.box("mdat", [UInt8](repeating: 0, count: 80 * 1024))] {
            let original = leadingBytes + movie
            var corrected = original
            let edits = try await MP4DolbyVision.corrections(in: MemoryByteSource(original), length: original.count)
            XCTAssertEqual(edits.count, 5)
            for (offset, value) in edits { corrected[offset] = value }
            XCTAssertEqual(corrected, leadingBytes + videoMovie(entry: "dvh1", profile: 0x10, flags: 5, compatibility: 0x10))
        }
    }

    func testLeavesCompatibleAndDifferentVideoUntouched() async throws {
        for movie in [videoMovie(compatibility: 0x10), videoMovie(profile: 0x0E),
                      videoMovie(flags: 7), videoMovie(transfer: 18), videoMovie(entry: "dvh1")] {
            let edits = try await MP4DolbyVision.corrections(in: MemoryByteSource(movie), length: movie.count)
            XCTAssertTrue(edits.isEmpty)
        }
    }

    private func videoMovie(entry: String = "hvc1", profile: UInt8 = 0x10, flags: UInt8 = 5,
                            compatibility: UInt8 = 0x60, transfer: UInt8 = 16) -> [UInt8] {
        let color = MP4.box("colr", [0x6E, 0x63, 0x6C, 0x78, 0, 9, 0, transfer, 0, 9, 0])
        let record = MP4.box("dvvC", [1, 0, profile, 0x30 | flags, compatibility])
        let sample = MP4.box(entry, [UInt8](repeating: 0, count: 78) + color + record)
        let descriptions = MP4.box("stsd", [0, 0, 0, 0, 0, 0, 0, 1] + sample)
        return ["stbl", "minf", "mdia", "trak", "moov"].reduce(descriptions) { MP4.box($1, $0) }
    }
}
