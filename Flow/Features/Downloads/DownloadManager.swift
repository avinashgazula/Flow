import SwiftUI
import Observation
import FlowKit

struct DownloadItem: Codable, Identifiable, Hashable {
    enum State: String, Codable { case queued, downloading, finished, failed, paused }
    var id: String
    var request: PlaybackRequest
    var sourceTitle: String
    var remoteURL: URL
    var headers: [String: String]
    var fileName: String
    var state: State
    var progress: Double
    var bytes: Int64?
    var error: String?
    var createdAt: Date
    /// Where the file was saved; downloads from before the setting existed live in Documents.
    var location: DownloadLocation?
    /// What was chosen, to ask the same provider for a new link when this one runs out. Older downloads have none.
    var source: StreamSource?
    /// Tries by itself since it last moved, and whether the link was already renewed.
    var attempt: Int?
    var refreshed: Bool?

    /// The same film or episode, whichever service described it.
    func isOf(_ item: MediaItem, _ episode: EpisodeRef?) -> Bool {
        request.episodeRef == episode && (request.item.id == item.id || (item.key != nil && request.item.key == item.key))
    }

    /// On its way, or waiting to try again by itself.
    var isUnderWay: Bool { state == .downloading || state == .queued }
}

/// File downloads for offline playback (iOS / macOS). The system carries them, not the app: they go on while Marquee is
/// closed, and pick up where they stopped after a dropped connection, a pause or a restart when the server allows it.
@MainActor
@Observable
final class DownloadManager: NSObject {
    static let shared = DownloadManager()

