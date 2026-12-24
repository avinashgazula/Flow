import XCTest
@testable import FlowKit

/// Crashes the fuzzers found in real code, each pinned by the smallest input that caused it.
final class HardeningTests: XCTestCase {
    /// A damaged file's CodecDelay can be 2^48 ns; multiplying that by the 48 kHz rate overflowed Int64.
    func testHugeOpusCodecDelayIsClamped() throws {
        let setup = try XCTUnwrap(AudioDecoderSetup.resolve(codecID: "A_OPUS", codecPrivate: [], sampleRate: 48000, channels: 2,
                                                            codecDelay: 1 << 48, seekPreRoll: Int64.max))
        XCTAssertEqual(setup.preSkip, 86_400 * 48_000, "capped at a day of samples")
        XCTAssertEqual(AudioDecoderSetup.nanosecondsToOpusSamples(6_500_000), 312, "a real 6.5 ms delay is exact")
        XCTAssertEqual(AudioDecoderSetup.nanosecondsToOpusSamples(-5), 0)
    }

    /// A zip whose first entry claims a name longer than the file indexed past the end of the bytes.
    func testZipEntryNameLongerThanTheFileIsCorrupt() throws {
        var zip = [UInt8](Data(base64Encoded: Fixtures.subtitleZip)!)
        zip[26] = 0xFF; zip[27] = 0xFF // name length of the first local header
        XCTAssertThrowsError(try ZipArchive.entries(Data(zip)))
    }

