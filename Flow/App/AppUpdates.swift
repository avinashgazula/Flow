#if !APP_STORE
import SwiftUI
import FlowKit
#if os(iOS)
import UIKit
#endif

/// Looks for a newer Marquee once a day and says so. The App Store updates its own build, so that one leaves this out.
@MainActor
@Observable
final class AppUpdates {
    enum Look { case notYet, looking, upToDate, failed }

    /// The newer version, once one has been found.
    private(set) var available: AppUpdate?
    private(set) var notes: [ReleaseNote] = []
    private(set) var look = Look.notYet
    /// Brought up unasked: `RootView` shows it when nothing else is open.
    var isAnnounced = false
    var reminder: UpdateReminder {
        didSet {
            guard reminder != oldValue, let data = try? JSONEncoder().encode(reminder) else { return }
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }

    let installed: Int
    @ObservationIgnored private let http: HTTPClient
    private static let key = "flow.updateReminder"

    init(http: HTTPClient) {
        self.http = http
        reminder = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(UpdateReminder.self, from: $0) } ?? UpdateReminder()
        var build = (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String).flatMap(Int.init) ?? 0
        #if DEBUG
        // -FlowInstalledBuild 71: as if that one were running.
        let pretended = UserDefaults.standard.integer(forKey: "FlowInstalledBuild")
        if pretended > 0 { build = pretended }
        #endif
        installed = build
    }

    /// When Marquee comes to the front. It waits its turn, so opening is as quick on the day it looks as on any other.
    func lookIfDue() async {
        #if DEBUG
        // A build from Xcode is number 1, older than everything, and would announce an update into the middle of every test.
        guard UserDefaults.standard.integer(forKey: "FlowInstalledBuild") > 0 else { return }
        #endif
        guard look != .looking, reminder.isDue(at: Date()) else { return }
        try? await Task.sleep(for: .seconds(5))
        guard !Task.isCancelled, look != .looking else { return }
        await lookNow()
        if let available, reminder.announces(available, installed: installed) { isAnnounced = true }
    }

    func lookNow() async {
        look = .looking
        do {
            // Not from the cache: the address is the same for every release.
            let request = HTTPRequest(url: AppUpdate.source, headers: ["Cache-Control": "no-cache"])
            let newest = AppUpdate.newest(in: try await http.data(request).0)
            guard let newest else { look = .failed; return }
            reminder.lastLooked = Date()
            guard newest.build > installed, runs(newest) else {
                available = nil
                notes = []
                look = .upToDate
                return
            }
            // The notes only add to it, so an update is still offered without them.
            let answer = try? await http.data(HTTPRequest(url: newest.notesRequest, headers: ["Accept": "application/vnd.github+json"])).0
            notes = answer.map(ReleaseNote.notes(inRelease:)) ?? []
            available = newest
            look = .notYet
        } catch {
            look = .failed
        }
    }

    func skip(_ update: AppUpdate) {
        reminder.skippedBuild = update.build
        isAnnounced = false
    }

    private func runs(_ update: AppUpdate) -> Bool {
        #if os(iOS)
        update.runs(on: ProcessInfo.processInfo.operatingSystemVersion)
        #else
        true
        #endif
    }

    #if os(iOS)
    /// The stores on this device, each with the link it answers to.
    func stores(for update: AppUpdate) -> [(store: UpdateStore, link: URL)] {
        #if DEBUG
        // -FlowPretendStores YES: as if all three were installed, which a simulator can't have.
        if UserDefaults.standard.bool(forKey: "FlowPretendStores") {
            return UpdateStore.allCases.compactMap { store in store.link(for: update, scheme: store.schemes[0]).map { (store, $0) } }
        }
        #endif
        return UpdateStore.allCases.compactMap { store in
            store.schemes.compactMap { store.link(for: update, scheme: $0) }.first(where: UIApplication.shared.canOpenURL).map { (store, $0) }
        }
    }
    #endif
}
#endif
