#if DEBUG
import SwiftUI
import AVFoundation
import AVKit
import FlowKit
import FlowDecoders
import Darwin

/// Puts the player through the files of the library that is signed in, one of each kind it holds, and the scenarios around
/// them (`-FlowPlayerCheck YES`, debug builds). What the library has no file for is reported as not tested. Each check waits on the player's real state and records PASS or FAIL
/// with what it saw, in `$FLOW_CHECK_FILE` (default: the temp directory's flow-player-check.log).
/// Each screen worth looking at writes "index:name" to `$FLOW_CHECK_FILE.step`, as the tour does,
/// so a script can screenshot it. scripts/player-check.sh runs it, and CI gates on it.
///
/// It marks titles watched and saves places, so it runs only where that can't reach anyone's history: on Jellyfin's
/// public demo server (`-FlowTestServer YES`), or read-only (`-FlowReadOnly YES`, or the test copy, which always is).
///
/// Every scenario has a time limit, so a player that hangs is a FAIL line and not a stuck run. Scenarios marked
/// "[network]" get one retry, and a second failure says so in its reason.
@MainActor
enum PlayerCheck {
    static var isRequested: Bool { UserDefaults.standard.bool(forKey: "FlowPlayerCheck") }

    private static var logURL: URL {
        ProcessInfo.processInfo.environment["FLOW_CHECK_FILE"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("flow-player-check.log")
    }
    private static var stepURL: URL { logURL.appendingPathExtension("step") }
    private static var passed = 0
    private static var failed = 0
    private static var untested = 0
    private static var shot = 0
    /// While the first attempt of a network scenario runs, its lines wait here: they are written only if it passes.
    private static var held: [String]?
    /// The retry of a network scenario is running: a failure in it is not put down to a flaky first try.
    private static var retrying = false
    private static var activeModel: AppModel?

    private final class Done { var value = false }

    private struct FormatFixture: Decodable {
        var url: URL
        var title: String
        var filename: String? = nil
        var headers: [String: String]? = nil
        var category: SourceCategory? = nil
        var audioOnly: Bool? = nil
        var requireAudio: Bool? = nil
        var seekSeconds: Double? = nil
        var seekPositions: [Double]? = nil
        var nativeSeekRequired: Bool? = nil
        var seekUsingChapters: Bool? = nil
        /// The app has no decoder for the picture, and has to say so.
        var noPicture: Bool? = nil
        var resumeSeconds: Double? = nil
        var playerEngine: PlayerEngine? = nil
        var askBeforeResume: Bool? = nil
        var expectsBufferedMovie: Bool? = nil
        var maximumStartupSeconds: Double? = nil
        var minimumDurationSeconds: Double? = nil
    }

    static func run(_ model: AppModel) async {
        try? "".write(to: logURL, atomically: true, encoding: .utf8)
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        activeModel = model
        #if os(tvOS)
        if ProcessInfo.processInfo.environment["FLOW_CHECK_COLD_START"] == "1" {
            PlaybackSession.clearPlaybackCheckHDRRoutes()
            await MatroskaHeaderCache.shared.clear()
        }
        #endif
        guard AppModel.usesTestServer || WriteGuard.isOn else {
            record(false, "setup", "this library is someone's own: add -FlowTestServer YES or -FlowReadOnly YES"); finish(); return
        }
        guard let (movie, listed, files) = await library(model) else {
            record(false, "setup", "no film with a playable file in this library"); finish(); return
        }
        #if targetEnvironment(simulator)
        // Apple's player has no HDR picture in the simulator and hands such a file on, which says nothing about a device. The
        // scenarios that follow what it does are given one it can show; the streams are all played, as they come.
        let sources = listed.filter { $0.traits.hdr.isEmpty } + listed.filter { !$0.traits.hdr.isEmpty }
        #else
        let sources = listed
        #endif
        line("Film: \(movie.item.title). Files: " + files.map { kind($0.source) }.joined(separator: "; "))

        // FLOW_CHECK_ONLY=episodes,resume runs just those.
        let only = Set((ProcessInfo.processInfo.environment["FLOW_CHECK_ONLY"] ?? "").split(separator: ",").map(String.init))
        func wants(_ name: String) -> Bool { only.isEmpty || only.contains(name) }
        let audioFixture = ProcessInfo.processInfo.environment["FLOW_CHECK_AUDIO_FIXTURE"]
        if wants("audio-quality") && (audioFixture != nil || only.contains("audio-quality")) {
            await scenario("audio-quality", timeout: 90) {
                guard let path = audioFixture, !path.isEmpty else {
                    record(false, "audio quality", "Set FLOW_CHECK_AUDIO_FIXTURE from scripts/audio-quality-check.sh")
                    return
                }
                do {
                    let results = try await AudioQualityCheck.run(fixture: URL(fileURLWithPath: path))
                    for result in results { record(result.passed, "audio quality", result.detail) }
                } catch {
                    record(false, "audio quality", "Could not measure the generated reference track")
                }
            }
        }
        if wants("streams") {
            // FLOW_CHECK_STREAMS=1,12 plays just those again, by the numbers the last run gave them.
            let chosen = Set((ProcessInfo.processInfo.environment["FLOW_CHECK_STREAMS"] ?? "").split(separator: ",").compactMap { Int($0) })
            for (index, file) in files.enumerated() where chosen.isEmpty || chosen.contains(index + 1) {
                await scenario("stream \(index + 1)", network: isNetwork(file.source), timeout: 150) { await checkStream(file.source, request: file.request, model: model) }
            }
        }
        // Only when it is named: it measures, and passes or fails nothing.
        if only.contains("starts") { await scenario("starts", timeout: 900) { await measureStarts(files, model: model) } }
        if only.contains("pagestarts") { await scenario("pagestarts", timeout: 600) { await measurePageStarts(files, model: model) } }
        if wants("formats") {
            let environment = ProcessInfo.processInfo.environment
            let fixtures = formatFixtures(environment)
            let seconds = min(600, max(2, Int(environment["FLOW_CHECK_FORMAT_SECONDS"] ?? "") ?? 2))
            await scenario("formats", timeout: 150 + Double(fixtures.count * (seconds + 90))) {
                await checkCompatibility(model: model, fixtures: fixtures, observationSeconds: seconds)
            }
        }
        // Needs files with subtitles, named in FLOW_CHECK_FORMAT_URLS: a screenshot of each look, on each of them.
        if only.contains("subtitlelook") {
            await scenario("subtitlelook", timeout: 300) {
                await checkSubtitleLook(model: model, fixtures: formatFixtures(ProcessInfo.processInfo.environment))
            }
        }
        if wants("avi") { await scenario("avi", timeout: 60) { await checkAVI(sources, request: movie, model: model) } }
        if wants("audio") { await scenario("audio", timeout: 120) { await checkDecodedAudio(sources, request: movie, model: model) } }
        if wants("apple") { await scenario("apple", timeout: 120) { await checkApple(sources, request: movie, model: model) } }
        if wants("auth") { await scenario("auth", timeout: 120) { await checkSignedInServer(sources, request: movie, model: model) } }
        if wants("universal") { await scenario("universal", timeout: 150) { await checkUniversal(sources, request: movie, model: model) } }
        if wants("engines") { await scenario("engines", timeout: 300) { await checkEngineSwitch(sources, request: movie, model: model) } }
        if wants("staleresume") { await scenario("staleresume", timeout: 120) { await checkStaleResume(sources, request: movie, model: model) } }
        if wants("close") { await scenario("close", timeout: 120) { await checkCloseMidLoad(sources, request: movie, model: model) } }
        #if os(tvOS)
        if wants("next") { await scenario("next", timeout: 90) { await checkChoosingWhileClosing(sources, request: movie, model: model) } }
        #endif
        if wants("reopen") { await scenario("reopen", timeout: 300) { await checkReopenAfterBuiltIn(sources, request: movie, model: model) } }
        if wants("missing") { await scenario("missing", timeout: 150) { await checkMissingFile(sources, request: movie, model: model) } }
        if wants("switch") { await scenario("switch", network: true, timeout: 120) { await checkSwitchingSource(sources, request: movie, model: model) } }
        if wants("rapid") { await scenario("rapid", timeout: 240) { await checkRapidSwitching(sources, request: movie, model: model) } }
        #if !os(macOS)
        if wants("call") { await scenario("call", timeout: 120) { await checkInterruptions(sources, request: movie, model: model) } }
        #endif
        #if os(iOS)
        if wants("pip") { await scenario("pip", timeout: 120) { await checkPictureInPicture(sources, request: movie, model: model) } }
        #endif
        if wants("intro") { await scenario("intro", network: true, timeout: 90) { await checkSkipIntro(sources[0], request: movie, model: model) } }
        if wants("replacement") {
            await scenario("replacement", timeout: 120) { await checkFailedReplacement(sources, request: movie, model: model) }
        }
        if wants("tracking") { await scenario("tracking", timeout: 60) { await checkTrackingOffline(model: model) } }
        if wants("lookup") { await scenario("lookup", timeout: 180) { await checkSlowLookup(sources, request: movie, model: model) } }
        if wants("fallback") { await scenario("fallback", network: true, timeout: 120) { await checkFallback(sources[0], request: movie, model: model) } }
        if let server = ProcessInfo.processInfo.environment["FLOW_CHECK_DOWNLOADS"].flatMap(URL.init(string:)), wants("slow") {
            await scenario("slow", timeout: 180) { await checkSlowSource(server, sources, request: movie, model: model) }
        }
        #if !os(tvOS)
        // Needs scripts/download-check.py running: FLOW_CHECK_DOWNLOADS is its address.
        if let server = ProcessInfo.processInfo.environment["FLOW_CHECK_DOWNLOADS"].flatMap(URL.init(string:)) {
            if wants("downloads") { await scenario("downloads", timeout: 240) { await checkDownloads(server, request: movie) } }
            if wants("saved") { await scenario("saved", timeout: 180) { await checkPlayingSaved(server, request: movie, model: model) } }
            // Two runs of the app: the first starts a download and is closed, the second finds the file. Only a signed copy
            // can do it, so each runs only when it is named.
            if only.contains("downloads-leave") { await scenario("downloads-leave", timeout: 60) { await checkLeavingADownload(server, request: movie) } }
            if only.contains("downloads-return") { await scenario("downloads-return", timeout: 60) { await checkReturningToADownload() } }
        }
        #endif
        if wants("failure") { await scenario("failure", timeout: 120) { await checkFailure(request: movie, model: model) } }
        if wants("episodes") { await scenario("episodes", network: true, timeout: 240) { await checkEpisodes(model: model) } }
        if wants("resume") { await scenario("resume", network: true, timeout: 120) { await checkResumePrompt(sources[0], request: movie, model: model) } }
        if wants("resumeinside") { await scenario("resumeinside", network: true, timeout: 240) { await checkResumeInside(sources[0], request: movie, model: model) } }
        if wants("lastsource") { await scenario("lastsource", network: true, timeout: 90) { await checkLastSource(model, request: movie) } }
        if wants("panels") { await scenario("panels", network: true, timeout: 90) { await checkPanels(sources[0], request: movie, model: model) } }
        model.activePlayback?.stop()
        finish()
    }

    // MARK: The library's files

    /// What makes a file worth testing beside another: how it is packed, its picture, its sound and its subtitles.
    private static func kind(_ source: StreamSource) -> String {
        guard let url = source.location.playableURL else { return "none" }
        let ending = [source.filename.map { ($0 as NSString).pathExtension }, url.pathExtension].compactMap { $0?.nonEmpty }.first ?? "?"
        let traits = source.traits
        // A link can end in a long code after a dot, which is no kind of file.
        return ([ending.count > 4 ? "?" : ending.lowercased(), "\(source.category)"] + [traits.videoCodec].compactMap { $0 } + traits.hdr + [traits.audioCodec].compactMap { $0 }).joined(separator: " ")
    }

    /// The film most of the check plays, with its files, and one of each kind of file among the library's first films and
    /// its first show. `FLOW_CHECK_FILM` names other titles by their TMDB numbers: 603,238,show1396.
    private static func library(_ model: AppModel) async -> (PlaybackRequest, [StreamSource], [(source: StreamSource, request: PlaybackRequest)])? {
        var titles: [MediaItem] = []
        for name in (ProcessInfo.processInfo.environment["FLOW_CHECK_FILM"] ?? "").split(separator: ",") {
            let isShow = name.hasPrefix("show")
            guard let id = Int(isShow ? name.dropFirst(4) : name) else { continue }
            titles.append(MediaItem(type: isShow ? .show : .movie, ids: ExternalIDs(tmdb: id), title: "\(isShow ? "Show" : "Film") \(id)"))
        }
        for server in model.mediaServers {
            var all: [MediaServerItem] = []
            do { all = try await server.catalogue() } catch { line("  a server did not list its titles: \(type(of: error))") }
            line("  a server lists \(all.count) titles, \(all.filter { $0.ids.tmdb != nil }.count) with a TMDB number")
            let other = all.filter { $0.ids.tmdb == nil }
            line("  of the rest, \(other.filter { $0.ids.imdb != nil }.count) have an IMDb number, \(other.filter { $0.ids.tvdb != nil }.count) a TVDB number, \(other.filter { $0.year == nil }.count) no year; kinds \(Dictionary(grouping: other, by: { "\($0.type)" }).mapValues(\.count))")
            func first(_ type: MediaType, _ count: Int) -> [MediaItem] {
                all.filter { $0.type == type && $0.ids.tmdb != nil }.prefix(count).map { MediaItem(type: type, ids: $0.ids, title: $0.title) }
            }
            titles += first(.movie, 6) + first(.show, 1)
        }
        var films: [(request: PlaybackRequest, sources: [StreamSource])] = []
        var files: [(source: StreamSource, request: PlaybackRequest)] = []
        for title in titles {
            var item = title
            if let key = title.key, let full = await model.hydrate([key]).first { item = full }
            let episode = title.type == .show ? Episode(showTMDB: title.ids.tmdb ?? 0, season: 1, number: 1, title: "") : nil
            let request = PlaybackRequest(item: item, episode: episode)
            let found = await SourceAggregator.collect(model.sourceProviders(), request: request, timeout: 20, distribution: .app)
            let playable = model.rankSources(found, for: item).filter { $0.isPlayable && $0.location.playableURL != nil }
            if title.type == .movie, !playable.isEmpty { films.append((request, playable)) }
            // One file of each kind; every file of every source on the test servers, whose files are all different.
            let everything = ProcessInfo.processInfo.environment["FLOW_TEST_SOURCES"]?.isEmpty == false
            // `FLOW_CHECK_EACH` stops after so many files of a title, so that one with a hundred doesn't keep the rest waiting.
            let most = ProcessInfo.processInfo.environment["FLOW_CHECK_EACH"].flatMap(Int.init) ?? .max
            var taken = 0
            for source in playable where taken < most && (everything || !files.contains(where: { kind($0.source) == kind(source) })) {
                files.append((source, request))
                taken += 1
            }
            line("  \(item.title): \(playable.count) files, \(taken) of them played; \(playable.filter { !$0.traits.languages.isEmpty }.count) name their languages")
        }
        // The film with the most kinds of file, or the first one named.
        guard let film = films.max(by: { Set($0.sources.map(kind)).count < Set($1.sources.map(kind)).count }) else { return nil }
        return (film.request, film.sources, files)
    }

    private static func container(_ source: StreamSource) -> ContainerDetector.Container? {
        source.location.playableURL.map { ContainerDetector.container(url: $0, filename: source.filename) }
    }

    /// A file Apple's player opens as it is.
    private static func plain(_ sources: [StreamSource]) -> StreamSource? {
        sources.first { source in
            let ending = (source.filename.map { ($0 as NSString).pathExtension.lowercased() }) ?? ""
            return ["mp4", "m4v", "mov"].contains(ending) && source.traits.videoCodec?.uppercased().contains("264") == true
        }
    }

    private static func matroska(_ sources: [StreamSource]) -> StreamSource? { sources.first { container($0) == .matroska } }

    /// A file only the built-in player opens.
    private static func builtInOnly(_ sources: [StreamSource]) -> StreamSource? {
        sources.first { if case .unsupported = container($0) { return true }; return false }
    }

    /// An MKV whose sound Apple's player can't decode, so the app does.
    private static func decodedAudio(_ sources: [StreamSource]) -> StreamSource? {
        sources.first { source in
            container(source) == .matroska && ["DTS", "TrueHD", "Opus", "Vorbis", "PCM"].contains { source.traits.audioCodec?.localizedCaseInsensitiveContains($0) == true }
        }
    }

    /// Said out loud, and never counted as a pass: a library without such a file proves nothing about it.
    private static func notTested(_ what: String) {
        guard !Task.isCancelled else { return }
        untested += 1
        line("  SKIP  not tested: this library has no \(what)")
    }

    // MARK: Scenario runner

    private static func isNetwork(_ source: StreamSource) -> Bool {
        source.location.playableURL.map { !$0.isFileURL } ?? false
    }

    private static func tag(_ source: StreamSource) -> String { isNetwork(source) ? " [network]" : "" }

    /// Runs one scenario with a time limit. A network scenario that fails is run once more, and only a second failure counts.
    private static func scenario(_ name: String, network: Bool = false, timeout: Double, _ body: @escaping @MainActor () async -> Void) async {
        let before = (passed: passed, failed: failed)
        if network { held = [] }
        await guarded(name, timeout: timeout, body)
        guard network else { return }
        let lines = held ?? []
        held = nil
        if failed == before.failed {
            for text in lines { write(text) }
            return
        }
        let failures = lines.filter { $0.hasPrefix("  FAIL  ") }.map { String($0.dropFirst(8)) }.joined(separator: "; ")
        passed = before.passed
        failed = before.failed
        line("  RETRY  \(name) [network]: the first attempt failed, so it ran once more. First attempt: \(failures)")
        retrying = true
        await guarded(name, timeout: timeout, body)
        retrying = false
    }

    /// Gives up on `body` after `timeout` seconds: the hang is the failure, and the player is closed so the next scenario starts clean.
    private static func guarded(_ name: String, timeout: Double, _ body: @escaping @MainActor () async -> Void) async {
        if let leftover = activeModel?.activePlayback {
            leftover.stop()
            _ = await value(timeout: 8) { activeModel?.activePlayback == nil ? true : nil }
        }
        PlaybackSession.forcedUniversal = false
        let done = Done()
        let task = Task { @MainActor in
            await body()
            done.value = true
        }
        let deadline = Date().addingTimeInterval(timeout)
        while !done.value, Date() < deadline { try? await Task.sleep(nanoseconds: 250_000_000) }
        guard !done.value else { return }
        task.cancel()
        record(false, "\(name) finishes in time", "hung, gave up after \(Int(timeout)) s")
        PlaybackSession.forcedUniversal = false
        activeModel?.activePlayback?.stop()
        _ = await value(timeout: 8) { activeModel?.activePlayback == nil ? true : nil }
    }

    // MARK: Per stream

    private static func checkStream(_ source: StreamSource, request: PlaybackRequest, model: AppModel) async {
        let name = source.filename ?? source.id
        section("Stream \(source.id): \(name)\(tag(source))")
        guard let session = await start(source, request: request, model: model, label: name) else { return }

        let duration = await value(timeout: 15) { session.duration > 0 ? session.duration : nil }
        record(duration != nil, "duration known", duration.map { "\(Int($0)) s" } ?? "still 0 after 15 s")

        let t0 = session.playbackTime
        #if os(tvOS)
        let before = playbackCounters(session)
        let start = ContinuousClock.now
        #endif
        // Each half second as well as the whole: a slow start, a wait for the network and a decoder that can't keep up
        // all lose time, and only the shape says which.
        session.universal?.setLiveStatsEnabled(true)
        let clock = ContinuousClock.now
        var course: [String] = []
        for step in 1...8 {
            try? await Task.sleep(until: clock + .milliseconds(500 * step), clock: .continuous)
            var point = String(format: "%.1f", session.playbackTime - t0)
            if let engine = session.universal {
                if engine.isBuffering { point += " waiting" }
                point += String(format: " (%.0f s held)", engine.bufferedAhead)
            }
            course.append(point)
        }
        let advanced = session.playbackTime - t0
        record(advanced >= 2, "time advances while playing", String(format: "%.1f s in 4 s", advanced))
        line("  course: \(course.joined(separator: ", "))")
        if let engine = session.universal {
            engine.setLiveStatsEnabled(false)
            let names = ["hwdec-current", "estimated-vf-fps", "frame-drop-count", "vo-delayed-frame-count", "current-ao", "video-params"]
            line("  decoder: " + names.compactMap { name in engine.info[name].map { "\(name)=\($0)" } }.joined(separator: ", "))
        }
        #if os(tvOS)
        reportCadence(session, label: source.id, before: before, started: start, advanced: advanced)
        #endif
        await screen("\(kind(source).replacingOccurrences(of: " ", with: "-"))-playing")

        if let duration, duration > 60 {
            let target = min(duration * 0.5, duration - 30)
            let asked = Date()
            session.seek(to: target)
            let landed = await value(timeout: 10) { abs(session.currentTime - target) < 6 ? session.currentTime : nil }
            line(String(format: "  the seek took %.1f s", Date().timeIntervalSince(asked)))
            record(landed != nil, "seek to the middle", landed.map { String(format: "asked %.0f, at %.0f", target, $0) } ?? String(format: "asked %.0f, still at %.0f", target, session.currentTime))
            if landed == nil { await diagnose(session) }
            session.seek(by: -10)
            let back = await value(timeout: 6) { session.currentTime < target - 4 ? session.currentTime : nil }
            record(back != nil, "skip back 10 s", back.map { String(format: "at %.0f", $0) } ?? String(format: "still at %.0f", session.currentTime))
        }

        session.pausePlayback()
        let paused = await value(timeout: 3) { session.isPlaying ? nil : true }
        record(paused == true, "pause", "rate \(session.playbackRate)")
        session.playImmediately(rate: 2)
        let fast = await value(timeout: 3) { session.playbackRate == 2 ? true : nil }
        record(fast == true, "play at 2×", "rate \(session.playbackRate)")
        session.setRateNow(1)
        // A short file could end while its tracks are being chosen, and a finished item takes no selection, so it is held still.
        if session.duration > 0, session.duration < 30 {
            session.pausePlayback()
            _ = await value(timeout: 3) { session.isPlaying ? nil : true }
        }

        await checkTracks(session)
        let info = session.infoRows()
        record(!info.isEmpty, "info card has details", info.map { "\($0.label)=\($0.value)" }.joined(separator: "; "))
        if let engine = session.universal {
            // The screen has turned by now: the decoder has to draw for the size it has, not the one it opened at.
            let fits = await value(timeout: 4) { engine.fitsSurface ? true : nil }
            record(fits == true, "the picture is laid out for the screen",
                   "decoder \(engine.info["osd-width"] ?? "?")x\(engine.info["osd-height"] ?? "?"), screen \(Int(engine.layer.drawableSize.width))x\(Int(engine.layer.drawableSize.height))")
        }
        if builtInOnly([source]) != nil { record(session.universal != nil, "plays in the built-in decoder by itself", "universal=\(session.universal != nil)") }
        if session.usesRemux, let first = session.bitmapTracks.first {
            session.selectBitmapSubtitle(first.id)
            record(session.selectedBitmapTrack == first.id, "picture subtitles can be turned on", first.title)
            await screen("mkv-pgs")
            session.selectBitmapSubtitle(nil)
        }
        session.showsInfo = true
        await screen("\(kind(source).replacingOccurrences(of: " ", with: "-"))-info")
        session.showsInfo = false
        await checkEnding(session, model)
        await closePlayer(session, model)
    }

    #if os(tvOS)
    private static func reportCadence(_ session: PlaybackSession, label: String, before: (drops: Int?, stalls: Int?),
                                      started: ContinuousClock.Instant, advanced: Double) {
        let after = playbackCounters(session)
        let elapsed = started.duration(to: .now)
        let size = session.universal?.videoSize ?? session.player.currentItem?.presentationSize ?? .zero
        let advance = String(format: "%.2f", advanced)
        let buffer = session.universal?.bufferedAhead ?? session.player.currentItem?.loadedTimeRanges
            .map(\.timeRangeValue).first(where: { $0.containsTime(session.player.currentTime()) })
            .map { max(0, $0.end.seconds - session.player.currentTime().seconds) }
        let buffered = buffer.map { String(format: "%.1f s", $0) } ?? "unavailable"
        let throughput = session.player.currentItem?.accessLog()?.events.last?.observedBitrate ?? 0
        let network = session.usesLocalPlaybackServer || throughput <= 0 ? "" : "; throughput \(String(format: "%.1f Mb/s", throughput / 1_000_000))"
        line("  CADENCE \(label): \(Int(size.width))×\(Int(size.height)); advanced \(advance) s in \(elapsed); dropped frames \(counterDelta(before.drops, after.drops)); stalls \(counterDelta(before.stalls, after.stalls)); buffered \(buffered)\(network)")
    }

    private static func playbackCounters(_ session: PlaybackSession) -> (drops: Int?, stalls: Int?) {
        if let engine = session.universal {
            let drops = engine.info["frame-drop-count"].flatMap(Double.init).flatMap(Int.init(exactly:))
            return (drops, nil)
        }
        guard let log = session.player.currentItem?.accessLog() else { return (nil, nil) }
        // Each event describes an uninterrupted playback period. Negative values are unavailable.
        func total(_ values: [Int]) -> Int? {
            let measured = values.filter { $0 >= 0 }
            return measured.isEmpty ? nil : measured.reduce(0, +)
        }
        return (total(log.events.map(\.numberOfDroppedVideoFrames)), total(log.events.map(\.numberOfStalls)))
    }

    private static func counterDelta(_ before: Int?, _ after: Int?) -> String {
        guard let before, let after, after >= before else { return "unavailable" }
        return String(after - before)
    }
    #endif

    /// The last seconds of a file are the ones least like the rest: its picture, sound and index rarely stop together.
    private static func checkEnding(_ session: PlaybackSession, _ model: AppModel) async {
        let duration = session.duration, request = session.request.id
        guard duration > 60 else { return }
        session.seek(to: duration - 8, exact: true)
        session.resumePlayback()
        var last = session.currentTime
        // Finished, moved on to the next episode, or closed by itself: all are an end. An error isn't.
        let ended = await value(timeout: 40) { () -> Bool? in
            if model.activePlayback !== session || session.request.id != request || session.phase == .finished { return true }
            last = session.currentTime
            return nil
        }
        if ended == nil || ProcessInfo.processInfo.environment["FLOW_PERF_DIAG"] == "1" { await diagnose(session) }
        record(ended != nil, "plays to the end", String(format: "phase \(session.phase), last seen at %.1f of %.1f", last, duration))
    }

    private static func formatFixtures(_ environment: [String: String]) -> [FormatFixture] {
        if let json = environment["FLOW_CHECK_FORMAT_MATRIX"], !json.isEmpty {
            do {
                let fixtures = try JSONDecoder().decode([FormatFixture].self, from: Data(json.utf8))
                guard !fixtures.isEmpty, fixtures.allSatisfy({ $0.url.scheme != nil }) else {
                    record(false, "format matrix loads", "provide at least one fixture with an absolute URL")
                    return []
                }
                return fixtures
            } catch {
                record(false, "format matrix loads", "invalid fixture JSON")
                return []
            }
        }
        let urls = (environment["FLOW_CHECK_FORMAT_URLS"] ?? "").split(separator: "\n")
        let titles = (environment["FLOW_CHECK_FORMAT_TITLES"] ?? "").components(separatedBy: "\n")
        let seek = environment["FLOW_CHECK_FORMAT_SEEK_SECONDS"].flatMap(Double.init)
        return urls.enumerated().compactMap { index, rawURL in
            guard let url = URL(string: String(rawURL)), url.scheme != nil else {
                record(false, "format fixture \(index + 1) loads", "invalid fixture URL")
                return nil
            }
            return FormatFixture(url: url, title: titles.indices.contains(index) ? titles[index] : "", seekSeconds: seek)
        }
    }

    private static func checkCompatibility(model: AppModel, fixtures: [FormatFixture], observationSeconds: Int) async {
        section("Compatibility routes")
        #if os(tvOS)
        line("  HDR output eligible: \(AVPlayer.eligibleForHDRPlayback)")
        #endif
        let previousEngine = model.settings.playback.playerEngine
        let previousMatroska = model.settings.playback.matroskaPlayback
        let previousAskToResume = model.settings.playback.askToResume
        model.settings.playback.playerEngine = .automatic
        model.settings.playback.matroskaPlayback = .remux
        defer {
            model.settings.playback.playerEngine = previousEngine
            model.settings.playback.matroskaPlayback = previousMatroska
            model.settings.playback.askToResume = previousAskToResume
        }
        let coldStart = ProcessInfo.processInfo.environment["FLOW_CHECK_COLD_START"] == "1"
        guard !fixtures.isEmpty else { line("  (no extra files named in FLOW_CHECK_FORMAT_URLS)"); return }
        for (position, fixture) in fixtures.enumerated() {
            let index = position + 1
            model.settings.playback.playerEngine = fixture.playerEngine ?? .automatic
            model.settings.playback.askToResume = fixture.askBeforeResume ?? previousAskToResume
            let label = "format fixture \(index)"
            let title = fixture.title.isEmpty ? label : fixture.title
            let playback = PlaybackRequest(item: MediaItem(type: .movie, ids: ExternalIDs(), title: title))
            line("  SOURCE \(label): \(title)")
            let source = StreamSource(id: "compatibility-\(index)", category: fixture.category ?? .addons, providerID: "check",
                                      providerName: "Compatibility check", title: title, filename: fixture.filename,
                                      location: .url(fixture.url, headers: fixture.headers ?? [:]), serverResumeSeconds: fixture.resumeSeconds)
            #if os(tvOS)
            if let dwell = ProcessInfo.processInfo.environment["FLOW_CHECK_SOURCE_FOCUS_SECONDS"].flatMap(Double.init), dwell > 0 {
                PlaybackSession.prepareFocusedSource(source)
                try? await Task.sleep(for: .seconds(dwell))
            }
            #endif
            line("  ROUTING \(label): container=\(ContainerDetector.container(url: fixture.url, filename: fixture.filename)); engine=\(model.settings.playback.playerEngine); forced=\(PlaybackSession.forcesUniversal)")
            if fixture.noPicture == true {
                await checkLostPicture(source, request: playback, model: model, label: label)
                continue
            }
            let selected = ContinuousClock.now
            guard let session = await start(source, request: playback, model: model, label: label,
                                            audioOnly: fixture.audioOnly == true, resumeAt: fixture.resumeSeconds,
                                            askBeforeResume: fixture.askBeforeResume == true) else { continue }
            if let minimum = fixture.minimumDurationSeconds {
                record(session.duration.isFinite && session.duration >= minimum,
                       "\(label) has at least \(minimum) s of media", "\(session.duration) s")
            }
            if let limit = fixture.maximumStartupSeconds {
                let elapsed = selected.duration(to: .now)
                record(elapsed < .seconds(limit), "\(label) starts within \(limit) s", String(describing: elapsed))
            }
            let buffered = session.usesLocalPlaybackServer && !session.usesRemux
            line("  ROUTE \(label): \(session.universal != nil ? "built-in (\(session.universalReason ?? "unknown"))" : session.usesRemux ? "MKV remux → AVPlayer" : buffered ? "AVPlayer buffered" : "AVPlayer direct")")
            if let expected = fixture.expectsBufferedMovie {
                record(session.universal == nil && buffered == expected, "\(label) uses the expected native route",
                       buffered ? "buffered AVPlayer" : "direct AVPlayer")
            }
            if fixture.audioOnly == true || fixture.requireAudio == true {
                let hasAudio: Bool
                if let engine = session.universal {
                    hasAudio = await hasActiveAudioOutput(engine)
                } else if let asset = session.player.currentItem?.asset {
                    let tracks = try? await asset.loadTracks(withMediaType: .audio)
                    let group = try? await asset.loadMediaSelectionGroup(for: .audible)
                    hasAudio = tracks?.isEmpty == false || group?.options.isEmpty == false
                } else {
                    hasAudio = false
                }
                record(hasAudio, "\(label) opens an audio track", hasAudio ? "audio track present" : "no active audio track or output")
            }
            if index == 0 || fixture.url.pathExtension == "mpd" {
                record(session.universal != nil, "\(label) uses the built-in decoder", "built-in=\(session.universal != nil)")
            }
            let seconds = index == 0 ? 2 : observationSeconds
            let before = session.playbackTime
            #if os(tvOS)
            let counters = playbackCounters(session)
            let started = ContinuousClock.now
            #endif
            for elapsedSeconds in stride(from: 0, to: seconds, by: 5) {
                try? await Task.sleep(for: .seconds(min(5, seconds - elapsedSeconds)))
                #if os(tvOS)
                reportCadence(session, label: label, before: counters, started: started,
                              advanced: session.playbackTime - before)
                #endif
            }
            let elapsed = session.playbackTime - before
            record(elapsed >= Double(seconds) - 0.5, "\(label) advances at normal speed", String(format: "%.2f s in %d s", elapsed, seconds))
            #if os(tvOS)
            if index > 0 && fixture.audioOnly != true && ProcessInfo.processInfo.environment["FLOW_CHECK_PERFORMANCE"] == "1" {
                let after = playbackCounters(session)
                if let beforeDrops = counters.drops, let afterDrops = after.drops {
                    record(afterDrops == beforeDrops, "\(label) drops no frames",
                           "dropped frames \(counterDelta(beforeDrops, afterDrops))")
                } else {
                    record(false, "\(label) reports dropped frames", "counter unavailable")
                }
                if let beforeStalls = counters.stalls, let afterStalls = after.stalls {
                    record(afterStalls == beforeStalls, "\(label) has no playback stalls",
                           "stalls \(counterDelta(beforeStalls, afterStalls))")
                }
            }
            #endif
            #if os(iOS) || os(tvOS)
            for target in fixture.seekPositions ?? fixture.seekSeconds.map({ [$0] }) ?? [] where target > 0 {
                await checkFormatSeek(session, label: label, target: target, audioOnly: fixture.audioOnly == true,
                                      nativeRequired: fixture.nativeSeekRequired != false, usingChapter: fixture.seekUsingChapters == true)
            }
            #endif
            await closePlayer(session, model)
        }
    }

    /// Sound over a black screen is worse than an error that says what to do.
    private static func checkLostPicture(_ source: StreamSource, request: PlaybackRequest, model: AppModel, label: String) async {
        model.startPlayback(source, request: request, start: nil)
        let message = await value(timeout: 30) { () -> String? in
            guard case .failed(let message)? = model.activePlayback?.phase else { return nil }
            return message
        }
        record(message?.contains("picture") == true, "\(label) says its picture can't be shown", message ?? "no error")
        await screen("no-picture")
        if let session = model.activePlayback { await closePlayer(session, model) }
    }

    #if os(iOS) || os(tvOS)
    private static func checkFormatSeek(_ session: PlaybackSession, label: String, target: Double, audioOnly: Bool,
                                        nativeRequired: Bool, usingChapter: Bool) async {
        let result = audioOnly ? "seeks and resumes audio" : "seeks and shows video"
        guard target < session.duration - 3 else {
            record(false, "\(label) \(result)", "seek position is outside the stream")
            return
        }
        let startedNatively = session.universal == nil
        let began = ContinuousClock.now
        if usingChapter {
            session.seek(toChapter: PlayerChapter(title: "", start: target))
        } else {
            session.seek(to: target, exact: true)
        }
        var seen = "never there"
        let arrived = await value(timeout: 30) {
            let picture = session.universal.map { $0.info["vo-configured"] == "yes" } ?? session.nativePictureReady
            let offset = session.playbackTime - target
            if offset > 0.5, offset < 2.5 { seen = "seeking \(session.seekTarget != nil), picture \(picture)" }
            return session.seekTarget == nil && (audioOnly || picture) && offset > 0.5 && offset < 2.5 ? true : nil
        }
        record(arrived == true, "\(label) \(result)", String(format: "%.1f s after seeking to %.1f s", session.playbackTime, target) + (arrived == true ? "" : "; \(seen)"))
        let engine = session.universal == nil ? "AVPlayer" : "built-in decoder"
        line("  SEEK \(label): \(target) s via \(engine) in \(ContinuousClock.now - began) (\(usingChapter ? "chapter" : "exact"))")
        if startedNatively, nativeRequired {
            record(arrived == true && session.universal == nil, "\(label) seeks on AVPlayer",
                   engine)
        }
    }
    #endif

    // MARK: Samples that only play on one engine

    /// The Xvid AVI: nothing on Apple's path opens it, so it has to reach playing in the built-in player without being asked.
    private static func checkAVI(_ sources: [StreamSource], request: PlaybackRequest, model: AppModel) async {
        section("A file for the built-in player starts there")
        guard let avi = builtInOnly(sources) else { notTested("AVI or other file for the built-in player"); return }
        PlaybackSession.forcedUniversal = false
        guard let session = await start(avi, request: request, model: model, label: "built-in file") else { return }
        record(session.universal != nil, "goes to the built-in player by itself", "universal=\(session.universal != nil), reason \(session.universalReason ?? "none")")
        let duration = await value(timeout: 10) { session.duration > 0 ? session.duration : nil }
        record(duration != nil, "the length is known", duration.map { String(format: "%.1f s", $0) } ?? "still 0")
        let t0 = session.playbackTime
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        record(session.playbackTime - t0 >= 1, "time advances while playing", String(format: "%.1f s in 1.5 s", session.playbackTime - t0))
        await screen("avi-playing")
        await closePlayer(session, model)
    }

    /// Opus, Vorbis and PCM: Apple's player can't decode any of them, so each comes out of the remuxer as a FLAC rendition,
    /// and every one of them must carry playback on after the viewer switches to it.
    private static func checkDecodedAudio(_ sources: [StreamSource], request: PlaybackRequest, model: AppModel) async {
        section("Audio the app decodes itself carries playback after a switch")
        guard let sample = decodedAudio(sources) else { notTested("MKV with DTS, TrueHD, Opus, Vorbis or PCM"); return }
        PlaybackSession.forcedUniversal = false
        guard let session = await start(sample, request: request, model: model, label: "decoded audio") else { return }
        guard let item = session.player.currentItem, let group = try? await item.asset.loadMediaSelectionGroup(for: .audible), !group.options.isEmpty else {
            record(false, "the audio tracks are offered", session.universal != nil ? "the built-in player has the file, not the remuxer" : "no audio selection group")
            await closePlayer(session, model)
            return
        }
        record(session.usesRemux, "remuxed on the device", "usesRemux=\(session.usesRemux)")
        record(!group.options.isEmpty, "its audio tracks are offered", group.options.map(\.displayName).joined(separator: ", "))
        for option in group.options {
            session.noteTrackChoice(.audible, option: option)
            item.select(option, in: group)
            session.seek(to: 1)
            session.player.play()
            // A switch re-seeks and rebuilds buffers, so the player can pause for a moment: let the seek land (the old track
            // plays on until it does), then give the new track time to carry playback two seconds on. A track that
            // can't be decoded never gets there.
            let seekLanded = await value(timeout: 8) { session.seekTarget == nil ? true : nil }
            let landed = session.currentTime
            var waited = 0.0
            while waited < 25, session.currentTime < landed + 2 {
                try? await Task.sleep(nanoseconds: 250_000_000)
                waited += 0.25
            }
            let moved = session.currentTime - landed
            let why = session.player.reasonForWaitingToPlay?.rawValue ?? "-"
            let selected = item.currentMediaSelection.selectedMediaOption(in: group)
            record(selected == option, "\(option.displayName) stays selected after the seek", selected?.displayName ?? "no selected track")
            record(seekLanded != nil && moved >= 2, "\(option.displayName) carries playback two seconds on",
                   String(format: "moved %.1f s from %.1f within %.1f s", moved, landed, waited) + (moved >= 2 ? "" : ", waiting: \(why)"))
        }
        await closePlayer(session, model)
    }

    /// An MKV through the remuxer and Apple's player: pause, seek (exact and keyframe), speed, tracks and the end.
    /// A server that signs in by a key in the address, as Jellyfin, Emby and Plex do: the app's own loopback server serves
    /// an MKV as HLS and refuses any request without `ApiKey`. Apple's player must play it from the address
    /// alone, with no header and no private AVFoundation option.
    private static func checkSignedInServer(_ sources: [StreamSource], request: PlaybackRequest, model: AppModel) async {
        section("A signed-in media server, its key in the address")
        guard let sample = matroska(sources), let file = sample.location.playableURL else { notTested("MKV"); return }
        let served: (url: URL, token: String)
        do {
            let remuxer = try await MatroskaRemuxer.open(HTTPByteSource(url: file, headers: sample.location.headers))
            served = try LocalHLSServer.shared.register(remuxer)
        } catch { record(false, "setup", error.localizedDescription); return }
        let key = "check-\(UUID().uuidString.prefix(8))"
        LocalHLSServer.shared.requireKey(key, for: served.token)
        defer { LocalHLSServer.shared.unregister(served.token) }

        let refused = (try? await URLSession.shared.data(from: served.url).1 as? HTTPURLResponse)?.statusCode
        record(refused == 401, "the server refuses a request without its key", "HTTP \(refused.map(String.init) ?? "no answer")")

        let address = StreamAuth.authorize(served.url, kind: .jellyfin, token: key)
        let source = StreamSource(id: "check-signed-in", category: .mediaServers, providerID: "check", providerName: "Signed-In Server",
                                  title: "Signed-In Server", filename: "master.m3u8", location: .url(address, headers: [:]),
                                  traits: sample.traits)
        let plan = StreamAuth.plan(headers: source.location.headers, url: address)
        record(plan.avFoundationCanSend && plan.userAgent == nil, "nothing but the address is sent", "headers \(source.location.headers)")
        guard let session = await start(source, request: request, model: model, label: "signed-in server") else { return }
        record(session.universal == nil && !session.usesRemux, "Apple's player plays it", "universal=\(session.universal != nil), usesRemux=\(session.usesRemux)")
        let counts = LocalHLSServer.shared.keyedRequests
        record(counts.accepted > 1 && counts.refused == 1, "every request the player made carried the key",
               "\(counts.accepted) signed, \(counts.refused - 1) unsigned from the player")
        let moved = await value(timeout: 10) { session.playbackTime > 2 ? session.playbackTime : nil }
        record(moved != nil, "playback moves on", String(format: "at %.1f s", session.playbackTime))
        let shown = StreamAuth.redacted(address)
        record(!shown.contains(key), "the key is redacted where the address is logged", shown)
        session.stop()
    }

    private static func checkApple(_ sources: [StreamSource], request: PlaybackRequest, model: AppModel) async {
        section("Apple's player, on an MKV the remuxer repackages")
        guard let sample = matroska(sources) else { notTested("MKV"); return }
        let engine = model.settings.playback.playerEngine
        model.settings.playback.playerEngine = .automatic
        defer { model.settings.playback.playerEngine = engine }
        guard let session = await start(sample, request: request, model: model, label: "MKV in Apple's player") else { return }
        record(session.usesRemux && session.universal == nil, "plays through the remuxer in Apple's player", "usesRemux=\(session.usesRemux), universal=\(session.universal != nil)")
        let duration = await value(timeout: 15) { session.duration > 0 ? session.duration : nil }
        record(duration != nil, "the length is known", duration.map { String(format: "%.1f s", $0) } ?? "still 0")

        session.pausePlayback()
        let stopped = await value(timeout: 3) { session.isPlaying ? nil : true }
        let pausedAt = session.playbackTime
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        let drift = abs(session.playbackTime - pausedAt)
        record(stopped == true && drift < 0.3, "pause holds the picture still", String(format: "moved %.2f s in 1.5 s", drift))
        session.resumePlayback()
        let carried = await value(timeout: 8) { session.playbackTime > pausedAt + 1 ? true : nil }
        record(carried != nil, "resume carries on from the same place", String(format: "paused at %.1f, now %.1f", pausedAt, session.playbackTime))

        session.playImmediately(rate: 2)
        let rate = await measuredSpeed(session)
        let waiting = session.player.reasonForWaitingToPlay?.rawValue ?? "-"
        record(rate >= 1.5, "2× speed moves the picture twice as fast",
               String(format: "%.1f× once under way", rate) + (rate >= 1.5 ? "" : ", player rate \(session.player.rate), \(session.player.timeControlStatus.rawValue), waiting: \(waiting)"))
        session.setRateNow(1)

        // After a remuxed start, a seek must land where it was asked to: the segments' timestamps start at zero but not every player agrees.
        session.seek(to: 8, exact: true)
        let exact = await value(timeout: 10) { abs(session.currentTime - 8) <= 1 ? session.currentTime : nil }
        record(exact != nil, "an exact seek lands within a second", String(format: "asked 8, at %.1f", session.currentTime))
        session.seek(to: 4)
        let near = await value(timeout: 10) { abs(session.currentTime - 4) <= 3.5 ? session.currentTime : nil }
        record(near != nil, "a keyframe seek lands within its three second tolerance", String(format: "asked 4, at %.1f", session.currentTime))

        let rewound = await rewind(session)
        record(rewound, "an exact backward seek returns to the opening segment",
               String(format: "asked 1, at %.1f", session.playbackTime))

        // Held still, the checks see only the tracks.
        session.pausePlayback()
        _ = await value(timeout: 3) { session.isPlaying ? nil : true }
        await checkTracks(session)

        // The end is still to be reached: the seek below goes near it and playback resumes from there.
        if let duration, duration > 4 {
            session.seek(to: duration - 3, exact: true)
            session.resumePlayback()
            let ended = await value(timeout: 20) { session.phase == .finished || model.activePlayback == nil ? true : nil }
            record(ended != nil, "plays to the end", "phase \(session.phase)")
        }
        await closePlayer(session, model)
    }

    /// An MKV through the built-in decoder: it plays, seeks, switches audio and subtitles, changes speed, pauses and ends.
    private static func checkUniversal(_ sources: [StreamSource], request: PlaybackRequest, model: AppModel) async {
        section("Built-in decoder")
        guard let sample = matroska(sources) else { notTested("MKV"); return }
        PlaybackSession.forcedUniversal = true
        defer { PlaybackSession.forcedUniversal = false }
        guard let session = await start(sample, request: request, model: model, label: "built-in decoder") else { return }
        guard let universal = session.universal else {
            record(false, "the built-in decoder has the stream", "usesRemux=\(session.usesRemux)")
            await closePlayer(session, model)
            return
        }
        record(true, "the built-in decoder has the stream", "usesRemux=\(session.usesRemux)")
        let duration = await value(timeout: 15) { session.duration > 0 ? session.duration : nil }
        record(duration != nil, "the length is known", duration.map { "\(Int($0)) s" } ?? "still 0")
        let t0 = session.playbackTime
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        record(session.playbackTime - t0 >= 1.2, "time advances while playing", String(format: "%.1f s in 2 s", session.playbackTime - t0))
        let output = await hasActiveAudioOutput(universal)
        record(output, "a selected track reaches an audio device", universal.info["current-ao"] ?? "no audio output")
        // Paused for the checks that don't need motion.
        session.pausePlayback()
        await screen("universal-playing")
        await checkUniversalTracks(session, universal)
        if let duration, duration > 8 {
            session.seek(to: duration * 0.5, exact: true)
            let landed = await value(timeout: 10) { abs(session.currentTime - duration * 0.5) < 1 ? session.currentTime : nil }
            record(landed != nil, "an exact seek lands within a second", String(format: "asked %.1f, at %.1f", duration * 0.5, session.currentTime))
        }

        await rewind(session)
        session.setPlaybackSpeed(2)
        let rate = await measuredSpeed(session)
        record(rate >= 1.5, "2× speed moves the picture twice as fast", String(format: "%.1f× once under way", rate))
        session.setPlaybackSpeed(1)

        session.pausePlayback()
        let stopped = await value(timeout: 3) { session.isPlaying ? nil : true }
        let pausedAt = session.playbackTime
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        let drift = abs(session.playbackTime - pausedAt)
        record(stopped == true && drift < 0.3, "pause holds the picture still", String(format: "moved %.2f s in 1.5 s", drift))
        session.resumePlayback()
        let carried = await value(timeout: 8) { session.playbackTime > pausedAt + 1 ? true : nil }
        record(carried != nil, "resume carries on from the same place", String(format: "paused at %.1f, now %.1f", pausedAt, session.playbackTime))

        if let duration, duration > 4 {
            session.seek(to: duration - 3, exact: true)
            session.resumePlayback()
            let ended = await value(timeout: 20) { session.phase == .finished || model.activePlayback == nil ? true : nil }
            record(ended != nil, "plays to the end", "phase \(session.phase)")
        }
        await closePlayer(session, model)
    }

    /// Every audio and subtitle track the built-in player lists can be chosen, and what mpv reports as selected says so
    /// (the player's own flags are set the moment a track is asked for, which proves nothing).
    private static func hasActiveAudioOutput(_ engine: UniversalPlayer) async -> Bool {
        await value(timeout: 5) {
            guard let device = engine.info["current-ao"], !device.isEmpty, device != "null",
                  engine.audioTracks.contains(where: \.isSelected) else { return nil }
            return true
        } == true
    }

    private static func checkUniversalTracks(_ session: PlaybackSession, _ universal: UniversalPlayer) async {
        line("  audio: " + universal.audioTracks.map(\.title).joined(separator: ", "))
        line("  subtitles: " + universal.subtitleTracks.map(\.title).joined(separator: ", "))
        record(!universal.audioTracks.isEmpty, "the file's audio tracks are listed", "\(universal.audioTracks.count)")
        for track in universal.audioTracks {
            session.chooseUniversalAudio(track.id)
            let heard: Bool? = await value(timeout: 5) { () -> Bool? in
                universal.audioTracks.first(where: { $0.id == track.id })?.isSelected == true ? true : nil
            }
            record(heard == true, "audio track \(track.id) (\(track.title)) can be chosen", "selected in mpv: \(universal.selectedAudio.map(String.init) ?? "none")")
        }
        guard !universal.subtitleTracks.isEmpty else { return }
        for track in universal.subtitleTracks {
            session.chooseUniversalSubtitle(track.id)
            let shown: Bool? = await value(timeout: 5) { () -> Bool? in
                universal.subtitleTracks.first(where: { $0.id == track.id })?.isSelected == true ? true : nil
            }
            record(shown == true, "subtitle track \(track.id) (\(track.title)) can be chosen", "selected in mpv: \(universal.selectedSubtitle.map(String.init) ?? "none")")
        }
        session.chooseUniversalSubtitle(nil)
        let off: Bool? = await value(timeout: 5) { () -> Bool? in universal.subtitleTracks.contains(where: \.isSelected) ? nil : true }
        record(off == true, "subtitles can be turned off", "selected in mpv: \(universal.selectedSubtitle.map(String.init) ?? "none")")
    }

    /// Every audio and subtitle option the stream offers can be chosen, and subtitles turned off again.
    private static func checkTracks(_ session: PlaybackSession) async {
        if let universal = session.universal {
            line("  audio: " + universal.audioTracks.map(\.title).joined(separator: ", "))
            line("  subtitles: " + universal.subtitleTracks.map(\.title).joined(separator: ", "))
            for track in universal.audioTracks {
                session.chooseUniversalAudio(track.id)
                let heard: Bool? = await value(timeout: 5) { () -> Bool? in
                    universal.audioTracks.first(where: { $0.id == track.id })?.isSelected == true ? true : nil
                }
                record(heard == true, "audio track \(track.id) can be chosen", track.title)
            }
            return
        }
        guard let item = session.player.currentItem else { record(false, "tracks", "no item"); return }
        let audio = try? await item.asset.loadMediaSelectionGroup(for: .audible)
        let legible = try? await item.asset.loadMediaSelectionGroup(for: .legible)
        let audioNames = audio?.options.map(\.displayName) ?? []
        let legibleNames = legible?.options.map(\.displayName) ?? []
        line("  audio: \(audioNames.isEmpty ? "none" : audioNames.joined(separator: ", "))")
        line("  subtitles: \(legibleNames.isEmpty ? "none" : legibleNames.joined(separator: ", "))")
        for (group, kind) in [(audio, "audio"), (legible, "subtitle")] {
            guard let group, group.options.count > 0 else { continue }
            var ok = 0
            for option in group.options {
                item.select(option, in: group)
                if await value(timeout: 3, { item.currentMediaSelection.selectedMediaOption(in: group) == option ? true : nil }) == true { ok += 1 }
            }
            record(ok == group.options.count, "every \(kind) track can be chosen", "\(ok) of \(group.options.count)")
            if ok != group.options.count {
                line("  DIAG   same item \(session.player.currentItem === item), status \(item.status.rawValue), phase \(session.phase), rate \(session.player.rate), time \(String(format: "%.2f", item.currentTime().seconds)), error \(item.error.map { ($0 as NSError).domain + " " + String(($0 as NSError).code) } ?? "-")")
                for step in session.openingRemuxer?.trace.lines ?? [] { line("  DIAG   remuxer \(step)") }
                for entry in LocalHLSServer.shared.debugSnapshot().suffix(30) { line("  DIAG   hls \(entry)") }
            }
            if kind == "subtitle", group.allowsEmptySelection {
                item.select(nil, in: group)
                let off = await value(timeout: 3) { item.currentMediaSelection.selectedMediaOption(in: group) == nil ? true : nil }
                record(off == true, "subtitles can be turned off", "")
            }
        }
    }

    // MARK: Switching and closing

    /// A stream moving between Apple's player and the built-in player, in both directions, by the source and by the Settings choice.
    private static func checkEngineSwitch(_ sources: [StreamSource], request: PlaybackRequest, model: AppModel) async {
        section("Switching between Apple's player and the built-in player")
        guard let file = matroska(sources) ?? sources.first else { return }
        let engine = model.settings.playback.playerEngine
        model.settings.playback.playerEngine = .automatic
        defer { model.settings.playback.playerEngine = engine }
        guard let session = await start(file, request: request, model: model, label: "in Apple's player") else { return }
        record(session.universal == nil, "starts in Apple's player", "universal=\(session.universal != nil), usesRemux=\(session.usesRemux)")
        // (what happens, the setting, the source to switch to, whether the built-in player should have it)
        var hops: [(String, PlayerEngine, StreamSource, Bool)] = [
            ("Always Built-in Decoder takes the file Apple's player had", .builtIn, file, true),
            ("Automatic gives it back to Apple's player", .automatic, file, false),
        ]
        if let own = builtInOnly(sources) {
            hops += [("a file for the built-in player moves there", .automatic, own, true), ("Automatic gives the first back to Apple's player", .automatic, file, false)]
        } else { notTested("file for the built-in player to switch to") }
        if let audio = decodedAudio(sources) {
            hops += [("Automatic gives Apple's player a file whose sound the app decodes", .automatic, audio, false),
                     ("Always Built-in Decoder takes it", .builtIn, audio, true)]
        } else { notTested("file with sound the app decodes to switch to") }
        for (what, setting, target, wantsBuiltIn) in hops {
            await rewind(session)
            // Choosing the file that is on does nothing, so the engine is seen by leaving it and coming back.
            if isFile(session.source, target) {
                guard let away = sources.first(where: { !isFile($0, target) }) else { notTested("second file to come back from: \(what)"); continue }
                session.switchSource(to: away)
                _ = await value(timeout: 40) { isFile(session.source, away) && session.phase == .playing ? true : nil }
                await rewind(session)
            }
            model.settings.playback.playerEngine = setting
            session.switchSource(to: target)
            let ready = await value(timeout: 40) { isFile(session.source, target) && session.phase == .playing && session.isPlaying ? true : nil }
            // "Playing" counts a player that is waiting for data, so the playhead has to move a second on as well. On a
            // slow runner the remuxer took about 2.5 s a segment, Apple's player gave up on one after 2 s, reloaded the
            // playlist and only then carried on, which took longer than ten seconds. A playhead that never moves still
            // fails, and the line says which part didn't happen.
            let t0 = session.playbackTime
            let began = Date()
            var moved: Bool?
            if ready == true { moved = await value(timeout: 25) { session.playbackTime > t0 + 1 ? true : nil } }
            let waited = Date().timeIntervalSince(began)
            let builtIn = session.universal != nil
            // A playhead that stands still explains itself the same way a start that never came does.
            if ready != true || moved == nil { await diagnose(session) }
            let progress = ready != true ? "never playing within 40 s"
                : moved == nil ? String(format: "stood at %.1f for %.0f s", t0, waited)
                : String(format: "moved on from %.1f in %.1f s", t0, waited)
            record(ready == true && moved != nil && builtIn == wantsBuiltIn, what,
                   "builtIn=\(builtIn) (wanted \(wantsBuiltIn)), phase \(session.phase), \(progress), at \(String(format: "%.1f", session.playbackTime))")
        }
        await closePlayer(session, model)
    }

    /// Closing the player at any moment of loading, on either engine, leaves nothing behind that stops the next one starting.
    private static func checkCloseMidLoad(_ sources: [StreamSource], request: PlaybackRequest, model: AppModel) async {
        section("Closing while the file is still loading")
        guard let sample = matroska(sources) else { notTested("MKV"); return }
        defer { PlaybackSession.forcedUniversal = false }
        for (engine, forced) in [("Apple's player", false), ("built-in player", true)] {
            PlaybackSession.forcedUniversal = forced
            for delay in [0.0, 0.15, 0.6, 1.5, 3.0] {
                model.startPlayback(sample, request: request)
                guard let session = model.activePlayback else { record(false, "\(engine): the player opened", ""); continue }
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                let phase = "\(session.phase)"
                session.stop()
                let closed = await value(timeout: 8) { model.activePlayback == nil ? true : nil }
                record(closed == true, "\(engine): closing \(Int(delay * 1000)) ms after opening", "was \(phase)")
            }
        }
        PlaybackSession.forcedUniversal = false
        // Alive and not wedged: a fresh player still starts.
        guard let session = await start(sample, request: request, model: model, label: "after closing mid-load") else { return }
        await closePlayer(session, model)
    }

    // MARK: Resume points

    /// A saved place that lies beyond the file's end (another cut, a shorter source) must be ignored, on both engines. The
    /// built-in player once learned the file's length only after "file loaded", saw an unknown length, took the place and
    /// stopped at a resume prompt.
    private static func checkStaleResume(_ sources: [StreamSource], request: PlaybackRequest, model: AppModel) async {
        section("A saved place past the end of the file is ignored")
        guard let sample = matroska(sources) ?? sources.first, let key = request.item.key else { return }
        let ask = model.settings.playback.askToResume
        model.settings.playback.askToResume = true
        defer {
            model.settings.playback.askToResume = ask
            PlaybackSession.forcedUniversal = false
            model.progress.removeAll { $0.key == key }
        }
        for (engine, forced) in [("Apple's player", false), ("built-in player", true)] {
            PlaybackSession.forcedUniversal = forced
            model.progress.removeAll { $0.key == key }
            model.progress.insert(PlaybackProgress(key: key, percent: 25, positionSeconds: 36_000, durationSeconds: 40_000), at: 0)
            model.startPlayback(sample, request: request)
            guard let session = await value(timeout: 3, { model.activePlayback }) else { record(false, "\(engine): the player opened", ""); continue }
            let playing = await value(timeout: 40) { session.phase == .playing && session.isPlaying && session.currentTime > 0.5 ? true : nil }
            // A place wrongly taken shows up a moment later, as a prompt or a seek to the end.
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            record(playing == true && session.resumePrompt == nil, "\(engine): plays without asking about a place ten hours into the film",
                   "phase \(session.phase), prompt \(session.resumePrompt.map { "\(Int($0)) s" } ?? "none")")
            record(session.currentTime < 11 && session.phase != .finished, "\(engine): starts from the beginning", String(format: "at %.1f", session.currentTime))
            record((session.universal != nil) == forced, "\(engine): the file is in the expected engine", "universal=\(session.universal != nil)")
            await closePlayer(session, model)
        }
    }

    /// Seconds between the loading screen leaving and the clock running at the saved place; nil if it never does.
    private static func openingStill(_ session: PlaybackSession) async -> Double? {
        guard await value(timeout: 60, { session.phase == .playing ? true : nil }) != nil else { return nil }
        let left = Date()
        var first: Double?
        return await value(timeout: 30) {
            let now = session.playbackTime
            guard now > 190 else { return nil }
            guard let from = first else { first = now; return nil }
            return now > from ? Date().timeIntervalSince(left) : nil
        }
    }

    /// A saved place inside the file resumes there, with and without the question, on both engines.
    private static func checkResumeInside(_ source: StreamSource, request: PlaybackRequest, model: AppModel) async {
        section("A saved place inside the file resumes there [network]")
        guard let key = request.item.key else { record(false, "setup", "no media key"); return }
        let length = Double(request.item.runtimeMinutes ?? 90) * 60
        guard length > 400 else { notTested("film long enough to come back to"); return }
        let ask = model.settings.playback.askToResume
        defer {
            model.settings.playback.askToResume = ask
            PlaybackSession.forcedUniversal = false
            model.progress.removeAll { $0.key == key }
        }
        for (engine, forced) in [("Apple's player", false), ("built-in player", true)] {
            PlaybackSession.forcedUniversal = forced
            // Without the question: straight to the place.
            model.settings.playback.askToResume = false
            model.progress.removeAll { $0.key == key }
            model.progress.insert(PlaybackProgress(key: key, percent: 200 / length * 100, positionSeconds: 200, durationSeconds: length), at: 0)
            model.startPlayback(source, request: request)
            guard let session = await value(timeout: 3, { model.activePlayback }) else { record(false, "\(engine): the player opened", ""); continue }
            let still = await openingStill(session)
            record(still.map { $0 < 1 } ?? false, "\(engine): the loading screen stays until the picture moves",
                   still.map { String(format: "still for %.2f s after it left", $0) } ?? "never moved")
            let there = await value(timeout: 60) { session.phase == .playing && session.currentTime > 195 && session.currentTime < 270 ? session.currentTime : nil }
            record(there != nil && session.resumePrompt == nil, "\(engine): resumes at 3:20 without asking",
                   there.map { String(format: "at %.0f", $0) } ?? "phase \(session.phase), at \(Int(session.currentTime)) s")
            record((session.universal != nil) == forced, "\(engine): the stream is in the expected engine", "universal=\(session.universal != nil)")
            await closePlayer(session, model)

            // With the question: it names the place, and Start from the Beginning really starts there.
            model.settings.playback.askToResume = true
            model.progress.removeAll { $0.key == key }
            model.progress.insert(PlaybackProgress(key: key, percent: 200 / length * 100, positionSeconds: 200, durationSeconds: length), at: 0)
            model.startPlayback(source, request: request)
            guard let asked = await value(timeout: 3, { model.activePlayback }) else { record(false, "\(engine): the player opened", ""); continue }
            let prompt = await value(timeout: 45) { asked.resumePrompt }
            record(prompt.map { abs($0 - 200) < 1 } ?? false, "\(engine): asks before resuming at 3:20", prompt.map { TimeFormat.clock($0) } ?? "no prompt, phase \(asked.phase)")
            if prompt != nil {
                asked.answerResume(false)
                let began = await value(timeout: 30) { asked.phase == .playing && asked.isPlaying && asked.currentTime < 30 ? asked.currentTime : nil }
                record(began != nil, "\(engine): Start from the Beginning plays from the start", String(format: "at %.0f", asked.currentTime))
            }
            await closePlayer(asked, model)

            // The Continue Watching resume screen has already asked, so with the question on the player still doesn't.
            for (choice, words) in [(AppModel.StartChoice.resume, "Resume"), (.beginning, "Start from the Beginning")] {
                model.progress.removeAll { $0.key == key }
                model.progress.insert(PlaybackProgress(key: key, percent: 200 / length * 100, positionSeconds: 200, durationSeconds: length), at: 0)
                model.startPlayback(source, request: request, start: choice)
                guard let chosen = await value(timeout: 3, { model.activePlayback }) else { record(false, "\(engine): the player opened", ""); continue }
                let landed = await value(timeout: 60) { () -> Double? in
                    guard chosen.phase == .playing, chosen.isPlaying, chosen.currentTime > 0.5 else { return nil }
                    let t = chosen.currentTime
                    return choice == .resume ? (t > 195 && t < 270 ? t : nil) : (t < 30 ? t : nil)
                }
                record(landed != nil && chosen.resumePrompt == nil, "\(engine): \(words) from the resume screen plays without asking again",
                       landed.map { String(format: "at %.0f", $0) } ?? "phase \(chosen.phase), at \(Int(chosen.currentTime)) s, asked \(chosen.resumePrompt != nil)")
                await closePlayer(chosen, model)
            }
        }
    }

    // MARK: Scenarios

    /// Whether two entries are the same file. A server may give one a new link, and so a new id, each time it is asked.
    private static func isFile(_ a: StreamSource, _ b: StreamSource) -> Bool {
        a.id == b.id || (a.providerID == b.providerID && a.filename != nil && a.filename == b.filename && a.traits.sizeBytes == b.traits.sizeBytes)
    }

    private static func checkSwitchingSource(_ sources: [StreamSource], request: PlaybackRequest, model: AppModel) async {
        section("Switching source mid-film keeps the place [network]")
        guard let other = sources.dropFirst().first else { notTested("film with two files"); return }
        guard let session = await start(sources[0], request: request, model: model, label: "first source") else { return }
        session.seek(to: 60)
        let landed = await value(timeout: 10) { session.currentTime > 55 && session.seekTarget == nil ? true : nil }
        record(landed == true, "the first source reached the requested position", "at \(session.currentTime) s")
        let before = session.currentTime, length = session.duration
        session.switchSource(to: other)
        let playing = await value(timeout: 40) { isFile(session.source, other) && session.phase == .playing && session.currentTime > 1 ? true : nil }
        // What the server answered, never where the file is.
        record(playing == true, "the other source plays", "phase \(session.phase), \(isFile(session.source, other) ? "the other one" : session.source.id == sources[0].id ? "still the first" : "neither of the two"), "
               + "same name \(session.source.filename == other.filename), notice \(session.notice ?? "none"), at \(Int(session.currentTime))")
        let kept = await value(timeout: 10) { abs(session.currentTime - before) <= 12 ? session.currentTime : nil }
        // Another cut of the film rightly starts at its beginning.
        if abs(session.duration - length) < 2 {
            record(kept != nil, "position kept across the switch", String(format: "was %.0f, now %.0f", before, session.currentTime))
        } else { line(String(format: "  the other file is %.0f s longer or shorter, now at %.0f", abs(session.duration - length), session.currentTime)) }
        await screen("switched-source")
        await closePlayer(session, model)
    }

    /// Someone trying one source after another, faster than any of them opens: the last one chosen plays, from the same place, and none of
    /// those passed over comes back later. It says how long the last one took, as a median with the shortest and longest.
    private static func checkRapidSwitching(_ sources: [StreamSource], request: PlaybackRequest, model: AppModel) async {
        section("Choosing one source after another, faster than they open")
        let previous = model.settings.playback
        defer { model.settings.playback = previous }
        model.settings.playback.askToResume = false
        for engine in [PlayerEngine.automatic, .builtIn] {
            guard let good = engine == .automatic ? plain(sources) : matroska(sources) ?? sources.first else { notTested("film for \(engine)"); continue }
            model.settings.playback.playerEngine = engine
            guard let session = await start(good, request: request, model: model, label: "\(engine)") else { continue }
            if engine == .automatic { record(session.universal == nil, "in Apple's player", "") }
            // What is found under each id is the same file, so only the switching is timed.
            session.lookUpForCheck = { try await Task.sleep(for: .milliseconds(60)); return $0 }
            session.seek(to: min(60, session.duration / 3), exact: true)
            _ = await value(timeout: 12) { session.seekTarget == nil ? true : nil }
            session.setPlaybackSpeed(1.25)
            var times: [Double] = [], kept = true, right = true, stayed = true
            for (round, gap) in [0, 40, 90, 200, 500, 900].enumerated() {
                let before = session.playbackTime
                var last = good
                for step in 0..<4 {
                    last.id = "\(good.id)-\(round)-\(step)"
                    session.switchSource(to: last)
                    if step < 3 { try? await Task.sleep(for: .milliseconds(gap)) }
                }
                let began = Date(), wanted = last.id
                let playing = await value(timeout: 20) {
                    session.source.id == wanted && session.phase == .playing && session.isPlaying && session.playbackTime > 1 ? Date().timeIntervalSince(began) : nil
                }
                guard let playing else {
                    record(false, "\(engine): the last one chosen plays (\(gap) ms apart)", "phase \(session.phase), \(session.source.id == wanted ? "the last one" : "another one")")
                    right = false
                    break
                }
                times.append(playing)
                // A file opens at the last whole picture before the place, which can be ten seconds back.
                if !(before - 11 ... before + 14).contains(session.playbackTime) { kept = false; line(String(format: "  %d ms apart: was %.0f, now %.0f", gap, before, session.playbackTime)) }
                try? await Task.sleep(for: .seconds(1.5))
                if session.source.id != wanted || session.phase != .playing { stayed = false }
            }
            record(right, "\(engine): the last one chosen plays, however quick the choosing", "\(times.count) rounds")
            record(kept, "\(engine): each carries on from the same place", "")
            record(stayed, "\(engine): none of those passed over comes back", "")
            record(session.chosenSpeed == 1.25, "\(engine): the speed stays as it was set", "\(session.chosenSpeed)")
            let sorted = times.sorted()
            if let first = sorted.first, let most = sorted.last {
                line(String(format: "  \(engine): from the last choice to playing, median %.2f s (%.2f–%.2f)", sorted[sorted.count / 2], first, most))
            }
            await closePlayer(session, model)
        }
    }

    #if !os(macOS)
    /// A call comes and goes. The system's messages are sent by hand, since a simulator can't ring: what they do to the sound of
    /// a real device isn't seen here.
    private static func checkInterruptions(_ sources: [StreamSource], request: PlaybackRequest, model: AppModel) async {
        section("A call in the middle, and headphones that go away")
        let previous = model.settings.playback
        defer { model.settings.playback = previous }
        model.settings.playback.askToResume = false
        func call(_ type: AVAudioSession.InterruptionType) {
            NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: nil, userInfo: [
                AVAudioSessionInterruptionTypeKey: type.rawValue,
                AVAudioSessionInterruptionOptionKey: type == .ended ? AVAudioSession.InterruptionOptions.shouldResume.rawValue : 0])
        }
        for engine in [PlayerEngine.automatic, .builtIn] {
            guard let good = engine == .automatic ? plain(sources) : matroska(sources) ?? sources.first else { notTested("film for \(engine)"); continue }
            model.settings.playback.playerEngine = engine
            guard let session = await start(good, request: request, model: model, label: "\(engine)") else { continue }
            _ = await value(timeout: 10) { session.isPlayingState && session.playbackTime > 1 ? true : nil }
            // What the system does to Apple's player.
            if session.universal == nil { session.player.pause() }
            call(.began)
            try? await Task.sleep(for: .seconds(1.5))
            record(!session.isPlaying, "\(engine): it stops for a call", "")
            call(.ended)
            let on = await value(timeout: 5) { session.isPlaying ? true : nil }
            record(on == true, "\(engine): it goes on afterwards", "")
            session.pausePlayback()
            try? await Task.sleep(for: .seconds(1))
            call(.began)
            call(.ended)
            try? await Task.sleep(for: .seconds(1))
            record(!session.isPlaying, "\(engine): a film that was paused before the call stays paused", "")
            if session.universal != nil {
                session.resumePlayback()
                try? await Task.sleep(for: .seconds(1))
                NotificationCenter.default.post(name: AVAudioSession.routeChangeNotification, object: nil, userInfo: [
                    AVAudioSessionRouteChangeReasonKey: AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue])
                try? await Task.sleep(for: .seconds(0.5))
                record(!session.isPlaying, "\(engine): it stops when the headphones go away", "")
            }
            await closePlayer(session, model)
        }
    }
    #endif

