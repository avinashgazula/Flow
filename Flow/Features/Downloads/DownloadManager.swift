import SwiftUI
import Observation
import FlowKit

struct DownloadItem: Codable, Identifiable, Hashable {
    enum State: String, Codable { case queued, downloading, finished, failed }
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
}

/// Background-capable file downloads for offline playback (iOS / macOS).
@MainActor
@Observable
final class DownloadManager: NSObject {
    static let shared = DownloadManager()

    private(set) var items: [DownloadItem] = []
    @ObservationIgnored private let store = JSONFileStore.applicationSupport("FlowDownloads")
    @ObservationIgnored private var tasks: [String: URLSessionDownloadTask] = [:]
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
    @ObservationIgnored private lazy var session: URLSession = {
        let config = URLSessionConfiguration.default
        config.allowsExpensiveNetworkAccess = true
        config.timeoutIntervalForResource = 60 * 60 * 12
        return URLSession(configuration: config, delegate: self, delegateQueue: delegateQueue)
    }()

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
        // Anything interrupted by quitting is marked failed so it can be retried.
        for i in items.indices where items[i].state == .downloading || items[i].state == .queued {
            items[i].state = .failed
            items[i].error = "Interrupted"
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
        let ext = url.pathExtension.isEmpty ? "mp4" : url.pathExtension
        let safeTitle = request.displayTitle.replacingOccurrences(of: "[^A-Za-z0-9 ._-]", with: "", options: .regularExpression)
        let item = DownloadItem(id: UUID().uuidString, request: request, sourceTitle: source.providerName, remoteURL: url, headers: source.location.headers,
                                fileName: "\(safeTitle)-\(UUID().uuidString.prefix(6)).\(ext)", state: .queued, progress: 0, bytes: source.traits.sizeBytes, error: nil, createdAt: Date(), location: location)
        items.insert(item, at: 0)
        resume(item)
        save()
        return nil
    }

    func resume(_ item: DownloadItem) {
        var request = URLRequest(url: item.remoteURL)
        for (k, v) in item.headers { request.setValue(v, forHTTPHeaderField: k) }
        let task = session.downloadTask(with: request)
        task.taskDescription = item.id
        tasks[item.id] = task
        update(item.id) { $0.state = .downloading; $0.error = nil }
        task.resume()
    }

    func cancel(_ item: DownloadItem) {
        tasks[item.id]?.cancel()
        tasks[item.id] = nil
        remove(item)
    }

    func remove(_ item: DownloadItem) {
        try? FileManager.default.removeItem(at: localURL(for: item))
        items.removeAll { $0.id == item.id }
        save()
    }

    func finished(for request: PlaybackRequest) -> DownloadItem? {
        items.first { $0.request.id == request.id && $0.state == .finished }
    }

    /// A playable source pointing at the downloaded file.
    func localSource(for item: DownloadItem) -> StreamSource {
        StreamSource(id: "download#\(item.id)", category: .mediaServers, providerID: "downloads", providerName: "Downloaded",
                     title: item.sourceTitle, filename: item.fileName, location: .url(localURL(for: item), headers: [:]))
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
                item.progress = progress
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
        Task { @MainActor [weak self] in
            guard let self else {
                try? FileManager.default.removeItem(at: staging)
                return
            }
            guard let item = self.items.first(where: { $0.id == id }) else {
                try? FileManager.default.removeItem(at: staging)
                return
            }
            guard (200..<300).contains(status) else {
                try? FileManager.default.removeItem(at: staging)
                self.update(id) { $0.state = .failed; $0.error = "The server responded with status \(status)." }
                self.tasks[id] = nil
                self.save()
                return
            }
            let destination = self.localURL(for: item)
            let finishedMove = await withCheckedContinuation { continuation in
                self.delegateQueue.addOperation {
                    try? FileManager.default.removeItem(at: destination)
                    let ok = moved && (try? FileManager.default.moveItem(at: staging, to: destination)) != nil
                    continuation.resume(returning: ok)
                }
            }
            if finishedMove {
                self.update(id) { $0.state = .finished; $0.progress = 1 }
            } else {
                self.update(id) { $0.state = .failed; $0.error = "Couldn't save the file." }
            }
            self.tasks[id] = nil
            self.save()
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, let id = task.taskDescription else { return }
        progressThrottle.clear(id)
        let message = error.localizedDescription
        Task { @MainActor [weak self] in
            guard let self else { return }
            if (error as? URLError)?.code == .cancelled { return }
            self.update(id) { $0.state = .failed; $0.error = message }
            self.tasks[id] = nil
            self.save()
        }
    }
}

struct DownloadsView: View {
    @Environment(AppModel.self) private var model
    @State private var manager = DownloadManager.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                BrowseHead("Downloads", note: savedNote)
                if model.settings.downloads.deleteWatchedDownloads || model.settings.downloads.downloadNextEpisode {
                    Text(smartDownloadsNote)
                        .font(Theme.Typeface.reading)
                        .foregroundStyle(Theme.Palette.muted)
                        .padding(.horizontal, Theme.Space.gutter)
                }
                if manager.items.isEmpty {
                    BrowseEmpty(title: "No Downloads",
                                message: "Tap the download button on a movie or episode to save it for offline viewing.")
                } else {
                    VStack(spacing: 0) {
                        ForEach(manager.items) { item in row(item) }
                    }
                    .padding(.horizontal, Theme.Space.gutter)
                }
            }
            .padding(.bottom, Theme.Space.xl)
        }
        .scrollIndicators(.hidden)
        .browsePage("Downloads")
    }

    private var savedNote: String? {
        let saved = manager.items.filter { $0.state == .finished }.count
        return manager.items.isEmpty ? nil : "\(saved) saved"
    }

    private func row(_ item: DownloadItem) -> some View {
        HStack(spacing: 0) {
            Button {
                if item.state == .finished {
                    model.startPlayback(manager.localSource(for: item), request: item.request)
                } else if item.state == .failed {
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
                            Text("\(Int(item.progress * 100))%" + (item.bytes.map { " of " + StreamParser.formatBytes($0) } ?? ""))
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
                    if item.state == .finished {
                        Image(systemName: "play.fill").rowInk(Theme.Palette.fg).accessibilityHidden(true)
                    }
                }
            }
            .buttonStyle(BrowseRowStyle(ruled: false))
            #if !os(tvOS)
            Button { manager.cancel(item) } label: { Image(systemName: "trash") }
                .buttonStyle(QuietButtonStyle(square: true))
                .accessibilityLabel("Delete \(item.request.displayTitle)")
            #endif
        }
        .ruledRow()
        .contextMenu {
            Button(role: .destructive) { manager.cancel(item) } label: { Label("Delete", systemImage: "trash") }
        }
    }

    private var smartDownloadsNote: String {
        let settings = model.settings.downloads
        switch (settings.deleteWatchedDownloads, settings.downloadNextEpisode) {
        case (true, true): return "Watched episodes are removed and the next one downloads automatically."
        case (true, false): return "Watched episodes are removed."
        default: return "The next episode downloads when you finish one."
        }
    }
}
