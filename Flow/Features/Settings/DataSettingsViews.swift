import SwiftUI
import UniformTypeIdentifiers
import FlowKit

struct DataStorageView: View {
    @Environment(AppModel.self) private var model
    @State private var cloudStatus: CloudSyncStatus?
    @State private var cacheBytes: Int64 = 0
    @State private var downloadBytes: Int64 = 0
    @State private var exportURL: URL?
    @State private var confirmClear: ClearAction?
    #if !os(tvOS)
    @State private var showImporter = false
    @State private var pendingBackup: LibraryBackup.Parsed?
    @State private var importError: String?
    #endif

    enum ClearAction: String, Identifiable {
        case trakt, rewatches, shuffle, progress, resetCloud, allCache, cloud, downloads, tracking
        var id: String { rawValue }
        var title: String {
            switch self {
            case .trakt: return "Clear Trakt Cache"
            case .rewatches: return "Clear Rewatches"
            case .shuffle: return "Clear Shuffle History"
            case .progress: return "Reset Playback Progress"
            case .resetCloud: return "Reset iCloud Copy"
            case .allCache: return "Clear All Cache"
            case .cloud: return "Erase iCloud Data"
            case .downloads: return "Delete All Downloads"
            case .tracking: return "Delete All Tracking Data"
            }
        }
        var message: String? {
            switch self {
            case .progress: return "Clears the resume positions saved on this device."
            case .resetCloud: return "Deletes the iCloud copy and uploads this device's in its place."
            case .tracking: return "Erases your on-device watch history, watchlist, favourites, resume positions and rewatches, including the iCloud copy. This can't be undone."
            default: return nil
            }
        }
    }