    #if os(iOS)
    /// The small window has only what Apple's player draws: it takes the subtitles over, keeps them through a change of source, and gives
    /// them back. iPhone simulators have no picture in picture; iPad ones do.
    private static func checkPictureInPicture(_ sources: [StreamSource], request: PlaybackRequest, model: AppModel) async {
        section("Picture in picture takes the subtitles along and gives them back")
        guard AVPictureInPictureController.isPictureInPictureSupported() else { notTested("device with picture in picture"); return }
        guard let good = plain(sources) else { notTested("film for Apple's player"); return }
        guard let session = await start(good, request: request, model: model, label: "picture in picture") else { return }
        defer { session.stop() }
        let captions = session.streamCaptions
        guard let window = await value(timeout: 8, { captions.window }) else { record(false, "there is a window to open", ""); return }
        record(!captions.drawnByTheSystem, "in the app Marquee draws the subtitles", "")
        window.startPictureInPicture()
        let opened = await value(timeout: 10) { window.isPictureInPictureActive ? true : nil }
        record(opened == true, "the window opens", "")
        guard opened == true else { return }
        record(captions.drawnByTheSystem && captions.lines.isEmpty, "the system draws them there", "")
        record(session.isPlaying, "the film goes on", "phase \(session.phase)")
        let before = session.playbackTime
        var other = good
        other.id += "-in-window"
        session.lookUpForCheck = { $0 }
        session.switchSource(to: other)
        let moved = await value(timeout: 20) { session.source.id == other.id && session.phase == .playing && session.playbackTime > 0.5 ? true : nil }
        record(moved == true && abs(session.playbackTime - before) < 12, "another source carries on in the window", String(format: "was %.0f, now %.0f", before, session.playbackTime))
        record(captions.drawnByTheSystem == window.isPictureInPictureActive, "and whoever shows the picture draws its subtitles", "window open: \(window.isPictureInPictureActive)")
        window.stopPictureInPicture()
        let back = await value(timeout: 10) { !window.isPictureInPictureActive && !captions.drawnByTheSystem ? true : nil }
        record(back == true, "back in the app Marquee draws them again", "")
        window.startPictureInPicture()
        _ = await value(timeout: 10) { captions.drawnByTheSystem ? true : nil }
        // The next file needs the built-in player, which has no small window.
        model.settings.playback.playerEngine = .builtIn
        defer { model.settings.playback.playerEngine = .automatic }
        other.id += "-built-in"
        session.switchSource(to: other)
        let builtIn = await value(timeout: 20) { session.source.id == other.id && session.universal != nil && session.phase == .playing ? true : nil }
        record(builtIn == true, "a file for the built-in player plays in the app", "phase \(session.phase)")
        let own = await value(timeout: 6) { !captions.drawnByTheSystem ? true : nil }
        record(own == true, "and the subtitles are Marquee's again", "")
        await closePlayer(session, model)
    }
    #endif

