import XCTest
@testable import FlowKit

final class LiveLanguagesTests: XCTestCase {
    private func channel(_ id: String, epgID: String? = nil, languages: [String]? = nil, group: String = "General") -> Channel {
        Channel(id: id, providerID: "p", name: id, group: group, streamURL: URL(string: "https://example.com/\(id).m3u8")!, epgID: epgID, languages: languages)
    }

    func testNamesALanguageFromItsCodeOrKeepsAName() {
        XCTAssertEqual(LiveLanguages.name("tel"), "Telugu")
        XCTAssertEqual(LiveLanguages.name("hi"), "Hindi")
        XCTAssertEqual(LiveLanguages.name("english"), "English")
        XCTAssertNil(LiveLanguages.name("und"))
        XCTAssertNil(LiveLanguages.name(" "))
    }

    func testReadsTvgLanguageFromThePlaylist() throws {
        XCTAssertEqual(LiveLanguages.readTvgLanguage("English;Hindi"), ["English", "Hindi"])
        XCTAssertEqual(LiveLanguages.readTvgLanguage("eng, hin"), ["English", "Hindi"])
        XCTAssertNil(LiveLanguages.readTvgLanguage(""))
        let playlist = M3UParser.parse("#EXTM3U\n#EXTINF:-1 tvg-id=\"A.in\" tvg-language=\"Telugu\",A\nhttps://example.com/a.m3u8\n#EXTINF:-1,B\nhttps://example.com/b.m3u8", providerID: "p")
        XCTAssertEqual(playlist.channels.map(\.languages), [["Telugu"], nil])
    }

    func testReadsIPTVOrgFeeds() throws {
        let feeds = """
        [{"channel":"ZeeTelugu.in","id":"HD","is_main":false,"languages":["tel","eng"]},
         {"channel":"ZeeTelugu.in","id":"SD","is_main":true,"languages":["tel"]},
         {"channel":"Two.ch","id":"A","is_main":false,"languages":["deu"]},
         {"channel":"Two.ch","id":"B","is_main":false,"languages":["fra","und"]},
         {"channel":"Island.cw","id":"SD","is_main":true,"languages":["zzz"]},
         {"channel":"Unknown.xx","id":"SD","is_main":true,"languages":["und"]},
         {"channel":5,"languages":["eng"]}]
        """
        let names = LiveLanguages.readNames(Data(#"[{"code":"zzz","name":"Made-up"},{"code":7}]"#.utf8))
        let table = LiveLanguages.readFeeds(Data(feeds.utf8), fallbackNames: names)
        XCTAssertEqual(LiveLanguages.lookUp("ZeeTelugu.in@HD", in: table), ["Telugu", "English"])
        XCTAssertEqual(LiveLanguages.lookUp("ZeeTelugu.in@SD", in: table), ["Telugu"])
        XCTAssertEqual(LiveLanguages.lookUp("ZeeTelugu.in", in: table), ["Telugu"])
        XCTAssertEqual(LiveLanguages.lookUp("ZeeTelugu.in@4K", in: table), ["Telugu"])
        XCTAssertEqual(LiveLanguages.lookUp("Two.ch", in: table), ["German", "French"])
        XCTAssertEqual(LiveLanguages.lookUp("Island.cw@SD", in: table), ["Made-up"])
        XCTAssertNil(LiveLanguages.lookUp("Unknown.xx", in: table))
        XCTAssertNil(LiveLanguages.lookUp("zee telugu", in: table))
        XCTAssertNil(LiveLanguages.lookUp(nil, in: table))
        XCTAssertEqual(LiveLanguages.readFeeds(Data("null".utf8)), [:])
    }

    func testFillsOnlyChannelsWithoutLanguages() {
        let table = ["ZeeTelugu.in": ["Telugu"]]
        let own = channel("a", epgID: "ZeeTelugu.in@SD", languages: ["Hindi"])
        let plain = channel("b", epgID: "custom-id")
        let filled = LiveLanguages.filling([own, plain, channel("c", epgID: "ZeeTelugu.in@SD")], from: table)
        XCTAssertEqual(filled.map(\.languages), [["Hindi"], nil, ["Telugu"]])
        XCTAssertFalse(LiveLanguages.needsTable([own, plain]))
        XCTAssertTrue(LiveLanguages.needsTable([channel("c", epgID: "ZeeTelugu.in@SD")]))
    }

    func testALanguageNarrowsTheLineupAndItsGroups() async throws {
        let lineup = LiveLineup([
            channel("a", languages: ["Telugu"], group: "News"),
            channel("b", languages: ["Hindi", "Telugu"], group: "Movies"),
            channel("c", languages: ["English"], group: "Kids"),
            channel("d", group: "Music"),
        ])
        XCTAssertEqual(lineup.languages, ["English", "Hindi", "Telugu"])
        XCTAssertEqual(lineup.groups, ["News", "Movies", "Kids", "Music"])
        XCTAssertEqual(lineup.groups(in: "Telugu"), ["News", "Movies"])
        XCTAssertEqual(lineup.groups(in: nil), lineup.groups)
        let telugu = try await lineup.filtered(group: nil, favourites: ["c"], favouritesOnly: false, search: "", language: "Telugu")
        XCTAssertEqual(Set(telugu.visible.map(\.id)), ["a", "b"])
        XCTAssertFalse(telugu.hasFavourites)
        let news = try await lineup.filtered(group: "News", favourites: [], favouritesOnly: false, search: "", language: "Hindi")
        XCTAssertEqual(news.visible.map(\.id), [])
        let unknown = try await lineup.filtered(group: nil, favourites: [], favouritesOnly: false, search: "", language: "Klingon")
        XCTAssertEqual(unknown.visible.count, 4)
    }

    func testTheSystemNamesIPTVOrgsCommonCodes() {
        for (code, name) in ["tel": "Telugu", "hin": "Hindi", "spa": "Spanish", "eng": "English", "tam": "Tamil", "zho": "Chinese"] {
            XCTAssertEqual(LiveLanguages.name(code), name, code)
        }
    }

    func testSuggestsTheLanguagesOfFavouritesThenTheDevicesOwn() {
        let lineup = LiveLineup([
            channel("zee", languages: ["Telugu"], group: "Movies"),
            channel("star", languages: ["Hindi", "English"], group: "Movies"),
            channel("bbc", languages: ["English"], group: "News"),
            channel("tve", languages: ["Spanish"], group: "News"),
        ])
        XCTAssertEqual(lineup.suggestedLanguages(channelIDs: ["zee", "gone", "star"], preferred: ["English", "French"]),
                       ["Telugu", "Hindi", "English"])
        XCTAssertEqual(lineup.suggestedLanguages(channelIDs: [], preferred: ["Spanish", "English"], limit: 1), ["Spanish"])
        XCTAssertEqual(lineup.suggestedLanguages(channelIDs: [], preferred: ["French"]), [])
    }
}