    var body: some View {
        @Bindable var model = model
        FilmList {
            Section {
                Toggle("iCloud Sync", isOn: $model.settings.sync.iCloudEnabled)
                if model.settings.sync.iCloudEnabled {
                    if let cloudStatus {
                        ForEach(cloudStatus.rows) { row in
                            statusRow(row.domain.title, health: row.health, detail: detail(row))
                        }
                        statusRow("iCloud Storage", health: cloudStatus.storageHealth,
                                  detail: "\(ByteCountFormatter.string(fromByteCount: Int64(cloudStatus.usedBytes), countStyle: .file)) of 1 MB")
                    }
                    Button { model.pushToCloud(); refresh() } label: { Text("Push to iCloud") }
                    Button { model.pullFromCloud(); refresh() } label: { Text("Pull from iCloud") }
                    if let last = model.settings.sync.lastCloudSync {
                        LabeledContent("Last Synced") { Text(last, style: .relative) + Text(" ago") }
                    }
                }
            } header: {
                FilmSectionHeader("iCloud")
            } footer: { FilmFooter {
                Text("Keeps playback progress, settings, rewatch state, shuffle history and your on-device watchlist, watch history and favourites the same on all your devices. Anything you remove stays removed everywhere. Builds installed without a developer account can't use iCloud: Marquee Sync (in Settings) shares your keys, \(Distribution.app.offersAddons ? "add-ons, " : "")servers, Seerr connection, followed teams and playback preferences through your own Worker instead.")
            } }

            Section {
                Button { confirmClear = .trakt } label: { Text("Clear Trakt Cache") }
                Button { confirmClear = .rewatches } label: { Text("Clear Rewatches") }
                Button { confirmClear = .shuffle } label: { Text("Clear Shuffle History") }
                Button(role: .destructiveRow) { confirmClear = .progress } label: {
                    LabeledContent {
                        Text(progressCount == 1 ? "1 item" : "\(progressCount) items").foregroundStyle(Theme.Palette.red)
                    } label: {
                        Text("Reset Playback Progress")
                    }
                }
            } header: {
                FilmSectionHeader("Cache")
            } footer: { FilmFooter {
                Text("Clearing the Trakt cache re-fetches your watchlist, history and progress from Trakt.")
            } }

            Section {
                if model.settings.sync.iCloudEnabled {
                    Button { model.pullFromCloud(); refresh() } label: { Text("Re-download from iCloud") }
                    Button { confirmClear = .resetCloud } label: { Text("Reset iCloud Copy") }
                }
                #if !os(tvOS)
                if let exportURL {
                    ShareLink(item: exportURL) { Text("Export Tracking Data") }
                }
                Button { showImporter = true } label: { Text("Import Tracking Data") }
                .confirmationDialog("Import Tracking Data", isPresented: Binding(get: { pendingBackup != nil }, set: { if !$0 { pendingBackup = nil } }), titleVisibility: .visible) {
                    Button("Import") {
                        if let parsed = pendingBackup { Task { await model.restoreTrackingData(parsed); refresh() } }
                        pendingBackup = nil
                    }
                    Button("Cancel", role: .cancel) { pendingBackup = nil }
                } message: {
                    if let pendingBackup {
                        Text("Adds \(pendingBackup.counts.summary) to this device. Nothing already here is removed; where a title is in both, the newer entry replaces the older one.")
                    }
                }
                #endif
            } header: {
                FilmSectionHeader("On-Device Tracking")
            } footer: { FilmFooter {
                Text((model.settings.sync.iCloudEnabled ? "Re-download reads the whole iCloud copy and merges anything missing into this device. Reset replaces the iCloud copy with this device's. " : "")
                     + "Export saves your watch history, watchlist, favourites, resume positions and rewatches as a JSON file. Import reads that file, or the library part of a Marquee website backup, and adds it to what is on this device: nothing here is removed, and where both have the same title the newer entry wins.")
            } }

            Section {
                Toggle("Share Diagnostics", isOn: $model.settings.general.shareDiagnostics)
            } header: {
                FilmSectionHeader("Diagnostics")
            } footer: { FilmFooter {
                Text("Sends crashes, freezes, dropped frames and playback trouble from all your devices to your Marquee Account's server, so problems can be found and fixed. Reports hold timings, error codes, the kind of screen and the device model. They never say what you watch, where it comes from or whose account it is."
                     + (model.account == nil ? " Log in to a Marquee Account to send them." : ""))
            } }

            if Platform.supportsDownloads {
                Section {
                    LabeledContent("Storage Used", value: ByteCountFormatter.string(fromByteCount: downloadBytes, countStyle: .file))
                    #if os(iOS)
                    FilmPicker("Download Location", selection: $model.settings.downloads.location) {
                        ForEach(DownloadLocation.allCases) { Text($0.title).tag($0) }
                    }
                    #endif
                    Toggle("Download on Cellular", isOn: $model.settings.downloads.usesCellular)
                    NavigationLink(value: Route.downloads) { Text("Manage Downloads") }
                } header: {
                    FilmSectionHeader("Downloads")
                } footer: { FilmFooter {
                    #if os(iOS)
                    Text("Downloads wait for Wi-Fi unless Download on Cellular is on. That covers mobile data and personal hotspots.\n\nFiles App keeps downloads in Marquee's folder in the Files app, so you can copy them off this device. App Storage keeps them inside Marquee and out of backups. Downloads already saved stay where they are.")
                    #else
                    Text("Downloads are saved for watching offline. They wait for Wi-Fi or a cable unless Download on Cellular is on, which allows a personal hotspot too.")
                    #endif
                } }

                Section {
                    FilmPicker("Movies", selection: $model.settings.downloads.movieLimitGB) {
                        ForEach(Self.sizeLimits, id: \.self) { Text(Self.limitTitle($0)).tag($0) }
                    }
                    FilmPicker("TV Episodes", selection: $model.settings.downloads.episodeLimitGB) {
                        ForEach(Self.sizeLimits, id: \.self) { Text(Self.limitTitle($0)).tag($0) }
                    }
                    FilmPicker("Resolution", selection: $model.settings.downloads.resolution) {
                        ForEach(Self.resolutions) { Text($0 == .unknown ? "Highest Available" : $0.label).tag($0) }
                    }
                    Toggle("Download Automatically", isOn: $model.settings.downloads.downloadAutomatically)
                } header: {
                    FilmSectionHeader("Download Limits")
                } footer: { FilmFooter {
                    Text("Applies to downloads only: playing still offers every source. With Download Automatically on, Download takes the best source within these limits, in your source order, and the source list opens only when nothing fits. Sources that don't report their size or resolution aren't picked automatically.")
                } }

                Section {
                    Toggle("Delete Watched Episodes", isOn: $model.settings.downloads.deleteWatchedDownloads)
                    Toggle("Download Next Episode", isOn: $model.settings.downloads.downloadNextEpisode)
                } header: {
                    FilmSectionHeader("Smart Downloads")
                } footer: { FilmFooter {
                    Text("These apply to episodes you've downloaded. Delete Watched Episodes removes a download once you've watched it to the end. Download Next Episode then saves the next episode that has aired, within the download limits above; when no source fits, it tells you instead of opening the source list.")
                } }
            }

            Section {
                NavigationLink(value: Route.settings(.shareSetup)) { Text("Share Setup") }
                NavigationLink(value: Route.settings(.importSetup)) { Text("Import Setup") }
            } header: {
                FilmSectionHeader("Setup & Backup")
            }

            Section {
                Button(role: .destructiveRow) { confirmClear = .allCache } label: {
                    LabeledContent { Text(ByteCountFormatter.string(fromByteCount: cacheBytes, countStyle: .file)) } label: {
                        Text("Clear All Cache")
                    }
                }
                if Platform.supportsDownloads {
                    Button(role: .destructiveRow) { confirmClear = .downloads } label: { Text("Delete All Downloads") }
                }
                Button(role: .destructiveRow) { confirmClear = .cloud } label: { Text("Erase iCloud Data") }
                Button(role: .destructiveRow) { confirmClear = .tracking } label: { Text("Delete All Tracking Data") }
            } header: {
                FilmSectionHeader("Danger Zone")
            } footer: { FilmFooter {
                Text("Clearing the cache removes temporary files. Marquee downloads them again as needed. Delete All Tracking Data permanently erases history, watchlists, favourites, progress and rewatches from this device and iCloud.")
            } }
        }
        .onAppear { refresh() }
        #if !os(tvOS)
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json, .plainText]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                pendingBackup = try LibraryBackup.parse(try Data(contentsOf: url))
            } catch let error as LibraryBackup.ParseError {
                importError = error.errorDescription
            } catch {
                importError = "Couldn't read that file. Check that it's still there, then try again."
            }
        }
        .alert("Couldn't Import", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button("OK", role: .cancel) { importError = nil }
        } message: {
            Text(importError ?? "")
        }
        #endif
        // Background pushes and pulls move the counts too.
        .onChange(of: model.settings.sync.lastCloudSync) { refresh() }
        .confirmationDialog(confirmClear?.title ?? "", isPresented: Binding(get: { confirmClear != nil }, set: { if !$0 { confirmClear = nil } }), titleVisibility: .visible) {
            Button(confirmClear?.title ?? "Clear", role: .destructive) { perform(confirmClear) }
            Button("Cancel", role: .cancel) {}
        } message: {
            if let message = confirmClear?.message { Text(message) }
        }
    }

    private static let sizeLimits: [Double?] = [nil, 2, 5, 10, 20, 40]
    private static let resolutions: [VideoResolution] = [.unknown, .uhd4k, .hd1080, .hd720]

    private static func limitTitle(_ gb: Double?) -> String {
        gb.map { "\(Int($0)) GB" } ?? "No Limit"
    }

    private var progressCount: Int { model.localLibrary.progress.count }

    /// Green when local and cloud agree, yellow when they differ or the store is nearly full, red on a failed write or a full store.
    private func statusRow(_ title: String, health: CloudSyncStatus.Health, detail: String) -> some View {
        let color: Color = health == .synced ? .green : (health == .warning ? .yellow : .red)
        let symbol = health == .synced ? "checkmark.circle" : (health == .warning ? "exclamationmark.triangle" : "xmark.circle")
        return HStack {
            Image(systemName: symbol).foregroundStyle(color)
            Text(title).foregroundStyle(color)
            Spacer()
            Text(detail).font(Theme.Typeface.caption).foregroundStyle(Theme.Palette.muted)
        }
        .accessibilityElement(children: .combine)
    }

    private func detail(_ row: CloudSyncStatus.Row) -> String {
        let cloud = row.cloudCount.map { "\($0) cloud" } ?? "—"
        if row.domain == .playbackProgress && model.settings.account.tracker != .local {
            return "\(row.localCount) local · via \(model.settings.account.tracker.displayName)"
        }
        return "\(row.localCount) local · \(cloud)"
    }

    private func refresh() {
        cloudStatus = model.cloud.syncStatus(settings: model.settings, library: model.localLibrary, writeFailed: model.cloudWriteFailed)
        cacheBytes = JSONFileStore.caches("FlowResponses").sizeInBytes + JSONFileStore.caches("FlowMatroskaHeaders").sizeInBytes + Int64(URLCache.shared.currentDiskUsage)
        downloadBytes = DownloadManager.shared.totalBytes
        exportURL = model.exportTrackingData()
    }

    private func perform(_ action: ClearAction?) {
        guard let action else { return }
        Task {
            switch action {
            case .trakt: await model.clearTrackerCache()
            case .rewatches: await model.clearRewatches()
            case .shuffle: await model.clearShuffleHistory()
            case .progress: await model.resetPlaybackProgress()
            case .resetCloud: model.resetCloudCopy()
            case .allCache: await model.clearAllCaches()
            case .cloud:
                model.cloud.clear()
                model.showToast("iCloud data erased")
            case .downloads:
                for item in DownloadManager.shared.items { DownloadManager.shared.remove(item) }
                model.showToast("Downloads deleted")
            case .tracking: await model.deleteAllTrackingData()
            }
            refresh()
        }
    }
}