    private static func checkSkipIntro(_ source: StreamSource, request: PlaybackRequest, model: AppModel) async {
        section("Skip Intro [network]")
        // A file with no marked intro is given one, so the button has something to do.
        var source = source
        if !source.segments.contains(where: { $0.kind == .intro }) { source.segments.append(SkipSegment(kind: .intro, start: 5, end: 25)) }
        guard let segment = source.segments.first(where: { $0.kind == .intro }) else { return }
        guard let session = await start(source, request: request, model: model, label: "intro source") else { return }
        session.seek(to: segment.start + 1)
        let shown = await value(timeout: 10) { session.activeSegment?.kind == .intro ? true : nil }
        record(shown == true, "Skip Intro offered during the intro", "segment \(Int(segment.start))–\(Int(segment.end)) s")
        await screen("skip-intro")
        if let active = session.activeSegment {
            session.skip(active)
            let past = await value(timeout: 8) { session.currentTime >= segment.end - 0.1 ? session.currentTime : nil }
            record(past != nil, "skipping lands after the intro", String(format: "at %.1f", session.currentTime))
        }
        // Credits with a scene in them: skipping stops at the scene, nothing offers to skip that, and the rest can be.
        session.segments = SkipSegmentResolver.aroundScenes([SkipSegment(kind: .credits, start: 40, end: 90), SkipSegment(kind: .scene, start: 60, end: 72)])
        session.seek(to: 41, exact: true)
        let credits = await value(timeout: 10) { session.activeSegment?.kind == .credits ? session.activeSegment : nil }
        if let credits { session.skip(credits) }
        let scene = await value(timeout: 8) { session.currentTime >= 59.9 ? session.currentTime : nil }
        record((scene ?? 99) < 64, "skipping the credits stops at the scene", String(format: "at %.1f of 60–72", session.currentTime))
        try? await Task.sleep(for: .seconds(1))
        record(session.activeSegment == nil, "nothing offers to skip the scene", "\(String(describing: session.activeSegment))")
        session.seek(to: 74, exact: true)
        let rest = await value(timeout: 10) { session.activeSegment?.end == 90 ? true : nil }
        record(rest == true, "the credits after it can be skipped", "at \(Int(session.currentTime))")
        await closePlayer(session, model)

        // By itself, in both players.
        let previous = model.settings.playback
        defer { model.settings.playback = previous; PlaybackSession.forcedUniversal = false }
        model.settings.playback.skipIntro = .automatic
        model.settings.playback.askToResume = false
        for builtIn in [false, true] {
            PlaybackSession.forcedUniversal = builtIn
            let name = builtIn ? "the built-in player" : "Apple's player"
            guard let session = await start(source, request: request, model: model, label: name) else { continue }
            session.seek(to: segment.start + 1, exact: true)
            // The clock can still read where the film was opened, until the seek above has landed.
            let past = await value(timeout: 15) { (segment.end - 0.1...segment.end + 5).contains(session.currentTime) ? session.currentTime : nil }
            record((past ?? 0) > 0 && (past ?? 99) < segment.end + 5, "\(name) skips the intro by itself and lands after it", String(format: "at %.1f, intro to %.0f", session.currentTime, segment.end))
            await closePlayer(session, model)
        }
    }

