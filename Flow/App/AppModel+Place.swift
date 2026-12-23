import Foundation
import FlowKit

/// The place in the title on screen, kept on the device while it plays and picked up again if the app dies mid-film.
extension AppModel {
    /// The tests start the same way every time, so a place left behind is only picked up when a check asks for that.
    private var restoresPlace: Bool {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "FlowRestorePlace") { return true }
        #endif
        return !Self.usesTestServer
    }

    /// Called every few seconds while a title plays.
    func keepPlace(_ request: PlaybackRequest, position: Double, duration: Double) {
        guard let place = SavedPlace(request: request, position: position, duration: duration) else { return }
        keptPlace = request.id
        let store = self.store
        Self.persistence.async { store.save(place, SavedPlace.fileName) }
    }

    /// The viewing has been recorded the ordinary way. A place another title has kept since is left alone.
    func forgetPlace(of request: PlaybackRequest) {
        guard keptPlace == request.id else { return }
        keptPlace = nil
        let store = self.store
        Self.persistence.async { store.remove(SavedPlace.fileName) }
    }

    /// The app is leaving the screen with a title in the player: the library has the place at once, to the second, so that
    /// whatever is sent to other devices on the way out includes it.
    func recordPlaceOnLeaving(_ request: PlaybackRequest, position: Double, duration: Double, movedAt: Date) async {
        guard let place = SavedPlace(request: request, position: position, duration: duration, savedAt: movedAt) else { return }
        // This Device's own word on the pause came a moment after the film last moved, and is the same place less exactly.
        let library = await local.library, pause = movedAt.addingTimeInterval(5)
        let outcome = place.outcome(progress: library.progress.filter { $0.updatedAt > pause }, history: library.history,
                                    watchedThresholdPercent: settings.playback.watchedThresholdPercent)
        guard case .progress(var entry) = outcome else { return }
        entry.updatedAt = max(movedAt, library.progress.first { $0.id == entry.id }?.updatedAt ?? movedAt)
        await local.recordProgress(entry, item: request.item)
    }

    /// At launch: a place left behind by an app that didn't get to record it goes into the library. Returns it when
    /// there was one, for `reportRestoredPlace`.
    func restorePlace() async -> SavedPlace? {
        guard restoresPlace, activePlayback == nil, let place = store.load(SavedPlace.self, SavedPlace.fileName) else { return nil }
        let library = await local.library
        let outcome = place.outcome(progress: library.progress, history: library.history, watchedThresholdPercent: settings.playback.watchedThresholdPercent)
        if case .progress(let entry) = outcome { await local.recordProgress(entry, item: place.request.item) }
        // A moment later, so the library's own file is written before the only other copy goes.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, self.keptPlace == nil else { return }
            let store = self.store
            Self.persistence.async { store.remove(SavedPlace.fileName) }
        }
        return outcome == .nothing ? nil : place
    }

    /// Once the tracking service has answered: it hears of the place too, unless it knows a newer one, as after an ordinary stop.
    func reportRestoredPlace(_ place: SavedPlace) async {
        // This device's own entry was put there a moment ago with the same date, so only a service's counts.
        let known = tracker.kind == .local ? [] : progress.filter { $0.positionSeconds == nil }
        switch place.outcome(progress: known, history: history, watchedThresholdPercent: settings.playback.watchedThresholdPercent) {
        case .nothing:
            return
        case .watched:
            await setWatched(place.request.item, episodes: place.request.episodeRef.map { [$0] }, watched: true)
        case .progress(let entry):
            guard tracker.kind != .local, lastSyncError == nil else { return }
            if settings.account.scrobble { try? await tracker.scrobble(.pause, request: place.request, percent: entry.percent) }
            progress.removeAll { $0.key == entry.key }
            progress.insert(entry, at: 0)
            await rebuildContinueWatching()
        }
    }
}