    private(set) var items: [DownloadItem] = []
    @ObservationIgnored private let store = JSONFileStore.applicationSupport("FlowDownloads")
    @ObservationIgnored private var tasks: [String: URLSessionDownloadTask] = [:]
    /// Finds the same file again when its link has run out. Set by the app model, which knows the sources.
    @ObservationIgnored var newLink: ((DownloadItem) async -> StreamSource?)? {
        didSet {
            guard newLink != nil, !waitingForLink.isEmpty else { return }
            let ids = waitingForLink
            waitingForLink = []
            for id in ids { settle { [weak self] in await self?.carry(out: .freshLink, id) } }
        }
    }
    /// Between one session and the other.
    @ObservationIgnored private var moving: Set<String> = []
    /// Downloads whose link ran out while iOS had the app open only to report that, before the sources were ready to ask.
    @ObservationIgnored private var waitingForLink: Set<String> = []
    /// What iOS wants told once everything that happened while the app was closed has been dealt with.
    @ObservationIgnored var backgroundEventsHandled: (() -> Void)?
    /// Work that began with a delegate call and isn't written down yet.
    @ObservationIgnored private var settling = 0 { didSet { finishBackgroundEvents() } }
    @ObservationIgnored private var eventsDelivered = false
    /// One for any connection and one that keeps to Wi-Fi: a session's rules are fixed when it is made, and what a paused
    /// download saves for later brings none of its own.
    nonisolated static let sessionID = (Bundle.main.bundleIdentifier ?? "flow") + ".downloads"
    nonisolated static let wifiSessionID = sessionID + ".wifi"
    /// Settings → Downloads, kept here as well: iOS can open the app for a finished download before the settings are read.
    var usesCellular: Bool = UserDefaults.standard.bool(forKey: "DownloadsUseCellular") {
        didSet {
            guard usesCellular != oldValue else { return }
            UserDefaults.standard.set(usesCellular, forKey: "DownloadsUseCellular")
            changeConnection()
        }
    }
    @ObservationIgnored private let progressThrottle = ProgressThrottle()
    nonisolated private static let directoryLock = NSLock()
    nonisolated(unsafe) private static var cachedDirectories: [DownloadLocation: URL] = [:]
    @ObservationIgnored private lazy var delegateQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "app.flow.downloads.delegate"
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .utility
        return queue
    }()
    @ObservationIgnored private lazy var anySession = makeSession(.background(withIdentifier: Self.sessionID), cellular: true)
    @ObservationIgnored private lazy var wifiSession = makeSession(.background(withIdentifier: Self.wifiSessionID), cellular: false)
    /// The system won't carry downloads for some copies of the app (one without a full signature, as the Mac download is):
    /// every task fails before it asks for anything. The app carries them itself then, while it is open.
    @ObservationIgnored private var carriesItself = false
    @ObservationIgnored private lazy var ownAnySession = makeSession(.default, cellular: true)
    @ObservationIgnored private lazy var ownWifiSession = makeSession(.default, cellular: false)

    private var session: URLSession {
        carriesItself ? (usesCellular ? ownAnySession : ownWifiSession) : (usesCellular ? anySession : wifiSession)
    }

    private func makeSession(_ config: URLSessionConfiguration, cellular: Bool) -> URLSession {
        let bySystem = config.identifier != nil
        // Cellular and personal hotspots.
        config.allowsExpensiveNetworkAccess = cellular
        // The system always waits for a connection it may use; the app has to ask to.
        config.waitsForConnectivity = true
        if bySystem {
            config.isDiscretionary = false
            config.sessionSendsLaunchEvents = true
        }
        config.timeoutIntervalForResource = 7 * 24 * 60 * 60
        return URLSession(configuration: config, delegate: self, delegateQueue: delegateQueue)
    }

    private final class ProgressThrottle: @unchecked Sendable {
        private let lock = NSLock()
        private var last: [String: (progress: Double, at: TimeInterval)] = [:]

        func shouldPublish(id: String, progress: Double) -> Bool {
            let now = Date().timeIntervalSinceReferenceDate
            return lock.withLock {
                if progress >= 1 {
                    last.removeValue(forKey: id)
                    return true
                }
                guard let prev = last[id] else {
                    last[id] = (progress, now)
                    return true
                }
                if abs(progress - prev.progress) >= 0.005 || now - prev.at >= 0.15 {
                    last[id] = (progress, now)
                    return true
                }
                return false
            }
        }

        func clear(_ id: String) {
            _ = lock.withLock { last.removeValue(forKey: id) }
        }
    }

    /// Documents shows up in the Files app; Application Support stays inside Flow and out of backups.
    /// Only iOS has the choice: elsewhere downloads always go to Documents.
    nonisolated static func directory(for location: DownloadLocation) -> URL {
        if let hit = directoryLock.withLock({ cachedDirectories[location] }) {
            return hit
        }
        let directory: FileManager.SearchPathDirectory
        #if os(iOS)
        let inFiles = location == .files
        directory = inFiles ? .documentDirectory : .applicationSupportDirectory
        #else
        directory = .documentDirectory
        #endif
        let fallback = URL(fileURLWithPath: NSTemporaryDirectory())
        let base = FileManager.default.urls(for: directory, in: .userDomainMask).first ?? fallback
        var dir = base.appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        #if os(iOS)
        if !inFiles {
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? dir.setResourceValues(values)
        }
        #endif
        directoryLock.withLock { cachedDirectories[location] = dir }
        return dir
    }

    override init() {
        super.init()
        items = store.load([DownloadItem].self, "downloads") ?? []
        carryOn()
    }

    /// Picks up the downloads the system kept going while the app was closed, and starts again the ones it didn't.
    private func carryOn() {
        guard items.contains(where: \.isUnderWay) else { return }
        let right = session, wrong = usesCellular ? wifiSession : anySession
        Task { @MainActor [weak self] in
            let running = await right.allTasks, elsewhere = await wrong.allTasks
            guard let self else { return }
            for case let task as URLSessionDownloadTask in running + elsewhere {
                guard let id = task.taskDescription, self.tasks[id] == nil else { continue }
                // One that was deleted or paused as the app closed.
                if self.items.contains(where: { $0.id == id && $0.isUnderWay }) { self.tasks[id] = task } else { task.cancel() }
            }
            // Begun under the other rule, by an earlier version or just before the setting was changed.
            for case let task as URLSessionDownloadTask in elsewhere { if let id = task.taskDescription, self.tasks[id] === task { self.move(id) } }
            // What ended while the app was closed is reported in the next moments, and deals with its own item.
            try? await Task.sleep(for: .seconds(2))
            for id in DownloadPolicy.orphans(underWay: self.items.filter(\.isUnderWay).map(\.id), running: Set(self.tasks.keys))
            where !self.moving.contains(id) { self.begin(id) }
        }
    }

    /// iOS opened the app to report on what one of the sessions did while it was closed.
    func deliverEvents(for identifier: String, then handled: @escaping () -> Void) -> Bool {
        guard identifier == Self.sessionID || identifier == Self.wifiSessionID else { return false }
        backgroundEventsHandled = handled
        // Making the session is what has its news delivered.
        _ = identifier == Self.sessionID ? anySession : wifiSession
        return true
    }

    private func changeConnection() {
        for id in tasks.keys where items.contains(where: { $0.id == id && $0.isUnderWay }) { move(id) }
    }

    /// Hands a download to the session with the rule that now applies, from where it is.
    private func move(_ id: String) {
        guard let task = tasks.removeValue(forKey: id) else { return }
        moving.insert(id)
        task.cancel { [weak self] data in
            Task { @MainActor in
                guard let self else { return }
                self.moving.remove(id)
                self.keep(data, for: id)
                // Paused or deleted meanwhile.
                if self.tasks[id] == nil, self.items.contains(where: { $0.id == id && $0.isUnderWay }) { self.begin(id) }
            }
        }
    }

    func localURL(for item: DownloadItem) -> URL { Self.directory(for: item.location ?? .files).appendingPathComponent(item.fileName) }

    /// Queues a download; returns an error message when the source can't be saved.
    @discardableResult
    func start(source: StreamSource, request: PlaybackRequest, location: DownloadLocation) -> String? {
        guard let url = source.location.playableURL else { return "This source can't be downloaded." }
        if url.pathExtension.lowercased() == "m3u8" {
            return "This source is a stream (HLS) and can't be saved. Pick a file source instead."
        }
        if let shortage = DownloadPolicy.shortage(needs: source.traits.sizeBytes, promised: promisedBytes, free: Self.freeBytes(location)) { return shortage }
        let ext = DownloadPolicy.fileExtension(url: url, filename: source.filename)
        let safeTitle = request.fileTitle.replacingOccurrences(of: "[^A-Za-z0-9 ._-]", with: "", options: .regularExpression)
        let item = DownloadItem(id: UUID().uuidString, request: request, sourceTitle: source.providerName, remoteURL: url, headers: source.location.headers,
                                fileName: "\(safeTitle)-\(UUID().uuidString.prefix(6)).\(ext)", state: .queued, progress: 0, bytes: source.traits.sizeBytes, error: nil, createdAt: Date(), location: location, source: source)
        items.insert(item, at: 0)
        begin(item.id)
        return nil
    }

    /// What to say as one begins: with only a metered connection it waits, and a row that doesn't move needs a reason.
    func begunMessage(for request: PlaybackRequest) -> String {
        waitsForWiFi ? "\(request.displayTitle) will download on Wi-Fi" : "Downloading \(request.displayTitle)"
    }

    var waitsForWiFi: Bool { Connection.shared.isMetered && !usesCellular }

    /// What the downloads on their way have still to write.
    private var promisedBytes: Int64 {
        items.filter(\.isUnderWay).reduce(0) { $0 + Int64(Double($1.bytes ?? 0) * (1 - $1.progress)) }
    }

    /// Room for something the viewer asked for, which the system may make by clearing what can be fetched again.
    private static func freeBytes(_ location: DownloadLocation) -> Int64? {
        #if os(tvOS)
        nil
        #else
        (try? directory(for: location).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
        #endif
    }

    /// The viewer's tap on a paused or failed download: carries on, with a fresh set of tries.
    func resume(_ item: DownloadItem) {
        update(item.id) { $0.attempt = nil; $0.refreshed = nil }
        begin(item.id)
    }

    func pause(_ item: DownloadItem) {
        guard item.isUnderWay else { return }
        let id = item.id, task = tasks.removeValue(forKey: id)
        update(id) { $0.state = .paused; $0.error = nil }
        save()
        task?.cancel { [weak self] data in
            Task { @MainActor in self?.keep(data, for: id) }
        }
    }

    /// Starts or carries on with a download, `delay` seconds from now. The system does the waiting where it can, so it
    /// happens with the app closed too.
    private func begin(_ id: String, after delay: Double = 0) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        tasks[id]?.cancel()
        let task: URLSessionDownloadTask
        if let data = store.loadData(Self.resumeFile(id)) {
            task = session.downloadTask(withResumeData: data)
            store.remove(Self.resumeFile(id))
        } else {
            var request = URLRequest(url: item.remoteURL)
            for (k, v) in item.headers { request.setValue(v, forHTTPHeaderField: k) }
            task = session.downloadTask(with: request)
        }
        task.taskDescription = id
        tasks[id] = task
        update(id) { $0.state = .downloading; $0.error = nil }
        save()
        guard delay > 0, carriesItself else {
            if delay > 0 { task.earliestBeginDate = Date().addingTimeInterval(delay) }
            task.resume()
            return
        }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            // Paused, deleted or started again meanwhile.
            if self?.tasks[id] === task { task.resume() }
        }
    }

    private static func resumeFile(_ id: String) -> String { "resume-" + id }

    /// Where a download stopped, for carrying on from there. Kept only while there is a download to carry on with.
    private func keep(_ data: Data?, for id: String) {
        guard let data, items.contains(where: { $0.id == id }) else { return }
        store.saveData(data, Self.resumeFile(id))
    }

    private func carry(out next: DownloadPolicy.Next, _ id: String) async {
        switch next {
        case .tryAgain(let delay):
            update(id) { $0.attempt = ($0.attempt ?? 0) + 1 }
            begin(id, after: delay)
        case .freshLink:
            store.remove(Self.resumeFile(id))
            guard let item = items.first(where: { $0.id == id }) else { return }
            update(id) { $0.state = .queued }
            save()
            guard let newLink else {
                waitingForLink.insert(id)
                return
            }
            let source = await newLink(item)
            // Deleted or paused while it was looked up.
            guard items.contains(where: { $0.id == id && $0.isUnderWay }) else { return }
            guard let source, let url = source.location.playableURL else {
                return stop(id, "This link has expired and no new one was found. Tap to try again, or choose another source.")
            }
            update(id) { $0.remoteURL = url; $0.headers = source.location.headers; $0.source = source; $0.progress = 0; $0.refreshed = true }
            begin(id)
        case .stop(let message):
            stop(id, message)
        }
    }

    private func stop(_ id: String, _ message: String) {
        update(id) { $0.state = .failed; $0.error = message }
        save()
    }

    private func finishBackgroundEvents() {
        guard eventsDelivered, settling == 0, let handled = backgroundEventsHandled else { return }
        eventsDelivered = false
        backgroundEventsHandled = nil
        handled()
    }

    func cancel(_ item: DownloadItem) { remove(item) }

    func remove(_ item: DownloadItem) {
        tasks.removeValue(forKey: item.id)?.cancel()
        store.remove(Self.resumeFile(item.id))
        try? FileManager.default.removeItem(at: localURL(for: item))
        items.removeAll { $0.id == item.id }
        save()
    }

    func finished(for request: PlaybackRequest) -> DownloadItem? {
        items.first { $0.state == .finished && $0.isOf(request.item, request.episodeRef) }
    }

    func finished(_ item: MediaItem, _ episode: EpisodeRef?) -> Bool {
        items.contains { $0.state == .finished && $0.isOf(item, episode) }
    }

    /// The finished download of a film or episode, if its file is still there: the Files app can delete one.
    func saved(_ item: MediaItem, _ episode: EpisodeRef?) -> DownloadItem? {
        items.first { $0.state == .finished && $0.isOf(item, episode) && FileManager.default.fileExists(atPath: localURL(for: $0).path) }
    }

    /// The saved episode that follows this one, for when the list of episodes can't be asked for.
    func saved(after episode: EpisodeRef, of show: MediaItem) -> DownloadItem? {
        saved(show, EpisodeRef(season: episode.season, episode: episode.episode + 1)) ?? saved(show, EpisodeRef(season: episode.season + 1, episode: 1))
    }

    /// Any download of it, in whatever state.
    func any(_ item: MediaItem, _ episode: EpisodeRef?) -> DownloadItem? { items.first { $0.isOf(item, episode) } }

    /// A playable source pointing at the downloaded file, described as the one it was saved from.
    func localSource(for item: DownloadItem) -> StreamSource {
        var traits = item.source?.traits ?? StreamParser.parse(item.sourceTitle, item.fileName)
        traits.sizeBytes = item.bytes ?? traits.sizeBytes
        return StreamSource(id: "download#\(item.id)", category: .mediaServers, providerID: "downloads", providerName: "Downloaded",
                            title: item.source?.title ?? item.sourceTitle, detail: item.source?.detail, filename: item.fileName,
                            location: .url(localURL(for: item), headers: [:]), traits: traits, segments: item.source?.segments ?? [])
    }

    private func update(_ id: String, _ change: (inout DownloadItem) -> Void) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[i])
    }

    private func save() {
        let snapshot = items
        let store = self.store
        delegateQueue.addOperation { store.save(snapshot, "downloads") }
    }

    var totalBytes: Int64 {
        items.filter { $0.state == .finished }.reduce(0) { total, item in
            let size = (try? FileManager.default.attributesOfItem(atPath: localURL(for: item).path)[.size] as? Int64) ?? 0
            return total + size
        }
    }
}