    private static func broken(_ id: String) -> StreamSource {
        StreamSource(id: id, category: .addons, providerID: "check", providerName: "Broken Source", title: "Broken", filename: "broken.m3u8",
                     location: .url(URL(string: "https://flow.invalid/broken/master.m3u8")!, headers: [:]))
    }

    /// A file that was there when the sources were listed and isn't any more.
    private static func missing(_ id: String) -> StreamSource {
        StreamSource(id: id, category: .addons, providerID: "check", providerName: "Missing File", title: "Missing", filename: "missing.mkv",
                     location: .url(URL(fileURLWithPath: "/nonexistent/flow-player-check/missing.mkv"), headers: [:]))
    }

    private static func checkFallback(_ good: StreamSource, request: PlaybackRequest, model: AppModel) async {
        section("A source that won't start falls back to the next [network]")
        let failover = model.settings.playback.tryNextSourceOnFailure
        defer { model.settings.playback.tryNextSourceOnFailure = failover }
        model.settings.playback.tryNextSourceOnFailure = true
        model.startPlayback(broken("check-broken-1"), request: request, alternatives: [good])
        guard let session = await value(timeout: 3, { model.activePlayback }) else { record(false, "player opened", ""); return }
        let moved = await value(timeout: 45) { isFile(session.source, good) && session.phase == .playing ? true : nil }
        record(moved == true, "moved on to the working source by itself", "now \(session.source.id), phase \(session.phase)")
        await closePlayer(session, model)
    }

