import XCTest
@testable import FlowKit

final class ProgrammeTests: XCTestCase {
    private let key = MediaKey(type: .movie, tmdbID: 1)
    private let gb = Locale(identifier: "en_GB")
    private let utc = TimeZone(identifier: "UTC")!

    private func date(_ iso: String) -> Date {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: iso)!
    }

    func testMinutesLeftPrefersTheResumePoint() {
        let progress = PlaybackProgress(key: key, percent: 62, positionSeconds: 1750, durationSeconds: 2820)
        // 1070 seconds are left: 17.8 minutes rounds up to 18.
        XCTAssertEqual(Reel.minutesLeft(progress: progress, runtimeMinutes: 47), 18)
    }

    func testMinutesLeftFallsBackToPercentThenRuntime() {
        let byPercent = PlaybackProgress(key: key, percent: 50)
        XCTAssertEqual(Reel.minutesLeft(progress: byPercent, runtimeMinutes: 100), 50)
        XCTAssertEqual(Reel.minutesLeft(progress: nil, runtimeMinutes: 167), 167)
        XCTAssertNil(Reel.minutesLeft(progress: nil, runtimeMinutes: nil))
        XCTAssertNil(Reel.minutesLeft(progress: nil, runtimeMinutes: 0))
    }

    func testMinutesLeftIsNeverBelowOne() {
        let nearlyDone = PlaybackProgress(key: key, percent: 99.9, positionSeconds: 2999, durationSeconds: 3000)
        XCTAssertEqual(Reel.minutesLeft(progress: nearlyDone, runtimeMinutes: 50), 1)
    }

    func testWatchedFractionFollowsThePositionSoTheBarAgreesWithTimeLeft() {
        // A stale stored percentage (38) must not contradict a position that is nearly at the end.
        let stale = PlaybackProgress(key: key, percent: 38, positionSeconds: 3540, durationSeconds: 3600)
        XCTAssertEqual(Reel.watchedFraction(stale), 0.983, accuracy: 0.001)
        XCTAssertEqual(Reel.minutesLeft(progress: stale, runtimeMinutes: 167), 1)
    }

    func testWatchedFractionFallsBackToThePercentage() {
        XCTAssertEqual(Reel.watchedFraction(PlaybackProgress(key: key, percent: 62)), 0.62, accuracy: 0.0001)
        XCTAssertEqual(Reel.watchedFraction(nil), 0)
        XCTAssertEqual(Reel.watchedFraction(PlaybackProgress(key: key, percent: 250)), 1)
    }

    func testEndDateAddsTheMinutes() {
        let now = date("2026-10-22T21:00:00Z")
        XCTAssertEqual(Reel.endDate(from: now, minutesLeft: 48), date("2026-10-22T21:48:00Z"))
    }

    func testDurationWords() {
        XCTAssertEqual(Reel.duration(minutes: 47), "47 min")
        XCTAssertEqual(Reel.duration(minutes: 120), "2 h")
        XCTAssertEqual(Reel.duration(minutes: 167), "2 h 47 min")
        XCTAssertEqual(Reel.left(minutes: 18), "18 min left")
        XCTAssertEqual(Reel.left(minutes: 104), "1 h 44 min left")
    }

    func testCompactFormsForEdgePrint() {
        XCTAssertEqual(Reel.compactDuration(minutes: 47), "47m")
        XCTAssertEqual(Reel.compactDuration(minutes: 120), "2h")
        XCTAssertEqual(Reel.compactDuration(minutes: 167), "2h47")
        XCTAssertEqual(Reel.compactDuration(minutes: 121), "2h01")
        XCTAssertEqual(Reel.compactLeft(minutes: 104), "1h44 left")
        XCTAssertEqual(Reel.compactLeft(minutes: 18), "18m left")
    }

    func testSpokenDuration() {
        XCTAssertEqual(Reel.spokenLeft(minutes: 1), "1 minute left")
        XCTAssertEqual(Reel.spokenLeft(minutes: 18), "18 minutes left")
        XCTAssertEqual(Reel.spokenLeft(minutes: 60), "1 hour left")
        XCTAssertEqual(Reel.spokenLeft(minutes: 104), "1 hour 44 minutes left")
        XCTAssertEqual(Reel.spokenLeft(minutes: 121), "2 hours 1 minute left")
    }

    func testClockFollowsTheLocale() {
        XCTAssertEqual(Reel.clock(date("2026-10-22T21:48:00Z"), locale: gb, timeZone: utc), "21:48")
        XCTAssertEqual(Reel.clock(date("2026-10-22T09:05:00Z"), locale: gb, timeZone: utc), "09:05")
    }

    func testAirColumnSaysAirsOrAired() {
        let now = date("2026-10-22T12:00:00Z")
        let upcoming = Reel.airColumn(for: date("2026-10-27T00:00:00Z"), now: now, locale: gb)
        XCTAssertEqual(upcoming.label, "airs")
        XCTAssertTrue(upcoming.day.contains("27"), upcoming.day)
        let today = Reel.airColumn(for: date("2026-10-22T00:00:00Z"), now: now, locale: gb)
        XCTAssertEqual(today.label, "airs")
        let past = Reel.airColumn(for: date("2026-10-20T00:00:00Z"), now: now, locale: gb)
        XCTAssertEqual(past.label, "aired")
    }

    func testAirColumnWritesTheDateAndYearForFarOffDays() {
        let now = date("2026-10-22T12:00:00Z")
        let old = Reel.airColumn(for: date("2011-10-12T00:00:00Z"), now: now, locale: gb)
        XCTAssertEqual(old.label, "aired 2011")
        XCTAssertTrue(old.day.contains("12"), old.day)
        XCTAssertTrue(old.day.contains("Oct"), old.day)
        let sameYear = Reel.airColumn(for: date("2026-03-01T00:00:00Z"), now: now, locale: gb)
        XCTAssertEqual(sameYear.label, "aired")
        let later = Reel.airColumn(for: date("2027-01-05T00:00:00Z"), now: now, locale: gb)
        XCTAssertEqual(later.label, "airs 2027")
    }

    func testAirPrintReadsAsOneLine() {
        let now = date("2026-10-22T12:00:00Z")
        XCTAssertTrue(Reel.airPrint(for: date("2026-10-27T00:00:00Z"), now: now, locale: gb).hasPrefix("airs "))
        let old = Reel.airPrint(for: date("2011-10-12T00:00:00Z"), now: now, locale: gb)
        XCTAssertTrue(old.hasPrefix("aired "), old)
        XCTAssertTrue(old.hasSuffix("2011"), old)
    }

    func testVersionLineIsPlainText() {
        XCTAssertEqual(Reel.versionLine(resolution: .uhd4k, hdr: ["DV"], audioCodec: "TrueHD", audioChannels: "7.1", sizeBytes: 19_541_000_000),
                       "2160p · Dolby Vision · TrueHD 7.1 · 18.20 GB")
        XCTAssertEqual(Reel.versionLine(resolution: .hd1080, hdr: ["HDR10+"]), "1080p · HDR10+")
        XCTAssertEqual(Reel.versionLine(), "")
        XCTAssertEqual(Reel.versionLine(audioCodec: "AAC"), "AAC")
    }

    func testTraitsAndLastSourceWriteTheSameLine() {
        var traits = StreamTraits()
        traits.resolution = .uhd4k
        traits.hdr = ["DV"]
        traits.audioCodec = "Atmos"
        traits.sizeBytes = 1_073_741_824
        XCTAssertEqual(traits.versionLine(), "2160p · Dolby Vision · Atmos")
        XCTAssertEqual(traits.versionLine(includeSize: true), "2160p · Dolby Vision · Atmos · 1.00 GB")
    }

    func testVersionNoteWarnsAboutAV1WithoutADecoder() {
        var traits = StreamTraits()
        traits.videoCodec = "AV1"
        let note = Reel.versionNote(for: traits, decodesAV1: false, convertsLosslessAudio: true)
        XCTAssertEqual(note?.isWarning, true)
        XCTAssertNil(Reel.versionNote(for: traits, decodesAV1: true, convertsLosslessAudio: false))
    }

    func testVersionNoteSaysWhenAudioIsConverted() {
        var traits = StreamTraits()
        traits.videoCodec = "HEVC"
        traits.audioCodec = "TrueHD Atmos"
        XCTAssertEqual(Reel.versionNote(for: traits, decodesAV1: true, convertsLosslessAudio: true)?.isWarning, false)
        XCTAssertNil(Reel.versionNote(for: traits, decodesAV1: true, convertsLosslessAudio: false))
        traits.audioCodec = "AAC"
        XCTAssertNil(Reel.versionNote(for: traits, decodesAV1: true, convertsLosslessAudio: true))
    }

    func testEdgePrintOrdersTheFactsAndKeepsTheKeyOne() {
        let print = EdgePrint(progress: 0.6, lead: ["S3 E7"], key: "18 min left", endsInMinutes: 48, tail: ["2160p", "DV"])
        let now = date("2026-10-22T20:42:00Z")
        let segments = print.segments(now: now, locale: gb, timeZone: utc)
        XCTAssertEqual(segments.map(\.text), ["S3 E7", "18 min left", "Ends 21:30", "2160p", "DV"])
        XCTAssertEqual(segments.filter(\.isKey).map(\.text), ["18 min left"])
    }

    func testEdgePrintDropsTheLeastImportantFactsWhole() {
        let print = EdgePrint(progress: 0.6, lead: ["S3 E7"], key: "18m left", endsInMinutes: 48, tail: ["2160p", "DV"])
        let now = date("2026-10-22T20:42:00Z")
        func text(_ count: Int) -> [String] { print.segments(droppingLeast: count, now: now, locale: gb, timeZone: utc).map(\.text) }
        XCTAssertEqual(text(0), ["S3 E7", "18m left", "Ends 21:30", "2160p", "DV"])
        XCTAssertEqual(text(1), ["18m left", "Ends 21:30", "2160p", "DV"])
        XCTAssertEqual(text(2), ["18m left", "Ends 21:30", "2160p"])
        XCTAssertEqual(text(3), ["18m left", "Ends 21:30"])
        XCTAssertEqual(text(4), ["18m left"])
        XCTAssertEqual(text(9), [])
        // Without a key fact the end time is still ranked as the end time.
        let plain = EdgePrint(lead: ["2024"], endsInMinutes: 167, tail: ["1080p"])
        XCTAssertEqual(plain.segments(droppingLeast: 1, now: now, locale: gb, timeZone: utc).map(\.text), ["Ends 23:29", "1080p"])
        XCTAssertEqual(plain.segments(droppingLeast: 2, now: now, locale: gb, timeZone: utc).map(\.text), ["Ends 23:29"])
    }

    func testEdgePrintLeavesOutWhatIsMissing() {
        let print = EdgePrint(lead: ["", "2024"], key: nil, endsInMinutes: nil, tail: [""])
        XCTAssertEqual(print.segments().map(\.text), ["2024"])
    }

    func testPosterPrintSaysNothingAboutATitleYouHaveNotStarted() {
        let film = EdgePrint.poster()
        XCTAssertNil(film.progress)
        XCTAssertEqual(film.segments().map(\.text), [])
    }

    func testPosterPrintSaysWatchedInPlainPrint() {
        let done = EdgePrint.poster(watched: true)
        XCTAssertEqual(done.segments().map(\.text), ["Watched"])
        XCTAssertTrue(done.segments().allSatisfy { !$0.isKey })
        let partway = EdgePrint.poster(episodesWatched: 3, episodesAired: 10)
        XCTAssertEqual(partway.progress ?? 0, 0.3, accuracy: 0.001, "a series part way has a bar for how far")
        XCTAssertEqual(partway.segments().map(\.text), [], "and no count beside it")
        // A show with none watched yet says nothing, and nor does a finished one's bar.
        XCTAssertNil(EdgePrint.poster(episodesWatched: 0, episodesAired: 10).progress)
        XCTAssertNil(done.progress)
    }

    func testPosterPrintPutsANewEpisodeFirstAndKeepsItWhenNarrow() {
        let print = EdgePrint.poster(newEpisode: true, episodesWatched: 14, episodesAired: 15, onServer: true)
        XCTAssertEqual(print.segments().map(\.text), ["New episode", "On server"])
        XCTAssertEqual(print.segments().filter(\.isWaiting).map(\.text), ["New episode"])
        // Red is for the time left alone.
        XCTAssertTrue(print.segments().allSatisfy { !$0.isKey })
        XCTAssertEqual(print.segments(droppingLeast: 1).map(\.text), ["New episode"])
    }

    func testUpNextFollowsItsEpisode() {
        let print = EdgePrint(progress: 0, lead: ["S2 E4"], waiting: "Up next")
        XCTAssertEqual(print.segments().map(\.text), ["S2 E4", "Up next"])
        XCTAssertEqual(print.segments(droppingLeast: 1).map(\.text), ["Up next"])
    }

    func testAnEpisodeIsNewForTwoWeeksUntilWatched() {
        let now = Date(timeIntervalSince1970: 1_780_000_000)
        func latest(daysAgo: Double?) -> Episode {
            Episode(showTMDB: 1, season: 2, number: 8, title: "Finale", airDate: daysAgo.map { now.addingTimeInterval(-$0 * 86400) })
        }
        XCTAssertTrue(latest(daysAgo: 3).isNew(watched: [], now: now))
        XCTAssertTrue(latest(daysAgo: 3).isNew(watched: [EpisodeRef(season: 2, episode: 7)], now: now))
        XCTAssertFalse(latest(daysAgo: 3).isNew(watched: [EpisodeRef(season: 2, episode: 8)], now: now))
        XCTAssertFalse(latest(daysAgo: 15).isNew(watched: [], now: now))
        XCTAssertFalse(latest(daysAgo: -1).isNew(watched: [], now: now))
        XCTAssertFalse(latest(daysAgo: nil).isNew(watched: [], now: now))
    }

    func testPosterPrintListsTheServerAfterWhatIsWatched() {
        XCTAssertEqual(EdgePrint.poster(onServer: true).segments().map(\.text), ["On server"])
        XCTAssertEqual(EdgePrint.poster(watched: true, onServer: true).segments().map(\.text), ["Watched", "On server"])
    }

    func testCalendarPrintKeysWhatCanBePlayedNow() {
        let aired = EdgePrint.calendar(episodeCode: "S02E01", label: "Season Premiere", day: "Yesterday", hasAired: true)
        XCTAssertEqual(aired.segments().map(\.text), ["S02E01", "Season Premiere", "Yesterday"])
        XCTAssertEqual(aired.segments().filter(\.isKey).map(\.text), ["Season Premiere"])
        let coming = EdgePrint.calendar(episodeCode: "S02E05", label: nil, hasAired: false)
        XCTAssertEqual(coming.segments().map(\.text), ["S02E05"])
        XCTAssertTrue(coming.segments().allSatisfy { !$0.isKey })
        let film = EdgePrint.calendar(episodeCode: nil, label: "Release", hasAired: false)
        XCTAssertEqual(film.segments().map(\.text), ["Film", "Release"])
    }

    func testCalendarPrintSaysWatchedInPlainPrint() {
        let seen = EdgePrint.calendar(episodeCode: "S01E03", label: "New", hasAired: true, watched: true)
        XCTAssertEqual(seen.segments().map(\.text), ["S01E03", "Watched"])
        XCTAssertTrue(seen.segments().allSatisfy { !$0.isKey })
    }

    func testEdgeFormatKeepsBadgesShort() {
        XCTAssertEqual(Reel.edgeFormat(resolution: .uhd4k, hdr: ["DV"], audioCodec: "TrueHD", audioChannels: "7.1"), ["2160p", "DV", "TrueHD 7.1"])
        XCTAssertEqual(Reel.edgeFormat(), [])
    }

    func testSpokenDurationHasNoLeft() {
        XCTAssertEqual(Reel.spokenDuration(minutes: 104), "1 hour 44 minutes")
        XCTAssertEqual(Reel.spokenDuration(minutes: 0), "0 minutes")
    }

    func testSpokenListingReadsNaturally() {
        let ends = date("2026-10-22T21:48:00Z")
        let text = Reel.spokenListing(title: "Breaking Bad", episode: EpisodeRef(season: 3, episode: 7), minutesLeft: 18, endsAt: ends,
                                           locale: gb, timeZone: utc)
        XCTAssertEqual(text, "Breaking Bad, season 3 episode 7, 18 minutes left, ends 21:48")
        XCTAssertEqual(Reel.spokenListing(title: "Dune"), "Dune")
    }
}
