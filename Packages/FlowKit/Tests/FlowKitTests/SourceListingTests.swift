import XCTest
@testable import FlowKit

final class SourceListingTests: XCTestCase {
    private func source(_ id: String, _ resolution: VideoResolution = .uhd4k, _ quality: ReleaseQuality = .remux, hdr: [String] = [], audio: String? = nil,
                        channels: String? = nil, gb: Double? = nil, languages: [String] = [], cached: Bool? = true, provider: String = "a", codec: String? = nil,
                        playable: Bool = true) -> StreamSource {
        var t = StreamTraits()
        t.resolution = resolution
        t.quality = quality
        t.hdr = hdr
        t.audioCodec = audio
        t.audioChannels = channels
        t.sizeBytes = gb.map { Int64($0 * 1_073_741_824) }
        t.languages = languages
        t.isCached = cached
        t.videoCodec = codec
        return StreamSource(id: id, category: .addons, providerID: provider, providerName: provider, title: id,
                            location: playable ? .url(URL(string: "https://x.test/\(id).mkv")!, headers: [:]) : .torrent(infoHash: id, fileIndex: nil), traits: t)
    }

    func testBadgesSayTheBestPictureAndSound() {
        XCTAssertEqual(SourceBadge.badges(for: source("a", hdr: ["DV", "HDR10"], audio: "TrueHD Atmos", channels: "7.1").traits),
                       [SourceBadge("Dolby Vision", isSolid: true), SourceBadge("Atmos 7.1")])
        XCTAssertEqual(SourceBadge.badges(for: source("a", hdr: ["HDR"], audio: "DTS-HD MA", channels: "5.1").traits).map(\.text), ["HDR", "DTS-HD 5.1"])
        XCTAssertEqual(SourceBadge.badges(for: source("a", audio: "AAC", channels: "2.0").traits), [], "ordinary sound has no badge")
    }

    func testSpeedComesFromSizeAndLength() {
        XCTAssertEqual(SourceListing.speed(bytes: Int64(54.94 * 1_073_741_824), minutes: 139), "57 Mbps")
        XCTAssertNil(SourceListing.speed(bytes: 1_000_000_000, minutes: nil))
        XCTAssertNil(SourceListing.speed(bytes: nil, minutes: 100))
        XCTAssertNil(SourceListing.speed(bytes: 90 * 1_073_741_824, minutes: 45), "a whole season's size is not one episode's speed")
        XCTAssertEqual(SourceListing.size(Int64(39.67 * 1_073_741_824)), "39.7 GB")
        XCTAssertEqual(SourceListing.size(700 * 1_048_576), "700 MB")
    }

    func testGroupsKeepTheOrderAndTheFirstSourceFirst() {
        let list = [source("1", .hd1080, gb: 10), source("2", gb: 50), source("3", .hd1080, gb: 8), source("4", gb: 40), source("5", .unknown)]
        let groups = SourceListing.groups(list)
        XCTAssertEqual(groups.map(\.resolution), [.hd1080, .uhd4k, .unknown])
        XCTAssertEqual(groups.map { $0.entries.map(\.id) }, [["1", "3"], ["2", "4"], ["5"]])
        XCTAssertEqual(SourceListing.groups([]), [])
    }

    func testTheSameFileTwiceIsOneRow() {
        let list = [source("1", hdr: ["DV", "HDR10"], gb: 39.67), source("2", hdr: ["DV", "HDR"], gb: 39.68), source("3", hdr: ["HDR10"], gb: 39.67),
                    source("4", hdr: ["DV"], gb: 39.67, playable: false), source("5", hdr: ["DV"]), source("6", hdr: ["DV"])]
        let entries = SourceListing.groups(list)[0].entries
        XCTAssertEqual(entries.map(\.id), ["1", "3", "4", "5", "6"], "another format, one that can't play and unknown sizes stay apart")
        XCTAssertEqual(entries[0].others.map(\.id), ["2"])
    }