    private static func checkFailedReplacement(_ sources: [StreamSource], request: PlaybackRequest, model: AppModel) async {
        section("Switching to a missing file goes back to the playing source")
        guard let good = matroska(sources) ?? sources.first else { return }
        let previous = model.settings.playback
        defer { model.settings.playback = previous }
        model.settings.playback.tryNextSourceOnFailure = true
        model.settings.playback.askToResume = false
        // A failed replacement is a startup failure even when the title has already
        // played. A reconnect loop on the missing file used to cost up to 37 seconds.
        for engine in [PlayerEngine.automatic, .builtIn] {
            model.settings.playback.playerEngine = engine
            guard let playing = await start(good, request: request, model: model, label: "switch fallback") else { continue }
            playing.seek(to: 6, exact: true)
            let landed = await value(timeout: 12) { playing.seekTarget == nil && (5.5...8).contains(playing.playbackTime) ? true : nil }
            record(landed == true, "\(engine) reached the saved place before switching", "time \(playing.playbackTime)")
            playing.switchSource(to: missing("missing-replacement"))
            let recovered = await value(timeout: 12) {
                playing.source.id == good.id && playing.phase == .playing && playing.isPlaying &&
                    (4...9).contains(playing.playbackTime) ? true : nil
            }
            record(recovered == true, "\(engine) skips a missing replacement and keeps the place",
                   "phase \(playing.phase), position \(playing.playbackTime)")
            await closePlayer(playing, model)
        }
        section("A replacement opens but never plays")
        model.settings.playback.playerEngine = .builtIn
        for (fails, seeks) in [(false, false), (true, false), (false, true)] {
            guard let playing = await start(good, request: request, model: model, label: "interrupt switch") else { continue }
            playing.seek(to: 6, exact: true)
            let landed = await value(timeout: 12) { playing.seekTarget == nil && (5.5...8).contains(playing.playbackTime) ? true : nil }
            playing.pausePlayback()
            var middle = good, last = good
            middle.id += "-opening"
            last.id += "-last"
            // Not by its id: a media server asked for the file again can give it another.
            playing.holdsNextBeforePlay = true
            playing.switchSource(to: middle)
            let opened = await value(timeout: 8) { playing.phase == .connecting(0.7) ? playing.universal : nil }
            guard landed == true, let engine = opened else {
                record(false, "intercepted the second file before playback", "phase \(playing.phase)")
                await closePlayer(playing, model)
                continue
            }
            // It has to be stopped here for the rest to mean anything.
            try? await Task.sleep(for: .milliseconds(500))
            record(playing.phase == .connecting(0.7) && playing.universal === engine, "the second file is held before it plays", "phase \(playing.phase)")
            // A restart notification and stale clock can precede the first frame at the requested time.
            if seeks { playing.seek(to: 3, exact: true) }
            engine.onSeekFinished?()
            engine.onTime?(0)
            let range: ClosedRange<Double> = seeks ? 2...4 : 4...9
            record(range.contains(playing.displayTime), "stopping now would keep the requested place", "at \(playing.displayTime)")
            if fails { engine.onFailed?("loading failed") } else { playing.switchSource(to: last) }
            // A media server is asked for the file again on a switch, and what it gives has an id of its own.
            let wanted = LastSource(good)
            let returned = await value(timeout: 12) {
                wanted.isSameFile(as: playing.source) && playing.phase == .playing && playing.isPlaying &&
                    range.contains(playing.playbackTime) ? true : nil
            }
            let action = seeks ? "keeps a manual seek during a switch" : "keeps the place through a second switch"
            record(returned == true, fails ? "keeps the place after a loaded file fails" : action,
                   "phase \(playing.phase), at \(playing.playbackTime), playing \(playing.isPlaying), "
                   + (wanted.isSameFile(as: playing.source) ? "the same file" : "another file"))
            await closePlayer(playing, model)
        }
    }

    /// A tracking service that can be cut off. It keeps what it is told, as the real one does.
    private actor FlakyService: TrackingService {
        nonisolated let kind: TrackerKind = .trakt
        private let books = LocalTracker(library: LocalLibrary()) { _ in }
        private var reachable = false
        private(set) var told = 0
        func connect() { reachable = true }
        private func ask() throws { if !reachable { throw FlowError.offline("No connection") } }
        func profile() async throws -> UserProfile? { try ask(); return nil }
        func playbackProgress() async throws -> [PlaybackProgress] { try ask(); return try await books.playbackProgress() }
        func removePlaybackProgress(_ progress: PlaybackProgress) async throws { try ask() }
        func history(limit: Int) async throws -> [HistoryEntry] { try ask(); return try await books.history(limit: limit) }
        func watchedMovies() async throws -> Set<Int> { try ask(); return try await books.watchedMovies() }
        func watchedShows() async throws -> [ShowWatchState] { try ask(); return try await books.watchedShows() }
        func markWatched(_ item: MediaItem, episodes: [EpisodeRef]?, at date: Date) async throws { try ask(); told += 1; try await books.markWatched(item, episodes: episodes, at: date) }
        func markUnwatched(_ item: MediaItem, episodes: [EpisodeRef]?) async throws { try ask(); told += 1; try await books.markUnwatched(item, episodes: episodes) }
        func scrobble(_ action: ScrobbleAction, request: PlaybackRequest, percent: Double) async throws { try ask() }
    }

    private static func checkTrackingOffline(model: AppModel) async {
        section("Marking things watched with no connection, and taking a title out of Up Next")
        let film = MediaItem(type: .movie, ids: ExternalIDs(tmdb: 496243), title: "Parasite")
        let service = FlakyService()
        model.trackerForCheck = service
        await model.setWatched(film, episodes: nil, watched: true)
        record(model.isWatched(film), "it counts as watched at once", model.toast ?? "no message")
        await model.refreshLibrary(force: true)
        record(model.isWatched(film), "a refresh that can't reach the service doesn't undo it", "")
        await service.connect()
        await model.refreshLibrary(force: true)
        let told = await service.told, left = await model.outbox.pending.count
        let known = (try? await service.watchedMovies().contains(496243)) == true
        record(told == 1 && known && left == 0, "the service hears of it once, when it is back", "told \(told) times, \(left) waiting")
        record(model.isWatched(film), "and it is still watched here", "")
        model.trackerForCheck = nil
        await model.refreshLibrary(force: true)

        guard let entry = model.continueWatching.first(where: { $0.key.type == .show }) else { notTested("show in Up Next"); return }
        await model.removeFromContinueWatching(entry)
        await model.refreshLibrary(force: true)
        record(!model.continueWatching.contains { $0.key == entry.key }, "a removed show stays out after a refresh", "\(entry.id)")
        if let episode = entry.episode, let item = await model.hydrate([entry.key]).first {
            await model.setWatched(item, episodes: [episode], watched: true)
            await model.refreshLibrary(force: true)
            record(model.continueWatching.contains { $0.key == entry.key }, "watching another episode brings it back", "\(model.continueWatching.map(\.id))")
        }
    }