struct ShareSetupView: View {
    @Environment(AppModel.self) private var model
    @State private var includeSecrets = false
    @State private var link = ""
    @State private var fileURL: URL?

    var body: some View {
        FilmForm {
            Section {
                Toggle("Include API Keys & Passwords", isOn: $includeSecrets)
            } footer: { FilmFooter {
                Text("Exports every setting — shelves, sources, \(Distribution.app.offersAddons ? "add-ons, " : "")servers, IPTV providers. Leave keys out when sharing with someone else. Tracker sign-ins are never exported.")
            } }
            if let qr = QRCode.image(for: link), link.count < 2800 {
                Section(film: "Scan on another device") {
                    qr.interpolation(.none).resizable().scaledToFit().frame(maxWidth: 280).padding(Theme.Space.s)
                        .background(.white, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
                        .frame(maxWidth: .infinity)
                }
            } else {
                Section { Text("Your setup is too large for a QR code — share the file or link instead.").foregroundStyle(Theme.Palette.muted) }
            }
            #if !os(tvOS)
            Section {
                if let fileURL {
                    ShareLink(item: fileURL) { Text("Share Setup File") }
                }
                ShareLink(item: link) { Text("Share Setup Link") }
                Button { Platform.copyToPasteboard(link) ; model.showToast("Copied") } label: { Text("Copy Link") }
            }
            #endif
        }
        .task(id: includeSecrets) { build() }
    }

    private func build() {
        link = (try? SetupShare.exportLink(settings: model.settings, credentials: model.credentials, includeSecrets: includeSecrets)) ?? ""
        if let data = try? SetupShare.export(settings: model.settings, credentials: model.credentials, includeSecrets: includeSecrets) {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("Marquee Setup.json")
            try? data.write(to: url, options: .atomic)
            fileURL = url
        }
    }
}

struct ImportSetupView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var bundle: SetupBundle?
    @State private var error: String?
    @State private var showImporter = false

