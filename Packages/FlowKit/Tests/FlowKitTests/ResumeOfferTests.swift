import XCTest
@testable import FlowKit

final class ResumeOfferTests: XCTestCase {
    private let dune = MediaKey(type: .movie, tmdbID: 693134)

    func testAPercentageIsAPlaceEvenWhenNobodyKnowsTheLength() throws {
        // Simkl kept "9%" of a film whose length wasn't in the copy of it kept here, and it started from the beginning.
        let share = PlaybackProgress(key: MediaKey(type: .movie, tmdbID: 693134), percent: 9, updatedAt: Date())
        let kept = try XCTUnwrap(ResumeDecision.saved(share, runtimeSeconds: 0))
        XCTAssertEqual(ResumeDecision.place(kept.position, estimatedOver: kept.estimatedOver, duration: 10_000), 900, accuracy: 0.01, "9% of what the stream turns out to be")
        let listed = try XCTUnwrap(ResumeDecision.saved(share, runtimeSeconds: 6000))
        XCTAssertEqual(listed.position, 540, accuracy: 0.01)
        XCTAssertEqual(listed.estimatedOver, 6000)
        var exact = share
        exact.positionSeconds = 1234
        XCTAssertEqual(ResumeDecision.saved(exact, runtimeSeconds: 0)?.position, 1234)
        XCTAssertNil(ResumeDecision.saved(exact, runtimeSeconds: 0)?.estimatedOver, "a time is a time, whatever the length")
        var none = share
        none.percent = 0
        XCTAssertNil(ResumeDecision.saved(none, runtimeSeconds: 6000))
        XCTAssertNil(ResumeDecision.saved(nil, runtimeSeconds: 6000))
    }

    func testAPlaceWithAKnownLengthOffersResumeAndTheTimeLeft() {
        let offer = ResumeOffer(progress: PlaybackProgress(key: dune, percent: 25, positionSeconds: 2530, durationSeconds: 4800), runtimeMinutes: 166)
        XCTAssertEqual(offer.position, 2530)
        XCTAssertEqual(offer.resumeTitle, "Resume from 42:10")
        XCTAssertEqual(offer.timeLeft, "38m left")
        XCTAssertEqual(offer.spokenTimeLeft, "38 minutes left")
        XCTAssertEqual(offer.fraction, 2530.0 / 4800, accuracy: 0.0001)
    }

    func testPastTheHourTheClockShowsHours() {
        let offer = ResumeOffer(progress: PlaybackProgress(key: dune, percent: 40, positionSeconds: 3730, durationSeconds: 9960), runtimeMinutes: nil)
        XCTAssertEqual(offer.resumeTitle, "Resume from 1:02:10")
        XCTAssertEqual(offer.timeLeft, "1h44 left")
        XCTAssertEqual(offer.spokenTimeLeft, "1 hour 44 minutes left")
    }

    func testAPercentageAloneIsMeasuredAgainstTheRuntime() {
        // A tracker that gives only a percentage: half of a 2 h film.
        let offer = ResumeOffer(progress: PlaybackProgress(key: dune, percent: 50), runtimeMinutes: 120)
        XCTAssertEqual(offer.position, 3600)
        XCTAssertEqual(offer.resumeTitle, "Resume from 1:00:00")
        XCTAssertEqual(offer.timeLeft, "1h left")
    }

    func testTheFirstHalfMinuteIsNotAPlaceToResume() {
        let offer = ResumeOffer(progress: PlaybackProgress(key: dune, percent: 0.3, positionSeconds: 20, durationSeconds: 6000), runtimeMinutes: 100)
        XCTAssertFalse(offer.canResume)
        XCTAssertNil(offer.resumeTitle)
        XCTAssertEqual(offer.timeLeft, "1h40 left", "With nothing to resume, the whole length is left")
    }

    func testAPlaceAtTheVeryEndIsNotOffered() {
        let offer = ResumeOffer(progress: PlaybackProgress(key: dune, percent: 99.9, positionSeconds: 5990, durationSeconds: 6000), runtimeMinutes: 100)
        XCTAssertFalse(offer.canResume)
    }

    func testANextUpEpisodeWithNoProgressOffersPlayAlone() {
        let offer = ResumeOffer(progress: nil, runtimeMinutes: 47)
        XCTAssertFalse(offer.canResume)
        XCTAssertEqual(offer.fraction, 0)
        XCTAssertEqual(offer.timeLeft, "47m left")
    }