    /// Sources listed a while ago are looked up again before they open, which can take as long as the provider does.
    private static func checkSlowLookup(_ sources: [StreamSource], request: PlaybackRequest, model: AppModel) async {
        section("Changing source while its link is looked up")
        guard let good = matroska(sources) ?? sources.first else { return }
        let previous = model.settings.playback
        defer { model.settings.playback = previous }
        model.settings.playback.tryNextSourceOnFailure = true
        model.settings.playback.askToResume = false
        var other = good, third = good
        other.id += "-looked-up"
        third.id += "-third"
        func plays(_ session: PlaybackSession, _ id: String, within seconds: Double = 15) async -> Bool {
            await value(timeout: seconds) { session.source.id == id && session.phase == .playing && session.isPlaying ? true : nil } == true
        }

        if let session = await start(good, request: request, model: model, label: "reconnect during a lookup") {
            session.lookUpForCheck = { try await Task.sleep(for: .seconds(3)); return $0 }
            session.switchSource(to: other)
            let told = await value(timeout: 2) { session.notice }
            record(told != nil && isFile(session.source, good), "says it is switching while the link is looked up", told ?? "no notice")
            session.retry()
            record(await plays(session, other.id), "the choice survives a reconnect", "now \(session.source.id), phase \(session.phase)")

            session.lookUpForCheck = { _ in throw SourceResolutionFailure.rateLimited }
            session.switchSource(to: third)
            let refused = await value(timeout: 3) { session.notice == SourceResolutionFailure.rateLimited.localizedDescription ? true : nil }
            record(refused == true && isFile(session.source, other) && session.phase == .playing, "a refused lookup leaves the film playing and says why",
                   "notice \(session.notice ?? "none"), phase \(session.phase)")
            await closePlayer(session, model)
        }

        if let session = await start(good, request: request, model: model, label: "end during a lookup") {
            var answered = false
            session.lookUpForCheck = { next in
                defer { answered = true }
                // A provider that answers even after it was cancelled.
                try? await Task.sleep(for: .seconds(1))
                while session.phase == .playing { await Task.yield(); usleep(20_000) }
                return next
            }
            session.seek(to: max(session.duration - 2, 0), exact: true)
            session.switchSource(to: other)
            _ = await value(timeout: 20) { answered ? true : nil }
            try? await Task.sleep(for: .seconds(1))
            record(answered && isFile(session.source, good) && session.phase != .playing, "a film that ends during a lookup stays ended",
                   "now \(session.source.id), phase \(session.phase), answered \(answered), at \(String(format: "%.1f of %.1f", session.playbackTime, session.duration)), playing \(session.isPlaying), status \(session.player.timeControlStatus.rawValue)")
            await closePlayer(session, model)
        }

        // The lookup is asked once more when the source settings change under it, instead of leaving the loading screen up.
        model.startPlayback(missing("check-lookup-missing"), request: request, alternatives: [other, third])
        if let session = await value(timeout: 3, { model.activePlayback }) {
            var asked: [String] = []
            session.lookUpForCheck = { next in
                asked.append(next.id)
                if asked.count == 1 { throw CancellationError() }
                return next
            }
            record(await plays(session, other.id), "a settings change during fail-over still reaches the next source", "asked \(asked.count) times, phase \(session.phase)")
            await closePlayer(session, model)
        } else { record(false, "player opened", "") }

        // The failed stream's own fail-over must not replace what the viewer picks, and is still there if the pick has no link.
        for refuses in [false, true] {
            model.startPlayback(missing("check-lookup-pick"), request: request, alternatives: [other, third])
            guard let session = await value(timeout: 3, { model.activePlayback }) else { record(false, "player opened", ""); return }
            session.lookUpForCheck = { next in
                try await Task.sleep(for: .seconds(2))
                if refuses, next.id == third.id { throw SourceResolutionFailure.noMatches }
                return next
            }
            session.switchSource(to: third)
            let expected = refuses ? other.id : third.id
            record(await plays(session, expected), refuses ? "a pick with no link falls back to the next source" : "a pick wins over fail-over",
                   "now \(session.source.id), phase \(session.phase)")
            await closePlayer(session, model)
        }

        // Every lookup refused: the error screen, never an endless loading screen.
        model.startPlayback(missing("check-lookup-none"), request: request, alternatives: [other, third])
        if let session = await value(timeout: 3, { model.activePlayback }) {
            session.lookUpForCheck = { _ in throw SourceResolutionFailure.unavailable }
            let message = await value(timeout: 15) { () -> String? in if case .failed(let text) = session.phase { return text }; return nil }
            record(message != nil, "no source with a link shows the error screen", message ?? "phase \(session.phase)")
            await closePlayer(session, model)
        } else { record(false, "player opened", "") }
    }

    #if !os(tvOS)
    private static func checkLeavingADownload(_ server: URL, request: PlaybackRequest) async {
        section("A download is under way as the app closes")
        let manager = DownloadManager.shared
        manager.items.filter { $0.sourceTitle == "Check" }.forEach(manager.remove)
        let source = StreamSource(id: "leave", category: .addons, providerID: "check", providerName: "Check", title: "Check", filename: "film.mkv",
                                  location: .url(server.appendingPathComponent("slow/film.mkv"), headers: [:]))
        _ = manager.start(source: source, request: request, location: .appStorage)
        let begun = await value(timeout: 30) { (manager.items.first { $0.sourceTitle == "Check" }?.progress ?? 0) > 0.1 ? true : nil }
        record(begun == true, "it has begun", "")
    }

    private static func checkReturningToADownload() async {
        section("The download went on while the app was closed")
        let manager = DownloadManager.shared
        // Only the check's own: a Mac's downloads may be there too.
        func mine() -> DownloadItem? { manager.items.first { $0.sourceTitle == "Check" } }
        let done = await value(timeout: 20) { mine()?.state == .finished ? true : nil }
        let size = mine().flatMap { try? FileManager.default.attributesOfItem(atPath: manager.localURL(for: $0).path)[.size] as? Int }
        record(done == true && size == 8_000_000, "the whole file is there", "\(mine().map { "\($0.state) \($0.error ?? "")" } ?? "gone"), \(size ?? 0) bytes")
        mine().map(manager.remove)
    }

    /// Play, Resume and the next episode use what is saved on the device, whatever its file was called when it was asked for.
    private static func checkPlayingSaved(_ server: URL, request: PlaybackRequest, model: AppModel) async {
        section("Play uses the downloaded copy")
        // The server's film is two minutes long, and one that short in place of a whole title is taken for a refusal.
        var request = request
        request.item.runtimeMinutes = 2
        let manager = DownloadManager.shared
        let link = manager.newLink
        let rule = manager.usesCellular
        manager.items.filter { $0.sourceTitle == "Check" }.forEach(manager.remove)
        defer {
            manager.items.filter { $0.sourceTitle == "Check" }.forEach(manager.remove)
            manager.newLink = link
            manager.usesCellular = rule
        }
        manager.newLink = { _ in nil }
        func source(_ path: String, bytes: Int64? = nil) -> StreamSource {
            var traits = StreamTraits()
            traits.sizeBytes = bytes
            return StreamSource(id: path, category: .addons, providerID: "check", providerName: "Check", title: "Check",
                                location: .url(server.appendingPathComponent(path), headers: [:]), traits: traits)
        }
        func save(_ path: String, for request: PlaybackRequest) async -> DownloadItem? {
            let before = Set(manager.items.map(\.id))
            guard manager.start(source: source(path), request: request, location: .appStorage) == nil,
                  let id = manager.items.first(where: { !before.contains($0.id) })?.id else { return nil }
            return await value(timeout: 30) { manager.items.first { $0.id == id && !$0.isUnderWay } }
        }
        let full = manager.start(source: source("film", bytes: 900_000_000_000_000), request: request, location: .appStorage)
        record(full != nil && manager.items.allSatisfy { $0.sourceTitle != "Check" }, "a film too big for the device is refused at once", full ?? "it began")
        for (path, what) in [("page", "a web page"), ("playlist", "a playlist"), ("error", "an error message"), ("empty", "an empty answer")] {
            let item = await save(path, for: request)
            record(item?.state == .failed, "\(what) isn't kept as a film", item?.error ?? "\(item?.state as Any)")
            item.map(manager.remove)
        }
        let film = await save("film", for: request)
        record(film?.state == .finished && film?.fileName.hasSuffix(".mkv") == true, "the file is named for what it holds", film?.fileName ?? "gone")
        await model.play(request.item)
        record(model.activePlayback?.source.providerID == "downloads" && model.sourcePickerRequest == nil, "Play starts it without looking for sources",
               model.activePlayback?.source.providerID ?? "no player")
        if let session = model.activePlayback {
            let runs = await value(timeout: 20) { session.currentTime > 1 ? true : nil }
            record(runs == true, "and it plays", "phase \(session.phase) at \(session.currentTime)")
            await closePlayer(session, model)
        }
        // As saved by earlier versions: a Matroska film called ".mp4".
        if let film {
            let wrong = manager.localURL(for: film).deletingPathExtension().appendingPathExtension("mp4")
            try? FileManager.default.copyItem(at: manager.localURL(for: film), to: wrong)
            defer { try? FileManager.default.removeItem(at: wrong) }
            model.startPlayback(StreamSource(id: "wrong", category: .mediaServers, providerID: "downloads", providerName: "Downloaded", title: "Check",
                                             filename: wrong.lastPathComponent, location: .url(wrong, headers: [:])), request: request, start: .beginning)
            if let session = model.activePlayback {
                // Long enough to be worth resuming: a place in the first hundredth isn't kept.
                let runs = await value(timeout: 20) { session.currentTime > 4 ? true : nil }
                record(runs == true, "one saved under the wrong name plays too", "phase \(session.phase) at \(session.currentTime)")
                await closePlayer(session, model)
            }
        }
        // The list is worked out again a moment after the player closes.
        if let entry = await value(timeout: 5, { model.continueWatching.first { $0.key == request.item.key } }) {
            model.offerResume(request.item, entry: entry, action: .resume)
            record(model.activePlayback?.source.providerID == "downloads" && model.resumeRequest == nil, "Resume uses it", model.activePlayback?.source.providerID ?? "no player")
            if let session = model.activePlayback { await closePlayer(session, model) }
        } else { record(false, "Resume uses it", "the film isn't in Continue Watching") }
        await model.showSources(for: request.item, episode: nil)
        record(model.sourcePickerRequest != nil && model.sourcePickerWaits, "Other Sources opens the list", "")
        model.sourcePickerRequest = nil
        if let entry = model.continueWatching.first(where: { $0.episode != nil }), let ref = entry.episode, let show = await model.hydrate([entry.key]).first {
            let next = PlaybackRequest(item: show, episode: Episode(showTMDB: entry.key.tmdbID, season: ref.season, number: ref.episode + 1, title: "Next"))
            let saved = await save("film", for: next)
            let found = await model.matchingSource(for: next, like: source("film"))
            record(saved != nil && found?.providerID == "downloads", "the next episode comes from the device", found?.providerID ?? "nothing")
            record(manager.saved(after: ref, of: show)?.id == saved?.id, "and is found with no list of episodes", "")
        } else { record(false, "the next episode comes from the device", "no episode in Continue Watching") }
        // The rule changes halfway: the rest of the file arrives under the new one.
        manager.items.filter { $0.sourceTitle == "Check" }.forEach(manager.remove)
        if manager.start(source: source("slow/film.mkv"), request: request, location: .appStorage) == nil {
            func mine() -> DownloadItem? { manager.items.first { $0.sourceTitle == "Check" } }
            _ = await value(timeout: 30) { (mine()?.progress ?? 0) > 0.2 ? true : nil }
            manager.usesCellular.toggle()
            let done = await value(timeout: 60) { mine()?.state == .finished ? true : nil }
            let data = mine().flatMap { try? Data(contentsOf: manager.localURL(for: $0), options: .mappedIfSafe) }
            let whole = data?.count == 8_000_000 && data?.enumerated().allSatisfy { Int($0.element) == $0.offset % 251 } == true
            record(done == true && whole, "changing Download on Cellular carries on with the same file", "\(mine()?.state as Any), \(data?.count ?? 0) bytes")
        }
    }

    /// Downloads against a server that drops the connection, refuses an old link, and counts what it is asked for.
    private static func checkDownloads(_ server: URL, request: PlaybackRequest) async {
        section("Downloads carry on after a drop, a pause and an expired link")
        let manager = DownloadManager.shared
        let link = manager.newLink
        defer { manager.newLink = link }
        func source(_ path: String) -> StreamSource {
            StreamSource(id: path, category: .addons, providerID: "check", providerName: "Check", title: "Check", filename: "film.mkv",
                         location: .url(server.appendingPathComponent(path), headers: ["X-Check": "yes"]))
        }
        func begin(_ path: String) -> String? {
            let before = Set(manager.items.map(\.id))
            guard manager.start(source: source(path), request: request, location: .appStorage) == nil else { return nil }
            return manager.items.first { !before.contains($0.id) }?.id
        }
        func item(_ id: String) -> DownloadItem? { manager.items.first { $0.id == id } }
        func whole(_ id: String) -> Bool {
            guard let item = item(id), let data = try? Data(contentsOf: manager.localURL(for: item), options: .mappedIfSafe) else { return false }
            // The server's film is the numbers 0 to 250 over and over, so a piece missing or repeated shows.
            return data.count == 8_000_000 && data.enumerated().allSatisfy { Int($0.element) == $0.offset % 251 }
        }
        for (path, what) in [("drops/film.mkv", "a dropped connection"), ("busy/film.mkv", "a busy server")] {
            guard let id = begin(path) else { record(false, what, "didn't start"); continue }
            let done = await value(timeout: 60) { item(id)?.state == .finished ? true : nil }
            record(done == true && whole(id), "the whole file arrives after \(what)", "\(item(id).map { "\($0.state) \($0.error ?? "")" } ?? "gone")")
            item(id).map(manager.remove)
        }
        manager.newLink = { _ in source("plain/film.mkv") }
        if let id = begin("expired/film.mkv") {
            let done = await value(timeout: 40) { item(id)?.state == .finished ? true : nil }
            record(done == true && whole(id), "an expired link is replaced and the file arrives", "\(item(id).map { "\($0.state) \($0.error ?? "")" } ?? "gone")")
            item(id).map(manager.remove)
        }
        manager.newLink = { _ in nil }
        if let id = begin("expired/film.mkv") {
            let failed = await value(timeout: 40) { item(id)?.state == .failed ? item(id)?.error : nil }
            record(failed != nil, "with no new link it says so", failed ?? "\(item(id)?.state as Any)")
            item(id).map(manager.remove)
        }
        if let id = begin("slow/film.mkv") {
            _ = await value(timeout: 30) { (item(id)?.progress ?? 0) > 0.2 ? true : nil }
            item(id).map(manager.pause)
            let at = item(id)?.progress ?? 0
            try? await Task.sleep(for: .seconds(3))
            record(item(id)?.state == .paused && item(id)?.progress == at, "pausing holds it", "\(item(id)?.state as Any) at \(at)")
            item(id).map(manager.resume)
            let done = await value(timeout: 60) { item(id)?.state == .finished ? true : nil }
            record(done == true && whole(id), "carrying on finishes the same file", "\(item(id)?.state as Any)")
            item(id).map(manager.remove)
        }
        // A server that doesn't say how long the file is: the row counts what has arrived instead of standing at 0%.
        if let id = begin("unsized/film.mkv") {
            let so = await value(timeout: 30) { (item(id)?.written ?? 0) > 1_000_000 && item(id)?.state == .downloading ? item(id) : nil }
            record(so != nil, "a file of unknown length says how much there is", so.map { DownloadPolicy.amount(progress: $0.progress, written: $0.written, total: $0.bytes) } ?? "\(item(id)?.written as Any)")
            let done = await value(timeout: 60) { item(id)?.state == .finished ? true : nil }
            record(done == true && whole(id), "and arrives whole", "\(item(id).map { "\($0.state) \($0.error ?? "")" } ?? "gone")")
            // Deleted in the Files app: not a finished download any more, and a tap fetches it again.
            if let saved = item(id) {
                try? FileManager.default.removeItem(at: manager.localURL(for: saved))
                manager.noticeDeletedFiles()
                let told = await value(timeout: 10) { item(id)?.state == .failed ? item(id)?.error : nil }
                record(told != nil, "a file deleted outside the app is no longer called finished", told ?? "\(item(id)?.state as Any)")
                item(id).map(manager.resume)
                let again = await value(timeout: 60) { item(id)?.state == .finished ? true : nil }
                record(again == true && whole(id), "and a tap fetches it again", "\(item(id)?.state as Any)")
            }
            item(id).map(manager.remove)
        }
        let rule = manager.usesCellular
        defer { manager.usesCellular = rule }
        if let id = begin("slow/film.mkv") {
            _ = await value(timeout: 30) { (item(id)?.progress ?? 0) > 0.2 ? true : nil }
            // There and back at once: what the session that was left still reports isn't about the one that has it now.
            manager.usesCellular.toggle()
            try? await Task.sleep(for: .seconds(1))
            manager.usesCellular.toggle()
            let done = await value(timeout: 60) { item(id)?.state == .finished ? true : nil }
            record(done == true && whole(id), "changing the connection finishes the same file", "\(item(id).map { "\($0.state) \($0.error ?? "")" } ?? "gone")")
            item(id).map(manager.remove)
        }
    }
    #endif

