import XCTest
@testable import FlowKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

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

    /// A packet can carry the clock before its contents, or nothing but the clock.
    func testPacketsThatCarryTheClock() {
        let plain = segment([(0x24, [])])
        let list = Array(plain[5..<21])
        let withClock: [UInt8] = [0x47, 0x40, 0x00, 0x30, 7, 0x10, 0, 0, 0, 0, 0, 0, 0] + list
        let onlyClock: [UInt8] = [0x47, 0x40, 0x00, 0x20, 183] + [UInt8](repeating: 0xFF, count: 183)
        let first = withClock + [UInt8](repeating: 0xFF, count: 188 - withClock.count)
        XCTAssertEqual(HiddenPicture.hasPicture(onlyClock + first + Array(plain[188...])), true)
    }

    /// A channel with many tracks lists them over two packets.
    func testAProgrammeMapThatNeedsASecondPacket() {
        let programmes: [UInt8] = [0, 0xB0, 13, 0, 1, 0xC1, 0, 0, 0, 1, 0xE1, 0x00, 0, 0, 0, 0]
        let sounds: [UInt8] = (0..<40).flatMap { [0x0F, 0xE1, UInt8($0), 0xF0, 0] }
        let entries = sounds + [0x24, 0xE1, 99, 0xF0, 0]
        let map: [UInt8] = [2, 0xB0, UInt8(13 + entries.count), 0, 1, 0xC1, 0, 0, 0xE1, 1, 0xF0, 0] + entries + [0, 0, 0, 0]
        let first: [UInt8] = [0x47, 0x41, 0x00, 0x10, 0] + map[0..<183]
        let rest = Array(map[183...])
        let second: [UInt8] = [0x47, 0x01, 0x00, 0x11] + rest + [UInt8](repeating: 0xFF, count: 184 - rest.count)
        XCTAssertEqual(HiddenPicture.hasPicture(packet(0, programmes) + first + second), true)
        XCTAssertNil(HiddenPicture.hasPicture(packet(0, programmes) + first + packet(0x1FFF, [])), "cut off before the rest")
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

    // MARK: Over the network

    private func look(_ path: String, at host: String = "tv.test") async -> Bool? {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StationProtocol.self]
        StationProtocol.hevc = Data(segment([(0x24, []), (0x0F, [])]))
        StationProtocol.radio = Data(segment([(0x0F, [])]))
        return await HiddenPicture.exists(in: URL(string: "https://\(host)/\(path)")!, headers: ["X-Test": "yes"], session: URLSession(configuration: configuration))
    }

    func testAStreamIsFollowedToItsSegment() async {
        let master = await look("master.m3u8")
        XCTAssertEqual(master, true, "through the master playlist and its first rendition")
        let radio = await look("radio.m3u8")
        XCTAssertEqual(radio, false)
    }

    /// A protected playlist's login is in its address. It opens the stream's pieces too, and never stays in what is asked for.
    func testAStreamWithASignInIsFollowedWithoutItInTheAddress() async {
        StationProtocol.asked = []
        let found = await look("master.m3u8", at: "reader:made-up@tv.test")
        XCTAssertEqual(found, true)
        XCTAssertEqual(StationProtocol.asked.compactMap(\.url?.absoluteString), ["https://tv.test/master.m3u8", "https://tv.test/low/list.m3u8", "https://tv.test/low/two.ts"])
        #if canImport(FoundationNetworking)
        XCTAssertEqual(Set(StationProtocol.asked.map { $0.value(forHTTPHeaderField: "Authorization") }), ["Basic " + Data("reader:made-up".utf8).base64EncodedString()])
        #endif
    }

    func testAStreamThatCantBeLookedIntoIsNotJudged() async {
        for path in ["locked.m3u8", "page.html", "gone.m3u8", "lost.m3u8", "empty.m3u8", "unreachable.m3u8"] {
            let found = await look(path)
            XCTAssertNil(found, path)
        }
    }
}

/// A little station of its own: a playlist of renditions, one of radio, and several that lead nowhere.
private final class StationProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var hevc = Data()
    nonisolated(unsafe) static var radio = Data()
    nonisolated(unsafe) static var asked: [URLRequest] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        Self.asked.append(request)
        guard let url = request.url, request.value(forHTTPHeaderField: "X-Test") == "yes", !url.path.contains("unreachable") else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
            return
        }
        let body: Data? = switch url.path {
        case "/master.m3u8": Data("#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nlow/list.m3u8\n".utf8)
        case "/low/list.m3u8": Data("#EXTM3U\n#EXTINF:6,\none.ts\n#EXTINF:6,\ntwo.ts\n".utf8)
        case "/low/two.ts": Self.hevc
        case "/radio.m3u8": Data("#EXTM3U\n#EXTINF:6,\nradio.ts\n".utf8)
        case "/radio.ts": Self.radio
        case "/locked.m3u8": Data("#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"key\"\n#EXTINF:6,\nradio.ts\n".utf8)
        case "/lost.m3u8": Data("#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nnowhere.m3u8\n".utf8)
        case "/empty.m3u8": Data("#EXTM3U\n".utf8)
        case "/page.html": Data("<html>".utf8)
        default: nil
        }
        let response = HTTPURLResponse(url: url, statusCode: body == nil ? 404 : 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body ?? Data("Not found".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
