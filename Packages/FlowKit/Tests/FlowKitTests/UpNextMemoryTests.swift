import Foundation
import XCTest
@testable import FlowKit

final class UpNextMemoryTests: XCTestCase {
    private let film = MediaKey(type: .movie, tmdbID: 1), show = MediaKey(type: .show, tmdbID: 2)
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private var memory: UpNextMemory {
        let place = PlaybackProgress(key: film, percent: 30, positionSeconds: 1800, durationSeconds: 6000, updatedAt: now)
        return UpNextMemory(service: "simkl", entries: [
            .init(key: film, episode: nil, progress: place, updatedAt: now, isNextUp: false),
            .init(key: show, episode: EpisodeRef(season: 1, episode: 3), progress: nil, updatedAt: now.addingTimeInterval(-60), isNextUp: true),
        ])
    }

    func testTheRowComesBackAsItWas() throws {
        let kept = try JSONDecoder().decode(UpNextMemory.self, from: JSONEncoder().encode(memory))
        XCTAssertEqual(kept, memory)
        XCTAssertEqual(kept.row(service: "simkl", places: []), memory.entries)
    }

    func testAnotherServicesRowIsNotShown() {
        XCTAssertTrue(memory.row(service: "trakt", places: []).isEmpty)
    }

    func testANewerPlaceOnThisDeviceWinsAndAnOlderOneDoesNot() {
        let later = PlaybackProgress(key: film, percent: 50, positionSeconds: 3000, durationSeconds: 6000, updatedAt: now.addingTimeInterval(90))
        XCTAssertEqual(memory.row(service: "simkl", places: [later]).first?.progress?.positionSeconds, 3000)
        let older = PlaybackProgress(key: film, percent: 10, positionSeconds: 600, durationSeconds: 6000, updatedAt: now.addingTimeInterval(-90))
        XCTAssertEqual(memory.row(service: "simkl", places: [older, later]).first?.progress?.positionSeconds, 3000)
        XCTAssertEqual(memory.row(service: "simkl", places: [older]).first?.progress?.positionSeconds, 1800)
    }

    /// The next episode was begun after the row was kept: it is in progress now, and comes first.
    func testANextEpisodeBegunSinceIsInProgress() {
        let begun = PlaybackProgress(key: show, episode: EpisodeRef(season: 1, episode: 3), percent: 20, positionSeconds: 500, durationSeconds: 2500,
                                     updatedAt: now.addingTimeInterval(120))
        let first = memory.row(service: "simkl", places: [begun]).first
        XCTAssertEqual(first?.key, show)
        XCTAssertEqual(first?.isNextUp, false)
    }

    func testATitleTakenOutStaysOut() {
        XCTAssertEqual(memory.row(service: "simkl", places: [], hidden: [film: now.addingTimeInterval(5)]).map(\.key), [show])
    }

    func testSomebodyElsesRowIsKnownOnceTheServiceSaysWhoIsSignedIn() throws {
        let kept = UpNextMemory(service: "simkl", account: "ana", entries: memory.entries)
        XCTAssertTrue(kept.belongsToAnother(than: "ben"))
        XCTAssertFalse(kept.belongsToAnother(than: "ana"))
        XCTAssertFalse(kept.belongsToAnother(than: nil), "no answer is no proof")
        XCTAssertFalse(memory.belongsToAnother(than: "ana"), "kept by an earlier version")
        let old = try JSONSerialization.data(withJSONObject: ["service": "simkl", "entries": []])
        XCTAssertNil(try JSONDecoder().decode(UpNextMemory.self, from: old).account)
    }

    func testOnlyAChangeOfPersonCountsAsANewSignIn() {
        var signedIn = Credentials()
        signedIn.traktToken = OAuthToken(accessToken: "t1")
        signedIn.simklToken = OAuthToken(accessToken: "s1")
        XCTAssertEqual(signedIn.signInsChanged(since: Credentials()), [.trakt, .simkl])
        XCTAssertEqual(Credentials().signInsChanged(since: signedIn), [.trakt, .simkl])
        var renewed = signedIn
        renewed.traktToken = OAuthToken(accessToken: "t2")
        renewed.tmdbAPIKey = "another"
        XCTAssertEqual(renewed.signInsChanged(since: signedIn), [], "Trakt renews its own token")
        renewed.simklToken = OAuthToken(accessToken: "s2")
        renewed.mdblistAPIKey = "k"
        renewed.publicMetaDBAPIKey = "k"
        XCTAssertEqual(renewed.signInsChanged(since: signedIn), [.simkl, .mdblist, .publicMetaDB])
    }
}