    private static func checkFailure(request: PlaybackRequest, model: AppModel) async {
        section("A source that can't play shows the error screen")
        model.startPlayback(broken("check-broken-2"), request: request, alternatives: [])
        guard let session = await value(timeout: 3, { model.activePlayback }) else { record(false, "player opened", ""); return }
        let message = await value(timeout: 45) { if case .failed(let m) = session.phase { return m }; return nil }
        record(message != nil, "error screen shown", message ?? "phase \(session.phase)")
        if let message {
            let jargon = ["NSURL", "Domain", "error -", "(null)", "Optional("].contains { message.contains($0) }
            record(!jargon, "error reads in plain words", message + (session.failureDetail.map { " | detail: \($0)" } ?? ""))
        }
        await screen("error")
        await closePlayer(session, model)
    }

    /// The error screen shows Try Another Source only when there is another to try, and that button plays it.
    private static func checkMissingFile(_ sources: [StreamSource], request: PlaybackRequest, model: AppModel) async {
        section("A file that is gone shows the error screen with Try Another Source")
        guard let good = matroska(sources) ?? sources.first else { return }
        let failover = model.settings.playback.tryNextSourceOnFailure
        // With fail-over on the player moves on by itself and the error screen never shows.
        model.settings.playback.tryNextSourceOnFailure = false
        defer {
            model.settings.playback.tryNextSourceOnFailure = failover
            PlaybackSession.forcedUniversal = false
        }
        for (engine, forced) in [("Apple's player", false), ("built-in player", true)] {
            PlaybackSession.forcedUniversal = forced
            model.startPlayback(missing("check-missing-1"), request: request, alternatives: [good])
            guard let session = await value(timeout: 3, { model.activePlayback }) else { record(false, "\(engine): the player opened", ""); continue }
            let message = await value(timeout: 45) { if case .failed(let m) = session.phase { return m }; return nil }
            record(message != nil, "\(engine): the error screen shows", message ?? "phase \(session.phase)")
            if let message {
                let jargon = ["NSURL", "Domain", "error -", "(null)", "Optional("].contains { message.contains($0) }
                record(!jargon, "\(engine): the error reads in plain words", message)
            }
            record(session.canTryAnotherSource, "\(engine): Try Another Source is offered", "canTryAnotherSource=\(session.canTryAnotherSource)")
            await screen("missing-file-\(forced ? "builtin" : "apple")")
            PlaybackSession.forcedUniversal = false
            session.tryNextSource()
            let moved = await value(timeout: 40) { isFile(session.source, good) && session.phase == .playing && session.isPlaying ? true : nil }
            record(moved == true, "\(engine): Try Another Source plays the next source", "now \(session.source.id), phase \(session.phase)")
            await closePlayer(session, model)

            // Nothing else to try: no button.
            PlaybackSession.forcedUniversal = forced
            model.startPlayback(missing("check-missing-2"), request: request, alternatives: [])
            guard let alone = await value(timeout: 3, { model.activePlayback }) else { record(false, "\(engine): the player opened", ""); continue }
            let gone: Bool? = await value(timeout: 45) { () -> Bool? in if case .failed = alone.phase { return true }; return nil }
            record(gone != nil && !alone.canTryAnotherSource, "\(engine): with no other source there is no Try Another Source", "phase \(alone.phase), canTryAnotherSource=\(alone.canTryAnotherSource)")
            await closePlayer(alone, model)
        }
    }

    /// A link that answers but can't carry the film never fails, so it is the wait itself that has to end.
    private static func checkSlowSource(_ server: URL, _ sources: [StreamSource], request: PlaybackRequest, model: AppModel) async {
        section("A source that is too slow gives way to another")
        guard let good = matroska(sources) ?? sources.first else { return }
        let before = model.settings.playback
        defer { model.settings.playback = before }
        model.settings.playback.askToResume = false
        func slow(_ kind: String) -> StreamSource {
            StreamSource(id: "slow-\(kind)", category: .addons, providerID: "check", providerName: "Slow", title: "Slow", filename: "film.mkv",
                         location: .url(server.appendingPathComponent("\(kind)/film.mkv"), headers: [:]))
        }
        for (kind, limit) in [("trickle", 20.0), ("silent", 22.0)] {
            model.settings.playback.tryNextSourceOnFailure = true
            model.startPlayback(slow(kind), request: request, alternatives: [good])
            guard let session = await value(timeout: 3, { model.activePlayback }) else { record(false, "\(kind): the player opened", ""); continue }
            let began = Date()
            // The trickling one may show its first pictures, and then there is no loading screen to offer another on. They can
            // come just before the offer would have, and it is judged only a while after them.
            let patience = Double(StartPatience.offerAfter + StartPatience.judgedAfterOpen + 1)
            let offered = await value(timeout: patience) { (session.isSlowToStart && session.canTryAnotherSource) || isFile(session.source, good) ? Date().timeIntervalSince(began) : nil }
            record(offered != nil, "\(kind): another source is offered or on its way", offered.map { String(format: "after %.0f s", $0) } ?? "phase \(session.phase) at \(session.currentTime)")
            await screen("slow-\(kind)")
            let moved = await value(timeout: limit) { isFile(session.source, good) && session.phase == .playing ? Date().timeIntervalSince(began) : nil }
            record(moved.map { $0 < limit + 4 } == true, "\(kind): the player moves to it by itself", moved.map { String(format: "playing after %.0f s", $0) } ?? "now \(session.source.id), phase \(session.phase) at \(session.currentTime)")
            record(session.notice?.contains("too slow") == true, "\(kind): and says why", session.notice ?? "no notice")
            await closePlayer(session, model)
        }
        // The viewer has said not to.
        model.settings.playback.tryNextSourceOnFailure = false
        model.startPlayback(slow("trickle"), request: request, alternatives: [good])
        guard let session = await value(timeout: 3, { model.activePlayback }) else { record(false, "the player opened", ""); return }
        // Before the first picture the loading screen offers another source; after it, a notice says this one can't keep up.
        let told = await value(timeout: 20) { () -> String? in
            if session.notice == PlayerNotices.sourceCannotKeepUp { return "the notice" }
            if case .connecting = session.phase, session.isSlowToStart, session.canTryAnotherSource { return "the loading screen offers another" }
            return nil
        }
        record(told != nil, "with Try the Next Source Automatically off it says the source is slow", told ?? "nothing said")
        record(session.source.id != good.id, "with Try the Next Source Automatically off it stays", "now \(session.source.id), phase \(session.phase) at \(session.currentTime)")
        await closePlayer(session, model)
    }

    private static func checkEpisodes(model: AppModel) async {
        section("Episodes: Up Next moves on by itself [network]")
        var found: (show: MediaItem, episodes: [Episode])?
        for server in model.mediaServers where found == nil {
            for entry in ((try? await server.catalogue()) ?? []).filter({ $0.type == .show && $0.ids.tmdb != nil }).prefix(3) where found == nil {
                let show = MediaItem(type: .show, ids: entry.ids, title: entry.title)
                if let episodes = try? await server.episodes(for: show, season: 1), episodes.count > 1 { found = (show, episodes) }
            }
        }
        guard let (show, episodes) = found else { notTested("show with two episodes"); return }
        let request = PlaybackRequest(item: show, episode: episodes[0])
        let offered = await SourceAggregator.collect(model.sourceProviders(), request: request, timeout: 20, distribution: .app)
        guard let source = model.rankSources(offered, for: request.item).first(where: \.isPlayable),
              let session = await start(source, request: request, model: model, label: episodes[0].code) else { return }
        let next = await value(timeout: 20) { session.upNext }
        record(next?.episode?.number == episodes[0].number + 1, "Up Next is the next episode", next?.episode?.code ?? "none")
        model.settings.playback.upNextWaitsForEnd = false
        if session.duration > 120 {
            session.seek(to: session.duration - 50)
            let countdown = await value(timeout: 45) { session.upNextCountdown }
            record(countdown != nil, "countdown appears near the end", countdown.map { "\($0) s" } ?? String(format: "none, at %.0f of %.0f", session.currentTime, session.duration))
            await screen("up-next")
            var lastState = ""
            let advanced = await value(timeout: 90) { () -> Bool? in
                let state = "\(session.request.episode?.code ?? "") \(session.phase) t=\(Int(session.currentTime)) countdown=\(session.upNextCountdown.map(String.init) ?? "-") stillWatching=\(session.asksStillWatching) closed=\(model.activePlayback == nil)"
                if state != lastState { line("    · \(state)"); lastState = state }
                return session.request.episode?.number == episodes[0].number + 1 && session.phase == .playing ? true : nil
            }
            record(advanced == true, "plays the next episode", session.request.episode?.code ?? "")
        }
        await closePlayer(session, model)
    }

    /// Resume on a title's page plays the source it last played from, not the best one; when that is gone it asks.
    private static func checkLastSource(_ model: AppModel, request: PlaybackRequest) async {
        section("Resume goes back to the last source [network]")
        guard let key = request.item.key?.description else { return }
        let before = model.settings.sources.lastSources
        // Resume needs a place to go back to, and an earlier scenario may have watched the film to its end.
        if let source = await SourceAggregator.collect(model.sourceProviders(), request: request, timeout: 15, distribution: .app).first(where: \.isPlayable),
           let first = await start(source, request: request, model: model, label: "saving a place") {
            first.seek(to: 200)
            _ = await value(timeout: 10) { first.currentTime > 195 ? true : nil }
            await closePlayer(first, model)
            try? await Task.sleep(for: .seconds(1))
        }
        defer { model.settings.sources.lastSources = before }
        let offered = await SourceAggregator.collect(model.sourceProviders(), request: request, timeout: 15, distribution: .app)
        let playable = model.rankSources(offered, for: request.item).filter { $0.isPlayable && $0.filename != nil }
        if let last = playable.last, last.id != playable.first?.id {
            model.settings.sources.lastSources[key] = LastSource(last)
            await model.resume(request.item)
            let session = await value(timeout: 20) { model.activePlayback }
            // A server can list one file twice; either copy is the file that was playing.
            let twins = playable.filter { $0.filename == last.filename && $0.providerID == last.providerID }.count
            record(session?.source.providerID == last.providerID && session?.source.filename == last.filename, "the last source plays, not the best one",
                   session.map { "same id \($0.source.id == last.id), same name \($0.source.filename == last.filename), \(twins) with that name" } ?? "no player")
            if let session { await closePlayer(session, model) }
            await model.showSources(for: request.item, episode: nil, start: .resume)
            try? await Task.sleep(for: .seconds(3))
            await screen("last-source-card")
            model.sourcePickerRequest = nil
            try? await Task.sleep(for: .seconds(1))
        } else { notTested("film with two files to come back to") }
        // Auto-Play on Highest Quality, for a title with nothing to go back to.
        let auto = model.settings.sources.autoPlay
        defer { model.settings.sources.autoPlay = auto }
        model.settings.sources.lastSources[key] = nil
        model.settings.sources.autoPlay = .highestQuality
        await model.play(request.item, start: .beginning)
        let best = await value(timeout: 25) { model.activePlayback }
        let top = playable.map(\.traits.resolution).max()
        record(best != nil && best?.source.traits.resolution == top, "Auto-Play on Highest Quality takes the best picture", (best?.source.traits.resolution.label ?? "no player") + ", best \(top?.label ?? "none")")
        if let best { await closePlayer(best, model) }
        model.settings.sources.autoPlay = .off
        model.settings.sources.lastSources[key] = LastSource(providerID: offered.first?.providerID ?? "", filename: "gone.mkv", date: Date())
        await model.resume(request.item)
        try? await Task.sleep(for: .seconds(4))
        // The list, in the resume's own sheet or, on iPhone, in one of its own once the opening has given up.
        record(model.activePlayback == nil && (model.resumeRequest?.action == .lastSource || model.sourcePickerRequest != nil), "when it is gone nothing else starts",
               model.activePlayback == nil ? "\(model.resumeRequest?.action as Any)" : "something plays")
        await screen("last-source-gone")
        model.resumeRequest = nil
        model.sourcePickerRequest = nil
    }

    private static func checkResumePrompt(_ source: StreamSource, request: PlaybackRequest, model: AppModel) async {
        section("Resume [network]")
        let ask = model.settings.playback.askToResume
        defer { model.settings.playback.askToResume = ask }
        guard let first = await start(source, request: request, model: model, label: "saving a place") else { return }
        first.seek(to: 200)
        _ = await value(timeout: 10) { first.currentTime > 195 ? true : nil }
        await closePlayer(first, model)
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        model.settings.playback.askToResume = true
        model.startPlayback(source, request: request)
        guard let session = await value(timeout: 3, { model.activePlayback }) else { record(false, "player opened", ""); return }
        let prompt = await value(timeout: 20) { session.resumePrompt }
        record(prompt != nil, "Ask Before Resuming offers the saved place", prompt.map { TimeFormat.clock($0) } ?? "no prompt")
        await screen("resume-prompt")
        if prompt != nil {
            session.answerResume(true)
            let resumed = await value(timeout: 15) { session.phase == .playing && session.currentTime > 190 ? session.currentTime : nil }
            record(resumed != nil, "Resume starts from there", String(format: "at %.0f", session.currentTime))
        }
        await closePlayer(session, model)
    }

    /// The panels that float over the picture, for looking at.
    /// Changes the font and the size while a film's own subtitles are on screen, as the Style tab does.
    private static func checkSubtitleLook(model: AppModel, fixtures: [FormatFixture]) async {
        section("How subtitles look")
        let before = model.settings.subtitles
        defer { model.settings.subtitles = before }
        for (index, fixture) in fixtures.enumerated() {
            model.settings.subtitles = SubtitleSettings()
            model.settings.subtitles.autoSelect = .always
            let source = StreamSource(id: "look-\(index)", category: .addons, providerID: "check", providerName: "Subtitle check",
                                      title: fixture.title, filename: fixture.filename, location: .url(fixture.url, headers: fixture.headers ?? [:]))
            let playback = PlaybackRequest(item: MediaItem(type: .movie, ids: ExternalIDs(), title: "Subtitles \(index + 1)"))
            guard let session = await start(source, request: playback, model: model, label: "subtitles \(index + 1)") else { continue }
            let route = session.universal != nil ? "builtin" : session.usesRemux ? "mkv" : "direct"
            record(await value(timeout: 15) { session.showsSubtitles ? true : nil } == true, "\(route): the film's own subtitles are on", fixture.url.lastPathComponent)
            // The bar over the picture goes first.
            try? await Task.sleep(for: .seconds(6))
            // Each line lasts ten seconds, so most of these have to change the one already on screen.
            for font in SubtitleFont.allCases {
                model.settings.subtitles.font = font
                try? await Task.sleep(for: .seconds(1))
                await screen("\(route)-\(font.rawValue)")
            }
            model.settings.subtitles.font = .system
            for size in SubtitleStyleOptions.sizeSteps {
                model.settings.subtitles.fontScale = size
                try? await Task.sleep(for: .seconds(1))
                await screen("\(route)-size-\(Int(size * 100))")
            }
            model.settings.subtitles.fontScale = 1
            model.settings.subtitles.edgeStyle = .none
            try? await Task.sleep(for: .seconds(1))
            await screen("\(route)-no-edge")
            model.settings.subtitles.background = .solid
            try? await Task.sleep(for: .seconds(1))
            await screen("\(route)-box")
            model.settings.subtitles.background = .none
            model.settings.subtitles.edgeStyle = .dropShadow
            #if !os(macOS)
            if session.universal == nil {
                record(await value(timeout: 15) { session.streamCaptions.lines.isEmpty ? nil : true } == true, "\(route): Marquee draws the lines", fixture.url.lastPathComponent)
                #if os(iOS)
                await checkCaptionsHandedBack(session, route: route, file: fixture.url.lastPathComponent)
                #endif
                await session.turnOffSubtitles()
                try? await Task.sleep(for: .seconds(2))
                record(session.streamCaptions.lines.isEmpty, "\(route): Off takes the line away", fixture.url.lastPathComponent)
            }
            #endif
            await closePlayer(session, model)
        }
    }