    /// A new show's list as a server gave it, 4K first. "Original" was taken for a language no release names, so only the ones
    /// marked Multi matched, and a 1080p one stood above five in 4K.
    func testOriginalAudioIsNoLanguageOfItsOwn() {
        let both = ["English", "French"]
        let list = [source("4k-1", hdr: ["DV"], gb: 7.7, languages: both), source("4k-2", hdr: ["DV"], gb: 7.4, languages: both),
                    source("4k-multi", hdr: ["DV"], gb: 4.5, languages: ["English", "Multi", "French"]),
                    source("hd-1", .hd1080, gb: 4.9, languages: both), source("hd-multi", .hd1080, gb: 3.3, languages: ["Multi", "French"])]
        func ranked(_ language: String?) -> [String] {
            SourceRanker.rank(list, settings: SourceSettings(), resolutionCap: .uhd4k, preferredAudioLanguage: language).map(\.id)
        }
        XCTAssertEqual(ranked("original"), list.map(\.id))
        XCTAssertEqual(ranked(TrackSelection.wantedLanguage("original", original: "en")), list.map(\.id))
        XCTAssertEqual(SourceListing.groups(list).map(\.resolution), [.uhd4k, .hd1080])
        XCTAssertEqual(SourceRanker.highestQuality(list, preferredAudioLanguage: "original")?.id, "4k-1", "not the one marked Multi")
    }

    func testOriginalAudioMeansTheTitlesOwnLanguage() {
        XCTAssertEqual(TrackSelection.wantedLanguage("original", original: "ko"), "ko")
        XCTAssertNil(TrackSelection.wantedLanguage("original", original: nil))
        XCTAssertNil(TrackSelection.wantedLanguage("", original: "ko"))
        XCTAssertEqual(TrackSelection.wantedLanguage("fr", original: "ko"), "fr")
        var playback = PlaybackSettings()
        playback.preferredAudioLanguage = "original"
        playback.audioFallbackLanguage = "en"
        XCTAssertEqual(TrackSelection.audioLanguages(playback: playback, isAnime: false, originalLanguage: "ko"), ["ko", "en"])
        XCTAssertEqual(TrackSelection.audioLanguages(playback: playback, isAnime: false), ["en"])
    }

    func testHighestQualityPicksTheBestThisDeviceCanPlay() {
        let web = source("web", .uhd4k, .webdl, hdr: ["DV"], audio: "Atmos", gb: 20)
        let remux = source("remux", .uhd4k, .remux, hdr: ["DV"], audio: "TrueHD Atmos", gb: 55)
        let sdr = source("sdr", .uhd4k, .remux, audio: "TrueHD Atmos", gb: 81)
        let small = source("small", .hd1080, .remux, gb: 90)
        let list = [small, web, sdr, remux]
        XCTAssertEqual(SourceRanker.highestQuality(list)?.id, "remux")
        XCTAssertEqual(SourceRanker.highestQuality(list, decodesLosslessAudio: false)?.id, "web", "a device without the decoder skips TrueHD")
        XCTAssertEqual(SourceRanker.highestQuality(list, prefersHDR: false)?.id, "sdr")
        XCTAssertEqual(SourceRanker.highestQuality([small, source("av1", hdr: ["DV"], gb: 60, codec: "AV1")], decodesAV1: false)?.id, "small")
        XCTAssertEqual(SourceRanker.highestQuality([small, source("wait", hdr: ["DV"], gb: 60, cached: false)])?.id, "small", "one that starts now beats one that has to be fetched")
        XCTAssertEqual(SourceRanker.highestQuality([small, source("cam", .uhd4k, .cam, gb: 60)])?.id, "small")
        XCTAssertEqual(SourceRanker.highestQuality([source("fr", languages: ["French"]), source("en", .hd1080, languages: ["English"])], preferredAudioLanguage: "en")?.id, "en")
        XCTAssertEqual(SourceRanker.highestQuality([source("a", gb: 5), source("b", gb: 5)])?.id, "a", "a tie goes to the first")
        XCTAssertNil(SourceRanker.highestQuality([source("t", playable: false)]))
    }

    func testAutoPlayKeepsTheSwitchOlderVersionsRead() throws {
        var settings = SourceSettings()
        XCTAssertEqual(settings.autoPlay, .off)
        settings.autoPlay = .highestQuality
        XCTAssertTrue(settings.autoPlayFirstSource)
        settings.autoPlay = .off
        XCTAssertFalse(settings.autoPlayFirstSource || settings.autoPlayHighestQuality)
        settings.autoPlayFirstSource = true
        XCTAssertEqual(settings.autoPlay, .first)
        // With the best one wanted, whoever hasn't answered may still have it.
        let slow = SourceRanker.PendingProvider(category: .addons, id: "z", name: "z")
        XCTAssertTrue(SourceRanker.isSettled(source("a"), remembered: nil, pending: [slow], settings: settings))
        settings.autoPlay = .highestQuality
        XCTAssertFalse(SourceRanker.isSettled(source("a"), remembered: nil, pending: [slow], settings: settings))
        XCTAssertTrue(SourceRanker.isSettled(source("a"), remembered: nil, pending: [], settings: settings))
    }

