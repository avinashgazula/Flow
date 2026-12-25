#if !APP_STORE
import XCTest
@testable import FlowKit

final class AppUpdateTests: XCTestCase {
    private func source(_ versions: String) -> Data { Data(#"{"name":"Marquee","apps":[{"name":"Marquee","versions":[\#(versions)]}]}"#.utf8) }
    private func version(_ build: Int, beta: Int, system: String = "17.0") -> String {
        #"{"version":"1.0.0","buildVersion":"\#(build)","date":"2026-12-25T00:43:52Z","downloadURL":"https://github.com/avinashgazula/Flow/releases/download/v1.0.0-beta.\#(beta)/Marquee-iOS.ipa","size":1,"minOSVersion":"\#(system)"}"#
    }
    private var beta58: AppUpdate { AppUpdate.all(in: source(version(73, beta: 58)))![0] }

    func testReadsTheNewestBuildWhateverTheOrder() throws {
        let update = try XCTUnwrap(AppUpdate.all(in: source([version(71, beta: 56), version(73, beta: 58), version(72, beta: 57)].joined(separator: ",")))?.first)
        XCTAssertEqual(update.build, 73)
        XCTAssertEqual(update.name, "Beta 58")
        XCTAssertEqual(update.page.absoluteString, "https://github.com/avinashgazula/Flow/releases/tag/v1.0.0-beta.58")
        XCTAssertEqual(update.macFile.absoluteString, "https://github.com/avinashgazula/Flow/releases/download/v1.0.0-beta.58/Marquee-macOS.zip")
        XCTAssertEqual(update.notesRequest.absoluteString, "https://api.github.com/repos/avinashgazula/Flow/releases/tags/v1.0.0-beta.58")
    }

    func testAReleaseThatIsNoBetaIsNamedByItsVersion() {
        let file = URL(string: "https://github.com/avinashgazula/Flow/releases/download/v1.1.0/Marquee-iOS.ipa")!
        XCTAssertEqual(AppUpdate(build: 90, file: file)?.name, "Version 1.1.0")
    }

    func testAnythingButAReleaseFileIsLeftAlone() {
        XCTAssertNil(AppUpdate.all(in: Data("<html>".utf8)))
        XCTAssertNil(AppUpdate.all(in: source("")))
        XCTAssertNil(AppUpdate(build: 99, file: URL(string: "https://example.com/avinashgazula/Flow/releases/download/v9/Marquee-iOS.ipa")!))
        XCTAssertNil(AppUpdate(build: 99, file: URL(string: "http://github.com/avinashgazula/Flow/releases/download/v9/Marquee-iOS.ipa")!))
        XCTAssertNil(AppUpdate(build: 99, file: URL(string: "https://github.com/Marquee-iOS.ipa")!))
    }

    func testPassesOverAVersionWithSomethingMissing() {
        let noFile = #"{"buildVersion":"80"}"#
        let noNumber = #"{"buildVersion":"next","downloadURL":"https://github.com/avinashgazula/Flow/releases/download/v1.0.0-beta.90/Marquee-iOS.ipa"}"#
        XCTAssertEqual(AppUpdate.all(in: source([noFile, noNumber, version(73, beta: 58)].joined(separator: ",")))?.first?.build, 73)
        XCTAssertNil(AppUpdate.all(in: Data(#"{"apps":[{"name":"Marquee"}]}"#.utf8)))
    }

    func testAnUpdateThatNamesNoSystemRunsAnywhere() {
        let update = AppUpdate(build: 73, file: beta58.file)
        XCTAssertEqual(update?.id, 73)
        XCTAssertEqual(update?.runs(on: .init(majorVersion: 17, minorVersion: 0, patchVersion: 0)), true)
    }

    func testRunsOnlyWhereTheSystemIsNewEnough() {
        func system(_ major: Int, _ minor: Int) -> OperatingSystemVersion { .init(majorVersion: major, minorVersion: minor, patchVersion: 0) }
        XCTAssertTrue(beta58.runs(on: system(17, 0)))
        XCTAssertTrue(beta58.runs(on: system(26, 5)))
        XCTAssertFalse(beta58.runs(on: system(16, 7)))
    }

    func testAVersionForALaterSystemDoesNotHideTheOneBeforeIt() throws {
        let updates = try XCTUnwrap(AppUpdate.all(in: source([version(98, beta: 98), version(100, beta: 100, system: "18.0"), version(99, beta: 99)].joined(separator: ","))))
        func newest(_ major: Int) -> Int? { AppUpdate.newest(of: updates, on: .init(majorVersion: major, minorVersion: 6, patchVersion: 0))?.build }
        XCTAssertEqual(newest(17), 99)
        XCTAssertEqual(newest(18), 100)
        XCTAssertNil(newest(16), "none of them runs there")
        XCTAssertEqual(AppUpdate.newest(of: updates, on: nil)?.build, 100, "the oldest iOS says nothing about an Apple TV")
    }

    func testLooksOnceADayUnlessToldNotTo() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var reminder = UpdateReminder()
        XCTAssertTrue(reminder.isDue(at: now))
        reminder.lastLooked = now
        XCTAssertFalse(reminder.isDue(at: now.addingTimeInterval(23 * 3600)))
        XCTAssertTrue(reminder.isDue(at: now.addingTimeInterval(24 * 3600)))
        XCTAssertTrue(reminder.isDue(at: now.addingTimeInterval(-48 * 3600)), "the clock was put back")
        reminder.looksByItself = false
        XCTAssertFalse(reminder.isDue(at: now.addingTimeInterval(72 * 3600)))
    }

    func testSpeaksUpForANewerBuildThatWasNotSkipped() {
        var reminder = UpdateReminder()
        XCTAssertTrue(reminder.announces(beta58, installed: 72))
        XCTAssertFalse(reminder.announces(beta58, installed: 73))
        XCTAssertFalse(reminder.announces(beta58, installed: 74))
        reminder.skippedBuild = 73
        XCTAssertFalse(reminder.announces(beta58, installed: 72))
        reminder.skippedBuild = 72
        XCTAssertTrue(reminder.announces(beta58, installed: 71), "the one after the skipped one")
    }

    /// The app may only ask after the names listed in project.yml (LSApplicationQueriesSchemes), so a new one belongs there too.
    func testKnowsEachStoreByNameAndByWhatItAnswersTo() {
        XCTAssertEqual(UpdateStore.allCases.map(\.title), ["AltStore", "SideStore", "FlareStore"])
        XCTAssertEqual(UpdateStore.allCases.map(\.schemes), [["altstore-classic", "altstore"], ["sidestore"], ["flarestore"]])
        XCTAssertEqual(UpdateStore.allCases.map(\.takesFile), [false, false, true])
        XCTAssertEqual(Set(UpdateStore.allCases.map(\.id)).count, 3)
    }

    func testHandsEachStoreWhatItTakes() {
        let source = "url=https://raw.githubusercontent.com/avinashgazula/Flow/altstore/source.json"
        XCTAssertEqual(UpdateStore.altStore.link(for: beta58, scheme: "altstore-classic")?.absoluteString, "altstore-classic://source?\(source)")
        XCTAssertEqual(UpdateStore.sideStore.link(for: beta58, scheme: "sidestore")?.absoluteString, "sidestore://source?\(source)")
        XCTAssertEqual(UpdateStore.flareStore.link(for: beta58, scheme: "flarestore")?.absoluteString,
                       "flarestore://downloadApp=https://github.com/avinashgazula/Flow/releases/download/v1.0.0-beta.58/Marquee-iOS.ipa")
    }

    func testReadsWhatIsNewAndLeavesOutHowToInstall() throws {
        let body = "### What's new in beta 58\n\n**Subtitles**\n\n- **Fonts change** at once.\n- A smaller size.\n\nEverything else is as it was.\n### Installing\n\n- **Mac:** unzip it."
        let data = try JSONSerialization.data(withJSONObject: ["body": body])
        XCTAssertEqual(ReleaseNote.notes(inRelease: data), [.heading("Subtitles"), .point("**Fonts change** at once."), .point("A smaller size."), .text("Everything else is as it was.")])
        XCTAssertEqual(ReleaseNote.notes(inRelease: Data("{}".utf8)), [])
    }

    func testPutsTheLinesUnderTheirHeading() {
        let notes: [ReleaseNote] = [.text("Hello."), .heading("Fixed"), .point("One."), .point("Two."), .point("Three."), .heading("Faster"), .point("Four.")]
        XCTAssertEqual(ReleaseNote.grouped(notes), [.init(title: nil, lines: ["Hello."]), .init(title: "Fixed", lines: ["One.", "Two.", "Three."]), .init(title: "Faster", lines: ["Four."])])
        XCTAssertEqual(ReleaseNote.grouped(notes, atMost: 2).map(\.lines.count), [1, 2, 1, 1])
        XCTAssertEqual(ReleaseNote.grouped([]), [])
    }
}
#endif