    #if os(iOS)
    /// On another screen only what Apple's player draws is seen: there it has the lines, and gives them back afterwards. The other
    /// screen is pretended. Picture in Picture hands over the same way, but starts only from the player's own button.
    private static func checkCaptionsHandedBack(_ session: PlaybackSession, route: String, file: String) async {
        let captions = session.streamCaptions
        captions.onAnotherScreen = true
        // Longer than a line lasts, so the next one has come.
        try? await Task.sleep(for: .seconds(11))
        record(captions.lines.isEmpty, "\(route): another screen leaves the lines to Apple's player", file)
        await screen("\(route)-another-screen")
        captions.onAnotherScreen = false
        record(await value(timeout: 15) { captions.lines.isEmpty ? nil : true } == true, "\(route): Marquee draws them again after it", file)
        // For the eye: Apple's last line must be gone, not left on the picture beside Marquee's.
        await screen("\(route)-just-back")
        try? await Task.sleep(for: .seconds(11))
        await screen("\(route)-own-again")
    }
    #endif

    private static func checkPanels(_ source: StreamSource, request: PlaybackRequest, model: AppModel) async {
        section("Panels over a bright picture [network]")
        guard let session = await start(source, request: request, model: model, label: "panels") else { return }
        try? await Task.sleep(nanoseconds: 5_000_000_000)
        session.showsInfo = true
        await screen("panel-info")
        session.showsInfo = false
        #if os(iOS)
        session.tourPanel = "options"
        await screen("panel-options")
        session.tourPanel = nil
        #endif
        session.show(notice: "Switching to 1080p BluRay…")
        await screen("panel-notice")
        await closePlayer(session, model)
    }

    // MARK: Helpers

    /// Waits for playback at the beginning or near an explicitly requested resume point.
    private static func start(_ source: StreamSource, request: PlaybackRequest, model: AppModel, label: String,
                              audioOnly: Bool = false, resumeAt: Double? = nil, askBeforeResume: Bool = false) async -> PlaybackSession? {
        guard !Task.isCancelled else { return nil }
        let began = Date()
        model.startPlayback(source, request: request, start: resumeAt != nil && !askBeforeResume ? .resume : nil)
        guard let session = await value(timeout: 3, { model.activePlayback }) else { record(false, "player opened", label); return nil }
        var firstResumeTime: Double?
        var showedPrompt = false
        let playing = await value(timeout: 40) { () -> Bool? in
            if session.resumePrompt != nil {
                showedPrompt = true
                session.answerResume(askBeforeResume)
            }
            if case .failed = session.phase { return false }
            guard session.phase == .playing, session.isPlaying else { return nil }
            if let resumeAt {
                let time = session.playbackTime
                guard (resumeAt - 3.25 ... resumeAt + 5).contains(time) else { return nil }
                if firstResumeTime == nil { firstResumeTime = time }
                guard let firstResumeTime, time - firstResumeTime >= 0.5 else { return nil }
            }
            #if os(iOS) || os(tvOS)
            if !audioOnly && ProcessInfo.processInfo.environment["FLOW_CHECK_REQUIRE_PICTURE"] != "0" {
                if let engine = session.universal {
                    guard engine.videoSize.width > 0, engine.info["vo-configured"] == "yes" else { return nil }
                } else if !session.nativePictureReady {
                    return nil
                }
            }
            #endif
            return true
        }
        let seconds = Date().timeIntervalSince(began)
        if askBeforeResume { record(showedPrompt, "offers the saved position before resuming", label) }
        if playing == true {
            let detail = resumeAt == nil ? String(format: "%.1f s to playback", seconds)
                : String(format: "%.1f s to playback from %.1f s", seconds, session.playbackTime)
            record(true, resumeAt == nil ? "starts playing" : "resumes near the saved point", detail)
            return session
        }
        record(false, "starts playing", "phase \(session.phase) after \(Int(seconds)) s")
        await diagnose(session)
        await screen("failed-\(kind(source).replacingOccurrences(of: " ", with: "-"))")
        session.stop()
        return nil
    }

    /// The same with Auto-Play on, from Play on a film's own page: with what the page opened ahead, and with that thrown away.
    private static func measurePageStarts(_ files: [(source: StreamSource, request: PlaybackRequest)], model: AppModel) async {
        let settings = model.settings.sources, playback = model.settings.playback
        defer { model.settings.sources = settings; model.settings.playback = playback }
        model.settings.sources.autoPlayFirstSource = true
        model.settings.playback.askToResume = false
        var seen = Set<String>()
        for file in files where file.request.episode == nil && seen.insert(file.request.id).inserted {
            for way in ["opened by the page", "thrown away"] {
                PlaybackSession.cancelFocusedSource()
                await MatroskaHeaderCache.shared.clear()
                model.paths[model.selectedTab] = [.detail(file.request.item)]
                try? await Task.sleep(for: .seconds(8))
                if way == "thrown away" {
                    PlaybackSession.cancelFocusedSource()
                    await MatroskaHeaderCache.shared.clear()
                }
                let shown = await firstPicture(model) { Task { await model.play(file.request.item, start: .beginning) } }
                line("  \(file.request.item.title), \(way): " + (shown.map { String(format: "%.2f s", $0) } ?? "no picture")
                     + (model.activePlayback?.universal != nil ? " built-in" : ""))
                model.activePlayback?.stop()
                _ = await value(timeout: 8) { model.activePlayback == nil ? true : nil }
                model.paths[model.selectedTab] = []
                try? await Task.sleep(for: .seconds(6))
            }
        }
    }

    /// Seconds until the film `begin` starts has a picture. Looked at often, since a good start is over in half a second.
    private static func firstPicture(_ model: AppModel, _ begin: () -> Void) async -> Double? {
        let asked = ContinuousClock.now
        begin()
        while asked.duration(to: .now) < .seconds(30), !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(30))
            guard let session = model.activePlayback else { continue }
            if case .failed = session.phase { return nil }
            guard session.phase == .playing, session.isPlaying, session.universal != nil || session.nativePictureReady else { continue }
            let took = asked.duration(to: .now).components
            return Double(took.seconds) + Double(took.attoseconds) / 1e18
        }
        return nil
    }

    /// How long the first picture takes: with nothing opened beforehand, with the file found and its index read, and with its
    /// opening read too, as after a few seconds in the source list. The same file each time, and each title begins with another
    /// of the three, since a server may remember a file it has just been asked for.
    private static func measureStarts(_ files: [(source: StreamSource, request: PlaybackRequest)], model: AppModel) async {
        let ways = ["cold", "index", "opening"]
        var seen = Set<String>(), times: [String: [Double]] = [:]
        for file in files where container(file.source) == .matroska && file.source.traits.hdr.isEmpty && seen.insert(file.request.id).inserted {
            line("  \(file.request.item.title) — \(kind(file.source))")
            for step in ways.indices {
                let way = ways[(step + seen.count - 1) % ways.count]
                PlaybackSession.cancelFocusedSource()
                await MatroskaHeaderCache.shared.clear()
                if way != "cold" {
                    PlaybackSession.prepareFocusedSource(file.source, indexOnly: way == "index")
                    try? await Task.sleep(for: .seconds(4))
                }
                let shown = await firstPicture(model) { model.startPlayback(file.source, request: file.request, start: .beginning) }
                let steps = model.activePlayback?.remuxSteps.lines.filter { $0.contains(" opened") || $0.contains(" prepared") }.map { $0.trimmingCharacters(in: .whitespaces).prefix(14) } ?? []
                line("    \(step + 1). \(way): " + (shown.map { String(format: "%.2f s", $0) } ?? "no picture") + " (\(steps.joined(separator: ", ")))"
                     + (model.activePlayback?.universal != nil ? " built-in" : ""))
                if let shown { times[way, default: []].append(shown) }
                model.activePlayback?.stop()
                _ = await value(timeout: 8) { model.activePlayback == nil ? true : nil }
                // Home makes Continue Watching ready again once a film has closed, in the one place there is for a file opened ahead.
                try? await Task.sleep(for: .seconds(6))
            }
        }
        for way in ways {
            let sorted = (times[way] ?? []).sorted()
            guard !sorted.isEmpty else { continue }
            line(String(format: "  %@: median %.2f s, slowest %.2f s, of %d", way, sorted[sorted.count / 2], sorted[sorted.count - 1], sorted.count))
        }
    }

    /// What the session and everything under it knew when a start stalled, so a log alone can say why.
    private static func diagnose(_ session: PlaybackSession) async {
        line("  DIAG   phase \(session.phase), notice \(session.notice ?? "-"), failureDetail \(session.failureDetail ?? "-")")
        line("  DIAG   engine: usesRemux=\(session.usesRemux), builtIn=\(session.universal != nil), built-in players still being destroyed=\(UniversalTeardowns.shared.pending)")
        for step in session.remuxSteps.lines { line("  DIAG   remux start \(step)") }
        for step in session.openingRemuxer?.trace.lines ?? [] { line("  DIAG   remuxer \(step)") }
        let player = session.player
        line("  DIAG   AVPlayer: timeControl=\(player.timeControlStatus.rawValue) rate=\(player.rate) waiting=\(player.reasonForWaitingToPlay?.rawValue ?? "-") time=\(String(format: "%.2f", player.currentTime().seconds))")
        if let item = player.currentItem {
            line("  DIAG   item: status=\(item.status.rawValue) error=\(item.error.map { ($0 as NSError).domain + " " + String(($0 as NSError).code) } ?? "-") likelyToKeepUp=\(item.isPlaybackLikelyToKeepUp) bufferEmpty=\(item.isPlaybackBufferEmpty)")
            line("  DIAG   loaded: " + item.loadedTimeRanges.map { String(format: "%.1f+%.1f", $0.timeRangeValue.start.seconds, $0.timeRangeValue.duration.seconds) }.joined(separator: ", "))
            for event in item.errorLog()?.events ?? [] { line("  DIAG   error log: \(event.errorStatusCode)") }
            for event in item.accessLog()?.events ?? [] { line("  DIAG   access log: requests=\(event.numberOfMediaRequests) stalls=\(event.numberOfStalls)") }
        } else {
            line("  DIAG   no AVPlayerItem")
        }
        line("  DIAG   session: time \(String(format: "%.2f", session.currentTime)), playbackTime \(String(format: "%.2f", session.playbackTime)), isPlaying \(session.isPlaying), buffering \(session.isBuffering), seekTarget \(session.seekTarget.map { String(format: "%.2f", $0) } ?? "-"), resume question \(session.resumePrompt != nil)")
        for entry in await session.builtInDiagnostics() ?? [] { line("  DIAG   builtin " + entry) }
        for entry in LocalHLSServer.shared.debugSnapshot().suffix(40) { line("  DIAG   hls " + entry) }
    }

    #if os(tvOS)
    /// Choosing another title as soon as Back has closed this one: its screen stays up while the player fades out.
    private static func checkChoosingWhileClosing(_ sources: [StreamSource], request: PlaybackRequest, model: AppModel) async {
        guard let key = request.item.key, let mkv = matroska(sources) ?? sources.first else { return }
        let entry = ContinueWatchingBuilder.build(progress: [PlaybackProgress(key: key, percent: 10, positionSeconds: 60)], nextUp: [])[0]
        for gap in [0, 0.1, 0.3] {
            model.startPlayback(mkv, request: request, start: .beginning)
            guard let session = model.activePlayback else { record(false, "next: after \(gap)s", "no player"); continue }
            _ = await value(timeout: 15) { session.isPlaying && session.playbackTime > 0 ? true : nil }
            session.stop()
            if gap > 0 { try? await Task.sleep(for: .seconds(gap)) }
            model.offerResume(request.item, entry: entry)
            try? await Task.sleep(for: .seconds(2))
            record(model.resumeRequest != nil, "next: the title chosen \(gap)s after Back keeps its screen", model.resumeRequest == nil ? "it was closed" : "still up")
            model.resumeRequest = nil
            try? await Task.sleep(for: .seconds(1))
        }
    }
    #endif

    /// Opening the Opus, Vorbis and PCM file straight after a built-in player closed, which once left the start
    /// "connecting" for ever. The built-in player is closed at different moments, and the next start must not wait for it.
    private static func checkReopenAfterBuiltIn(_ sources: [StreamSource], request: PlaybackRequest, model: AppModel) async {
        section("Opening the audio file straight after closing the built-in player")
        guard let builtIn = matroska(sources) ?? sources.first else { return }
        let audio = decodedAudio(sources) ?? builtIn
        defer { PlaybackSession.forcedUniversal = false }
        for delay in [0.0, 0.3, 1.0, 2.0, 3.5, 5.0] {
            PlaybackSession.forcedUniversal = true
            model.startPlayback(builtIn, request: request)
            guard let first = await value(timeout: 3, { model.activePlayback }) else { record(false, "the built-in player opened", ""); continue }
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            let wasBuiltIn = first.universal != nil
            // No waiting for the old player to be gone: the viewer doesn't wait either.
            first.stop()
            PlaybackSession.forcedUniversal = false
            let label = "closed \(Int(delay * 1000)) ms into the built-in player (built-in: \(wasBuiltIn))"
            model.startPlayback(audio, request: request)
            guard let session = await value(timeout: 3, { model.activePlayback }), session.id != first.id else { record(false, "\(label): the audio file opened", ""); continue }
            let playing = await value(timeout: 40) { () -> Bool? in
                if session.resumePrompt != nil { session.answerResume(false) }
                if case .failed = session.phase { return false }
                return session.phase == .playing && session.isPlaying ? true : nil
            }
            if playing != true { await diagnose(session) }
            let t0 = session.playbackTime
            let moved = await value(timeout: 8) { session.playbackTime > t0 + 1 ? true : nil }
            record(playing == true && moved != nil, "\(label): the audio file starts and plays", "phase \(session.phase), at \(String(format: "%.1f", session.playbackTime))")
            await closePlayer(session, model)
        }
    }

    /// Closes the player the way the viewer does and waits for it to be gone.
    private static func closePlayer(_ session: PlaybackSession, _ model: AppModel) async {
        session.stop()
        _ = await value(timeout: 8) { model.activePlayback == nil ? true : nil }
    }

    /// Back to a second in and playing, so what follows has room to run.
    @discardableResult
    private static func rewind(_ session: PlaybackSession, to seconds: Double = 1) async -> Bool {
        session.seek(to: seconds, exact: true)
        session.resumePlayback()
        // The seek has landed (the playhead is only updated when it does) and the film is moving again.
        let landed = await value(timeout: 8) { session.seekTarget == nil && abs(session.playbackTime - seconds) < 1.5 && session.isPlaying ? true : nil }
        guard landed == true else { return false }
        let at = session.playbackTime
        return await value(timeout: 5) { session.playbackTime > at + 0.3 ? true : nil } == true
    }

    /// How fast the playhead moves once a new speed has taken hold. Timing from the moment the speed is asked for counts
    /// the player's pause to refill at the new rate, which on a busy simulator made 2× read as 0.9×. So this waits until
    /// the picture is moving again, then times three seconds of film (or as much as plays in four seconds).
    private static func measuredSpeed(_ session: PlaybackSession) async -> Double {
        let asked = session.playbackTime
        _ = await value(timeout: 5) { session.playbackTime > asked + 0.5 ? true : nil }
        let from = session.playbackTime
        let began = Date()
        _ = await value(timeout: 4) { session.playbackTime >= from + 3 ? true : nil }
        return (session.playbackTime - from) / max(0.001, Date().timeIntervalSince(began))
    }

    /// Polls `probe` until it returns a value or `timeout` seconds pass. A scenario that was given up on stops waiting at once.
    private static func value<T>(timeout: Double, _ probe: () -> T?) async -> T? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let v = probe() { return v }
            if Task.isCancelled { return nil }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        return probe()
    }

    private static func screen(_ name: String) async {
        guard !Task.isCancelled else { return }
        shot += 1
        try? "\(shot):\(name)".write(to: stepURL, atomically: true, encoding: .utf8)
        // Long enough for a simulator screenshot to land.
        try? await Task.sleep(nanoseconds: 2_500_000_000)
    }

    private static func section(_ title: String) { line("\n== \(title)") }

    private static func record(_ ok: Bool, _ check: String, _ detail: String) {
        // A scenario that was given up on may still be unwinding: what it says now is noise.
        guard !Task.isCancelled else { return }
        if ok { passed += 1 } else { failed += 1 }
        let note = !ok && retrying ? " (failed on the retry too)" : ""
        let text = detail.isEmpty ? "" : " — \(detail)"
        line("  \(ok ? "PASS" : "FAIL")  \(check)\(text)\(note)")
    }

    private static func line(_ text: String) {
        guard !Task.isCancelled else { return }
        let text = StreamAuth.redacting(text)
        NSLog("FLOWCHECK %@", text)
        if held != nil { held?.append(text); return }
        write(text)
    }

    private static func write(_ text: String) {
        guard let handle = try? FileHandle(forWritingTo: logURL) else { try? (text + "\n").write(to: logURL, atomically: true, encoding: .utf8); return }
        handle.seekToEndOfFile()
        handle.write(Data((text + "\n").utf8))
        try? handle.close()
    }

    private static func finish() {
        line("")
        line("RESULT \(passed) passed, \(failed) failed, \(untested) not tested")
        try? "done".write(to: stepURL, atomically: true, encoding: .utf8)
        if ProcessInfo.processInfo.environment["FLOW_CHECK_EXIT"] == "1" {
            Darwin.exit(failed == 0 ? 0 : 1)
        }
    }
}
#endif