extension DownloadManager: URLSessionDownloadDelegate {
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let id = downloadTask.taskDescription else { return }
        let progress = totalBytesExpectedToWrite > 0 ? Double(totalBytesWritten) / Double(totalBytesExpectedToWrite) : 0
        guard progressThrottle.shouldPublish(id: id, progress: progress) else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.update(id) { item in
                // One last report can arrive after a pause.
                guard item.isUnderWay else { return }
                item.progress = progress
                item.attempt = nil
                if totalBytesExpectedToWrite > 0 { item.bytes = totalBytesExpectedToWrite }
            }
        }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let id = downloadTask.taskDescription else { return }
        progressThrottle.clear(id)
        // The temp file is deleted when this method returns, so move it synchronously off the main thread.
        let staging = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        try? FileManager.default.removeItem(at: staging)
        let moved = (try? FileManager.default.moveItem(at: location, to: staging)) != nil
        // URLSession hands over an error page (401, 404, 5xx) as if it were the file; don't keep that as a download.
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 200
        let finalURL = downloadTask.response?.url
        let head = try? FileHandle(forReadingFrom: staging)
        let begins = [UInt8]((try? head?.read(upToCount: 1024)) ?? Data())
        try? head?.close()
        let arrival = DownloadPolicy.arrival(firstBytes: begins)
        let size = (try? FileManager.default.attributesOfItem(atPath: staging.path)[.size] as? Int64) ?? 0
        let task = downloadTask.taskIdentifier
        settle { [weak self] in
            guard let self, let item = self.items.first(where: { $0.id == id }), self.owns(task, id) else {
                try? FileManager.default.removeItem(at: staging)
                return
            }
            self.tasks[id] = nil
            let expired = DownloadPolicy.isSlate(bytes: size, expected: item.source?.traits.sizeBytes, finalURL: finalURL) || arrival == .page
            guard (200..<300).contains(status), !expired else {
                try? FileManager.default.removeItem(at: staging)
                await self.carry(out: DownloadPolicy.afterStatus(expired ? 410 : status, attempt: item.attempt ?? 0, refreshed: item.refreshed == true), id)
                return
            }
            guard arrival != .playlist else {
                try? FileManager.default.removeItem(at: staging)
                return self.stop(id, "This source is a stream (HLS) and can't be saved. Pick a file source instead.")
            }
            let ext = (item.fileName as NSString).pathExtension
            let fileName = (item.fileName as NSString).deletingPathExtension + "." + DownloadPolicy.fileExtension(firstBytes: begins, named: ext)
            self.update(id) { $0.fileName = fileName }
            let destination = Self.directory(for: item.location ?? .files).appendingPathComponent(fileName)
            let finishedMove = await withCheckedContinuation { continuation in
                self.delegateQueue.addOperation {
                    try? FileManager.default.removeItem(at: destination)
                    let ok = moved && (try? FileManager.default.moveItem(at: staging, to: destination)) != nil
                    continuation.resume(returning: ok)
                }
            }
            self.store.remove(Self.resumeFile(id))
            if finishedMove {
                self.update(id) { $0.state = .finished; $0.progress = 1; $0.bytes = size > 0 ? size : $0.bytes; $0.attempt = nil; $0.refreshed = nil }
            } else {
                self.update(id) { $0.state = .failed; $0.error = "Couldn't save the file. Tap to try again." }
            }
            self.save()
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, let id = task.taskDescription else { return }
        progressThrottle.clear(id)
        let info = (error as NSError).userInfo
        let data = info[NSURLSessionDownloadTaskResumeData] as? Data
        // The system stopped it (the app was swiped away, or background refresh is off), not the viewer.
        let bySystem = info[NSURLErrorBackgroundTaskCancelledReasonKey] != nil
        let neverLeft = (error as? URLError)?.code == .unknown && task.response == nil && task.countOfBytesReceived == 0
        let number = task.taskIdentifier
        settle { [weak self] in
            guard let self, self.owns(number, id), let item = self.items.first(where: { $0.id == id }), item.isUnderWay else { return }
            if (error as? URLError)?.code == .cancelled, !bySystem { return }
            self.tasks[id] = nil
            if neverLeft, !self.carriesItself {
                self.carriesItself = true
                return self.begin(id)
            }
            self.keep(data, for: id)
            await self.carry(out: bySystem ? .tryAgain(after: 0) : DownloadPolicy.afterError(error, attempt: item.attempt ?? 0), id)
        }
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor [weak self] in
            self?.eventsDelivered = true
            self?.finishBackgroundEvents()
        }
    }

    /// Runs what a delegate call led to on the main actor, counted, so iOS isn't told the app is done before it is.
    nonisolated private func settle(_ work: @escaping @MainActor () async -> Void) {
        Task { @MainActor [weak self] in
            self?.settling += 1
            await work()
            self?.settling -= 1
        }
    }

    fileprivate func show(_ sample: [DownloadItem]) { items = sample }
    #if DEBUG
    func showForTests(_ sample: [DownloadItem]) { show(sample) }
    #endif

    /// Whether a report is about the attempt in hand: one from before a retry must not undo it. After a relaunch the task may
    /// not have been picked up yet.
    private func owns(_ task: Int, _ id: String) -> Bool { tasks[id].map { $0.taskIdentifier == task } ?? true }
}