    func testLossyIntRejectsNonFiniteAndOutOfRangeValues() throws {
        struct Wrapper: Decodable { var count: LossyInt? }
        let decoder = JSONDecoder()

        let validNum = try decoder.decode(Wrapper.self, from: Data(#"{"count": 42.9}"#.utf8))
        XCTAssertEqual(validNum.count?.value, 42)
        let validStr = try decoder.decode(Wrapper.self, from: Data(#"{"count": "1024"}"#.utf8))
        XCTAssertEqual(validStr.count?.value, 1024)
        let garbage = try decoder.decode(Wrapper.self, from: Data(#"{"count": "unknown"}"#.utf8))
        XCTAssertNil(garbage.count?.value)

        for bad in [#"{"count": "NaN"}"#, #"{"count": "Infinity"}"#, #"{"count": 1e30}"#, #"{"count": "-1e25"}"#] {
            XCTAssertThrowsError(try decoder.decode(Wrapper.self, from: Data(bad.utf8)), bad)
        }
    }

    func testMalformedMatroskaEBMLLacingDoesNotTrap() {
        // Track 1, time 0, EBML lacing (0x06), count = 3 (0x02), huge 8-byte first VInt (0x01 followed by 7 0xFFs).
        let hugeFirst: [UInt8] = [0x81, 0x00, 0x00, 0x06, 0x02, 0x01, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x81]
        XCTAssertNil(MatroskaClusterParser.parseBlock(hugeFirst, 0, hugeFirst.count, clusterTime: 0, scale: 1_000_000, simple: true, stripped: [:]))

        // First size = 1 (0x81), huge 8-byte signed delta overflowing Int64 (0x01 + 7x 0xFF -> > Int64.max).
        let overflowDelta: [UInt8] = [0x81, 0x00, 0x00, 0x06, 0x02, 0x81, 0x01, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]
        XCTAssertNil(MatroskaClusterParser.parseBlock(overflowDelta, 0, overflowDelta.count, clusterTime: 0, scale: 1_000_000, simple: true, stripped: [:]))

        // Negative resulting frame size: first = 2 (0x82), delta = -10 (0xBF - 10 = 0xB5).
        let negativeDelta: [UInt8] = [0x81, 0x00, 0x00, 0x06, 0x02, 0x82, 0xB5, 0x01, 0x02, 0x03, 0x04]
        XCTAssertNil(MatroskaClusterParser.parseBlock(negativeDelta, 0, negativeDelta.count, clusterTime: 0, scale: 1_000_000, simple: true, stripped: [:]))
    }

    func testLiveTVParsingAndBinarySearchEPG() throws {
        let playlist = """
        \u{FEFF}#EXTM3U x-tvg-url="https://example.com/guide.xml"
        #EXTINF:-1 tvg-id="ch1" tvg-chno=10 group-title='News, World' catchup="default",News One, HD
        https://example.com/live/1.m3u8
        """
        let parsed = M3UParser.parse(playlist, providerID: "p1")
        XCTAssertEqual(parsed.epgURL?.absoluteString, "https://example.com/guide.xml")
        XCTAssertEqual(parsed.channels.count, 1)
        XCTAssertEqual(parsed.channels[0].name, "News One, HD")
        XCTAssertEqual(parsed.channels[0].number, 10)
        XCTAssertEqual(parsed.channels[0].group, "News, World")
        XCTAssertTrue(parsed.channels[0].hasCatchup)

        let expected = try XCTUnwrap(ISO8601DateFormatter().date(from: "2024-05-01T18:30:00Z"))
        XCTAssertEqual(XMLTVParser.date("20240501193000 +0100"), expected)

        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let xml = """
        <tv>
          <channel id="c1"><display-name>One</display-name></channel>
          <programme start="\(xmltvTime(base.addingTimeInterval(-7200)))" stop="\(xmltvTime(base.addingTimeInterval(-3600)))" channel="c1"><title>Past</title></programme>
          <programme start="\(xmltvTime(base.addingTimeInterval(-600)))" stop="\(xmltvTime(base.addingTimeInterval(600)))" channel="c1"><title>Current</title></programme>
          <programme start="\(xmltvTime(base.addingTimeInterval(600)))" stop="\(xmltvTime(base.addingTimeInterval(3600)))" channel="c1"><title>Next</title></programme>
          <programme start="\(xmltvTime(base.addingTimeInterval(40_000)))" stop="\(xmltvTime(base.addingTimeInterval(43_600)))" channel="c1"><title>Future Out</title></programme>
        </tv>
        """
        let window = base.addingTimeInterval(-1000)...base.addingTimeInterval(4000)
        let epg = XMLTVParser.parse(Data(xml.utf8), window: window)
        XCTAssertEqual(epg.programmes["c1"]?.map(\.title), ["Current", "Next"])
        let pair = epg.nowAndNext(for: "c1", at: base)
        XCTAssertEqual(pair.now?.title, "Current")
        XCTAssertEqual(pair.next?.title, "Next")
        XCTAssertEqual(epg.schedule(for: "c1", from: base, hours: 2).map(\.title), ["Current", "Next"])
    }

    func testFlowSyncMappingChangedMatchesLocalVsSyncedFields() {
        let settings = AppSettings()
        var localOnly = settings
        localOnly.general.appearance = .dark
        localOnly.general.titleFont = nil
        localOnly.liveTV.recentChannelIDs = ["ch1"]
        localOnly.sources.lastSources = ["movie:1": LastSource(providerID: "a", filename: "b", date: Date())]
        localOnly.playback.externalPlayer = .infuse
        localOnly.playback.xrayWhenPaused = false
        localOnly.downloads.location = .files
        localOnly.sync.lastCloudSync = Date()
        localOnly.sync.lastTrackerSync = Date()
        XCTAssertFalse(FlowSyncMapping.changed(from: settings, to: localOnly))

        var synced = settings
        synced.general.themeChoice = .sherbet
        XCTAssertTrue(FlowSyncMapping.changed(from: settings, to: synced))

        var addonChanged = settings
        addonChanged.sources.addons = [AddonConfig(manifestURL: URL(string: "https://example.com/manifest.json")!, name: "A")]
        XCTAssertTrue(FlowSyncMapping.changed(from: settings, to: addonChanged))

        var subtitleChanged = settings
        subtitleChanged.subtitles.fontScale = 1.25
        XCTAssertTrue(FlowSyncMapping.changed(from: settings, to: subtitleChanged))
    }

    private func xmltvTime(_ date: Date) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMddHHmmss +0000"
        return f.string(from: date)
    }
}
