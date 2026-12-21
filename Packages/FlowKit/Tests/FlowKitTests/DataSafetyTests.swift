import XCTest
@testable import FlowKit

/// Settings that can't all be read, and a film's place when the app never got to record it.
final class DataSafetyTests: XCTestCase {
    private func makeStore() -> JSONFileStore {
        let store = JSONFileStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        addTeardownBlock { try? FileManager.default.removeItem(at: store.directory) }
        return store
    }

    private func mine() -> AppSettings {
        var s = AppSettings()
        s.sources.addons = [AddonConfig(manifestURL: URL(string: "https://a.example/manifest.json")!, name: "A")]
        s.mediaServers.servers = [MediaServerConfig(id: "home", kind: .jellyfin, name: "Home", baseURL: URL(string: "https://jf.example")!, userID: "u", accessToken: "t")]
        s.liveTV.favouriteChannelIDs = ["p:one"]
        return s
    }

    private func json(_ settings: AppSettings, _ change: (inout [String: Any]) -> Void) throws -> Data {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: SettingsCodec.encode(settings)) as? [String: Any])
        change(&object)
        return try JSONSerialization.data(withJSONObject: object)
    }

    private func setting(_ group: String, _ key: String, to value: Any) -> (inout [String: Any]) -> Void {
        { object in
            var inner = object[group] as? [String: Any] ?? [:]
            inner[key] = value
            object[group] = inner
        }
    }

    // MARK: Settings

    func testAnUnknownOptionCostsOnlyItself() throws {
        for (group, key) in [("general", "appearance"), ("general", "startTab"), ("playback", "skipIntro"), ("subtitles", "font"),
                             ("metadata", "episodeSource"), ("downloads", "location"), ("account", "tracker")] {
            let data = try json(mine(), setting(group, key, to: "fromTheFuture"))
            let read = try XCTUnwrap(SettingsCodec.decodeReadable(AppSettings.self, from: data, defaults: AppSettings()), "\(group).\(key)")
            XCTAssertEqual(read.lost, ["\(group).\(key)"])
            XCTAssertEqual(read.value, mine(), "everything else in the file, with \(group).\(key) at its default")
        }
    }

    func testAnUnreadableEntryInAListLeavesTheOthers() throws {
        let data = try json(mine()) { object in
            var shelves = object["shelves"] as? [[String: Any]] ?? []
            shelves.insert(["id": "new", "title": "New", "source": ["hologram": ["_0": "x"]]], at: 1)
            object["shelves"] = shelves
            object["webDAV"] = "nonsense"
        }
        let read = try XCTUnwrap(SettingsCodec.decodeReadable(AppSettings.self, from: data, defaults: AppSettings()))
        XCTAssertEqual(read.value, mine())
        XCTAssertFalse(read.lost.isEmpty)
    }

    func testReadableSettingsLoseNothing() throws {
        let read = try XCTUnwrap(SettingsCodec.decodeReadable(AppSettings.self, from: SettingsCodec.encode(mine()), defaults: AppSettings()))
        XCTAssertEqual(read.lost, [])
        XCTAssertEqual(read.value, mine())
        XCTAssertNil(SettingsCodec.decodeReadable(AppSettings.self, from: Data("{\"general\":".utf8), defaults: AppSettings()))
        XCTAssertNil(SettingsCodec.decodeReadable(AppSettings.self, from: Data("[]".utf8), defaults: AppSettings()))
    }

    /// The bug this guards: defaults standing in for unreadable settings went up as this device's own newer change, and every
    /// other device lost its servers and add-ons.
    func testUnreadableSettingsNeverReplaceTheSyncedCopy() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func sections(_ s: AppSettings) -> [String: JSONValue] { FlowSyncMapping.sections(credentials: Credentials(), settings: s) }
        let synced = FlowSyncMerge.merge(local: sections(mine()), state: FlowSyncState(), remote: nil, device: "tv", now: now)
        var state = FlowSyncState()
        state.sections = synced.stamps

        for damaged in [Data("{\"general\":".utf8), try json(mine(), setting("playback", "skipIntro", to: "fromTheFuture"))] {
            let store = makeStore()
            store.save(state, "sync-state")
            store.save(AccountSyncState(), "account-state")
            store.saveData(damaged, "settings")
            let loaded = SavedSettings.load(from: store, now: now)

            XCTAssertNil(store.loadSyncState(FlowSyncState.self, "sync-state", describing: ["settings"]))
            XCTAssertNil(store.loadSyncState(AccountSyncState.self, "account-state", describing: ["settings"]))
            XCTAssertEqual(try Data(contentsOf: store.directory.appendingPathComponent("settings-unreadable-1800000000.json")), damaged)

            let kept = store.loadSyncState(FlowSyncState.self, "sync-state", describing: ["settings"]) ?? FlowSyncState()
            let next = FlowSyncMerge.merge(local: sections(loaded), state: kept, remote: synced.payload, device: "tv", now: now.addingTimeInterval(3600))
            for (name, section) in synced.payload.sections { XCTAssertEqual(next.payload.sections[name]?.data, section.data, name) }
        }
    }

    func testSettingsThatReadKeepTheirSyncState() throws {
        let store = makeStore()
        store.save(FlowSyncState(), "sync-state")
        store.saveData(try SettingsCodec.encode(mine()), "settings")
        XCTAssertEqual(SavedSettings.load(from: store), mine().migrated())
        XCTAssertNotNil(store.loadSyncState(FlowSyncState.self, "sync-state", describing: ["settings"]))
        XCTAssertEqual(SavedSettings.load(from: makeStore()).sources.addons, [])
    }

    // MARK: Favourite channels

    func testFavouritesSurviveAPlaylistChange() async throws {
        func lineup(_ names: [String]) -> LiveLineup {
            let text = "#EXTM3U\n" + names.map { "#EXTINF:-1 tvg-id=\"\($0).uk\",\($0)\nhttps://x.example/\($0).ts" }.joined(separator: "\n")
            return LiveLineup(M3UParser.parse(text, providerID: "p").channels)
        }
        let favourites = Set(lineup(["One", "Two", "Three"]).channels.filter { $0.name == "Two" }.map(\.id))
        for names in [["New", "One", "Two", "Three"], ["Two", "Three"], ["Three", "Two"]] {
            let shown = try await lineup(names).filtered(group: nil, favourites: favourites, favouritesOnly: true, search: "")
            XCTAssertEqual(shown.visible.map(\.name), ["Two"])
        }
    }

    // MARK: Place

    private let film = MediaItem(type: .movie, ids: ExternalIDs(tmdb: 1), title: "Film")
    private let at = Date(timeIntervalSince1970: 1_800_000_000)

    private func place(_ position: Double) throws -> SavedPlace {
        try XCTUnwrap(SavedPlace(request: PlaybackRequest(item: film), position: position, duration: 7200, savedAt: at))
    }

    func testAPlaceTheLibraryNeverHeardOfIsKept() throws {
        let earlier = PlaybackProgress(key: film.key!, percent: 0, updatedAt: at.addingTimeInterval(-4800))
        guard case .progress(let entry) = try place(4800).outcome(progress: [earlier], history: [], watchedThresholdPercent: 90) else { return XCTFail("no place") }
        XCTAssertEqual(entry.positionSeconds, 4800)
        XCTAssertEqual(entry.durationSeconds, 7200)
        XCTAssertEqual(entry.updatedAt, at)
    }

    func testWhatTheLibraryHeardLaterStays() throws {
        let later = at.addingTimeInterval(60)
        XCTAssertEqual(try place(4800).outcome(progress: [PlaybackProgress(key: film.key!, percent: 80, updatedAt: later)], history: [], watchedThresholdPercent: 90), .nothing)
        XCTAssertEqual(try place(4800).outcome(progress: [], history: [HistoryEntry(key: film.key!, watchedAt: later)], watchedThresholdPercent: 90), .nothing)
        let other = MediaKey(type: .movie, tmdbID: 2)
        XCTAssertNotEqual(try place(4800).outcome(progress: [PlaybackProgress(key: other, percent: 80, updatedAt: later)], history: [], watchedThresholdPercent: 90), .nothing)
    }

    func testTheEndsOfAFilm() throws {
        XCTAssertEqual(try place(30).outcome(progress: [], history: [], watchedThresholdPercent: 90), .nothing)
        XCTAssertEqual(try place(6900).outcome(progress: [], history: [], watchedThresholdPercent: 90), .watched)
        XCTAssertNil(SavedPlace(request: PlaybackRequest(item: film), position: 5, duration: 0))
        XCTAssertNil(SavedPlace(request: PlaybackRequest(item: MediaItem(type: .movie, ids: ExternalIDs(), title: "No id")), position: 5, duration: 100))
    }

    func testAPlaceSurvivesItsFile() throws {
        let store = makeStore()
        store.save(try place(4800), SavedPlace.fileName)
        XCTAssertEqual(store.load(SavedPlace.self, SavedPlace.fileName), try place(4800))
    }
}
