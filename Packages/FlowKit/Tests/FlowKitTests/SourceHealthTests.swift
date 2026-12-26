import XCTest
@testable import FlowKit

final class SourceHealthTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000)

    func testAnAnswerSaysHowLongItTook() {
        var health = SourceHealth()
        XCTAssertNil(health["a"])
        health.note(.loading(providerID: "a", name: "A"), now: start)
        XCTAssertNil(health["a"])
        health.note(.loaded(providerID: "a", sources: []), now: start.addingTimeInterval(0.84))
        XCTAssertEqual(health["a"]?.text, "Answered in 0.8 s")
        health.note(.loading(providerID: "a", name: "A"), now: start)
        health.note(.loaded(providerID: "a", sources: []), now: start.addingTimeInterval(14.2))
        XCTAssertEqual(health["a"]?.text, "Answered in 14 s")
    }

    func testAFailureIsSaidUntilTheNextAnswer() {
        var health = SourceHealth()
        health.note(.failed(providerID: "a", name: "A", error: .credentialsRefused), now: start)
        XCTAssertEqual(health["a"]?.text, "Check your sign-in for this source.")
        health.note(.loading(providerID: "a", name: "A"), now: start)
        XCTAssertEqual(health["a"]?.failure, .credentialsRefused)
        health.note(.loaded(providerID: "a", sources: []), now: start.addingTimeInterval(1))
        XCTAssertNil(health["a"]?.failure)
    }

    func testNotHavingATitleOrBeingCancelledIsNoFault() {
        var health = SourceHealth()
        health.note(.failed(providerID: "a", name: "A", error: .cancelled), now: start)
        XCTAssertNil(health["a"])
        health.note(.failed(providerID: "a", name: "A", error: .noMatches), now: start)
        XCTAssertEqual(health["a"]?.text, "Answered")
    }

    func testASearchMadeAheadSaysNothingAboutSpeed() {
        var health = SourceHealth()
        health.note(.loading(providerID: "a", name: "A"), timed: false, now: start)
        health.note(.loaded(providerID: "a", sources: []), timed: false, now: start.addingTimeInterval(30))
        XCTAssertEqual(health["a"]?.text, "Answered")
        health.note(.loading(providerID: "a", name: "A"), now: start)
        health.note(.loaded(providerID: "a", sources: []), now: start.addingTimeInterval(2))
        health.note(.loading(providerID: "a", name: "A"), timed: false, now: start)
        health.note(.loaded(providerID: "a", sources: []), timed: false, now: start.addingTimeInterval(30))
        XCTAssertEqual(health["a"]?.text, "Answered in 2.0 s")
    }

    func testACategorySavedTwiceStillRanks() {
        var settings = SourceSettings()
        settings.categoryOrder = [.webDAV, .mediaServers, .webDAV]
        XCTAssertEqual(SourceRanker.rank([], settings: settings, resolutionCap: .uhd4k).count, 0)
    }
}