extension DownloadManager {
    /// One download in each state, for the screenshot tour. Nothing is fetched or saved.
    func fillForTour(_ titles: [MediaItem]) {
        let states: [(DownloadItem.State, Double, String?)] = [
            (.downloading, 0.42, nil), (.paused, 0.68, nil), (.finished, 1, nil),
            (.failed, 0.15, "There isn't enough room for this file. Free up some space, then tap to carry on."),
        ]
        show(zip(titles, states).enumerated().map { index, pair in
            DownloadItem(id: "tour-\(index)", request: PlaybackRequest(item: pair.0), sourceTitle: "", remoteURL: URL(fileURLWithPath: "/dev/null"), headers: [:],
                         fileName: "", state: pair.1.0, progress: pair.1.1, bytes: 4_200_000_000, error: pair.1.2, createdAt: Date())
        })
    }
}

#if DEBUG && !os(tvOS)
extension AppModel {
    /// For the UI tests: the sample film and an episode saved for real, and another film waiting for Wi-Fi.
    func fillDownloadsForTests() async {
        guard let sample = DemoSourceProvider.matroskaSample else { return }
        let keys = [MediaKey(type: .movie, tmdbID: 693134), MediaKey(type: .show, tmdbID: 1396), MediaKey(type: .movie, tmdbID: 872585)]
        let titles = Dictionary(await hydrate(keys).compactMap { item in item.key.map { ($0, item) } }, uniquingKeysWith: { first, _ in first })
        let manager = DownloadManager.shared
        var items: [DownloadItem] = []
        for (key, episode, state, progress) in [(keys[0], nil, DownloadItem.State.finished, 1.0), (keys[1], 7, .finished, 1), (keys[2], nil, .downloading, 0.42)] {
            guard let title = titles[key] else { continue }
            let item = DownloadItem(id: "test-\(key.tmdbID)", request: PlaybackRequest(item: title, episode: episode.map { Episode(showTMDB: key.tmdbID, season: 3, number: $0, title: "One Minute") }),
                                    sourceTitle: "Marquee.Sample.720p.WEB-DL.DTS", remoteURL: sample, headers: [:], fileName: "UITest-\(key.tmdbID).mkv", state: state, progress: progress,
                                    bytes: 4_200_000_000, error: nil, createdAt: Date(), location: .appStorage)
            let file = manager.localURL(for: item)
            if state == .finished, !FileManager.default.fileExists(atPath: file.path) { try? FileManager.default.copyItem(at: sample, to: file) }
            items.append(item)
        }
        manager.showForTests(items)
        let offline = UserDefaults.standard.bool(forKey: "FlowPretendOffline")
        Connection.shared.pretend(offline: offline, metered: !offline)
    }
}
#endif