    func testWithNoLengthThereIsNoTimeLeft() {
        let offer = ResumeOffer(progress: PlaybackProgress(key: dune, percent: 0, positionSeconds: 600), runtimeMinutes: nil)
        XCTAssertEqual(offer.resumeTitle, "Resume from 10:00")
        XCTAssertNil(offer.timeLeft)
        XCTAssertEqual(offer.fraction, 0)
    }

    // MARK: Choosing the source

    private func source(_ id: String, file: String? = nil, playable: Bool = true) -> StreamSource {
        var traits = StreamTraits()
        traits.resolution = .hd1080
        let location: StreamLocation = playable ? .url(URL(string: "https://debrid.test/\(id)")!, headers: [:]) : .torrent(infoHash: id, fileIndex: nil)
        return StreamSource(id: id, category: .addons, providerID: "aio", providerName: "AIO", title: id, filename: file,
                            location: location, traits: traits)
    }

    func testTheRememberedSourceWinsWhenItIsStillOffered() {
        let last = LastSource(source("old", file: "Dune.2160p.mkv"))
        let ranked = [source("a", file: "Dune.1080p.mkv"), source("b", file: "Dune.2160p.mkv")]
        XCTAssertEqual(SourceRanker.autoPick(ranked, remembered: last)?.id, "b")
    }

    func testOtherwiseTheBestPlayableSourceIsChosen() {
        let last = LastSource(source("old", file: "Gone.mkv"))
        let ranked = [source("torrent", playable: false), source("a"), source("b")]
        XCTAssertEqual(SourceRanker.autoPick(ranked, remembered: last)?.id, "a")
        XCTAssertEqual(SourceRanker.autoPick(ranked, remembered: nil)?.id, "a")
    }

    func testNothingPlayableChoosesNothing() {
        XCTAssertNil(SourceRanker.autoPick([source("torrent", playable: false)], remembered: nil))
        XCTAssertNil(SourceRanker.autoPick([], remembered: nil))
    }

    // MARK: Starting before every provider has answered

    private let slowServer = SourceRanker.PendingProvider(category: .mediaServers, id: "home", name: "Home")

    private func order(_ categories: [SourceCategory]) -> SourceSettings {
        var settings = SourceSettings()
        settings.categoryOrder = categories
        return settings
    }

    func testTheRememberedFileStartsWithoutWaitingForASlowerProviderAboveIt() {
        let file = source("b", file: "Dune.2160p.mkv")
        XCTAssertTrue(SourceRanker.isSettled(file, remembered: LastSource(file), pending: [slowServer], settings: order([.mediaServers, .addons])))
    }

    func testAnUnrememberedSourceWaitsForAProviderThatCouldOutrankIt() {
        let settings = order([.mediaServers, .addons])
        XCTAssertFalse(SourceRanker.isSettled(source("a"), remembered: nil, pending: [slowServer], settings: settings))
        XCTAssertTrue(SourceRanker.isSettled(source("a"), remembered: nil, pending: [], settings: settings))
        XCTAssertTrue(SourceRanker.isSettled(source("a"), remembered: nil, pending: [slowServer], settings: order([.addons, .mediaServers])))
    }

    func testAKindOfSourceMissingFromTheSavedOrderComesLast() {
        // An order saved before media servers were added doesn't list them, so they can't outrank a source it does list.
        XCTAssertTrue(SourceRanker.isSettled(source("a"), remembered: nil, pending: [slowServer], settings: order([.addons])))
    }

    func testAnotherSourceWaitsWhileTheRememberedProviderIsStillLooking() {
        var old = source("old", file: "Dune.2160p.mkv")
        old.providerID = "home"
        XCTAssertFalse(SourceRanker.isSettled(source("a"), remembered: LastSource(old), pending: [slowServer], settings: order([.addons, .mediaServers])))
    }

    func testTheSameReleaseOfAnotherEpisodeIsSettledOnceItsProviderHasAnswered() {
        var last = source("s1e1", file: "Show.S01E01.mkv"), next = source("s1e2", file: "Show.S01E02.mkv")
        last.bingeGroup = "web-1080"
        next.bingeGroup = "web-1080"
        let settings = order([.mediaServers, .addons])
        XCTAssertTrue(SourceRanker.isSettled(next, remembered: LastSource(last), pending: [slowServer], settings: settings))
        let same = SourceRanker.PendingProvider(category: .addons, id: "aio", name: "AIO")
        XCTAssertFalse(SourceRanker.isSettled(next, remembered: LastSource(last), pending: [same], settings: settings))
    }

    func testAFileWithNoNameIsNeverTakenForTheSameOne() {
        XCTAssertFalse(LastSource(source("a")).isSameFile(as: source("b")))
    }
}