    var body: some View {
        FilmForm {
            Section {
                TextField("Setup link or JSON", text: $text, prompt: Text("Marquee setup link"), axis: .vertical)
                    .lineLimit(1...6)
                    .autocorrectionDisabled()
                #if !os(tvOS)
                Button("Paste") { text = Platform.pasteboardString() ?? "" }
                Button("Choose File…") { showImporter = true }
                #endif
                Button("Read Setup") { parse(Data(text.utf8)) }.disabled(text.isEmpty)
            } footer: { FilmFooter {
                Text("Paste a link from Share Setup, scan its QR code with your camera, or pick an exported file.")
            } }
            if let error { Section { Text(error).foregroundStyle(Theme.Palette.red) } }
            if let bundle {
                Section(film: "This setup contains") {
                    LabeledContent("Shelves", value: "\(bundle.settings.shelves.count)")
                    LabeledContent("Media Servers", value: "\(bundle.settings.mediaServers.servers.count)")
                    LabeledContent("WebDAV Shares", value: "\(bundle.settings.webDAV.count)")
                    LabeledContent("IPTV Providers", value: "\(bundle.settings.liveTV.providers.count)")
                    if Distribution.app.offersAddons { LabeledContent("Stream Add-ons", value: "\(bundle.settings.sources.addons.count)") }
                    LabeledContent("API Keys", value: bundle.credentials == nil ? "Not included" : "Included")
                    LabeledContent("Exported", value: bundle.exportedAt.formatted(date: .abbreviated, time: .shortened))
                }
                Section {
                    Button("Import and Replace My Setup") { apply(bundle) }
                        .buttonStyle(PrimaryButtonStyle())
                } footer: { FilmFooter {
                    Text("Keys, tokens and passwords already on this device are kept unless the import includes new ones.")
                } }
            }
        }
        .flowPageTitle("Import Setup")
        .onAppear {
            if let pending = model.pendingImport {
                text = pending
                parse(Data(pending.utf8))
            }
        }
        #if !os(tvOS)
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json, .plainText]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url) { parse(data) }
        }
        #endif
    }

    private func parse(_ data: Data) {
        do {
            bundle = try SetupShare.importBundle(data)
            error = nil
        } catch {
            bundle = nil
            self.error = "That isn't a Marquee setup."
        }
    }

    private func apply(_ bundle: SetupBundle) {
        let (settings, credentials) = SetupShare.apply(bundle, to: model.settings, credentials: model.credentials)
        model.credentials = credentials
        model.settings = settings
        model.pendingImport = nil
        model.showToast("Setup imported")
        dismiss()
    }
}