/// What can be done about a film's or an episode's download, for its menu: begin it, see how far it is, or remove it. One
/// that is saved is what Play plays, so the other sources get a way in here.
struct DownloadMenuItems: View {
    let item: MediaItem
    let episode: Episode?
    var download: (PlaybackRequest) -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        if let there = DownloadManager.shared.any(item, episode?.ref), there.state != .failed {
            if there.state == .finished {
                Button { Task { await model.showSources(for: item, episode: episode) } } label: { Label("Other Sources", systemImage: "rectangle.stack") }
                Button(role: .destructive) { DownloadManager.shared.remove(there) } label: { Label("Remove Download", systemImage: "trash") }
            } else {
                Button { model.navigate(to: .downloads) } label: {
                    Label((there.state == .paused ? "Download Paused" : "Downloading") + " · \(Int(there.progress * 100))%", systemImage: "arrow.down.circle.dotted")
                }
            }
        } else {
            Button { download(PlaybackRequest(item: item, episode: episode)) } label: { Label("Download", systemImage: "arrow.down.circle") }
        }
    }
}

struct DownloadsView: View {
    @Environment(AppModel.self) private var model
    @State private var manager = DownloadManager.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                BrowseHead("Downloads")
                if manager.items.isEmpty {
                    BrowseEmpty(title: "No Downloads",
                                message: "Tap the download button on a movie or episode to save it for offline viewing.")
                } else {
                    VStack(spacing: 0) {
                        ForEach(manager.items) { item in row(item) }
                    }
                    .padding(.horizontal, Theme.Space.rowGutter)
                }
            }
            .padding(.bottom, Theme.Space.xl)
        }
        .scrollIndicators(.hidden)
        .browsePage("Downloads")
    }

    private func row(_ item: DownloadItem) -> some View {
        HStack(spacing: 0) {
            Button {
                if item.state == .finished {
                    model.startPlayback(manager.localSource(for: item), request: item.request)
                } else if item.isUnderWay {
                    manager.pause(item)
                } else {
                    manager.resume(item)
                }
            } label: {
                HStack(spacing: Theme.Space.m) {
                    RowThumb(url: item.request.item.posterURL, fallbackURL: item.request.item.tmdbPosterURL, title: item.request.displayTitle,
                             width: 50 * Theme.scale, height: 75 * Theme.scale)
                    VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                        Text(item.request.displayTitle).font(Theme.Typeface.rowTitle).lineLimit(1)
                        switch item.state {
                        case .downloading, .queued:
                            RedBar(value: item.progress)
                            Text((Connection.shared.isOffline ? "Waiting for a connection · " : manager.waitsForWiFi ? "Waiting for Wi-Fi · " : "")
                                 + "\(Int(item.progress * 100))%" + (item.bytes.map { " of " + StreamParser.formatBytes($0) } ?? ""))
                                .font(Theme.Typeface.facts).rowInk(Theme.Palette.muted)
                        case .paused:
                            RedBar(value: item.progress)
                            Text("Paused at \(Int(item.progress * 100))%")
                                .font(Theme.Typeface.facts).rowInk(Theme.Palette.muted)
                        case .finished:
                            Text(item.bytes.map(StreamParser.formatBytes) ?? "Ready")
                                .font(Theme.Typeface.facts).rowInk(Theme.Palette.muted)
                        case .failed:
                            Text(item.error ?? "Failed. Tap to retry.")
                                .font(Theme.Typeface.caption).rowInk(Theme.Palette.warn).lineLimit(2)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
            .buttonStyle(BrowseRowStyle())
            .accessibilityHint(item.state == .finished ? "Plays" : item.isUnderWay ? "Pauses the download" : "Carries on with the download")
            #if !os(tvOS)
            Button { manager.cancel(item) } label: { Image(systemName: "trash") }
                .buttonStyle(QuietButtonStyle(square: true))
                .accessibilityLabel("Delete \(item.request.displayTitle)")
            #endif
        }
        .contextMenu {
            if item.isUnderWay {
                Button { manager.pause(item) } label: { Label("Pause", systemImage: "pause") }
            } else if item.state != .finished {
                Button { manager.resume(item) } label: { Label("Resume", systemImage: "arrow.down.circle") }
            }
            Button(role: .destructive) { manager.cancel(item) } label: { Label("Delete", systemImage: "trash") }
        }
    }
}