    func testFiltersForDolbyVisionAndSmallerFiles() {
        let list = [source("1", hdr: ["DV"], gb: 81.7), source("2", gb: 33), source("3", gb: 19.7), source("4")]
        XCTAssertTrue(SourceQuickFilter.hasDolbyVisionChoice(in: list))
        XCTAssertFalse(SourceQuickFilter.hasDolbyVisionChoice(in: [list[0]]))
        XCTAssertEqual(SourceQuickFilter.dolbyVision.apply(to: list).map(\.id), ["1"])
        XCTAssertEqual(SourceQuickFilter.smallerSize(in: list), 25)
        XCTAssertEqual(SourceQuickFilter.under(25).apply(to: list).map(\.id), ["3"], "a file that doesn't say its size isn't called small")
        XCTAssertNil(SourceQuickFilter.smallerSize(in: [source("1", gb: 30), source("2", gb: 28)]))
        XCTAssertNil(SourceQuickFilter.smallerSize(in: [list[3]]))
    }

    func testLanguagesAreNamedWithTheViewersFirst() {
        XCTAssertNil(SourceListing.languages([]))
        XCTAssertEqual(SourceListing.languages(["English", "Japanese"]), "English, Japanese")
        XCTAssertEqual(SourceListing.languages(["English", "Japanese"], first: "ja"), "Japanese, English")
        XCTAssertEqual(SourceListing.languages(["Italian", "French", "German", "Spanish", "Hindi"], first: "hi"), "Hindi, Italian, French +2")
        XCTAssertEqual(SourceListing.languages(["Multi"]), "Several languages")
        XCTAssertEqual(SourceListing.languages(["Multi", "English"]), "English")
    }

    /// A server of add-on links says what a file is spoken in only in its name; one with files of its own lists the soundtracks.
    func testAServersFileKeepsItsLanguages() throws {
        func languages(_ json: String) throws -> [String] {
            let client = JellyfinClient(config: MediaServerConfig(id: "srv", kind: .jellyfin, name: "Home", baseURL: URL(string: "https://media.example")!,
                                                                  userID: "u1", accessToken: "t"), deviceID: "d")
            let file = try JSONDecoder().decode(JellyfinClient.MediaSourceDTO.self, from: Data(json.utf8))
            return client.streamSource(itemID: "1", mediaSource: file, index: 0, resume: nil, segments: []).traits.languages
        }
        let name = "🧿1080p | WEB-DL | 🌎 English • Japanese📝 English • Thai"
        XCTAssertEqual(try languages(#"{"Id":"a","Name":"\#(name)"}"#), ["English", "Japanese"])
        XCTAssertEqual(StreamParser.spokenLanguages("🌎 English • Dubbed • Italian"), ["English", "Italian"])
        XCTAssertEqual(try languages(#"{"Id":"a","Name":"\#(name)","MediaStreams":[{"Type":"Audio","Language":"jpn"},{"Type":"Audio","Language":"eng"},{"Type":"Audio","Language":"und"}]}"#), ["Japanese", "English"])
    }

    func testALinksCodeIsNotAFileName() {
        XCTAssertTrue(StreamParser.isLinkCode("T-" + String(repeating: "aB3_", count: 12) + ".x-" + String(repeating: "q9Z", count: 12)))
        XCTAssertFalse(StreamParser.isLinkCode("Your.Name.2016.1080p.BluRay.mkv"))
    }

    func testATrailersNameLeavesOutWhatThePageSays() {
        func short(_ name: String, _ title: String) -> String {
            Video(id: "1", name: name, key: "k", site: "YouTube", type: "Trailer", official: true).shortName(in: title)
        }
        XCTAssertEqual(short("NO OTHER CHOICE - Int'l Trailer", "No Other Choice"), "Int'l Trailer")
        XCTAssertEqual(short("Official Trailer #2 [Subtitled]", "No Other Choice"), "Official Trailer #2")
        XCTAssertEqual(short("Heatwave Clip", "Heat"), "Heatwave Clip")
        XCTAssertEqual(short("Heat", "Heat"), "Heat")
        XCTAssertEqual(short("[Subtitled]", "Heat"), "[Subtitled]")
    }
}
