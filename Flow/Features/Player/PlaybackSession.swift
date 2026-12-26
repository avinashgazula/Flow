import SwiftUI
import AVFoundation
import AVKit
import CoreMedia
import Observation
import FlowKit

#if os(iOS) || os(tvOS)
/// The time iOS lends an app that has just left the screen, handed back once, whichever of the work or the deadline comes first.
@MainActor
private final class BackgroundTaskBox {
    var id = UIBackgroundTaskIdentifier.invalid

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
#endif

/// Owns one playback: the AVPlayer, loading state, scrobbling, skip segments, subtitles and Up Next.
@MainActor
@Observable
final class PlaybackSession: Identifiable {
    enum Phase: Equatable {
        case connecting(Double)
        case playing
        case failed(String)
        case finished
    }

    let id = UUID()
    private(set) var request: PlaybackRequest
    private(set) var source: StreamSource
    let player = AVPlayer()
    /// The built-in player (libmpv), when this stream plays there instead of in Apple's. `player` then idles.
    private(set) var universal: UniversalPlayer?
    /// Why the built-in player has the stream, for the details panel.
    private(set) var universalReason: String?

    var phase: Phase = .connecting(0.05)
    @ObservationIgnored private var startup: PlaybackStartup?
    @ObservationIgnored private var firstPlayingTick: Double?
    private var timeline = PlaybackTimeline()
    var currentTime: Double { timeline.clock }
    var duration: Double = 0
    var segments: [SkipSegment] = []
    var activeSegment: SkipSegment?
    /// Those that lie within this file, which can be a shorter cut than the one that was timed.
    private var fittingSegments: [SkipSegment] { SkipSegmentResolver.fitting(segments, duration: duration) }
    var subtitle: SubtitleDocument?
    var subtitleTrack: SubtitleTrackInfo?
    /// Seconds the subtitle is delayed by (negative shows it earlier), as `SubtitleDocument.text(at:offset:)` takes it.
    var subtitleOffset: Double = 0 {
        // Subtitles the built-in player draws follow the same delay as the ones Flow draws.
        didSet { universal?.setSubtitleDelay(subtitleOffset) }
    }
    var upNext: PlaybackRequest?
    var upNextCountdown: Int? { countdown.remaining }
    /// The next episode or a skip, whichever the button over the picture is for now.
    var offer: UpNextTiming.Offer? {
        UpNextTiming.offer(segment: activeSegment, countdown: countdown.remaining, hasUpNext: upNext != nil, sleepEndsWithItem: sleepTimer == .endOfItem, duration: duration)
    }
    @ObservationIgnored private let countdown = UpNextCountdown()
    /// Counts player items, so views holding an item's tracks know to read them again.
    private(set) var itemGeneration = 0
    #if os(tvOS)
    var hasNativePlaybackItem: Bool {
        // AVPlayer is not observable by SwiftUI. This counter changes when the session installs an item.
        _ = itemGeneration
        return universal == nil && player.currentItem != nil
    }
    @ObservationIgnored weak var tvPlayerController: AVPlayerViewController?
    @ObservationIgnored private weak var nativePrerollItem: AVPlayerItem?
    @ObservationIgnored private var nativePrerollDeadline: Task<Void, Never>?
    @ObservationIgnored private var nativePrerollResult: Bool?
    @ObservationIgnored private var bufferedMovieResume: Double?
    @ObservationIgnored private var rejectedBufferedMovieURL: URL?
    var nativePictureReady: Bool { tvPlayerController?.isReadyForDisplay == true }
    var usesAutomaticTVDisplayMatching: Bool { playbackDisplayManager == nil }
    #endif
    #if os(iOS)
    @ObservationIgnored weak var pictureLayer: AVPlayerLayer?
    var nativePictureReady: Bool { pictureLayer?.isReadyForDisplay == true }
    /// Only a picture that belongs on this screen can be missing from it: not one on a television, or behind another app.
    private var expectsPictureHere: Bool {
        pictureLayer?.superlayer != nil && !player.isExternalPlaybackActive && UIApplication.shared.applicationState == .active
    }
    #elseif os(macOS)
    @ObservationIgnored weak var pictureView: AVPlayerView?
    var nativePictureReady: Bool { pictureView?.isReadyForDisplay == true }
    private var expectsPictureHere: Bool { pictureView?.window?.occlusionState.contains(.visible) == true && !player.isExternalPlaybackActive }
    #endif
    @ObservationIgnored private var pictureRecoveryTask: Task<Void, Never>?
    /// Every playable source found for this title, the current one included, for switching mid-film.
    private(set) var sources: [StreamSource]
    /// The rest of this episode's season, for the player's episode list.
    private(set) var seasonEpisodes: [Episode] = []
    /// Films like this one ("Because You Watched"), offered as its credits roll and when it ends.
    var suggestions: [MediaItem] = []
    /// The film after this one in its collection, when it's out; leads the suggestions.
    var nextInCollection: MediaItem?
    var showsSuggestions = false
    var logoPath: String?
    /// How far in the viewer was when this was opened, for the loading screen to go on showing.
    @ObservationIgnored var openingOffer: ResumeOffer?
    /// A short message over the video ("Playing English 5.1; DTS isn't supported").
    var notice: String?
    var chapters: [PlayerChapter] = []
    /// The technical details panel (iPhone, iPad and Mac; Apple TV shows them in its info panel).
    var showsInfo = false {
        didSet { universal?.setLiveStatsEnabled(showsInfo) }
    }
    /// The options or episodes panel is open (iPhone and iPad), so nothing else should float over it.
    var panelOpen = false
    /// The touch controls are on the screen, which moves Skip Intro and Up Next into their row.
    var controlsUp = false
    /// The screen ignores touches until it is unlocked, for a child's hands or a phone held in bed.
    var touchLocked = false
    /// Shazam for the song that's playing, and the songs found so far.
    let songs = SongRecognizer()
    /// Several episodes have played back to back untouched: asks before starting another.
    private(set) var asksStillWatching = false
    @ObservationIgnored private var stillWatching = StillWatching()
    /// Downloaded episodes that just finished, handed to Smart Downloads once the player has let go of
    /// their files: the countdown moves on during the credits, still reading from the file.
    @ObservationIgnored private var finishedDownloads: [PlaybackRequest] = []
    @ObservationIgnored private var replayTask: Task<Void, Never>?
    /// The source search still running when playback started, adding to `alternatives`.
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    /// What that search is for: once the player moves on to another episode, its answer is no help.
    @ObservationIgnored private var searchedRequest: String?
    /// The source failed with nothing to turn to while that search was running: what to say if it finds nothing either.
    @ObservationIgnored private var awaitingSource: String?
    @ObservationIgnored private var triedSources: Set<String> = []
    /// True while "What did they say?" has subtitles on, so the choice isn't remembered as the viewer's.
    @ObservationIgnored private var replayingWithSubtitles = false
    @ObservationIgnored private(set) var audibleGroup: AVMediaSelectionGroup?
    @ObservationIgnored private var chapterSegments: [SkipSegment] = []
    /// True when an MKV is being repackaged on the device for AVPlayer.
    private(set) var usesRemux = false
    /// Other sources for the same title, best first, for when this one won't start.
    private(set) var alternatives: [StreamSource]
    /// A saved position waiting for the viewer to choose Resume or Start Over.
    var resumePrompt: Double?
    /// Playing, but stalled waiting for data.
    var isBuffering = false
    /// Observed playing state for SwiftUI overlays (e.g. tvOS paused card and Mac bar) across AVPlayer and Universal.
    var isPlayingState = false
    var sleepTimer: SleepTimer? { didSet { scheduleSleep() } }
    /// Picture-based (Blu-ray PGS) subtitle tracks in a remuxed MKV, which Flow draws itself.
    var bitmapTracks: [PlayerTrack] = []
    private(set) var selectedBitmapTrack: Int?
    /// The lines of the file's own text subtitle, when Marquee draws it because the playlist can't carry it.
    private(set) var fileSubtitle: SubtitleDocument?
    #if !os(macOS)
    /// The stream's own subtitles, which Marquee draws.
    let streamCaptions = StreamCaptions()
    #endif
    /// The picture subtitle on screen now, placed in normalised video coordinates.
    var bitmapSubtitle: BitmapOverlay?
    #if os(iOS)
    /// Scrubbing previews for remuxed MKVs.
    @ObservationIgnored private(set) var scrubPreviewer: ScrubPreviewer?
    /// Set by the screenshot tour to show a scrubbing preview without a finger on the screen.
    var tourScrubPreview: Double?
    #endif
    /// Set by the screenshot tour to open a player panel: "options" or "advanced" on iPhone and iPad,
    /// "tv-info", "subtitle-style", "tv-chapters" or "tv-details" on Apple TV.
    var tourPanel: String?
    /// Lets the screenshot tour show "Are You Still Watching?" without sitting through episodes.
    func tourAskStillWatching(_ ask: Bool) { asksStillWatching = ask }
    /// And the Up Next countdown, which leads nowhere, and a notice.
    func tourCountdown(to next: PlaybackRequest) { upNext = next; countdown.start(from: 60) {} }
    func tourNotice(_ text: String) { show(notice: text) }

    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private var resumeAt: Double?
    /// The listed length `resumeAt` was worked out from, when the tracking service only knew a percentage.
    @ObservationIgnored var resumeEstimatedOver: Double?
    var previousDuration: Double? {
        get { timeline.previousDuration }
        set { timeline.previousDuration = newValue }
    }
    /// False when the viewer already chose where to start (the Continue Watching resume screen), so Ask Before Resuming
    /// doesn't ask a second time.
    @ObservationIgnored private let mayAskToResume: Bool
    private var asksToResume: Bool { mayAskToResume && model?.settings.playback.askToResume == true }
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var failureObserver: NSObjectProtocol?
    @ObservationIgnored private var bufferingRecoveryTask: Task<Void, Never>?
    @ObservationIgnored private weak var failedItem: AVPlayerItem?
    @ObservationIgnored private var selectionObserver: NSObjectProtocol?
    @ObservationIgnored private var readyAt: Date?
    @ObservationIgnored private var lastReport = Date.distantPast
    #if DEBUG && os(tvOS)
    @ObservationIgnored private var performanceTask: Task<Void, Never>?
    @ObservationIgnored private var lastPerformanceTime: Double?
    @ObservationIgnored private var lastPerformanceDrops: Int?
    @ObservationIgnored private var lastPerformanceStalls: Int?
    @ObservationIgnored private var lastHLSNote: String?
    #endif
    @ObservationIgnored private var skippedSegments = Set<Double>()
    /// A film's scenes during or after its credits, and whether the viewer has been told.
    @ObservationIgnored private var creditsScenes: CreditsScenes?
    @ObservationIgnored private var creditsAlertShown = false
    @ObservationIgnored private var suggestionsOffered = false
    @ObservationIgnored private var didStart = false
    /// Set by a change of source: the new one becomes the source to carry on with once it plays.
    @ObservationIgnored private var remembersNextStart = false
    // The title keeps its playback history across source changes. The replacement file
    // still needs startup checks until it has actually played.
    private var currentSourceStarted: Bool { didStart && !remembersNextStart }
    /// The place the built-in player was asked to open at, until the film is seen to have started near it.
    @ObservationIgnored private var universalOpenedAt: Double?
    @ObservationIgnored private var reconnects = ReconnectBudget()
    /// How this title's playback goes, for Share Diagnostics.
    @ObservationIgnored private let trace = PlaybackTrace()
    private var traceEngine: String { universal != nil ? "builtin" : usesRemux ? "remux" : "apple" }
    /// When the film last moved, until its place is put in the library. The place counts from then: leaving the app with a
    /// long-paused film mustn't put its old place over a newer one from another device.
    @ObservationIgnored private var movedAt: Date?
    /// Set by `close()`: whatever was still waiting on the network must not bring the player back.
    @ObservationIgnored private var isClosed = false
    @ObservationIgnored private(set) var isStopping = false
    /// What Trakt or Simkl has heard about this title, so a resume, a pause in the background or a stop is sent once and in order.
    @ObservationIgnored private let scrobbles = ScrobbleQueue()
    /// Set while `switchEpisode` runs, so the up-next countdown, a skipped credits segment and the
    /// item's own end can't each start the same switch.
    @ObservationIgnored private var switchingEpisode = false
    /// The pending reconnect after a stream dropped mid-film.
    @ObservationIgnored private var recoveryTask: Task<Void, Never>?
    /// The skip segments, suggestions and Up Next lookups for the episode on screen.
    @ObservationIgnored private var extrasTask: Task<Void, Never>?
    /// Where the last skip is heading, so quick repeated skips add up instead of each counting from `currentTime`, which is up to half a second old.
    @ObservationIgnored private var pendingSeek: (target: Double, at: Date)?
    /// The viewer's audio and subtitle picks when a dropped stream reloads, so reconnecting doesn't undo them.
    @ObservationIgnored private var keptTracks: KeptTracks?
    /// The stream's own tracks are chosen for the current item (`applyTrackSelection` got that far).
    @ObservationIgnored private var tracksApplied = false
    /// The viewer picked a subtitle themselves, which a search still running for the automatic choice must not override.
    @ObservationIgnored private var audioChosenByViewer = false
    @ObservationIgnored private var subtitleChosenByViewer = false
    @ObservationIgnored private var legibleGroup: AVMediaSelectionGroup?
    /// This stream plays in the built-in player and stays there, also when it reloads after a drop.
    @ObservationIgnored private var universalRouted = false
    /// Watches a remuxed start that never becomes ready, and whether it was already tried again.
    @ObservationIgnored private var stallTask: Task<Void, Never>?
    /// The loading screen has been up for longer than a source that is well ever takes.
    private(set) var isSlowToStart = false
    @ObservationIgnored private var patienceTask: Task<Void, Never>?
    @ObservationIgnored private var patienceSource: String?
    /// How many sources in a row were left for being too slow.
    @ObservationIgnored private var slowMoves = 0
    @ObservationIgnored private var stallRetried = false
    /// The remuxer is reading a file on this device, not a link: only then is a slow start certainly a stuck one.
    @ObservationIgnored private var remuxesLocalFile = false
    #if DEBUG
    /// `-FlowPlayerEngine universal` (and the screenshot tour) send every stream to the built-in player.
    static var forcesUniversal: Bool { forcedUniversal || UserDefaults.standard.string(forKey: "FlowPlayerEngine") == "universal" }
    nonisolated(unsafe) static var forcedUniversal = false
    /// Lets the player check interrupt one loaded file before its first frame, without racing the decoder.
    @ObservationIgnored var holdsNextBeforePlay = false
    /// Lets the player check answer a lookup slowly, or not at all, in place of a provider.
    @ObservationIgnored var lookUpForCheck: ((StreamSource) async throws -> StreamSource)?
    #endif

    private struct KeptTracks {
        var audio: String?
        var legible: String?
        var bitmap: Int?
    }
    @ObservationIgnored private let sessionID = UUID().uuidString
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    /// The remux start's steps and the remuxer being opened, for the player check's report on a start that stalls.
    @ObservationIgnored private(set) var remuxSteps = RemuxTrace()
    @ObservationIgnored private(set) var openingRemuxer: MatroskaRemuxer?
    @ObservationIgnored private var hlsToken: String?
    var usesLocalPlaybackServer: Bool { hlsToken != nil }
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var sleepTask: Task<Void, Never>?
    @ObservationIgnored private let nowPlaying = NowPlaying()
    @ObservationIgnored private var interruptionObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var interruption = PlaybackInterruption()
    @ObservationIgnored private(set) var remuxer: MatroskaRemuxer?
    @ObservationIgnored private var remuxInput: ByteSource?
    /// What it was still reading ahead would only be in the way of whatever plays next.
    private func letGoOfRemuxInput() {
        if let remote = remuxInput as? HTTPByteSource { Task { await remote.letGo() } }
        remuxInput = nil
    }
    @ObservationIgnored private var decoderRedirect: (original: URL, destination: URL)?
    @ObservationIgnored private var openingRedirect = false
    #if os(tvOS)
    @ObservationIgnored private weak var playbackDisplayManager: AVDisplayManager?
    @ObservationIgnored private var requestedFormat: (refreshRate: Float, description: CMVideoFormatDescription)?
    /// When this session last asked the TV for a display mode.
    @ObservationIgnored private var displayRequestedAt: Double?
    private static let displaySwitch = DisplaySwitchWatch()
    /// Loading while the TV changes its refresh rate; it plays once the TV can show it.
    @ObservationIgnored private weak var itemAwaitingDisplay: AVPlayerItem?
    @ObservationIgnored private var loadsDuringDisplaySwitch = false
    private static var displayCriteriaOwner: UUID?
    private struct MuxedSourceKey: Hashable, Codable {
        let file: String
        let pictureCodec: String
        let canStripDolbyVision: Bool
        let soundtrack: Int
        let atmos: Bool
        let hdrEligible: Bool
        let systemVersion: String
    }
    private struct MuxedSourceResult: Codable {
        let expiresAt: Date
        let masterRejected: Bool
    }
    private static let muxedOpeningBuffer: TimeInterval = 4
    private static let muxedSourceLifetime: TimeInterval = 15 * 60
    private static let muxedSourceDefaultsKey = "tvOS.muxedHDRRoutes.v1"
    private static var workingMuxedSources: [MuxedSourceKey: MuxedSourceResult] = {
        guard let data = UserDefaults.standard.data(forKey: muxedSourceDefaultsKey),
              let saved = try? JSONDecoder().decode([MuxedSourceKey: MuxedSourceResult].self, from: data) else { return [:] }
        let now = Date()
        return saved.filter { $0.value.expiresAt > now && $0.value.expiresAt <= now.addingTimeInterval(muxedSourceLifetime) }
    }()
    @ObservationIgnored private var triedMuxedFirst = false
    @ObservationIgnored private var masterRejectedMuxedSource = false
    @ObservationIgnored private var triedMuxedMaster = false
    @ObservationIgnored private var remuxMuxedMaster = false

    #if DEBUG
    static func clearPlaybackCheckHDRRoutes() {
        workingMuxedSources = [:]
        UserDefaults.standard.removeObject(forKey: muxedSourceDefaultsKey)
        cancelFocusedSource()
    }
    #endif
    #endif

    private static let remoteMatroskaHeaderSize = 64 * 1024
    private struct FocusedMovieSource {
        let purpose: Ahead
        let location: StreamLocation
        var resumeAt: Double?
        var indexOnly: Bool
        let expiresAt: ContinuousClock.Instant
        let source: HTTPByteSource
        let request: Task<Bool, Never>
        var opening: Task<Void, Never>
    }
    /// What a file was opened ahead for. Each has places of its own: Home making Continue Watching ready took the place of the
    /// file at the top of an open source list, and that one then had to be found all over again.
    enum Ahead { case resume, list
        /// The oldest gives way to the next. A film's opening can be 16 MB, a listed file's index a few.
        var limit: Int { self == .resume ? 3 : 7 }
        /// How long the connection stays open for the rest of the opening. A list is looked through for a while, and going on with
        /// an open connection saves the second or more a server made of links takes to begin again.
        var holds: Duration { self == .resume ? .seconds(10) : .seconds(60) }
    }
    private static var focusedMovieSources: [FocusedMovieSource] = []
    /// As long as a search's results are kept. Someone can sit on Home a while before pressing Resume, and what was fetched for
    /// them should still be there. A link that has expired by then is asked for again by the byte source itself.
    private static let focusedSourceLifetime: Duration = .seconds(5 * 60)

    /// `indexOnly` stops at the file's index and first moments: all that is worth fetching over mobile data for a press that may not
    /// come, or for a file further down a list. `pieces` is how much of the film itself comes with it otherwise.
    @discardableResult
    static func prepareFocusedSource(_ source: StreamSource, for purpose: Ahead = .list, resumeAt: Double? = nil, indexOnly: Bool = false,
                                     pieces: Int = 2) -> Task<Void, Never>? {
        let now = ContinuousClock.now
        for focused in focusedMovieSources where focused.expiresAt <= now { drop(focused) }
        func open(_ remote: HTTPByteSource, after request: Task<Bool, Never>) -> Task<Void, Never> {
            Task(priority: .utility) {
                guard await request.value, !Task.isCancelled else { return }
                try? await MatroskaRemuxer.prefetchOpening(remote, headerProbeSize: remoteMatroskaHeaderSize, cache: .shared, resumeAt: resumeAt,
                                                              indexOnly: indexOnly, pieces: pieces)
            }
        }
        if let place = focusedMovieSources.firstIndex(where: { $0.location == source.location }) {
            let held = focusedMovieSources[place]
            // Ready already, unless more of it is wanted now or the viewer would start somewhere else. Then it goes on from there.
            guard !indexOnly, held.indexOnly || (resumeAt != nil && held.resumeAt != resumeAt) else { return held.opening }
            held.opening.cancel()
            focusedMovieSources[place].resumeAt = resumeAt
            focusedMovieSources[place].indexOnly = false
            focusedMovieSources[place].opening = open(held.source, after: held.request)
            return focusedMovieSources[place].opening
        }
        guard let url = source.location.playableURL, ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              [.matroska, .unknown].contains(ContainerDetector.container(url: url, filename: source.filename)), source.category != .iptv,
              let remote = byteSource(url, headers: source.location.headers, holdsOpening: purpose.holds) as? HTTPByteSource else { return nil }
        let request = Task(priority: .utility) { (try? await remote.length()) != nil }
        if !indexOnly { Task(priority: .utility) { await MatroskaRemuxer.prefetchKnownPlace(remote, cache: .shared, resumeAt: resumeAt) } }
        let opening = open(remote, after: request)
        let others = focusedMovieSources.filter { $0.purpose == purpose }
        for old in others.prefix(max(0, others.count + 1 - purpose.limit)) { drop(old) }
        focusedMovieSources.append(FocusedMovieSource(purpose: purpose, location: source.location, resumeAt: resumeAt, indexOnly: indexOnly,
                                                      expiresAt: now + focusedSourceLifetime, source: remote, request: request, opening: opening))
        return opening
    }

    private static func drop(_ focused: FocusedMovieSource) {
        focusedMovieSources.removeAll { $0.source === focused.source }
        focused.opening.cancel()
        focused.request.cancel()
        Task { await focused.source.letGo() }
    }

    /// Lets go of what was opened ahead: for one purpose, or all of it.
    static func cancelFocusedSource(_ purpose: Ahead? = nil, keeping location: StreamLocation? = nil) {
        for focused in focusedMovieSources where (purpose == nil || focused.purpose == purpose) && focused.location != location { drop(focused) }
    }

    private static func takeFocusedSource(_ location: StreamLocation) async -> HTTPByteSource? {
        let ready = focusedMovieSources.first { $0.location == location }
        if let ready { focusedMovieSources.removeAll { $0.source === ready.source } }
        // The film being started has the connection to itself.
        cancelFocusedSource()
        guard let focused = ready else { return nil }
        // A quick Select never waits for speculative media. Playback reuses any
        // data that arrived and fetches the rest on its normal path.
        focused.opening.cancel()
        guard focused.expiresAt > .now else {
            focused.request.cancel()
            return nil
        }
        return await withTaskCancellationHandler {
            await focused.request.value ? focused.source : nil
        } onCancel: {
            focused.request.cancel()
        }
    }
    /// Remux without Dolby Vision and Atmos signalling: set after the player turns the full version down.
    @ObservationIgnored private var remuxCompatible = false
    @ObservationIgnored private var remuxWithoutAtmos = false
    /// Observed, so the Apple TV player can hide tracks absent from the muxed HDR stream.
    private(set) var remuxMuxed = false
    /// The loading screen's progress (Settings → Playback → Loading Screen).
    var showsLoadingProgress: Bool { model?.settings.playback.showLoadingProgress ?? true }
    /// The player's own error, for the error screen's details (domain and code say more than its wording).
    var failureDetail: String?
    @ObservationIgnored private var bitmapTask: Task<Void, Never>?
    /// Choosing the audio and subtitle tracks once the stream's are known.
    @ObservationIgnored private var trackTask: Task<Void, Never>?
    /// Japanese animation (see `TrackSelection.isAnime`); only looked up when Anime Audio is set.
    @ObservationIgnored private var isAnime = false
    @ObservationIgnored private var animeTask: Task<Void, Never>?
    /// Anime or not, by title, so each episode doesn't ask TMDb again.
    private static var animeTitles: [String: Bool] = [:]
    /// Picture subtitle ids sit above the stream's own options in `TrackSelection`'s numbering.
    private static let bitmapTrackBase = 10_000

    init(model: AppModel, request: PlaybackRequest, source: StreamSource, resumeAt: Double?, alternatives: [StreamSource] = [],
         asksToResume: Bool = true) {
        self.model = model
        self.mayAskToResume = asksToResume
        self.alternatives = alternatives
        self.sources = ([source] + alternatives).filter { $0.location.playableURL != nil }
        self.request = request
        self.source = source
        self.resumeAt = resumeAt
        self.subtitleOffset = model.settings.subtitles.defaultOffsetSeconds
        self.logoPath = request.item.logoPath
        configureAudioSession()
        observeInterruptions()
        load(source)
        extrasTask = Task { [weak self] in await self?.loadExtras() }
        #if DEBUG && os(tvOS)
        startPerformanceLogging()
        #endif
    }

    #if DEBUG && os(tvOS)
    /// Opt-in diagnostics for a real library stream; the normal player UI is untouched.
    private func startPerformanceLogging() {
        guard ProcessInfo.processInfo.environment["FLOW_PERF_DIAG"] == "1" else { return }
        performanceTask = Task { [weak self] in
            while let self, !Task.isCancelled, !self.isClosed {
                self.logPerformance()
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
            }
        }
    }

    private func logPerformance() {
        let time = playbackTime
        let advanced = lastPerformanceTime.map { String(format: "%.2f", max(0, time - $0)) } ?? "-"
        lastPerformanceTime = time
        let item = player.currentItem
        let events = item?.accessLog()?.events ?? []
        let drops = universal?.info["frame-drop-count"].flatMap(Int.init)
            ?? (events.isEmpty ? nil : events.reduce(0) { $0 + max(0, $1.numberOfDroppedVideoFrames) })
        let stalls = universal == nil && !events.isEmpty ? events.reduce(0) { $0 + max(0, $1.numberOfStalls) } : nil
        func change(_ current: Int?, _ previous: inout Int?) -> String {
            defer { previous = current }
            guard let current, let previous else { return "-" }
            return String(max(0, current - previous))
        }
        let dropped = change(drops, &lastPerformanceDrops)
        let stalled = change(stalls, &lastPerformanceStalls)
        let buffer = universal?.bufferedAhead ?? item?.loadedTimeRanges.map(\.timeRangeValue)
            .first(where: { $0.containsTime(player.currentTime()) })
            .map { max(0, $0.end.seconds - player.currentTime().seconds) }
        let engine = universal != nil ? "built-in" : usesRemux ? "MKV remux" : usesLocalPlaybackServer ? "AVPlayer buffered" : "AVPlayer direct"
        let activeRemux = usesRemux && universal == nil ? remuxer : nil
        let video = activeRemux?.videoSummary ?? universal?.info["video-format"] ?? "-"
        let audio = audibleGroup.flatMap { item?.currentMediaSelection.selectedMediaOption(in: $0)?.title }
            ?? activeRemux?.audio.first?.label ?? universal?.info["audio-codec-name"] ?? "-"
        let decoded = activeRemux?.decodedSummary.joined(separator: ", ")
        let throughput = !usesLocalPlaybackServer && universal == nil ? (events.last?.observedBitrate ?? 0) / 1_000_000 : 0
        NSLog("FLOWPERF engine=%@ reason=%@ video=%@ audio=%@ decoded=%@ hwdec=%@ time=%.2f advance5s=%@ dropped5s=%@ stalls5s=%@ buffer=%.1f throughput=%.1fMb/s waiting=%@ picture=%@",
              engine, universalReason ?? "-", video, audio, decoded.flatMap { $0.isEmpty ? nil : $0 } ?? "-",
              universal?.info["hwdec-current"] ?? "-", time, advanced, dropped, stalled,
              buffer ?? -1, throughput, isBuffering ? "yes" : "no",
              tvPlayerController == nil ? "no-controller" : nativePictureReady ? "ready" : "waiting")
        if usesRemux {
            let notes = LocalHLSServer.shared.debugSnapshot()
            let start = lastHLSNote.flatMap { notes.lastIndex(of: $0).map { $0 + 1 } } ?? max(0, notes.count - 10)
            for note in notes.dropFirst(start) where note.contains("<-") { NSLog("FLOWPERF HLS %@", note) }
            lastHLSNote = notes.last
        }
    }
    #endif

    /// After a call or Siri, pick up again if the system says to and the film was playing. Apple's player stops by itself when
    /// something takes the sound, or when headphones are unplugged or taken out; the built-in one has to be told.
    private func observeInterruptions() {
        #if os(iOS) || os(tvOS)
        let center = NotificationCenter.default
        interruptionObservers = [
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
                guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt, let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
                let options = (note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt).map(AVAudioSession.InterruptionOptions.init(rawValue:)) ?? []
                MainActor.assumeIsolated { self?.interrupted(type, offersToResume: options.contains(.shouldResume)) }
            },
            center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
                guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                      AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
                MainActor.assumeIsolated { if let self, self.universal != nil, self.isPlaying { self.pausePlayback() } }
            },
        ]
        #endif
    }

    #if os(iOS) || os(tvOS)
    private func interrupted(_ type: AVAudioSession.InterruptionType, offersToResume: Bool) {
        switch type {
        case .began:
            var isOpening = false
            if case .connecting = phase { isOpening = true }
            // `isPlayingState` is what was last heard from Apple's player, which can have stopped already without having said so.
            interruption.began(isPlaying: isPlaying || isPlayingState || isOpening)
            if let universal, isPlaying { universal.pause() }
        case .ended:
            guard interruption.ended(systemOffersToResume: offersToResume) else { return }
            // The call took the audio session with it. Apple's player asks for it back itself.
            if universal != nil { configureAudioSession() }
            resumePlayback()
        @unknown default: break
        }
    }
    #endif

    private func beginNowPlaying() {
        guard let model else { return }
        let handlers = NowPlaying.Handlers(
            play: { [weak self] in self?.resumePlayback() },
            pause: { [weak self] in self?.pausePlayback() },
            toggle: { [weak self] in self?.togglePlay() },
            skip: { [weak self] seconds in self?.seek(by: seconds) },
            seek: { [weak self] position in self?.nowPlayingSeek(position) })
        nowPlaying.begin(title: request.episode?.title ?? request.item.title,
                         subtitle: request.episode != nil ? "\(request.item.title) · \(request.episode!.shortCode)" : request.item.year.map(String.init),
                         artwork: request.item.smallBackdropURL ?? request.item.tmdbPosterURL,
                         skipForward: model.settings.playback.seekForwardSeconds, skipBackward: model.settings.playback.seekBackwardSeconds,
                         handlers: handlers)
    }

    var title: String { request.item.title }
    /// The episode under a show's name. A film's name says enough.
    var subtitleLine: String? {
        guard let ep = request.episode else { return nil }
        return "\(ep.shortCode) · \(ep.title)"
    }

    // MARK: Loading

    private func configureAudioSession() { PlaybackAudio.begin() }

    private func load(_ source: StreamSource, reuseRemuxInput: Bool = false, preparedRemux: MatroskaRemuxer? = nil) {
        guard !isClosed else { return }
        trace.opened(source)
        guard let url = source.location.playableURL else {
            fail("This source can't be played directly.")
            return
        }
        loadTask?.cancel()
        stallTask?.cancel()
        recoveryTask?.cancel()
        startup?.mark(.cancelled)
        startup = PlaybackStartup.enabled()
        startup?.mark(.opening)
        firstPlayingTick = nil
        timeline.beginAttempt(hasSavedResume: resumeAt != nil)
        // An analysis of the old stream's soundtrack says nothing about the new one's.
        subtitleSync.cancel()
        teardownObservers()
        releaseRemux()
        openingRedirect = false
        if !reuseRemuxInput {
            decoderRedirect = nil
            letGoOfRemuxInput()
            #if os(tvOS)
            triedMuxedFirst = false
            masterRejectedMuxedSource = false
            triedMuxedMaster = false
            remuxMuxedMaster = false
            #endif
        }
        player.replaceCurrentItem(with: nil)
        releaseUniversal()
        releaseFinishedDownloads()
        usesRemux = false
        chapters = []
        chapterSegments = []
        readyAt = nil
        audioChosenByViewer = false
        subtitleChosenByViewer = false
        animeTask?.cancel()
        isAnime = false
        animeTask = Task { [weak self] in await self?.resolveAnime() }
        tracksApplied = false
        audibleGroup = nil
        legibleGroup = nil
        #if !os(macOS)
        streamCaptions.clear()
        #endif
        stopBitmapSubtitles()
        failureDetail = nil
        phase = .connecting(0.1)
        watchOpening()
        loadTask = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            if let preparedRemux {
                do {
                    try await self.attachRemux(preparedRemux)
                } catch {
                    guard !Task.isCancelled else { return }
                    self.startUniversal(url: url, headers: source.location.headers)
                }
            } else {
                await self.prepare(source, url: url)
            }
        }
        trackTask?.cancel()
        trackTask = Task { [weak self] in await self?.applyTrackSelection() }
    }


    /// A link that trickles can show its first half second and then stand still, which is no better than never starting. Ends
    /// once the film has been running, or as soon as the viewer moves in it: from then on a wait is about where they went.
    private func watchFirstSeconds(of id: String) async {
        let start = currentTime
        var last = start, begun = 0
        while currentTime - start < StartPatience.settledAfter {
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            guard patienceSource == id, !isClosed, !isStopping, phase == .playing, lookup == nil, seekTarget == nil, pendingSeek == nil,
                  currentTime >= last, currentTime - last < 4 else { return }
            last = currentTime
            guard isPlayingState || isBuffering else { continue }
            begun += 1
            guard isBuffering, StartPatience.stumbled(begun: begun, played: currentTime - start) else { continue }
            trace.gaveUp(engine: traceEngine, why: "slow")
            guard model?.settings.playback.tryNextSourceOnFailure == true, !alternatives.isEmpty, slowMoves < StartPatience.mostMoves else {
                show(notice: PlayerNotices.sourceCannotKeepUp)
                return
            }
            ScreenshotTour.log("stood still after \(currentTime - start) s of film: trying another source")
            slowMoves += 1
            isSlowToStart = true
            tryNextSource(byViewer: false)
            return
        }
        slowMoves = 0
    }

    /// Counts how long this source keeps the loading screen up, whichever player has it: each has its own idea of when to
    /// give up, and a slow link went through them one after the other. Offers another source, then moves to one.
    private func watchOpening() {
        // The same source loading again another way is still the same wait.
        if patienceSource == source.id, patienceTask != nil { return }
        patienceTask?.cancel()
        patienceTask = nil
        let id = source.id
        patienceSource = id
        isSlowToStart = false
        guard source.location.playableURL?.isFileURL != true else { return }
        patienceTask = Task { [weak self] in
            var waited = 0
            var sinceOpen: Int?
            while true {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard let self, self.patienceSource == id, !self.isClosed, !self.isStopping else { return }
                guard case .connecting(let progress) = self.phase, !self.currentSourceStarted else {
                    self.isSlowToStart = false
                    if self.phase == .playing { await self.watchFirstSeconds(of: id) }
                    if self.patienceSource == id { self.patienceTask = nil }
                    return
                }
                // The viewer's own time to answer, and the wait for the next source's link, are not this source's.
                if self.resumePrompt != nil || self.lookup != nil { continue }
                waited += 1
                if waited >= StartPatience.offerAfter { self.isSlowToStart = true }
                let item = self.universal == nil ? self.player.currentItem : nil
                // A player has the file, or the remuxer's version of it: from here on it is only the picture that is missing.
                if self.readyAt != nil || (item != nil && self.hlsToken != nil) { sinceOpen = (sinceOpen ?? -1) + 1 }
                if StartPatience.movesOn(waited: waited, sinceOpen: sinceOpen, buffered: item.map(Self.buffered), progress: progress, movesSoFar: self.slowMoves,
                                         tryNextEnabled: self.model?.settings.playback.tryNextSourceOnFailure == true,
                                         alternativesLeft: self.alternatives.count) {
                    ScreenshotTour.log("too slow after \(waited) s: trying another source")
                    self.slowMoves += 1
                    self.trace.gaveUp(engine: self.traceEngine, why: "slow")
                    self.tryNextSource(byViewer: false)
                }
            }
        }
    }

    /// Jumps to where the viewer should start. AVPlayer can call itself playing at 0:00 while it fetches the place, which on
    /// a slow connection showed a black, empty player for many seconds, so playing only counts once it has arrived.
    private func jumpBeforeShowing(_ item: AVPlayerItem, to seconds: Double) {
        timeline.beginJump(seconds)
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: CMTime(seconds: 1, preferredTimescale: 600)) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.player.currentItem === item, self.failedItem !== item, self.timeline.openingJump == seconds else { return }
                self.timeline.endJump()
                self.timeControlChanged(self.player.timeControlStatus)
            }
        }
    }

    /// Picks the path for this stream: straight to AVPlayer, through the remuxer, or out to another app.
    private func prepare(_ source: StreamSource, url: URL) async {
        // A built-in player that was just closed is still being destroyed in the background, sharing FFmpeg and the audio
        // output with what starts now.
        await UniversalPlayer.waitForTeardown()
        guard !Task.isCancelled, !isClosed else { return }
        let headers = source.location.headers
        let engine = model?.settings.playback.playerEngine ?? .automatic
        // The built-in decoder probes its own inputs, including RTSP and unseekable HTTP streams.
        if universalRouted || engine == .builtIn || Self.debugForcesUniversal {
            if !currentSourceStarted { await findDecoderRedirect(url, headers: headers) }
            guard !Task.isCancelled, !isClosed else { return }
            startUniversal(url: url, headers: headers)
            return
        }
        var container = ContainerDetector.container(url: url, filename: source.filename)
        // A file's own first bytes are at hand and beat its name: downloads used to be called ".mp4" whatever they held.
        if url.isFileURL, let bytes = try? await FileByteSource(url: url).read(0..<1024) {
            container = ContainerDetector.container(firstBytes: bytes, url: url, filename: source.filename)
        }
        if container == .unknown {
            guard let found = await openUnnamed(url, headers: headers), !Task.isCancelled else { return }
            container = found
        }
        guard !Task.isCancelled else { return }
        ScreenshotTour.log("prepare \(container)")
        if !url.isFileURL, PlayerRouting.triesExternalPlayer(container: container, matroskaPlayback: model?.settings.playback.matroskaPlayback ?? .remux), handOffToExternalPlayer(url) { return }
        // The built-in decoder takes what the viewer chose it for, what a stream Apple's player already let go of, and what nothing on the Apple path opens.
        switch PlayerRouting.startPath(container: container, builtInAlready: false, engine: engine, debugForcesBuiltIn: false) {
        case .builtIn:
            if decoderRedirect == nil { await findDecoderRedirect(url, headers: headers) }
            guard !Task.isCancelled, !isClosed else { return }
            startUniversal(url: url, headers: headers)
        case .remux:
            await startRemux(url: url, headers: headers)
        case .apple:
            // Apple's player sends only a User-Agent of a stream's own; servers take their token in the address
            // (StreamAuth). A stream that needs any other header plays through the built-in decoder, which sends them.
            let plan = StreamAuth.plan(headers: headers, url: url)
            guard plan.avFoundationCanSend else {
                startUniversal(url: url, headers: headers)
                return
            }
            #if os(tvOS)
            if await attachBufferedMovie(url, headers: headers) { return }
            guard !Task.isCancelled else { return }
            #endif
            await attachForPlayback(AVURLAsset.signedIn(url: url, options: plan.userAgent.map { [AVURLAssetHTTPUserAgentKey: $0] } ?? [:]))
        }
    }

    #if os(tvOS)
    private func attachBufferedMovie(_ url: URL, headers: [String: String]) async -> Bool {
        guard url != rejectedBufferedMovieURL, Self.isProgressiveMovie(url),
              ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return false }
        let hints = StreamParser.parse(source.title, source.filename, url.lastPathComponent)
        let advertisesDolbyVision = source.traits.hdr.contains("DV") || hints.hdr.contains("DV")
        let checksDolbyVision = AVPlayer.eligibleForHDRPlayback && model?.settings.playback.neverUseDolbyVision != true &&
            (advertisesDolbyVision || (source.category == .mediaServers && source.traits.resolution >= .uhd4k))
        let checksBaseLayer = advertisesDolbyVision && !AVPlayer.eligibleForHDRPlayback
        guard resumeAt != nil || checksDolbyVision || checksBaseLayer,
              let movie = try? await BufferedMovieSource.open(url: url, headers: headers, checksDolbyVision: checksDolbyVision,
                                                             checksBaseLayer: checksBaseLayer, startsAtBeginning: resumeAt == nil) else { return false }
        guard resumeAt != nil || movie.buffersDolbyVisionBaseLayer || movie.hasDolbyVisionCorrections else {
            await movie.close()
            return false
        }
        let rangeRejected: @Sendable (String) -> Void = { [weak self] token in
            Task { @MainActor in
                guard let self, self.hlsToken == token, !self.isClosed, !self.isStopping else { return }
                _ = self.retryBufferedMovieDirectly()
            }
        }
        guard !Task.isCancelled, !isClosed,
              let registration = try? LocalHLSServer.shared.register(movie, rangeRejected: rangeRejected) else {
            await movie.close()
            return false
        }
        hlsToken = registration.token
        bufferedMovieResume = resumeAt ?? 0
        #if DEBUG
        if movie.hasDolbyVisionCorrections, ProcessInfo.processInfo.environment["FLOW_PERF_DIAG"] == "1" {
            NSLog("FLOWPERF using corrected Dolby Vision MP4 sample description")
        }
        #endif
        await attachForPlayback(AVURLAsset(url: registration.url))
        return true
    }

    private func retryBufferedMovieDirectly() -> Bool {
        guard let saved = bufferedMovieResume, let url = source.location.playableURL else { return false }
        rejectedBufferedMovieURL = url
        if resumeAt != nil || resumePrompt != nil {
            resumeAt = saved
            resumePrompt = nil
        } else if didStart {
            let position = seekTarget ?? playbackTime
            timeline.recover(at: position.isFinite && position >= 0 ? position : saved)
        } else if saved > 0 {
            timeline.recover(at: saved)
        }
        load(source)
        return true
    }
    #endif

    private static var debugForcesUniversal: Bool {
        #if DEBUG
        forcesUniversal
        #else
        false
        #endif
    }

    /// Follows a film's link to where the file is, for the built-in decoder. It makes a request for every part it reads, and
    /// through a server and a link service each was over a second longer: a Blu-ray file asked fifteen times before it opened.
    /// An IPTV provider's film is left alone, since many count a second connection against the viewer.
    /// What an address that doesn't say holds, from its first bytes. A server of add-on links takes up to seven seconds to find
    /// each file, so it is asked once and the remuxer goes on from the same bytes: the app used to give up on the answer after
    /// five, guess at an MP4 and wait half a minute for Apple's player to turn an MKV down. Nil when the source has been dealt with.
    private func openUnnamed(_ url: URL, headers: [String: String]) async -> ContainerDetector.Container? {
        if source.category != .iptv, ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
            var input = await Self.takeFocusedSource(source.location)
            if input != nil { startup?.mark(.warmHeader) }
            if input == nil { input = Self.byteSource(url, headers: headers, startup: startup) as? HTTPByteSource }
            guard !Task.isCancelled, let input else { return nil }
            do {
                let bytes = try await input.read(0..<1024)
                let finalURL = await input.finalURL(), size = await input.advertisedLength
                let redirect = await input.decoderRedirect()
                guard !Task.isCancelled, !isClosed else { return nil }
                if looksLikeSlate(duration: 0, finalURL: finalURL, bytes: size) {
                    rejectSlate()
                    return nil
                }
                if !bytes.isEmpty {
                    let container = ContainerDetector.sniff(bytes)
                    decoderRedirect = redirect.map { (url, $0) }
                    if container == .matroska { remuxInput = input }
                    return container
                }
            } catch is MatroskaError {
                // A server that doesn't send parts of a file, a live stream among them: a plain look at how it begins.
            } catch {
                guard !Task.isCancelled else { return nil }
                fail(PlayerRouting.couldntOpen(error.localizedDescription))
                return nil
            }
        }
        let probe = await Self.probeContainer(url, headers: headers)
        guard !Task.isCancelled else { return nil }
        decoderRedirect = probe?.redirect.map { (url, $0) }
        return probe?.container ?? .native
    }

    private func findDecoderRedirect(_ url: URL, headers: [String: String]) async {
        guard headers.isEmpty, source.category != .iptv, !url.isFileURL else { return }
        let redirect = await Self.probeContainer(url, headers: headers)?.redirect
        guard !Task.isCancelled else { return }
        decoderRedirect = redirect.map { (url, $0) }
    }

    private static func probeContainer(_ url: URL, headers: [String: String]) async -> (container: ContainerDetector.Container, redirect: URL?)? {
        if url.isFileURL {
            guard let bytes = try? await FileByteSource(url: url).read(0..<1024) else { return nil }
            return (ContainerDetector.sniff(bytes), nil)
        }
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        // The answer can take a server of add-on links seven seconds, and asking again would take as long.
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("Marquee/1.0 (AppleCoreMedia compatible)", forHTTPHeaderField: "User-Agent")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        request.setValue("bytes=0-1023", forHTTPHeaderField: "Range")
        guard let (body, response) = try? await URLSession.shared.bytes(for: request) else { return nil }
        defer { body.task.cancel() }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
        var bytes: [UInt8] = []
        let deadline = ContinuousClock.now + .seconds(5)
        // Some servers ignore Range and send an endless response. Stop at the prefix either way.
        do {
            for try await byte in body.prefix(1024) {
                bytes.append(byte)
                if bytes.count == 16, !bytes.contains(0x3C), bytes[0] != 0x47, bytes[4] != 0x47 { break }
                if ContinuousClock.now >= deadline { break }
            }
        } catch { return nil }
        guard !bytes.isEmpty else { return nil }
        let redirect = http.statusCode == 206 ? DecoderRedirect.destination(from: url, to: http.url, headers: headers) : nil
        return (ContainerDetector.sniff(bytes), redirect)
    }

    private static func byteSource(_ url: URL, headers: [String: String], startup: PlaybackStartup? = nil,
                                   holdsOpening: Duration = .seconds(10)) -> ByteSource {
        if url.isFileURL { return FileByteSource(url: url) }
        let transport = MovieRangeTransport(matroska: true, startup: startup)
        // Only the header, not the 3 MB that would hold the opening too: on a slow link those took seconds before anything else
        // was asked for, and someone carrying on from their place never saw them.
        return HTTPByteSource(url: url, headers: headers, transport: transport, headSize: Int64(remoteMatroskaHeaderSize), streamsOpening: true,
                              holdsOpening: holdsOpening)
    }

    private func startRemux(url: URL, headers: [String: String]) async {
        remuxesLocalFile = url.isFileURL
        phase = .connecting(0.2)
        remuxSteps = RemuxTrace()
        openingRemuxer = nil
        remuxSteps.note("opening, cancelled \(Task.isCancelled), prio \(Task.currentPriority.rawValue)")
        // Compatibility retries use the same file. Keep its cached opening bytes and resolved URL.
        let bytes: ByteSource
        if let remuxInput {
            bytes = remuxInput
        } else if let focused = await Self.takeFocusedSource(source.location) {
            startup?.mark(.warmHeader)
            bytes = focused
            #if DEBUG
            if ProcessInfo.processInfo.environment["FLOW_PERF_DIAG"] == "1" { NSLog("FLOWPERF using the focused source header") }
            #endif
        } else {
            bytes = Self.byteSource(url, headers: headers, startup: startup)
            if let remote = bytes as? HTTPByteSource, let resumeAt {
                Task { await MatroskaRemuxer.prefetchKnownPlace(remote, cache: .shared, resumeAt: resumeAt) }
            }
        }
        guard !Task.isCancelled else { return }
        remuxInput = bytes
        do {
            let languages = audioLanguages
            let prepareDisplay: (@Sendable (Float, CMVideoFormatDescription) async -> Void)?
            // As much as the byte source's first request brings: more is a second trip to the server, a second or so each. And
            // the index fetched ahead of Play is kept by these very bytes, so another size never finds it.
            let headerProbeSize = url.isFileURL ? 512 * 1024 : Self.remoteMatroskaHeaderSize
            #if os(tvOS)
            prepareDisplay = { [weak self] rate, format in await self?.prepareDisplay(rate: rate, format: format) }
            #else
            prepareDisplay = nil
            #endif
            let remuxer = try await MatroskaRemuxer.open(bytes,
                                                         preferredAudioLanguage: languages.first, fallbackAudioLanguages: Array(languages.dropFirst()),
                                                         headerCache: .shared, compatible: remuxCompatible,
                                                         dolbyVision: model?.settings.playback.neverUseDolbyVision != true,
                                                         convertProfile7: model?.settings.playback.convertDolbyVisionProfile7 ?? true,
                                                         signalAtmos: !remuxWithoutAtmos, headerProbeSize: headerProbeSize,
                                                         fromStart: (resumeAt ?? 0) <= 0 && timeline.carriedPosition == nil,
                                                         canShow: { [decodesAV1 = Platform.decodesAV1] codecID, codec in
                                                             PlayerRouting.afterRemuxOpened(videoCodecID: codecID, videoCodec: codec, deviceDecodesAV1: decodesAV1,
                                                                                            hasPlayableSoundtrack: true, skippedAudioCount: 0) == .proceed
                                                         }, prepareDisplay: prepareDisplay)
            openingRemuxer = remuxer
            remuxSteps.note("opened, cancelled \(Task.isCancelled)")
            guard !Task.isCancelled else { return }
            #if DEBUG && os(tvOS)
            if ProcessInfo.processInfo.environment["FLOW_PERF_DIAG"] == "1" {
                NSLog("FLOWPERF remux opened video=%@ audio=%@ compatible=%@ atmos=%@",
                      remuxer.videoSummary ?? "-", remuxer.audio.first?.label ?? "-", remuxCompatible ? "yes" : "no",
                      remuxer.signalsAtmos ? "yes" : "no")
            }
            #endif
            // The link may have bounced to a slate (a refused request) that happens to be a valid video.
            if let http = bytes as? HTTPByteSource {
                let finalURL = await http.finalURL()
                let size = await http.advertisedLength
                let redirect = await http.decoderRedirect()
                guard !Task.isCancelled else { return }
                decoderRedirect = redirect.map { (url, $0) }
                if looksLikeSlate(duration: remuxer.duration, finalURL: finalURL, bytes: size) {
                    rejectSlate()
                    return
                }
            }
            #if os(tvOS) && targetEnvironment(simulator)
            // Profile 5 has no compatible base layer. When the simulator cannot output HDR,
            // AVPlayer rejects every packaging of this video before presenting a picture.
            if remuxer.video?.codecString.hasPrefix("dvh1.05.") == true, !AVPlayer.eligibleForHDRPlayback {
                guard !Task.isCancelled else { return }
                startUniversal(url: url, headers: headers)
                return
            }
            #endif
            let skippedAudio = remuxer.skipped.filter { $0.track.kind == .audio }
            // A picture this device can't show (AV1 with no decoder, ten-bit H.264), or only audio Apple's player can't decode: the built-in decoder plays it.
            if PlayerRouting.afterRemuxOpened(videoCodecID: remuxer.video?.source.codecID, videoCodec: remuxer.video?.codecString, deviceDecodesAV1: Platform.decodesAV1,
                                              hasPlayableSoundtrack: remuxer.hasPlayableSoundtrack, skippedAudioCount: skippedAudio.count) == .builtIn {
                #if DEBUG
                if ProcessInfo.processInfo.environment["FLOW_PERF_DIAG"] == "1" {
                    NSLog("FLOWPERF remux fallback: video=%@ playableAudio=%@ skippedAudio=%@",
                          remuxer.video?.source.codecID ?? "-", remuxer.hasPlayableSoundtrack ? "yes" : "no",
                          skippedAudio.map { "\($0.track.codecID) \($0.reason)" }.joined(separator: ", "))
                }
                #endif
                startUniversal(url: url, headers: headers)
                return
            }
            if let boost = model?.settings.playback.volumeBoostDB, boost > 0 { await remuxer.setLoudnessBoost(boost) }
            guard !Task.isCancelled else { return }
            if let first = skippedAudio.first(where: { !$0.track.isCommentary }), let playing = remuxer.audio.first {
                show(notice: PlayerNotices.skippedAudio(reason: first.reason, decodersAvailable: MatroskaRemuxer.audioDecoders != nil, playing: playing.label))
            }
            try await attachRemux(remuxer, preparesOpening: true)
        } catch let problem as MatroskaError {
            // A resolver may return a short MP4 instead of the advertised MKV. Detect it
            // before opening a second player or asking the resolver for the same file again.
            if let http = bytes as? HTTPByteSource {
                let finalURL = await http.finalURL()
                let size = await http.advertisedLength
                let redirect = await http.decoderRedirect()
                guard !Task.isCancelled else { return }
                if looksLikeSlate(duration: 0, finalURL: finalURL, bytes: size) {
                    rejectSlate()
                    return
                }
                decoderRedirect = redirect.map { (url, $0) }
            }
            // libmpv can read files without a usable seek index and recover from some malformed containers.
            guard !Task.isCancelled else { return }
            #if DEBUG
            if ProcessInfo.processInfo.environment["FLOW_PERF_DIAG"] == "1" {
                NSLog("FLOWPERF remux fallback to built-in: %@", "\(problem)")
            }
            #endif
            startUniversal(url: url, headers: headers)
        } catch {
            guard !Task.isCancelled else { return }
            fail(PlayerRouting.couldntOpen(error.localizedDescription))
        }
    }

    private func attachRemux(_ remuxer: MatroskaRemuxer, preparesOpening: Bool = false) async throws {
        startup?.mark(.remuxReady)
        #if os(tvOS)
        let singleTrackProfile5 = remuxer.video?.codecString.hasPrefix("dvh1.05.") == true && remuxer.audio.count == 1
        // Apple TV can reject the separate HDR renditions when the preferred audio
        // needs conversion or the playlist also advertises Dolby Atmos.
        let dolbyVisionWithComplexAudio = remuxer.video?.canStripDolbyVision == true &&
            (remuxer.audio.first?.isDecodedOnDevice == true || remuxer.signalsAtmos)
        let knownMuxedSource = Self.muxedSourceKey(remuxer)
            .flatMap { Self.workingMuxedSources[$0] }.map { $0.expiresAt > Date() } == true
        if !remuxMuxed, !remuxCompatible, !triedMuxedFirst, remuxer.supportsMuxedHDR,
           singleTrackProfile5 || dolbyVisionWithComplexAudio || knownMuxedSource {
            triedMuxedFirst = true
            remuxMuxed = true
            #if DEBUG
            if ProcessInfo.processInfo.environment["FLOW_PERF_DIAG"] == "1" {
                NSLog("FLOWPERF starting with the muxed HDR playlist")
            }
            #endif
        }
        if !remuxMuxed, !remuxCompatible, !triedMuxedMaster, !triedMuxedFirst,
           remuxer.supportsMuxedHDR, remuxer.video?.canStripDolbyVision == true,
           remuxer.audio.count == 1, remuxer.audio.first?.isDecodedOnDevice == false {
            // Keep subtitles in the master and give AVPlayer the picture and soundtrack in one rendition.
            triedMuxedMaster = true
            remuxMuxedMaster = true
        }
        let playlist: LocalHLSServer.Playlist = remuxMuxedMaster ? .muxedMaster : remuxMuxed ? .muxed : .master
        #else
        let playlist: LocalHLSServer.Playlist = .master
        #endif
        let muxed = playlist != .master
        await remuxer.startPlaylists(at: ResumeDecision.knownStart(carriedOver: timeline.carriedPosition, saved: resumeAt, estimatedOver: resumeEstimatedOver,
                                                                   duration: remuxer.duration, askToResume: asksToResume,
                                                                   previousDuration: previousDuration))
        let (hls, token) = try LocalHLSServer.shared.register(remuxer, playlist: playlist)
        guard !Task.isCancelled else { LocalHLSServer.shared.unregister(token); return }
        hlsToken = token
        usesRemux = true
        self.remuxer = remuxer
        #if os(iOS)
        scrubPreviewer = ScrubPreviewer(remuxer: remuxer)
        #endif
        configureBitmapSubtitles()
        chapters = remuxer.header.chapters.map { PlayerChapter(title: $0.title, start: Double($0.start) / 1e9) }
        // Chapters named "Opening" or "Ending" stand in when no skip service knows this episode.
        chapterSegments = SkipSegmentResolver.fromChapters(chapters.map { ($0.title, $0.start) }, duration: remuxer.duration)
        if segments.isEmpty { segments = chapterSegments }
        phase = .connecting(0.35)
        // Prepare the actual starting soundtrack while tvOS negotiates the display mode.
        // AVPlayer still receives the item only once both steps are ready.
        let steps = remuxSteps
        let opening: Task<Bool, Never>? = preparesOpening ? Task {
            steps.note("preparing start")
            #if os(tvOS) || os(iOS)
            // The remuxer already fetches later segments in parallel. Let AVPlayer
            // prepare its first picture while those segments are downloaded and decoded.
            let playable = await remuxer.prepareStart(segments: 1, muxed: muxed)
            #else
            let playable = await remuxer.prepareStart(muxed: muxed)
            #endif
            steps.note("prepared, cancelled \(Task.isCancelled)")
            return playable
        } : nil
        defer { opening?.cancel() }
        await attachForPlayback(AVURLAsset(url: hls), opening: opening)
    }

    private func attachForPlayback(_ asset: AVURLAsset, opening: Task<Bool, Never>? = nil) async {
        func waitForOpening() async -> Bool {
            guard let opening else { return true }
            let playable = await withTaskCancellationHandler {
                await opening.value
            } onCancel: {
                opening.cancel()
            }
            guard !Task.isCancelled, !isClosed else { return false }
            if !playable, let url = source.location.playableURL {
                startUniversal(url: url, headers: source.location.headers)
                return false
            }
            return true
        }
        func attachWhenPrepared() async {
            guard await waitForOpening(), !Task.isCancelled, !isClosed else { return }
            attach(asset)
        }
        #if os(tvOS)
        // tvOS may evaluate the HLS variants as soon as the item is assigned. Request display matching first.
        let window = playbackWindow
        if let manager = window?.avDisplayManager, manager.isDisplayCriteriaMatchingEnabled {
            let format = usesRemux ? remuxer?.displayFormat : nil
            let isHDR = usesRemux && remuxer?.isHDR == true
            // Asked for while the file's index loaded, or by an earlier playlist for the same picture.
            let alreadyRequested = Self.displayCriteriaOwner == id && playbackDisplayManager === manager && format.map { format in
                requestedFormat.map { $0.refreshRate == format.refreshRate && CFEqual($0.description, format.description) } ?? false
            } ?? false
            #if DEBUG
            let began = ContinuousClock.now
            #endif
            let criteria: AVDisplayCriteria?
            if let format {
                criteria = AVDisplayCriteria(refreshRate: format.refreshRate, formatDescription: format.description)
            } else if !asset.url.isFileURL, !usesLocalPlaybackServer || shouldPreroll(asset), let controller = tvPlayerController {
                // A remote file's metadata can take seconds. Let AVKit load it with
                // the item if the display probe cannot finish promptly.
                var result: AVDisplayCriteria??
                let probe = Task { result = .some(try? await asset.load(.preferredDisplayCriteria)) }
                defer { probe.cancel() }
                let deadline = ContinuousClock.now + .milliseconds(400)
                while result == nil, ContinuousClock.now < deadline {
                    do { try await Task.sleep(for: .milliseconds(30)) } catch { return }
                }
                guard !Task.isCancelled, !isClosed, model?.activePlayback?.id == id else { return }
                if let result { criteria = result }
                else {
                    resetDisplayCriteria()
                    controller.appliesPreferredDisplayCriteriaAutomatically = true
                    await attachWhenPrepared()
                    return
                }
            } else {
                // A metadata probe can fetch HLS fragments itself. Wait for decoded
                // audio when we have to ask AVFoundation for the display criteria.
                guard await waitForOpening(), !Task.isCancelled, !isClosed else { return }
                criteria = try? await asset.load(.preferredDisplayCriteria)
            }
            #if DEBUG
            if ProcessInfo.processInfo.environment["FLOW_PERF_DIAG"] == "1" {
                NSLog("FLOWPERF display criteria probe took %@", String(describing: ContinuousClock.now - began))
            }
            #endif
            guard !Task.isCancelled, !isClosed, model?.activePlayback?.id == id else { return }
            guard let criteria else {
                resetDisplayCriteria()
                tvPlayerController?.appliesPreferredDisplayCriteriaAutomatically = true
                await attachWhenPrepared()
                return
            }
            if !alreadyRequested { applyDisplayCriteria(criteria, using: manager, format: format) }
            // A file or single-rendition playlist can prepare pictures during the HDMI switch.
            if shouldPreroll(asset) {
                #if DEBUG
                if usesRemux, isSwitchingDisplay,
                   ProcessInfo.processInfo.environment["FLOW_PERF_DIAG"] == "1" {
                    NSLog("FLOWPERF preparing muxed HDR during display mode switch")
                }
                #endif
                await attachWhenPrepared()
                return
            }
            // An ordinary picture is the same stream in any display mode, so it loads while the TV changes over and is
            // ready to play the moment it has. So does HDR in a single playlist. With several to choose from HDR waits,
            // because the mode decides which version the player picks.
            if usesRemux, !isHDR || remuxMuxed || remuxMuxedMaster, isSwitchingDisplay {
                loadsDuringDisplaySwitch = true
                await attachWhenPrepared()
                loadsDuringDisplaySwitch = false
                guard let item = itemAwaitingDisplay else { return }
                guard await waitForDisplaySwitch(), itemAwaitingDisplay === item else { return }
                itemAwaitingDisplay = nil
                guard player.currentItem === item, failedItem !== item, universal == nil, resumePrompt == nil,
                      !ResumeDecision.holdsPlaybackForAnswer(saved: resumeAt, askToResume: asksToResume) else { return }
                player.play()
                return
            }
            guard await waitForDisplaySwitch() else { return }
        } else {
            resetDisplayCriteria()
            tvPlayerController?.appliesPreferredDisplayCriteriaAutomatically = true
            #if DEBUG
            if usesRemux, ProcessInfo.processInfo.environment["FLOW_PERF_DIAG"] == "1" {
                NSLog("FLOWPERF using automatic display matching; display manager %@", window?.avDisplayManager == nil ? "unavailable" : "matching disabled")
            }
            #endif
        }
        #endif
        await attachWhenPrepared()
    }

    #if os(tvOS)
    private var playbackWindow: UIWindow? {
        tvPlayerController?.viewIfLoaded?.window ?? UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive && $0.keyWindow != nil }?.keyWindow
    }

    private func prepareDisplay(rate: Float, format: CMVideoFormatDescription) {
        guard !Task.isCancelled, !isClosed, !isStopping, model?.activePlayback?.id == id,
              let manager = playbackWindow?.avDisplayManager, manager.isDisplayCriteriaMatchingEnabled else { return }
        if playbackDisplayManager === manager, let previous = requestedFormat,
           previous.refreshRate == rate, CFEqual(previous.description, format) { return }
        let criteria = AVDisplayCriteria(refreshRate: rate, formatDescription: format)
        applyDisplayCriteria(criteria, using: manager, format: (rate, format))
        #if DEBUG
        if ProcessInfo.processInfo.environment["FLOW_PERF_DIAG"] == "1" {
            NSLog("FLOWPERF requesting the display mode while the seek index loads")
        }
        #endif
    }

    private func applyDisplayCriteria(_ criteria: AVDisplayCriteria, using manager: AVDisplayManager,
                                      format: (refreshRate: Float, description: CMVideoFormatDescription)?) {
        playbackDisplayManager = manager
        requestedFormat = format
        Self.displayCriteriaOwner = id
        tvPlayerController?.appliesPreferredDisplayCriteriaAutomatically = false
        displayRequestedAt = Self.displaySwitch.now
        manager.preferredDisplayCriteria = criteria
    }

    var isSwitchingDisplay: Bool {
        guard playbackDisplayManager != nil, let displayRequestedAt else { return false }
        return Self.displaySwitch.isSwitching(requested: displayRequestedAt)
    }

    private func waitForDisplaySwitch() async -> Bool {
        while isSwitchingDisplay {
            do { try await Task.sleep(for: .milliseconds(50)) }
            catch { return false }
        }
        return !Task.isCancelled && !isClosed && model?.activePlayback?.id == id
    }

    private func shouldPreroll(_ asset: AVURLAsset) -> Bool {
        guard !didStart, timeline.carriedPosition == nil, resumeAt == nil else { return false }
        if usesRemux {
            guard remuxMuxed || remuxMuxedMaster else { return false }
            if isSwitchingDisplay { return true }
            guard let video = remuxer?.video else { return false }
            // Give the Dolby Vision decoder a chance to prepare a picture before audio starts.
            return video.canStripDolbyVision || video.codecString.hasPrefix("dvh1.")
        }
        return Self.isProgressiveMovie(asset.url)
    }

    private func beginNativePreroll(_ item: AVPlayerItem) {
        // Let the decoder prepare the first frames without advancing the playhead.
        // Both waits are bounded so a slow source can use AVPlayer's normal buffering.
        #if DEBUG
        if usesRemux, ProcessInfo.processInfo.environment["FLOW_PERF_DIAG"] == "1" {
            NSLog("FLOWPERF starting muxed HDR preroll")
        }
        #endif
        nativePrerollResult = nil
        nativePrerollDeadline = Task { [weak self, weak item] in
            let began = ContinuousClock.now
            var requested = false
            var pictureDeadline: ContinuousClock.Instant?
            while let self, let item, self.nativePrerollItem === item,
                  self.player.currentItem === item, !self.isClosed, !self.isStopping {
                let pictureReady = self.nativePictureReady
                let canSkipDecodeWait = (self.remuxMuxed || self.remuxMuxedMaster) && pictureReady
                if !canSkipDecodeWait, !requested, self.player.status == .readyToPlay, self.player.rate == 0 {
                    requested = true
                    self.player.preroll(atRate: self.player.defaultRate) { [weak self, weak item] primed in
                        Task { @MainActor in
                            guard let self, let item, self.nativePrerollItem === item else { return }
                            self.nativePrerollResult = primed
                        }
                    }
                }
                let elapsed = ContinuousClock.now - began
                let decoding = !canSkipDecodeWait && self.nativePrerollResult == nil && elapsed < .milliseconds(1200)
                let switching = self.isSwitchingDisplay
                if !decoding, !switching {
                    let now = ContinuousClock.now
                    let deadline = pictureDeadline ?? now + .milliseconds(450)
                    pictureDeadline = deadline
                    if pictureReady || self.tvPlayerController == nil || now >= deadline {
                        let time = self.player.currentTime()
                        let enoughBuffered = canSkipDecodeWait && item.loadedTimeRanges.contains {
                            let range = $0.timeRangeValue
                            return range.containsTime(time) && (range.end - time).seconds >= 3
                        }
                        let primed = self.nativePrerollResult == true || enoughBuffered
                        #if DEBUG
                        if self.usesRemux, ProcessInfo.processInfo.environment["FLOW_PERF_DIAG"] == "1" {
                            NSLog("FLOWPERF beginning HDR playback; picture ready=%@, immediate=%@, preroll=%@",
                                  pictureReady ? "yes" : "no", primed ? "yes" : "no", String(describing: elapsed))
                        }
                        #endif
                        self.cancelNativePreroll()
                        if self.player.rate == 0 {
                            if primed { self.player.playImmediately(atRate: self.player.defaultRate) }
                            else { self.player.play() }
                        }
                        return
                    }
                }
                do { try await Task.sleep(for: .milliseconds(40)) } catch { return }
            }
        }
    }

    private func cancelNativePreroll() {
        guard nativePrerollItem != nil || nativePrerollDeadline != nil else { return }
        nativePrerollItem = nil
        nativePrerollDeadline?.cancel()
        nativePrerollDeadline = nil
        player.cancelPendingPrerolls()
    }

    private func resetDisplayCriteria() {
        if Self.displayCriteriaOwner == id {
            playbackDisplayManager?.preferredDisplayCriteria = nil
            Self.displayCriteriaOwner = nil
        }
        playbackDisplayManager = nil
        requestedFormat = nil
        displayRequestedAt = nil
    }
    #endif

    private func attach(_ asset: AVURLAsset) {
        pictureRecoveryTask?.cancel()
        itemGeneration += 1
        startup?.mark(.nativeAttached)
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = usesRemux ? 20 : 10
        #if os(tvOS)
        if remuxMuxed, !remuxesLocalFile, !didStart, timeline.carriedPosition == nil, resumeAt == nil {
            // Start with a few seconds of media and grow the buffer once playback advances.
            item.preferredForwardBufferDuration = Self.muxedOpeningBuffer
        }
        if bufferedMovieResume != nil { item.preferredForwardBufferDuration = 20 }
        #endif
        applyMetadata(to: item)
        keepChaptersFromSystemPlayer(item)
        applyLanguagePreferences()
        #if !os(macOS)
        streamCaptions.attach(to: item)
        #endif
        #if !os(tvOS)
        if let settings = model?.settings.subtitles { item.textStyleRules = Self.textStyleRules(settings) }
        #endif
        player.replaceCurrentItem(with: item)
        watchForMissingPicture(on: item)
        // An AirPlay receiver can't reach a stream served on this device's loopback address.
        let canPlayExternally = !usesLocalPlaybackServer
        player.allowsExternalPlayback = canPlayExternally
        #if os(iOS) || os(tvOS)
        player.usesExternalPlaybackWhileExternalScreenIsActive = canPlayExternally
        #endif
        bindNative(item)
        beginNowPlaying()
        watchForStall(item)
        #if os(tvOS)
        if shouldPreroll(asset) {
            nativePrerollItem = item
            return
        }
        itemAwaitingDisplay = loadsDuringDisplaySwitch ? item : nil
        if itemAwaitingDisplay != nil { return }
        // Let the ready callback queue the saved position before requesting playback.
        if bufferedMovieResume != nil, resumeAt != nil { return }
        #endif
        // With a saved position and "Ask Before Resuming", wait for the viewer's choice.
        if !ResumeDecision.holdsPlaybackForAnswer(saved: resumeAt, askToResume: asksToResume) { player.play() }
    }

    private func bindNative(_ item: AVPlayerItem) {
        let attempt = timeline.attempt
        observations.append(item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            Task { @MainActor in self?.itemStatusChanged(item) }
        })
        observations.append(item.observe(\.loadedTimeRanges, options: [.new]) { [weak self] item, _ in
            Task { @MainActor in self?.bufferChanged(item) }
        })
        observations.append(player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            Task { @MainActor in
                guard let self, self.timeline.attempt == attempt, self.player.currentItem === item else { return }
                self.timeControlChanged(player.timeControlStatus)
            }
        })
        #if os(iOS)
        observations.append(player.observe(\.isExternalPlaybackActive, options: [.initial, .new]) { [weak self] player, _ in
            Task { @MainActor in self?.streamCaptions.onAnotherScreen = player.isExternalPlaybackActive }
        })
        #endif
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time.seconds, attempt: attempt) }
        }
        selectionObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.mediaSelectionDidChangeNotification, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.mediaSelectionChanged(item) }
        }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.player.currentItem === item, self.failedItem !== item else { return }
                await self.didFinish(attempt: attempt)
            }
        }
        failureObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self] note in
            let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            Task { @MainActor in self?.itemFailed(item, error: error ?? item.error) }
        }
    }

    /// Seconds of film an item has ready, wherever it is starting from.
    private static func buffered(_ item: AVPlayerItem) -> Double {
        item.loadedTimeRanges.map(\.timeRangeValue.duration.seconds).filter(\.isFinite).max() ?? 0
    }

    private func watchForStall(_ item: AVPlayerItem) {
        stallTask?.cancel()
        let localRemux = PlayerRouting.watchesForStall(usesRemux: usesRemux, remuxesLocalFile: remuxesLocalFile)
        let isLocal = source.location.playableURL?.isFileURL == true
        let timeout = isLocal ? PlayerRouting.stallSeconds : 30
        stallTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(timeout - 10)) } catch { return }
            var seen = Self.buffered(item)
            while true {
                do { try await Task.sleep(for: .seconds(10)) } catch { return }
                // Open and still filling: only the link is slow. The built-in player would throw away what is here and fetch
                // it all again, no faster.
                let now = Self.buffered(item)
                guard StartPatience.waitsForData(isOpen: item.status == .readyToPlay, isLocal: isLocal, bufferedAhead: now), now > seen + 0.2 else { break }
                seen = now
            }
            // The stream opened and is only slow to fetch the viewer's place: it gets as long again.
            if self?.timeline.openingJump != nil, item.status == .readyToPlay {
                do { try await Task.sleep(for: .seconds(timeout)) } catch { return }
            }
            guard let self, case .connecting = self.phase,
                  (item.status == .unknown || self.player.timeControlStatus == .waitingToPlayAtSpecifiedRate),
                  PlayerRouting.isStillStalled(isClosed: self.isClosed || self.isStopping, isCurrentItem: self.player.currentItem === item,
                                              didStart: self.currentSourceStarted, resumeQuestionShowing: self.resumePrompt != nil, isConnecting: true) else { return }
            #if os(tvOS)
            if self.retryBufferedMovieDirectly() || self.retryWithMasterPlaylist() { return }
            #endif
            if localRemux, !self.stallRetried {
                self.stallRetried = true
                self.retry()
            } else if let url = self.source.location.playableURL {
                self.startUniversal(url: url, headers: self.source.location.headers)
            }
        }
    }

    /// The viewer's audio languages, for streams that carry several (HLS renditions, multi-track MP4s and
    /// remuxed MKVs). The subtitle is chosen once the stream's tracks are known (`applyTrackSelection`).
    private func applyLanguagePreferences() {
        let languages = audioLanguages
        guard !languages.isEmpty else { return }
        player.setMediaSelectionCriteria(AVPlayerMediaSelectionCriteria(preferredLanguages: languages, preferredMediaCharacteristics: nil),
                                         forMediaCharacteristic: .audible)
    }

    // MARK: Remembered tracks

    /// Shows remember the languages picked while watching them; films don't.
    private var showKey: String? {
        guard request.episode != nil, model?.settings.playback.rememberTracksPerShow == true else { return nil }
        return request.item.id
    }

    // Films and shows with memory disabled keep explicit picks only until this title closes.
    @ObservationIgnored private var sessionChoice: ShowTrackChoice?
    private var showChoice: ShowTrackChoice? { sessionChoice ?? showKey.flatMap { model?.settings.playback.showTracks[$0] } }

    /// The show's choice, then Settings, then the device's language: a multi-language release often marks
    /// its dub as the default track, and an English speaker shouldn't land in French.
    private var audioLanguages: [String] {
        guard let model else { return [] }
        return TrackSelection.audioLanguages(playback: model.settings.playback, isAnime: isAnime, showChoice: showChoice,
                                             deviceLanguage: Locale.current.language.languageCode?.identifier,
                                             originalLanguage: request.item.originalLanguage)
    }

    private func resolveAnime() async {
        guard !Task.isCancelled, !isClosed else { return }
        guard let model, model.settings.playback.animeAudio != .noPreference else { isAnime = false; return }
        let item = request.item
        if let known = Self.animeTitles[item.id] { isAnime = known; return }
        var genres = item.genres.map(\.id)
        var language = item.originalLanguage
        // A poster from a library or a search can lack these; the detail page's data is usually cached already.
        if genres.isEmpty || language == nil, let id = item.ids.tmdb, let detail = try? await model.catalog?.details(item.type, id: id) {
            genres = detail.item.genres.map(\.id)
            language = detail.item.originalLanguage
        }
        guard !Task.isCancelled, !isClosed, request.item.id == item.id else { return }
        isAnime = TrackSelection.isAnime(genreIDs: genres, originalLanguage: language)
        if !genres.isEmpty, language != nil { Self.animeTitles[item.id] = isAnime }
    }

    private func remember(_ update: (inout ShowTrackChoice) -> Void) {
        guard let model, didStart else { return }
        var choice = showChoice ?? ShowTrackChoice()
        update(&choice)
        sessionChoice = choice
        guard let key = showKey else { return }
        guard model.settings.playback.showTracks[key] != choice else { return }
        model.settings.playback.showTracks[key] = choice
    }

    /// Track changes from any menu (Flow's, or the system player's on Apple TV and Mac). Ignores
    /// the automatic choices AVPlayer makes while the stream starts.
    private func mediaSelectionChanged(_ item: AVPlayerItem) {
        // The menus tick what is showing, however it came to be.
        if item === player.currentItem { itemGeneration += 1 }
        #if !os(macOS)
        if item === player.currentItem, let legibleGroup {
            streamCaptions.selectionChanged(to: item.currentMediaSelection.selectedMediaOption(in: legibleGroup))
        }
        #endif
        guard didStart, let readyAt, Date().timeIntervalSince(readyAt) > 3, item === player.currentItem, !replayingWithSubtitles else { return }
        Task { [weak self] in
            let audible = try? await item.asset.loadMediaSelectionGroup(for: .audible)
            let legible = try? await item.asset.loadMediaSelectionGroup(for: .legible)
            guard let self, self.player.currentItem === item else { return }
            let audio = audible.flatMap { item.currentMediaSelection.selectedMediaOption(in: $0) }?.extendedLanguageTag
            var subtitle: AVMediaSelectionOption?
            if let legible { subtitle = item.currentMediaSelection.selectedMediaOption(in: legible) }
            if subtitle?.hasMediaCharacteristic(.containsOnlyForcedSubtitles) == true { subtitle = nil }
            let hasBitmap = self.selectedBitmapTrack != nil
            let hasDownloaded = self.subtitleTrack != nil
            self.remember { choice in
                if let audio { choice.audioLanguage = audio }
                guard legible != nil else { return }
                if let subtitle {
                    choice.subtitleLanguage = subtitle.extendedLanguageTag
                    choice.subtitlesOff = false
                } else if !hasBitmap, !hasDownloaded {
                    choice.subtitleLanguage = nil
                    choice.subtitlesOff = true
                }
            }
        }
    }

    /// The viewer's subtitle font, size, colour, edge and background for subtitles inside the stream
    /// (WebVTT and MKV text tracks), matching the ones Flow draws. The System font with nothing else changed
    /// leaves the system caption style alone: that is an empty list, never nil, which crashes Apple's player when a film with
    /// subtitles is already playing.
    static func textStyleRules(_ s: SubtitleSettings) -> [AVTextStyleRule] {
        var attributes: [String: Any] = [:]
        if s.fontScale != 1 { attributes[kCMTextMarkupAttribute_RelativeFontSize as String] = s.fontScale * 100 }
        let rgb: [Double]? = switch s.color {
        case .white: nil
        case .yellow: [1, 0.84, 0.04]
        case .cyan: [0.35, 0.78, 0.98]
        case .green: [0.2, 0.78, 0.35]
        }
        if let rgb { attributes[kCMTextMarkupAttribute_ForegroundColorARGB as String] = [1] + rgb }
        // Captions have generic families for serif and monospaced; the other two ask for a family by name.
        switch s.font {
        case .system: attributes[kCMTextMarkupAttribute_FontFamilyName as String] = SubtitleFont.marqueeFamily(s.weight)
        case .device: break
        case .serif: attributes[kCMTextMarkupAttribute_GenericFontFamilyName as String] = kCMTextMarkupGenericFontName_Serif as String
        case .monospaced: attributes[kCMTextMarkupAttribute_GenericFontFamilyName as String] = kCMTextMarkupGenericFontName_Monospace as String
        case .rounded: attributes[kCMTextMarkupAttribute_FontFamilyName as String] = "Arial Rounded MT Bold"
        case .condensed: attributes[kCMTextMarkupAttribute_FontFamilyName as String] = "Avenir Next Condensed"
        }
        if s.font != .system, s.weight == .bold || s.weight == .heavy { attributes[kCMTextMarkupAttribute_BoldStyle as String] = true }
        let edge: CFString? = switch s.edgeStyle {
        case .dropShadow: nil
        case .none: kCMTextMarkupCharacterEdgeStyle_None
        case .raised: kCMTextMarkupCharacterEdgeStyle_Raised
        case .depressed: kCMTextMarkupCharacterEdgeStyle_Depressed
        case .outline: kCMTextMarkupCharacterEdgeStyle_Uniform
        }
        if let edge { attributes[kCMTextMarkupAttribute_CharacterEdgeStyle as String] = edge as String }
        if s.background.drawsBox {
            attributes[kCMTextMarkupAttribute_CharacterBackgroundColorARGB as String] = [s.background.boxOpacity(s.backgroundOpacity), 0, 0, 0]
        }
        guard !attributes.isEmpty, let rule = AVTextStyleRule(textMarkupAttributes: attributes) else { return [] }
        return [rule]
    }

    /// Applies a change to the viewer's subtitle look to the stream's own subtitles straight away;
    /// `attach` only sets it when a stream loads.
    func refreshTextStyle() {
        guard let settings = model?.settings.subtitles else { return }
        #if !os(tvOS)
        player.currentItem?.textStyleRules = Self.textStyleRules(settings)
        #endif
        universal?.applySubtitleStyle(settings)
    }

    /// Apple TV's chapters are a tab in Marquee's info panel, never the system player's. Given chapters, AVKit draws a button
    /// for them under its scrubber and Down goes there, at the same moment as Down opens Marquee's panel: the bar then
    /// never came back, its shade stayed over the film, and Back did nothing.
    private func keepChaptersFromSystemPlayer(_ item: AVPlayerItem) {
        #if os(tvOS)
        item.navigationMarkerGroups = []
        #endif
    }

    // MARK: Resume and sleep

    /// The viewer chose where to begin.
    func answerResume(_ resume: Bool) {
        #if os(tvOS)
        if !resume, bufferedMovieResume != nil { bufferedMovieResume = 0 }
        #endif
        if resume, let position = resumePrompt {
            if let universal {
                openBuiltIn(at: position)
            } else if let item = player.currentItem {
                jumpBeforeShowing(item, to: position)
            }
        }
        resumePrompt = nil
        // The time spent on the question doesn't count against the film's start.
        if let universal, !didStart { watchUniversalOpening(universal) }
        resumePlayback()
    }

    private func scheduleSleep() {
        sleepTask?.cancel()
        guard case .minutes(let minutes) = sleepTimer else { return }
        show(notice: "Marquee will pause in \(minutes) minutes.")
        sleepTask = Task { [weak self] in
            // The last half minute fades out rather than cutting off mid-line.
            let fade = 30.0
            try? await Task.sleep(nanoseconds: UInt64((Double(minutes) * 60 - fade) * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            let volume = self.playbackVolume
            for step in 1...30 {
                try? await Task.sleep(nanoseconds: UInt64(fade / 30 * 1_000_000_000))
                guard !Task.isCancelled else { self.playbackVolume = volume; return }
                self.playbackVolume = volume * Float(30 - step) / 30
            }
            self.pausePlayback()
            self.playbackVolume = volume
            self.sleepTimer = nil
            self.show(notice: "Paused by the sleep timer.")
        }
    }

    // MARK: Failure and fallback

    /// Reports a problem, or quietly moves to the next source when nothing has played yet.
    private func fail(_ message: String) {
        trace.gaveUp(engine: traceEngine)
        startup?.mark(.failed)
        ScreenshotTour.log("fail: \(message)")
        settleFailure(message)
    }

    private func settleFailure(_ message: String) {
        if waitsForAnotherSource(message) { return }
        switch PlayerRouting.afterSourceFailure(didStart: currentSourceStarted, tryNextEnabled: model?.settings.playback.tryNextSourceOnFailure == true, alternativesLeft: alternatives.count) {
        case .tryNextSource: tryNextSource(byViewer: false)
        case .showError:
            #if os(tvOS)
            resetDisplayCriteria()
            #endif
            phase = .failed(message)
        }
    }

    /// Tells the viewer the connection dropped, and reloads where it stopped after a short wait.
    private func scheduleReconnect(after delay: Double = 2) {
        show(notice: PlayerNotices.reconnecting)
        recoveryTask?.cancel()
        recoveryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            // Closed, or the viewer switched source, in the meantime.
            guard !Task.isCancelled else { return }
            self?.retry()
        }
    }

    var canTryAnotherSource: Bool { PlayerRouting.offersAnotherSource(alternativesLeft: alternatives.count) }

    /// An add-on that refuses a request can answer with a short video saying so instead of an error. A
    /// few seconds of video for a title that runs an hour or more is that, not the title.
    private func looksLikeSlate(duration: Double, finalURL: URL? = nil, bytes: Int64? = nil) -> Bool {
        guard StreamSlate.canBeSlate(source.category) else { return false }
        let runtime = request.episode?.runtimeMinutes ?? request.item.runtimeMinutes
        #if DEBUG
        if ProcessInfo.processInfo.environment["FLOW_PERF_DIAG"] == "1" {
            NSLog("FLOWPERF slate? length %.0f s, %lld KB, listed as %lld KB, address says so: %@", duration, (bytes ?? 0) / 1024,
                  (source.traits.sizeBytes ?? 0) / 1024, finalURL.map(StreamSlate.isSlateURL) == true ? "yes" : "no")
        }
        #endif
        return StreamSlate.detect(finalURL: finalURL, duration: duration > 0 ? duration : nil, bytes: bytes,
                                  listedBytes: source.traits.sizeBytes, expectedRuntimeMinutes: runtime)
    }

    /// Treats a slate as a failed source: it never plays as the film, and the next source is tried when
    /// fail-over is on. Skip buttons belong to the title, so none show over the slate.
    private func rejectSlate() {
        ScreenshotTour.log("slate: \(source.providerName)")
        pausePlayback()
        activeSegment = nil
        if waitsForAnotherSource(StreamSlate.stoppedMessage) { return }
        switch PlayerRouting.afterSlate(tryNextEnabled: model?.settings.playback.tryNextSourceOnFailure == true, alternativesLeft: alternatives.count) {
        case .tryNextSource: tryNextSource(notice: StreamSlate.triedNextMessage, byViewer: false)
        case .showError: phase = .failed(StreamSlate.stoppedMessage)
        }
    }

    /// Playback started on the remembered file while other providers were still looking. What they find joins the list in
    /// the player, and is there to turn to if this file won't start.
    func addSources(from updates: AsyncStream<SourceUpdate>) {
        let asked = request.id
        searchedRequest = asked
        searchTask = Task { [weak self] in
            var found: [StreamSource] = []
            for await update in updates {
                guard let self, !Task.isCancelled, !self.isClosed, self.request.id == asked else { return }
                guard case .loaded(_, let new) = update, !new.isEmpty else { continue }
                found += new
                self.take(self.model?.rankSources(found, for: self.request.item) ?? found)
            }
            guard let self, !Task.isCancelled, !self.isClosed, self.request.id == asked else { return }
            self.searchedRequest = nil
            if let message = self.awaitingSource {
                self.awaitingSource = nil
                self.settleFailure(message)
            }
        }
    }

    private func take(_ ranked: [StreamSource]) {
        let playable = ranked.filter { $0.isPlayable && $0.id != source.id }
        sources = [source] + playable.filter { $0.location.playableURL != nil }
        alternatives = playable.filter { !triedSources.contains($0.id) }
        if awaitingSource != nil, !alternatives.isEmpty {
            awaitingSource = nil
            tryNextSource(byViewer: false)
        }
    }

    /// Stays on the loading screen instead of failing while a search that may find another source is still running, or
    /// while the source to turn to is being looked up.
    private func waitsForAnotherSource(_ message: String) -> Bool {
        if lookup != nil {
            failedMeanwhile = message
            return true
        }
        guard searchedRequest == request.id, alternatives.isEmpty, !currentSourceStarted,
              model?.settings.playback.tryNextSourceOnFailure == true else { return false }
        awaitingSource = message
        return true
    }

    /// Moves to the next source in the list (the user asked, or this one wouldn't start).
    func tryNextSource(notice: String? = nil, byViewer: Bool = true) {
        if let lookup {
            // Pressed during a slow lookup: past that one too, as long as there is another.
            guard byViewer, alternatives.contains(where: { $0.id != lookup.sourceID }) else { return }
            triedSources.insert(lookup.sourceID)
            alternatives.removeAll { $0.id == lookup.sourceID }
        }
        guard !alternatives.isEmpty else { return }
        triedSources.insert(source.id)
        let next = isSlowToStart ? StartPatience.lighter(than: source, among: alternatives) : nil
        resolveSelection(next ?? alternatives[0], reason: .next(byViewer: byViewer), notice: notice)
    }

    /// Hands the current stream to the external player from Settings; false if none is set or installed.
    @discardableResult
    func handOffToExternalPlayer(_ url: URL? = nil) -> Bool {
        guard let model, let stream = url ?? source.location.playableURL else { return false }
        let player = model.settings.playback.externalPlayer
        guard player != .none, Platform.externalPlayers.contains(player),
              let launch = player.launchURL(for: stream, position: ResumeDecision.externalStart(currentTime: currentTime, saved: resumeAt), filename: source.filename) else { return false }
        model.openExternally(launch)
        close()
        return true
    }

    func show(notice text: String) {
        noticeTask?.cancel()
        notice = text
        noticeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 7_000_000_000)
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }

    private func releaseRemux() {
        if let hlsToken { LocalHLSServer.shared.unregister(hlsToken) }
        hlsToken = nil
        #if os(tvOS)
        bufferedMovieResume = nil
        #endif
        #if os(iOS)
        scrubPreviewer = nil
        #endif
    }

    // MARK: Picture subtitles

    /// The subtitles in the file that Marquee draws itself: a disc's pictures, and every text track while the picture and sound
    /// play as one muxed stream, which has no room for subtitles.
    private var drawnSubtitles: [MatroskaRemuxer.OutputTrack] {
        guard let remuxer else { return [] }
        return (remuxMuxed ? remuxer.subtitles : []) + remuxer.bitmapSubtitles
    }

    /// Whether one of `bitmapTracks` is a disc's pictures, as opposed to the file's text.
    func isDiscSubtitle(_ id: Int) -> Bool { remuxer?.bitmapSubtitles.contains { $0.id == id } == true }

    /// Lists the subtitles Marquee draws for the menu; `applyTrackSelection` decides whether one shows.
    private func configureBitmapSubtitles() {
        bitmapTracks = drawnSubtitles.map { track in
            var title = track.label
            if track.source.isForced, !title.localizedCaseInsensitiveContains("forced") { title += " (Forced)" }
            if track.source.isHearingImpaired, !title.localizedCaseInsensitiveContains("SDH") { title += " (SDH)" }
            return PlayerTrack(id: track.id, title: title)
        }
    }

    /// The viewer's choice from a menu: shown, and remembered for the show.
    func selectBitmapSubtitle(_ id: Int?) {
        subtitleChosenByViewer = true
        showBitmapSubtitle(id)
        let language = drawnSubtitles.first { $0.id == id }?.language
        remember { choice in
            choice.subtitleLanguage = language.map(LanguageName.bcp47)
            choice.subtitlesOff = language == nil
        }
    }

    private func showBitmapSubtitle(_ id: Int?) {
        selectedBitmapTrack = id
        bitmapSubtitle = nil
        fileSubtitle = nil
        bitmapTask?.cancel()
        guard let remuxer else { return }
        if let id, remuxer.subtitles.contains(where: { $0.id == id }) {
            bitmapTask = Task { [weak self] in
                await remuxer.selectBitmapSubtitle(nil)
                await remuxer.selectTextSubtitle(id)
                while !Task.isCancelled {
                    let cues = await remuxer.textSubtitleCues()
                    guard let self, !Task.isCancelled else { return }
                    if cues.count != self.fileSubtitle?.cues.count { self.fileSubtitle = SubtitleDocument(cues: cues) }
                    try? await Task.sleep(for: .milliseconds(300))
                }
            }
            return
        }
        // Display shape, not coded size: DVD video is anamorphic (720×480 shown at 16:9).
        var videoSize = CGSize.zero
        var pixelAspect: CGFloat = 1
        if let v = remuxer.video?.source, v.width > 0, v.height > 0 {
            videoSize = CGSize(width: v.width, height: v.height)
            if let dw = v.displayWidth, let dh = v.displayHeight, dw > 0, dh > 0 {
                videoSize.width = CGFloat(v.height) * CGFloat(dw) / CGFloat(dh)
                pixelAspect = videoSize.width / CGFloat(v.width)
            }
        }
        let displaySize = videoSize, displayAspect = pixelAspect
        bitmapTask = Task { [weak self] in
            guard !Task.isCancelled else { return }
            await remuxer.selectTextSubtitle(nil)
            await remuxer.selectBitmapSubtitle(id)
            guard id != nil else { return }
            var shown: Double?
            while !Task.isCancelled {
                guard let self else { return }
                let time = self.playbackTime
                let cue = time.isFinite ? await remuxer.bitmapSubtitle(at: time) : nil
                guard !Task.isCancelled else { return }
                if cue?.start != shown {
                    shown = cue?.start
                    if let cue {
                        let overlay = await Task.detached(priority: .userInitiated) {
                            BitmapOverlay(cue: cue, videoSize: displaySize, pixelAspect: displayAspect)
                        }.value
                        guard !Task.isCancelled else { return }
                        self.bitmapSubtitle = overlay
                    } else {
                        self.bitmapSubtitle = nil
                    }
                }
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
        }
    }

    private func stopBitmapSubtitles() {
        bitmapTask?.cancel()
        bitmapTask = nil
        remuxer = nil
        bitmapTracks = []
        selectedBitmapTrack = nil
        bitmapSubtitle = nil
        fileSubtitle = nil
    }

    func seek(toChapter chapter: PlayerChapter) {
        let time = CMTime(seconds: chapter.start, preferredTimescale: 600)
        seek(to: chapter.start, exact: !canUseEarlierKeyframe(at: time))
    }

    private static func isProgressiveMovie(_ url: URL) -> Bool {
        ["mp4", "m4v", "mov"].contains(url.pathExtension.lowercased())
    }

    private static let keyframeSeekWindow = CMTime(seconds: 3, preferredTimescale: 600)

    /// An unbuffered remote movie can start a chapter at a nearby keyframe without downloading
    /// and decoding forward to one exact frame. Land only at or before the target.
    private func canUseEarlierKeyframe(at time: CMTime) -> Bool {
        guard universal == nil, !usesRemux, let item = player.currentItem,
              let asset = item.asset as? AVURLAsset, !asset.url.isFileURL, Self.isProgressiveMovie(asset.url) else { return false }
        return !item.loadedTimeRanges.contains { $0.timeRangeValue.containsTime(time) }
    }

    /// Where a seek is heading until it lands. The clock and scrubber show it straight away, rather
    /// than the old time until the stream has caught up.
    var seekTarget: Double? { timeline.seekTarget }
    @ObservationIgnored private var seekGeneration = 0
    @ObservationIgnored private var seekRecoveryTask: Task<Void, Never>?
    /// The time to show: a seek's target while it's on its way, or the place a stream is still being
    /// opened at, otherwise the playhead. Closing the player keeps this time too.
    var displayTime: Double { timeline.position }
    /// The length that goes with `displayTime` in anything saved or sent: until a new source has shown its place, the old one's.
    private var reportingDuration: Double { timeline.reportingDuration(duration) }

    /// Seeks to `seconds`. By default it lands on the keyframe at or just before the target, which is
    /// far quicker than decoding forward to the exact frame and never skips past the moment asked for;
    /// Exact seeks normally require the requested frame. An unbuffered jump with converted TrueHD can start earlier to stay on AVPlayer.
    func seek(to seconds: Double, exact: Bool = false) {
        guard seconds.isFinite else { return }
        performSeek(to: seconds, exact: exact, userInitiated: true)
    }

    private func performSeek(to seconds: Double, exact: Bool, userInitiated: Bool = false) {
        // A skip that happens by itself says nothing about whether anyone is still watching.
        if userInitiated { noteInteraction() }
        let target = PlayerProgress.clampedSeekTarget(seconds, duration: duration)
        seekRecoveryTask?.cancel()
        seekRecoveryTask = nil
        seekGeneration += 1
        let generation = seekGeneration
        // The viewer moved first: wherever that lands is where they want to be.
        universalOpenedAt = nil
        timeline.seek(to: target, userInitiated: userInitiated)
        let convertedMuxedTrueHD = remuxMuxed &&
            remuxer?.muxedHDRSoundtrack?.source.codecID == "A_TRUEHD" &&
            remuxer?.muxedHDRSoundtrack?.isDecodedOnDevice == true
        if let universal {
            let retryURL = exact && convertedMuxedTrueHD && !universal.isPaused ? source.location.playableURL : nil
            universal.seek(to: target, exact: exact)
            // mpv reports seeks through its restart event. Reopen this stream once if a
            // later exact seek leaves the replacement decoder at the target without media.
            seekRecoveryTask = Task { [weak self, weak universal] in
                do { try await Task.sleep(for: .seconds(retryURL == nil ? 4 : 7)) } catch { return }
                // A file without an index is found in a few steps, each a request.
                for _ in 0..<16 where universal?.isJumping == true {
                    do { try await Task.sleep(for: .seconds(1)) } catch { return }
                }
                guard let self, let universal, self.universal === universal,
                      self.seekGeneration == generation else { return }
                if let retryURL, !universal.isPaused, universal.isBuffering || universal.isCoreIdle,
                   self.seekTarget != nil || abs(universal.timePosition - target) < 0.75 {
                    self.timeline.recover(at: target)
                    self.startUniversal(url: retryURL, headers: self.source.location.headers)
                    return
                }
                self.timeline.endSeek()
            }
            return
        }

        let time = CMTime(seconds: target, preferredTimescale: 600)
        // For an unbuffered jump with converted TrueHD, let AVPlayer land at an earlier
        // keyframe. Exact seeks can leave it waiting for fragments without showing a picture.
        let unbufferedTrueHD = convertedMuxedTrueHD && player.timeControlStatus != .paused &&
            player.currentItem?.loadedTimeRanges.contains(where: { $0.timeRangeValue.containsTime(time) }) != true
        let recoverSlowSeek = convertedMuxedTrueHD && (exact || unbufferedTrueHD)
        let requiresExactFrame = exact && !unbufferedTrueHD
        let before = requiresExactFrame ? CMTime.zero : Self.keyframeSeekWindow
        #if DEBUG && os(tvOS)
        let seekStarted = ContinuousClock.now
        #endif
        player.seek(to: time, toleranceBefore: before, toleranceAfter: .zero) { [weak self] finished in
            Task { @MainActor in
                guard let self, self.seekGeneration == generation, self.seekTarget != nil else { return }
                #if DEBUG && os(tvOS)
                if ProcessInfo.processInfo.environment["FLOW_PERF_DIAG"] == "1" {
                    NSLog("FLOWPERF seek completion target=%.2f landed=%.2f exact=%@ finished=%@ transport=%ld after=%@",
                          target, self.player.currentTime().seconds, requiresExactFrame ? "yes" : "no", finished ? "yes" : "no",
                          self.player.timeControlStatus.rawValue, String(describing: ContinuousClock.now - seekStarted))
                }
                #endif
                if !finished, recoverSlowSeek, self.seekRecoveryTask != nil { return }
                if !unbufferedTrueHD || self.player.timeControlStatus != .waitingToPlayAtSpecifiedRate {
                    self.seekRecoveryTask?.cancel()
                    self.seekRecoveryTask = nil
                }
                let landed = self.player.currentTime().seconds
                self.timeline.endSeek(at: finished ? (landed.isFinite ? landed : target) : nil)
            }
        }
        if recoverSlowSeek, let url = source.location.playableURL {
            seekRecoveryTask = Task { [weak self] in
                let deadline = ContinuousClock.now + .seconds(12)
                while unbufferedTrueHD, ContinuousClock.now < deadline {
                    do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                    guard let self, self.seekGeneration == generation else { return }
                    if self.seekTarget == nil, self.player.timeControlStatus != .waitingToPlayAtSpecifiedRate {
                        self.seekRecoveryTask = nil
                        return
                    }
                }
                if !unbufferedTrueHD {
                    do { try await Task.sleep(for: .seconds(12)) } catch { return }
                }
                guard let self, !Task.isCancelled, self.seekGeneration == generation else { return }
                if unbufferedTrueHD, self.player.timeControlStatus == .paused {
                    self.seekRecoveryTask = nil
                    self.timeline.endSeek()
                    return
                }
                guard self.seekTarget != nil || self.player.timeControlStatus == .waitingToPlayAtSpecifiedRate else { return }
                #if DEBUG && os(tvOS)
                if ProcessInfo.processInfo.environment["FLOW_PERF_DIAG"] == "1" {
                    NSLog("FLOWPERF recovering timed-out seek to %.2f seconds with the built-in decoder", target)
                }
                #endif
                self.timeline.recover(at: target)
                self.startUniversal(url: url, headers: self.source.location.headers)
            }
        }
    }

    /// A quick look while the finger drags along the scrubber, for streams without preview pictures:
    /// the nearest keyframe, at most a few times a second.
    func previewSeek(to seconds: Double) {
        guard Date().timeIntervalSince(lastPreviewSeek) > 0.25 else { return }
        lastPreviewSeek = Date()
        if let universal { universal.seek(to: max(0, seconds), exact: false); return }
        player.seek(to: CMTime(seconds: max(0, seconds), preferredTimescale: 600), toleranceBefore: .positiveInfinity, toleranceAfter: .positiveInfinity)
    }
    @ObservationIgnored private var lastPreviewSeek = Date.distantPast

    private func applyMetadata(to item: AVPlayerItem) {
        #if os(iOS) || os(tvOS)
        var metadata: [AVMetadataItem] = []
        func entry(_ id: AVMetadataIdentifier, _ value: String) {
            let m = AVMutableMetadataItem()
            m.identifier = id
            m.value = value as NSString
            m.extendedLanguageTag = "und"
            metadata.append(m)
        }
        #if os(tvOS)
        // The transport bar sets the subtitle small over the title: "VisionQuest · S1:E7" over "Immolation". With no
        // description AVKit leaves out its own Info tab, so Marquee's, with the poster and Next Episode, comes first.
        if let episode = request.episode {
            entry(.commonIdentifierTitle, episode.title)
            entry(.iTunesMetadataTrackSubTitle, "\(request.item.title) · S\(episode.season):E\(episode.number)")
        } else {
            entry(.commonIdentifierTitle, request.item.title)
        }
        #else
        entry(.commonIdentifierTitle, request.episode.map { "\(request.item.title) — \($0.title)" } ?? request.item.title)
        if let overview = request.episode?.overview ?? request.item.overview { entry(.commonIdentifierDescription, overview) }
        #endif
        item.externalMetadata = metadata
        #endif
    }

    private func loadExtras() async {
        guard let model else { return }
        let loading = request
        /// Another episode or closing makes what this one was still looking up moot.
        func isStale() -> Bool { Task.isCancelled || isClosed || request != loading }
        let playback = model.settings.playback
        let catalog = model.catalog
        let needsLogo = (logoPath == nil)
        let neededSeason = loading.episode.flatMap { seasonEpisodes.first?.season != $0.season ? $0.season : nil }
        async let logoTask = fetchExtraLogo(needsLogo: needsLogo, catalog: catalog, item: loading.item)
        async let segmentsTask = SkipSegmentResolver.resolve(source: source, providers: model.skipProviders(), request: loading)
        async let movieExtrasTask = fetchMovieExtras(loading: loading, playback: playback, model: model)
        async let seasonTask = fetchSeasonExtras(seasonNumber: neededSeason, item: loading.item, model: model)
        async let nextReqTask = model.nextRequest(after: loading)

        if let fetchedLogo = await logoTask {
            guard !isStale() else { return }
            logoPath = fetchedLogo
        }
        let resolved = await segmentsTask
        guard !isStale() else { return }
        segments = resolved.isEmpty ? chapterSegments : resolved
        #if DEBUG
        // -FlowTestCredits 15: the credits begin that many seconds in and run to the end, for the tests of what is offered then.
        let testCredits = UserDefaults.standard.double(forKey: "FlowTestCredits")
        if testCredits > 0 { segments = [SkipSegment(kind: .credits, start: testCredits, end: 86_400)] }
        #endif
        if let (detail, next) = await movieExtrasTask {
            guard !isStale() else { return }
            // Kept whatever the alert is set to: skipping the credits by themselves must not pass a scene either way.
            creditsScenes = detail.creditsScenes
            if playback.becauseYouWatched {
                nextInCollection = next
                var seen: Set<String> = [loading.item.id]
                suggestions = ([next].compactMap { $0 } + detail.recommendations + detail.similar)
                    .filter { $0.backdropPath != nil && !model.isWatched($0) && seen.insert($0.id).inserted }
                    .prefix(8).map { $0 }
            }
        }
        if let season = await seasonTask {
            guard !isStale() else { return }
            seasonEpisodes = season
        }
        let next = await nextReqTask
        guard !isStale() else { return }
        upNext = next
        // Once this one has settled. A film watched for a moment needs nothing ready after it.
        guard let next else { return }
        try? await Task.sleep(for: .seconds(60))
        guard !isStale(), didStart else { return }
        await model.prepareNextEpisode(next, like: source)
    }

    private func fetchExtraLogo(needsLogo: Bool, catalog: CatalogService?, item: MediaItem) async -> String? {
        guard needsLogo, let catalog else { return nil }
        return await catalog.logo(for: item)
    }

    private func fetchMovieExtras(loading: PlaybackRequest, playback: PlaybackSettings, model: AppModel) async -> (detail: MediaDetail, next: MediaItem?)? {
        guard loading.episode == nil, loading.item.type == .movie,
              playback.postCreditsAlert || playback.becauseYouWatched,
              let id = loading.item.ids.tmdb,
              let detail = try? await model.catalog?.details(.movie, id: id) else { return nil }
        var nextItem: MediaItem?
        if playback.becauseYouWatched, let collection = detail.collection,
           let parts = try? await model.catalog?.collection(collection.id),
           let next = parts.part(after: detail.item), !model.isWatched(next) {
            nextItem = next
        }
        return (detail, nextItem)
    }

    private func fetchSeasonExtras(seasonNumber: Int?, item: MediaItem, model: AppModel) async -> [Episode]? {
        guard let seasonNumber else { return nil }
        return await model.seasonEpisodes(of: item, season: seasonNumber)
    }

    /// Picks the audio and subtitle from the tracks the stream carries (`TrackSelection` has the rules).
    /// Subtitles that come with the stream beat a search: they're timed to this exact cut, so Flow
    /// looks online only when the rules ask for one the stream lacks.
    private func applyTrackSelection() async {
        guard let model else { return }
        // Opening an MKV takes a few seconds, so wait until the stream's tracks are known.
        var waited = 0
        while player.currentItem?.status != .readyToPlay, waited < 120 {
            // Switched to the built-in player (its own track rules run once it has opened the file).
            if universal != nil { return }
            switch phase { case .failed, .finished: return; default: break }
            try? await Task.sleep(nanoseconds: 250_000_000)
            if Task.isCancelled { return }
            waited += 1
        }
        guard let item = player.currentItem, item.status == .readyToPlay else { return }
        let audible = try? await item.asset.loadMediaSelectionGroup(for: .audible)
        let legible = try? await item.asset.loadMediaSelectionGroup(for: .legible)
        guard !Task.isCancelled, item === player.currentItem else { return }
        // A direct file whose only soundtrack Apple's player can't decode (DTS in an MP4, say) would play in silence.
        if !usesRemux, universal == nil, await hasOnlyUndecodableAudio(item.asset) {
            guard !Task.isCancelled, item === player.currentItem, let url = source.location.playableURL else { return }
            ScreenshotTour.log("audio can't be decoded: switching to the built-in decoder")
            if currentTime > 1 { timeline.recover(at: currentTime) }
            startUniversal(url: url, headers: source.location.headers)
            return
        }

        await animeTask?.value
        guard !Task.isCancelled, !isClosed, item === player.currentItem, universal == nil else { return }
        let audioTracks = (audible?.options ?? []).enumerated().map { index, option in
            TrackSelection.AudioTrack(id: index, language: option.extendedLanguageTag ?? "und",
                                      // The rendition's name, not `displayName` (an HLS track's is only its language).
                                      isCommentary: option.hasMediaCharacteristic(.describesVideoForAccessibility) || option.title.localizedCaseInsensitiveContains("comment"),
                                      isDefault: option == audible?.defaultOption)
        }
        var subtitleTracks = (legible?.options ?? []).enumerated().map { index, option in
            TrackSelection.SubtitleTrack(id: index, language: option.extendedLanguageTag ?? "und",
                                         isForced: option.hasMediaCharacteristic(.containsOnlyForcedSubtitles),
                                         isSDH: option.hasMediaCharacteristic(.describesMusicAndSoundForAccessibility) || option.hasMediaCharacteristic(.transcribesSpokenDialogForAccessibility))
        }
        for track in drawnSubtitles where !track.source.isCommentary {
            subtitleTracks.append(TrackSelection.SubtitleTrack(id: Self.bitmapTrackBase + track.id, language: track.language,
                                                               isForced: track.source.isForced, isSDH: track.source.isHearingImpaired))
        }
        let decision = TrackSelection.decide(audio: audioTracks, subtitles: subtitleTracks, playback: model.settings.playback, subtitleSettings: model.settings.subtitles,
                                             isAnime: isAnime, showChoice: showChoice, deviceLanguage: Locale.current.language.languageCode?.identifier,
                                             originalLanguage: request.item.originalLanguage)

        // The same stream reloading after a drop: the viewer's own picks stand, not the rules' choice.
        if let kept = keptTracks {
            keptTracks = nil
            restore(kept, in: item, audible: audible, legible: legible)
            tracksApplied = true
            itemGeneration += 1
            return
        }
        if !audioChosenByViewer, let audible, let id = decision.audio, audible.options.indices.contains(id),
           item.currentMediaSelection.selectedMediaOption(in: audible) != audible.options[id] {
            item.select(audible.options[id], in: audible)
        }
        tracksApplied = true
        // A downloaded subtitle stays through a source switch.
        guard !subtitleChosenByViewer, subtitle == nil else { return }
        func clearStreamSubtitle() {
            if let legible, legible.allowsEmptySelection { item.select(nil, in: legible) }
        }
        switch decision.subtitle {
        case .off:
            clearStreamSubtitle()
            if selectedBitmapTrack != nil { showBitmapSubtitle(nil) }
        case .track(let id) where id >= Self.bitmapTrackBase:
            clearStreamSubtitle()
            showBitmapSubtitle(id - Self.bitmapTrackBase)
        case .track(let id):
            if selectedBitmapTrack != nil { showBitmapSubtitle(nil) }
            if let legible, legible.options.indices.contains(id) { item.select(legible.options[id], in: legible) }
        case .search(let languages):
            clearStreamSubtitle()
            // Tell the menus the tracks changed before the search, which can take a while.
            itemGeneration += 1
            let tracks = await SubtitleSearch.search(model.subtitleProviders(), request: request, languages: languages,
                                                     hearingImpaired: model.settings.subtitles.subtitleType == .sdh)
            // Everything was switched off before the search, so whatever shows now is the viewer's own pick.
            let embeddedShowing = legible.flatMap { item.currentMediaSelection.selectedMediaOption(in: $0) } != nil
            guard !Task.isCancelled, item === player.currentItem, !subtitleChosenByViewer, subtitle == nil, selectedBitmapTrack == nil,
                  !embeddedShowing, let first = tracks.first else { return }
            await selectSubtitle(first, automatic: true)
            return
        }
        itemGeneration += 1
    }

    /// Puts back the audio and subtitle the viewer had on, by the rendition names the playlist gave them.
    private func restore(_ kept: KeptTracks, in item: AVPlayerItem, audible: AVMediaSelectionGroup?, legible: AVMediaSelectionGroup?) {
        if !audioChosenByViewer, let audible, let name = kept.audio, let option = audible.options.first(where: { $0.title == name }) {
            item.select(option, in: audible)
        }
        guard !subtitleChosenByViewer else { return }
        if let legible {
            if let name = kept.legible, let option = legible.options.first(where: { $0.title == name }) {
                item.select(option, in: legible)
            } else if kept.legible == nil, legible.allowsEmptySelection {
                // Off (or a downloaded or picture subtitle instead): the stream's own stays off.
                item.select(nil, in: legible)
            }
        }
        if let bitmap = kept.bitmap { showBitmapSubtitle(bitmap) }
    }

    // MARK: Observers

    private func itemStatusChanged(_ item: AVPlayerItem) {
        // A report queued by an item that has since been replaced says nothing about the one playing now.
        guard item === player.currentItem else { return }
        ScreenshotTour.log("item status \(item.status.rawValue) error=\(item.error?.localizedDescription ?? "-")")
        switch item.status {
        case .readyToPlay:
            #if os(tvOS)
            if nativePrerollItem === item, nativePrerollDeadline == nil {
                beginNativePreroll(item)
            }
            #endif
            Task { [weak self] in
                let audible = try? await item.asset.loadMediaSelectionGroup(for: .audible)
                let legible = try? await item.asset.loadMediaSelectionGroup(for: .legible)
                guard let self, self.player.currentItem === item else { return }
                self.audibleGroup = audible
                self.legibleGroup = legible
                self.itemGeneration += 1
            }
            if readyAt == nil { readyAt = Date() }
            if case .connecting(let p) = phase { phase = .connecting(max(p, 0.7)) }
            let seconds = item.duration.seconds
            if !currentSourceStarted, seconds.isFinite, looksLikeSlate(duration: seconds) {
                rejectSlate()
                return
            }
            // A place past the end of a shorter stream (another cut) would "finish" it at once: that one starts over.
            if seconds.isFinite { duration = seconds }
            let (compatible, jump) = timeline.loaded(duration: seconds)
            startup?.mark(.loaded)
            if let jump { jumpBeforeShowing(item, to: jump) }
            if let resumeAt, !didStart {
                self.resumeAt = nil
                // A resume point from another cut or source can lie beyond this stream's end;
                // seeking there would "finish" instantly. Only resume when it's comfortably inside.
                let place = compatible ? ResumeDecision.place(resumeAt, estimatedOver: resumeEstimatedOver, duration: seconds) : 0
                switch ResumeDecision.decide(saved: place, duration: seconds, askToResume: asksToResume) {
                case .ask(let position):
                    resumePrompt = position
                case .seek(let position):
                    jumpBeforeShowing(item, to: position)
                    #if os(tvOS)
                    if bufferedMovieResume != nil { player.play() }
                    #endif
                case .playFromStart:
                    #if os(tvOS)
                    if bufferedMovieResume != nil { bufferedMovieResume = 0 }
                    if itemAwaitingDisplay === item { break }
                    #endif
                    player.play()
                }
            }
        case .failed:
            itemFailed(item, error: item.error)
        default: break
        }
    }

    private func itemFailed(_ item: AVPlayerItem, error: Error?) {
        guard !isClosed, !isStopping, item === player.currentItem, failedItem !== item else { return }
        failedItem = item
        trace.failed(error, engine: traceEngine)
        failureDetail = PlaybackErrors.detail(error)
        ScreenshotTour.log("item failed: \(failureDetail ?? "")")
        let nsError = error as NSError?
        let url = source.location.playableURL
        #if os(tvOS)
        // A connection that timed out while the picture was already there says nothing about the format, so the same stream
        // is opened again first. Only if that fails too is it worth trying another way of packaging it.
        let lostConnection = nsError?.domain == NSURLErrorDomain && currentSourceStarted && reconnects.used == 0
        if !lostConnection {
            if retryBufferedMovieDirectly() { return }
            if retryWithMasterPlaylist() { return }
            // A rejected HDR master can fail with either a display-variant error or an incompatible asset.
            // Try the same formats in a single playlist before dropping Dolby Vision or Atmos.
            if let nsError, nsError.domain == AVFoundationErrorDomain,
               nsError.code == AVError.Code.noCompatibleAlternatesForExternalDisplay.rawValue ||
                   nsError.code == AVError.Code.incompatibleAsset.rawValue,
               retryWithMuxedHDR(masterRejected: true) { return }
            if remuxMuxedMaster, retryWithMuxedHDR() { return }
        }
        #endif
        var appleErrorCode = nsError?.domain == AVFoundationErrorDomain ? nsError?.code : nil
        // AVPlayer can report a decoder parameter rejection as an unknown error after
        // briefly entering the playing state. Reconnecting just feeds it the same track again.
        if appleErrorCode == AVError.Code.unknown.rawValue,
           let underlying = nsError?.userInfo[NSUnderlyingErrorKey] as? NSError,
           underlying.domain == NSOSStatusErrorDomain, underlying.code == -50 { // paramErr
            appleErrorCode = AVError.Code.decodeFailed.rawValue
        }
        let decision = PlayerRouting.onItemFailure(.init(
            didStart: currentSourceStarted, usesRemux: usesRemux, remuxIsCompatible: remuxCompatible,
            remuxHasDolbyVisionOrAtmos: remuxer.map { $0.video?.canStripDolbyVision == true || $0.signalsAtmos } ?? false,
            builtInAlreadyRunning: universal != nil,
            appleErrorCode: appleErrorCode,
            canStartBuiltIn: url != nil, recoveries: reconnects.used,
            secondsSinceLastRecovery: reconnects.secondsSinceLast(),
            remuxSignalsBothDolbyFormats: !remuxMuxed && remuxer?.video?.canStripDolbyVision == true && remuxer?.signalsAtmos == true))
        reconnects.apply(decision)
        #if DEBUG && os(tvOS)
        if ProcessInfo.processInfo.environment["FLOW_PERF_DIAG"] == "1" {
            NSLog("FLOWPERF native failure code=%ld action=%@ remux=%@",
                  nsError?.code ?? 0,
                  String(describing: decision.action), usesRemux ? "yes" : "no")
            for event in item.errorLog()?.events ?? [] {
                NSLog("FLOWPERF native error status=%ld", event.errorStatusCode)
            }
            for note in LocalHLSServer.shared.debugSnapshot().suffix(15) { NSLog("FLOWPERF HLS %@", note) }
        }
        #endif
        switch decision.action {
        case .reloadRemuxWithoutAtmos:
            remuxWithoutAtmos = true
            load(source, reuseRemuxInput: true)
        case .reloadCompatibleRemux:
            // Some devices turn down a stream's Dolby Vision or Atmos signalling; the HDR10 picture and
            // 5.1 bed underneath still play, so try that once before giving up.
            remuxCompatible = true
            load(source, reuseRemuxInput: true)
        case .switchToBuiltIn:
            // Apple's player can't open or decode this file: the built-in decoder gets it, where it stopped.
            ScreenshotTour.log("Apple's player failed (\(failureDetail ?? "?")): trying the built-in decoder")
            let position = seekTarget ?? playbackTime
            if currentSourceStarted, position.isFinite, position > 1 { timeline.recover(at: position) }
            if let url { startUniversal(url: url, headers: source.location.headers) }
        case .reconnect:
            // A dropped connection mid-film: reconnect where it stopped, a couple of times, before giving up.
            scheduleReconnect()
        case .showError:
            fail(PlaybackErrors.describe(error))
        }
    }

    private func bufferChanged(_ item: AVPlayerItem) {
        guard item === player.currentItem, case .connecting(let p) = phase, let range = item.loadedTimeRanges.first?.timeRangeValue else { return }
        let buffered = min(1, range.duration.seconds / 8)
        phase = .connecting(max(p, 0.15 + buffered * 0.8))
    }

    private enum Transport { case playing, paused, waiting }

    private func timeControlChanged(_ status: AVPlayer.TimeControlStatus) {
        if status == .waitingToPlayAtSpecifiedRate, currentSourceStarted, let item = player.currentItem {
            if bufferingRecoveryTask == nil {
                bufferingRecoveryTask = Task { [weak self] in
                    // Two seconds first, which is longer than the end takes to be told when it is.
                    do { try await Task.sleep(for: .seconds(2)) } catch { return }
                    for _ in 0..<18 {
                        guard let self, self.player.currentItem === item else { return }
                        // At the last frame there is nothing to wait for. It used to sit there, then open the film again as if
                        // the connection had dropped, and the next episode never came.
                        if self.seekTarget == nil, PlayerProgress.isWaitingAtTheEnd(position: item.currentTime().seconds, duration: item.duration.seconds) {
                            self.bufferingRecoveryTask = nil
                            self.player.pause()
                            await self.didFinish(attempt: self.timeline.attempt)
                            return
                        }
                        do { try await Task.sleep(for: .seconds(1)) } catch { return }
                    }
                    guard let self, self.player.currentItem === item else { return }
                    self.bufferingRecoveryTask = nil
                    guard self.player.timeControlStatus == .waitingToPlayAtSpecifiedRate else { return }
                    self.itemFailed(item, error: URLError(.timedOut))
                }
            }
        } else {
            bufferingRecoveryTask?.cancel()
            bufferingRecoveryTask = nil
        }
        switch status {
        case .playing:
            #if os(tvOS)
            if let item = player.currentItem, usesRemux, item.preferredForwardBufferDuration == Self.muxedOpeningBuffer {
                item.preferredForwardBufferDuration = 20
            }
            #endif
            transportChanged(timeline.openingJump == nil ? .playing : .waiting)
        case .paused: transportChanged(.paused)
        case .waitingToPlayAtSpecifiedRate: transportChanged(.waiting)
        @unknown default: transportChanged(.waiting)
        }
    }

    /// Playing, paused or waiting for data, from either engine.
    private func transportChanged(_ state: Transport) {
        guard let model else { return }
        isPlayingState = (state == .playing)
        isBuffering = state == .waiting && didStart
        nowPlaying.update(elapsed: displayTime, duration: reportingDuration, rate: playbackRate)
        switch state {
        case .playing:
            // Heard late, from before the viewer paused, it takes nothing back.
            if isPlaying { interruption.played() }
            trace.playing(engine: traceEngine)
        case .paused:
            interruption.stopped()
            trace.paused()
        case .waiting: trace.waiting(afterJump: seekTarget != nil || pendingSeek.map { Date().timeIntervalSince($0.at) < 5 } == true)
        }
        switch state {
        case .playing:
            startup?.mark(.playing)
            if case .connecting = phase { phase = .playing }
            // Still true while another source is on its way: a last drop of film from this one doesn't make it a good one.
            if lookup == nil { isSlowToStart = false }
            // A source switched to is the one to carry on with next time, once it has shown it plays.
            if !didStart || remembersNextStart {
                remembersNextStart = false
                model.rememberSource(source, for: request)
            }
            if !didStart {
                didStart = true
                Task { await report(.started) }
            }
            // Every resume says so, not only the first play, or the service still thinks it is paused at the old point.
            if !isStopping, !isClosed { scrobble(.played) }
        case .paused:
            // Stopping pauses first and then reports its own stop; a pause report would only race it.
            guard didStart, phase == .playing, !isStopping else { return }
            // Someone's there, unless it's the episode ending or the still-watching question itself.
            if !asksStillWatching { stillWatching.notePause(at: currentTime, duration: duration) }
            scrobble(.paused)
            Task { await report(.paused) }
            // Paused from the lock screen or a headset with the app off screen, which may be the last thing it gets to do.
            if !model.appIsActive { model.flushAccount(after: appLeft()) }
        default: break
        }
    }

    // MARK: Tracking service

    /// Feeds what just happened to the reporter and sends what it says to Trakt or Simkl, in order.
    /// Returns the sending, for a caller that has to wait for it (a stop before the next title starts).
    @discardableResult
    private func scrobble(_ event: ScrobbleReporter.Event) -> Task<Void, Never>? {
        guard let model else { return nil }
        let tracker = model.tracker
        return scrobbles.handle(event, request: request, position: displayTime, duration: reportingDuration, enabled: model.settings.account.scrobble) { action, request, percent in
            try? await tracker.scrobble(action, request: request, percent: percent)
        }
    }

    /// The app left the screen. If playback stops with it (Apple's player pauses when nothing keeps it going, and Apple TV's Home
    /// button suspends everything) the last the service heard would be a start, so the resume point would be lost: say it paused,
    /// and ask for time to finish saying it. Picture in Picture and the built-in player's background audio keep playing, and
    /// are left as they are. Returns the telling, for whatever has to go out after it.
    @discardableResult
    func appLeft() -> Task<Void, Never>? {
        guard didStart, !isClosed, !isStopping else { return nil }
        #if os(iOS) || os(tvOS)
        let keepAwake = BackgroundTaskBox()
        keepAwake.id = UIApplication.shared.beginBackgroundTask(withName: "Scrobble pause") { keepAwake.end() }
        #endif
        let leaving = request.id
        return Task { @MainActor [weak self] in
            // Give the engine a moment to pause itself, which it reports through the ordinary pause.
            try? await Task.sleep(nanoseconds: 600_000_000)
            if let self, self.request.id == leaving, self.didStart, !self.isClosed, !self.isStopping, let model = self.model {
                let request = self.request, position = self.displayTime, duration = self.reportingDuration
                let movedAt = self.isPlaying ? nil : self.movedAt
                let told = self.scrobble(.backgrounded(continues: self.isPlaying))
                // This Device's own pause is a percent, which mustn't land on top of the exact place. A service can take its
                // time, and the place doesn't wait for one.
                if model.tracker.kind == .local { await told?.value }
                if let movedAt, self.movedAt == movedAt, self.request.id == leaving, !self.isClosed {
                    self.movedAt = nil
                    await model.recordPlaceOnLeaving(request, position: position, duration: duration, movedAt: movedAt)
                }
                await told?.value
            }
            #if os(iOS) || os(tvOS)
            keepAwake.end()
            #endif
        }
    }

    /// The app came back: tell the service playback is running again, if it is.
    func appReturned() {
        guard didStart, !isClosed, !isStopping else { return }
        scrobble(.foregrounded(playing: isPlaying))
    }

    #if os(macOS)
    /// The Mac app is quitting with a title playing: no stop will follow, so say it paused, waiting briefly for the answer.
    func appWillTerminate() {
        guard didStart, !isClosed, !isStopping, let model else { return }
        let calls = scrobbles.take(.backgrounded(continues: false), request: request, position: displayTime, duration: reportingDuration, enabled: model.settings.account.scrobble)
        guard !calls.isEmpty else { return }
        let tracker = model.tracker
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            for call in calls { try? await tracker.scrobble(call.action, request: call.request, percent: call.percent) }
            done.signal()
        }
        _ = done.wait(timeout: .now() + 2)
    }
    #endif

    private var percent: Double { PlayerProgress.percent(position: currentTime, duration: duration) }

    private func tick(_ seconds: Double, attempt: PlaybackTimeline.Attempt) {
        let playing = currentSourceStarted && phase == .playing && isPlayingState
        guard timeline.tick(seconds, attempt: attempt, playing: playing) else { return }
        if playing, let startup {
            if let firstPlayingTick {
                if seconds > firstPlayingTick { startup.mark(.clockMoving) }
            } else {
                firstPlayingTick = seconds
            }
            if let universal {
                if universal.videoSize.width > 0, universal.info["vo-configured"] == "yes" { startup.mark(.videoReady) }
                if universal.selectedAudio != nil, let output = universal.info["current-ao"], output != "null", !output.isEmpty {
                    startup.mark(.audioSelected)
                }
            } else {
                if nativePictureReady { startup.mark(.videoReady) }
                if let audibleGroup, player.currentItem?.currentMediaSelection.selectedMediaOption(in: audibleGroup) != nil {
                    startup.mark(.audioSelected)
                }
            }
        }
        if playing { movedAt = Date() }
        if !playedLongEnough, PlayerProgress.hasPlayedLongEnough(seconds) { playedLongEnough = true }
        if duration <= 0, let d = player.currentItem?.duration.seconds, d.isFinite { duration = d }
        if duration <= 0, let d = universal?.duration, d > 0 { duration = d }
        updateSegment(seconds)
        alertCreditsScenes(seconds)
        offerSuggestions(seconds)
        if PlayerProgress.reportIsDue(secondsSinceLastReport: Date().timeIntervalSince(lastReport)) {
            lastReport = Date()
            if didStart, !isStopping, !isClosed { model?.keepPlace(request, position: displayTime, duration: duration) }
            Task { await report(.progress) }
            trace.droppedFrames(universal?.info["frame-drop-count"].flatMap(Int.init)
                ?? player.currentItem?.accessLog()?.events.reduce(0) { $0 + max(0, $1.numberOfDroppedVideoFrames) })
            nowPlaying.update(elapsed: seconds, duration: duration, rate: playbackRate)
        }
        maybeStartUpNextCountdown()
    }

    #if os(tvOS)
    private static func muxedSourceKey(_ remuxer: MatroskaRemuxer) -> MuxedSourceKey? {
        guard let file = remuxer.header.fileIdentity, let video = remuxer.video,
              let soundtrack = remuxer.muxedHDRSoundtrack?.id else { return nil }
        return MuxedSourceKey(file: file, pictureCodec: video.codecString, canStripDolbyVision: video.canStripDolbyVision,
                              soundtrack: soundtrack, atmos: remuxer.signalsAtmos, hdrEligible: AVPlayer.eligibleForHDRPlayback,
                              systemVersion: ProcessInfo.processInfo.operatingSystemVersionString)
    }

    private static func saveMuxedSourceResults() {
        let proven = workingMuxedSources.filter { $0.value.masterRejected }
        if let data = try? JSONEncoder().encode(proven) {
            UserDefaults.standard.set(data, forKey: muxedSourceDefaultsKey)
        }
    }

    private func retryWithMasterPlaylist() -> Bool {
        guard usesRemux, remuxMuxed, !remuxCompatible, triedMuxedFirst, let remuxer else { return false }
        if let key = Self.muxedSourceKey(remuxer), Self.workingMuxedSources.removeValue(forKey: key)?.masterRejected == true {
            Self.saveMuxedSourceResults()
        }
        masterRejectedMuxedSource = false
        remuxMuxed = false
        if didStart, playbackTime.isFinite, playbackTime > 1 { timeline.recover(at: playbackTime) }
        load(source, reuseRemuxInput: true, preparedRemux: remuxer)
        return true
    }

    private func retryWithMuxedHDR(masterRejected: Bool = false) -> Bool {
        guard usesRemux, !remuxMuxed, !remuxCompatible, !triedMuxedFirst,
              let remuxer, remuxer.supportsMuxedHDR else { return false }
        if remuxMuxedMaster { triedMuxedFirst = true }
        remuxMuxedMaster = false
        remuxMuxed = true
        masterRejectedMuxedSource = masterRejected
        if didStart, playbackTime.isFinite, playbackTime > 1 { timeline.recover(at: playbackTime) }
        #if DEBUG
        if ProcessInfo.processInfo.environment["FLOW_PERF_DIAG"] == "1" {
            NSLog("FLOWPERF retrying HDR with a muxed media playlist")
        }
        #endif
        // Only the playlist packaging changes. Keep the parsed index and any in-flight opening segment.
        load(source, reuseRemuxInput: true, preparedRemux: remuxer)
        return true
    }

    /// Audio can advance while AVKit is still waiting for a usable picture.
    private func watchForMissingPicture(on item: AVPlayerItem) {
        let remuxed = usesRemux
        if remuxed, remuxer?.video == nil { return }
        let canTryBaseLayer = !remuxCompatible && remuxer?.video?.canStripDolbyVision == true
        pictureRecoveryTask = Task { [weak self, weak item] in
            guard let item else { return }
            if !remuxed {
                // AVPlayer can decode the audio of a direct file even if it cannot display its video track.
                // Check the asset in the background so genuine audio-only sources can keep playing normally.
                let videoTracks = try? await item.asset.loadTracks(withMediaType: .video)
                if await self?.leavesUndecodable(videoTracks, item: item) == true { return }
                guard videoTracks?.isEmpty == false || self?.source.traits.videoCodec?.isEmpty == false else { return }
            }
            var playingSince: ContinuousClock.Instant?
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                guard let self, self.player.currentItem === item,
                      !self.isClosed, !self.isStopping else { return }
                if self.nativePictureReady, item.status == .readyToPlay {
                    #if DEBUG
                    if ProcessInfo.processInfo.environment["FLOW_PERF_DIAG"] == "1" {
                        NSLog("FLOWPERF native picture ready at %.2f s", self.playbackTime)
                    }
                    #endif
                    if self.remuxMuxed, let remuxer = self.remuxer, let key = Self.muxedSourceKey(remuxer) {
                        if self.masterRejectedMuxedSource, self.player.timeControlStatus != .playing { continue }
                        let now = Date()
                        Self.workingMuxedSources = Self.workingMuxedSources.filter { $0.value.expiresAt > now }
                        let previous = Self.workingMuxedSources[key]
                        if previous == nil, Self.workingMuxedSources.count >= 24,
                           let oldest = Self.workingMuxedSources.min(by: { $0.value.expiresAt < $1.value.expiresAt })?.key {
                            Self.workingMuxedSources[oldest] = nil
                        }
                        if previous?.masterRejected != true || self.masterRejectedMuxedSource {
                            Self.workingMuxedSources[key] = MuxedSourceResult(
                                expiresAt: now.addingTimeInterval(Self.muxedSourceLifetime), masterRejected: self.masterRejectedMuxedSource)
                        }
                        if self.masterRejectedMuxedSource { Self.saveMuxedSourceResults() }
                    }
                    return
                }
                guard self.tvPlayerController != nil, self.player.timeControlStatus == .playing else {
                    playingSince = nil
                    continue
                }
                let now = ContinuousClock.now
                let start = playingSince ?? now
                playingSince = start
                guard now - start >= .seconds(6), self.playbackTime.isFinite else { continue }
                if self.retryWithMasterPlaylist() { return }
                if self.retryWithMuxedHDR() { return }
                self.timeline.recover(at: self.seekTarget ?? self.playbackTime)
                #if DEBUG
                if ProcessInfo.processInfo.environment["FLOW_PERF_DIAG"] == "1" {
                    NSLog("FLOWPERF audio advanced without a picture; retry=%@", canTryBaseLayer ? "HDR10" : "built-in")
                }
                #endif
                if canTryBaseLayer {
                    self.remuxCompatible = true
                    self.load(self.source, reuseRemuxInput: true)
                } else if let url = self.source.location.playableURL {
                    self.startUniversal(url: url, headers: self.source.location.headers)
                }
                return
            }
        }
    }
    #else
    /// Apple's player can play the sound of a file whose picture it can't decode, over a black screen, and call that playing.
    private func watchForMissingPicture(on item: AVPlayerItem) {
        let remuxed = usesRemux
        if remuxed, remuxer?.video == nil { return }
        pictureRecoveryTask = Task { [weak self, weak item] in
            guard let item else { return }
            let tracks = remuxed ? nil : try? await item.asset.loadTracks(withMediaType: .video)
            if await self?.leavesUndecodable(tracks, item: item) == true { return }
            var playingSince: ContinuousClock.Instant?
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                guard let self, self.player.currentItem === item, !self.isClosed, !self.isStopping else { return }
                if self.nativePictureReady, item.status == .readyToPlay { return }
                // A song or a radio channel has no picture to wait for.
                let hasPicture = remuxed || tracks?.isEmpty == false || item.presentationSize != .zero
                guard hasPicture, self.expectsPictureHere, self.player.timeControlStatus == .playing else {
                    playingSince = nil
                    continue
                }
                let now = ContinuousClock.now
                let start = playingSince ?? now
                playingSince = start
                guard now - start >= .seconds(4), self.playbackTime.isFinite, let url = self.source.location.playableURL else { continue }
                self.timeline.recover(at: self.seekTarget ?? self.playbackTime)
                if !self.remuxCompatible, self.remuxer?.video?.canStripDolbyVision == true {
                    self.remuxCompatible = true
                    self.load(self.source, reuseRemuxInput: true)
                } else {
                    self.startUniversal(url: url, headers: self.source.location.headers)
                }
                return
            }
        }
    }
    #endif

    /// Hands the stream to the built-in decoder when its picture is known to be one Apple's player can't show here, and says whether it
    /// did: a file whose own description names such a picture (AV1 on an older device), or a stream whose picture was left out.
    private func leavesUndecodable(_ tracks: [AVAssetTrack]?, item: AVPlayerItem) async -> Bool {
        guard let tracks else { return false }
        for track in tracks where (try? await track.load(.isDecodable)) != false { return false }
        if tracks.isEmpty, await !hidesPicture(item) { return false }
        guard !Task.isCancelled, player.currentItem === item, !isClosed, !isStopping, let url = source.location.playableURL else { return false }
        if didStart { timeline.recover(at: seekTarget ?? playbackTime) }
        startUniversal(url: url, headers: source.location.headers)
        return true
    }

    /// Whether an HLS stream plays as sound alone though it carries a picture (see `HiddenPicture`).
    private func hidesPicture(_ item: AVPlayerItem) async -> Bool {
        // A file lists its tracks; a stream doesn't until it plays.
        guard let url = source.location.playableURL, (try? await item.asset.loadTracks(withMediaType: .audio))?.isEmpty == true else { return false }
        func showsPicture() -> Bool { item.tracks.contains { $0.assetTrack?.mediaType == .video } }
        while !Task.isCancelled, player.currentItem === item, !showsPicture() {
            if player.timeControlStatus == .playing, !item.tracks.isEmpty {
                guard await HiddenPicture.exists(in: url, headers: source.location.headers) == true else { return false }
                return !showsPicture()
            }
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return false }
        }
        return false
    }

    /// As a film's credits begin (from its credits segment, or its last six percent), says to stay
    /// when there's a scene during or after them.
    private func alertCreditsScenes(_ time: Double) {
        guard model?.settings.playback.postCreditsAlert == true else { return }
        let scenesNotice = creditsScenes?.alert ?? (fittingSegments.contains { $0.kind == .scene } ? CreditsScenes(duringCredits: true, afterCredits: false).alert : nil)
        guard UpNextTiming.creditsNoticeIsDue(alreadyShown: creditsAlertShown, hasNotice: scenesNotice != nil, duration: duration,
                                              creditsSegmentStart: SkipSegmentResolver.creditsStart(fittingSegments), time: time), let alert = scenesNotice else { return }
        creditsAlertShown = true
        show(notice: alert)
    }

    /// Shows "Because You Watched" as a film's credits begin, unless there's a scene to stay for.
    private func offerSuggestions(_ time: Double) {
        switch UpNextTiming.suggestionsAction(hasSuggestions: !suggestions.isEmpty, hasCreditsScene: creditsScenes?.any == true || fittingSegments.contains { $0.kind == .scene }, duration: duration, isPlaying: phase == .playing,
                                              creditsSegmentStart: segments.first { $0.kind == .credits }?.start, time: time, alreadyOffered: suggestionsOffered) {
        case .withdraw:
            // Seeking back out of the credits takes the card away, and lets it come back.
            showsSuggestions = false
            suggestionsOffered = false
        case .show:
            suggestionsOffered = true
            showsSuggestions = true
        case .none:
            break
        }
    }

    /// Stops the credits and goes straight to the end screen's suggestions (tvOS offers this from the transport bar).
    func endWithSuggestions() {
        guard !suggestions.isEmpty, phase == .playing else { return }
        pausePlayback()
        countdown.cancel()
        phase = .finished
        showsSuggestions = true
        Task { await finishCurrent(completed: false) }
    }

    /// Hides the suggestions; over the end screen, that closes the player.
    func dismissSuggestions() {
        showsSuggestions = false
        if phase == .finished { close() }
    }

    /// Leaves the player for a suggested film's page.
    func openSuggestion(_ item: MediaItem) {
        let model = model
        showsSuggestions = false
        if phase == .finished { close() } else { stop() }
        model?.navigate(to: .detail(item))
    }

    private func updateSegment(_ time: Double) {
        guard let model else { return }
        // No Skip Intro or Credits over an error screen or a slate.
        if case .failed = phase {
            if activeSegment != nil { activeSegment = nil }
            return
        }
        guard let active = SkipSegmentResolver.active(fittingSegments, at: time) else {
            if activeSegment != nil { activeSegment = nil }
            return
        }
        let playback = model.settings.playback
        let behaviour = UpNextTiming.skipBehaviour(kind: active.kind, intro: playback.skipIntro, recap: playback.skipRecap,
                                                   credits: playback.skipCredits, creditsHideAScene: creditsScenes?.hidesAScene(timed: fittingSegments) == true)
        let alreadySkipped = skippedSegments.contains(active.start)
        let shown = behaviour == .off && !alreadySkipped ? nil : active
        if activeSegment != shown { activeSegment = shown }
        if behaviour == .automatic, !alreadySkipped { skip(active, byItself: true) }
    }

    func skip(_ segment: SkipSegment, byItself: Bool = false) {
        skippedSegments.insert(segment.start)
        activeSegment = nil
        // "End of episode" means this one: let the credits run out instead of starting the next.
        if UpNextTiming.skipStartsNextEpisode(kind: segment.kind, hasUpNext: upNext != nil, sleepEndsWithItem: sleepTimer == .endOfItem, segmentEnd: segment.end, duration: duration) {
            Task { await playUpNext() }
        } else {
            // To the moment asked for: the nearest keyframe can be ten seconds back, inside the intro just skipped. As any
            // other seek, so that a stream that has to reconnect on the way carries on after the intro and not before it.
            performSeek(to: segment.end, exact: true, userInitiated: !byItself)
        }
    }

    // MARK: Up Next

    private func maybeStartUpNextCountdown() {
        guard let model else { return }
        let playback = model.settings.playback
        // Count down as the credits start, or, when the viewer would rather see them, so it ends as the episode does.
        guard UpNextTiming.shouldStartCountdown(.init(autoPlayNext: playback.autoPlayNextEpisode, hasUpNext: upNext != nil, sleepEndsWithItem: sleepTimer == .endOfItem,
                                                      switchingEpisode: switchingEpisode, countdownRunning: countdown.isSpent, duration: duration, currentTime: currentTime,
                                                      creditsStart: SkipSegmentResolver.moveOnStart(fittingSegments),
                                                      // A scene that ends the episode is seen to its last second.
                                                      waitsForEnd: playback.upNextWaitsForEnd || (fittingSegments.contains { $0.kind == .scene } && SkipSegmentResolver.moveOnStart(fittingSegments) == nil),
                                                      countdownSeconds: playback.nextEpisodeCountdownSeconds)) else { return }
        countdown.start(from: playback.nextEpisodeCountdownSeconds) { [weak self] in await self?.advanceAutomatically() }
    }

    /// Moves on to the next episode by itself, unless enough have played untouched that someone may have nodded off.
    private func advanceAutomatically() async {
        if stillWatching.shouldAsk(limit: model?.settings.playback.stillWatchingAfterEpisodes ?? 0) {
            asksStillWatching = true
            countdown.hide()
            pausePlayback()
            return
        }
        stillWatching.noteAutomaticAdvance()
        await playUpNext()
    }

    /// "Continue Watching" on the still-watching question.
    func confirmStillWatching() {
        asksStillWatching = false
        stillWatching.noteInteraction()
        Task { await playUpNext() }
    }

    /// Anything the viewer does: a tap, a skip, a seek. Resets the count of episodes played untouched.
    func noteInteraction() {
        stillWatching.noteInteraction()
    }

    // MARK: What did they say?

    /// "What did they say?": ten seconds back, with subtitles on until the moment it was asked.
    func replayWithSubtitles() {
        noteInteraction()
        let until = currentTime
        seek(to: until - 10)
        if let universal {
            replayWithSubtitles(in: universal, until: until)
            return
        }
        guard subtitle == nil, selectedBitmapTrack == nil, let item = player.currentItem else { return }
        // Forced subtitles (signs, foreign lines) don't count as subtitles being on; full ones do,
        // and then the seek alone is enough. Without this, disc subtitles were added on top.
        let current = legibleGroup.flatMap { item.currentMediaSelection.selectedMediaOption(in: $0) }
        if let current, !current.hasMediaCharacteristic(.containsOnlyForcedSubtitles) { return }
        let preferred = model.map { TrackSelection.subtitleLanguages($0.settings.subtitles) } ?? []
        let options = legibleGroup?.options.filter { !$0.hasMediaCharacteristic(.containsOnlyForcedSubtitles) } ?? []
        let pick = options.first { option in
            preferred.contains { option.extendedLanguageTag?.hasPrefix(LanguageName.bcp47($0)) == true }
        } ?? options.first
        if let group = legibleGroup, let pick {
            replayingWithSubtitles = true
            item.select(pick, in: group)
            revertReplay(at: until) { [weak self] in
                guard let self, self.player.currentItem === item,
                      item.currentMediaSelection.selectedMediaOption(in: group) == pick,
                      current != nil || group.allowsEmptySelection else { return }
                item.select(current, in: group)
            }
        } else if let first = replaySubtitle(preferred) {
            showBitmapSubtitle(first.id)
            revertReplay(at: until) { [weak self] in
                guard let self, self.selectedBitmapTrack == first.id else { return }
                self.showBitmapSubtitle(nil)
            }
        } else {
            show(notice: "This video has no subtitles to show.")
        }
    }

    /// The drawn subtitle to show for a replay: full dialogue in a language the viewer reads, else the first there is.
    private func replaySubtitle(_ preferred: [String]) -> MatroskaRemuxer.OutputTrack? {
        let full = drawnSubtitles.filter { !$0.source.isForced && !$0.source.isCommentary }
        return full.first { track in preferred.contains { TrackSelection.matches(track.language, $0) } } ?? full.first ?? drawnSubtitles.first
    }

    /// Turns the replay's subtitles off again once playback is a moment past where it was asked.
    private func revertReplay(at time: Double, revert: @escaping () -> Void) {
        replayTask?.cancel()
        replayTask = Task { [weak self] in
            // Twenty seconds at most, in case the viewer paused or jumped elsewhere.
            for _ in 0..<80 {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard let self, !Task.isCancelled else { return }
                if self.currentTime >= time + 1 { break }
            }
            guard let self, !Task.isCancelled else { return }
            revert()
            // The selection change is reported a beat later; let it pass before remembering again.
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            self.replayingWithSubtitles = false
        }
    }

    func cancelUpNext() {
        countdown.cancel()
        upNext = nil
    }

    func playUpNext() async {
        guard let next = upNext else { return }
        await switchEpisode(to: next, finished: true)
    }

    /// Plays another episode of this show from the player's episode list.
    func play(episode: Episode) async {
        guard episode.id != request.episode?.id else { return }
        await switchEpisode(to: PlaybackRequest(item: request.item, episode: episode, libraryProviderID: request.libraryProviderID), finished: false)
    }

    /// How many dB louder Dolby soundtracks can play here: the headroom their mix leaves. Zero when
    /// the stream isn't remuxed by Flow or has no Dolby audio, where boost can't apply.
    var volumeBoostHeadroom: Int {
        // The built-in decoder can lift any soundtrack.
        if universal != nil { return 12 }
        guard usesRemux, let remuxer else { return 0 }
        return remuxer.audio.compactMap(\.loudnessHeadroom).max() ?? 0
    }

    /// Sets the volume boost (remembered for next time) and reloads the stream where it is, so it's heard at once.
    func setVolumeBoost(_ dB: Int) {
        guard let model, model.settings.playback.volumeBoostDB != dB else { return }
        model.settings.playback.volumeBoostDB = dB
        if let universal { universal.setBoost(dB); return }
        guard usesRemux, let remuxer, let asset = player.currentItem?.asset as? AVURLAsset else { return }
        Task { [weak self] in
            await remuxer.setLoudnessBoost(dB)
            guard let self, !self.isClosed else { return }
            // Segments already buffered carry the old level; a fresh item at the same moment refetches them.
            let wasPlaying = self.isPlaying
            let chosen = await Self.selectedOptionNames(self.player.currentItem)
            // Another source or episode took over while the boost was applied; it loads with the new level itself.
            guard !self.isClosed, self.player.currentItem?.asset === asset else { return }
            self.timeline.recover(at: self.currentTime)
            // The new item's automatic track choices aren't the viewer's.
            self.readyAt = nil
            self.teardownObservers()
            self.attach(AVURLAsset(url: asset.url))
            if !wasPlaying { self.player.pause() }
            // Keep the audio and subtitle tracks the viewer picked.
            guard let item = self.player.currentItem else { return }
            for (characteristic, name) in chosen {
                guard let group = try? await item.asset.loadMediaSelectionGroup(for: characteristic), item === self.player.currentItem else { continue }
                if let name {
                    if let option = group.options.first(where: { $0.title == name }) { item.select(option, in: group) }
                } else if group.allowsEmptySelection {
                    // Subtitles were off: the new item mustn't pick some on by itself.
                    item.select(nil, in: group)
                }
            }
        }
    }

    /// The rendition names of what's selected (nil when a group has nothing on). Names, not `displayName`:
    /// an HLS stream's several English soundtracks all display as "English".
    private static func selectedOptionNames(_ item: AVPlayerItem?) async -> [(AVMediaCharacteristic, String?)] {
        guard let item else { return [] }
        var names: [(AVMediaCharacteristic, String?)] = []
        for characteristic in [AVMediaCharacteristic.audible, .legible] {
            if let group = try? await item.asset.loadMediaSelectionGroup(for: characteristic) {
                names.append((characteristic, item.currentMediaSelection.selectedMediaOption(in: group)?.title))
            }
        }
        return names
    }

    /// Switches to another source of the same title, carrying on from the same moment.
    private func prepareSourceChange() {
        reconnects = ReconnectBudget()
        // If a replacement fails before playing, its clock and length are not the
        // viewer’s place. Keep the original jump through the next attempt.
        guard currentSourceStarted else { return }
        timeline.changeSource(duration: duration)
        // A downloaded subtitle and its offset belong to the old release, not the language choice.
        subtitle = nil
        subtitleTrack = nil
        subtitleOffset = model?.settings.subtitles.defaultOffsetSeconds ?? 0
        remembersNextStart = true
    }

    @ObservationIgnored private var selectionTask: Task<Void, Never>?
    /// The source being looked up before it opens. One at a time: the newest choice wins.
    @ObservationIgnored private var lookup: Lookup?
    /// The stream on screen gave up during a lookup. Told only if the lookup comes to nothing.
    @ObservationIgnored private var failedMeanwhile: String?

    private struct Lookup {
        enum Reason {
            /// Chosen from the list of sources.
            case picked
            /// The next in line, by the viewer's Try Another Source or because the last one failed.
            case next(byViewer: Bool)

            /// What the viewer asked for still counts when the stream on screen reconnects or changes engine meanwhile.
            var outlastsReload: Bool {
                switch self {
                case .picked: true
                case .next(let byViewer): byViewer
                }
            }
        }

        let sourceID: String
        let reason: Reason
    }

    func switchSource(to next: StreamSource) {
        guard next.id != source.id else {
            // Back to the one that's on: whatever was being looked up isn't wanted any more.
            let failed = endLookup()
            if let failed { settleFailure(failed) }
            return
        }
        resolveSelection(next, reason: .picked, notice: nil)
    }

    /// Forgets the lookup and returns what the stream on screen failed with while it ran.
    @discardableResult
    private func endLookup() -> String? {
        selectionTask?.cancel()
        selectionTask = nil
        lookup = nil
        defer { failedMeanwhile = nil }
        return failedMeanwhile
    }

    private func selectionNotice(_ next: StreamSource, reason: Lookup.Reason) -> String {
        let resolution = next.traits.resolution == .unknown ? nil : next.traits.resolution.label
        // "1080p BluRay" tells one AIOStreams source from another; the provider's name alone doesn't.
        if case .picked = reason {
            return PlayerNotices.switchingSource(provider: next.providerName, resolutionLabel: resolution,
                                                 qualityLabel: Distribution.app.releaseLabel(next.traits))
        }
        return PlayerNotices.tryingNextSource(provider: next.providerName, resolutionLabel: resolution, tooSlow: isSlowToStart)
    }

    private func resolveSelection(_ next: StreamSource, reason: Lookup.Reason, notice: String?) {
        let failedBefore = endLookup()
        guard next.id != source.id, !isClosed, !switchingEpisode, let model else { return }
        failedMeanwhile = failedBefore
        lookup = Lookup(sourceID: next.id, reason: reason)
        // Chosen from the error screen: that gives way to the loading screen, and comes back if the lookup finds nothing.
        if case .failed(let message) = phase {
            failedMeanwhile = message
            phase = .connecting(0.05)
        }
        let attempt = timeline.attempt
        selectionTask = Task { [weak self, request] in
            // A lookup can take as long as the provider does. An instant answer shows its own notice below.
            let waiting = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(300))
                while !Task.isCancelled, let self {
                    self.show(notice: notice ?? self.selectionNotice(next, reason: reason))
                    try? await Task.sleep(for: .seconds(6))
                }
            }
            defer { waiting.cancel() }
            do {
                let resolved = try await self?.resolveLink(next, for: request, model: model)
                guard !Task.isCancelled, let resolved, let self else { return }
                guard !self.isClosed, !self.switchingEpisode, self.request.id == request.id,
                      reason.outlastsReload || self.timeline.attempt == attempt || self.failedMeanwhile != nil else {
                    self.endLookup()
                    return
                }
                self.sources = self.sources.map { $0.id == next.id ? resolved : $0 }
                var left = self.sources
                if case .next = reason { left = self.alternatives }
                self.alternatives = left.filter { $0.id != resolved.id && $0.id != next.id }
                waiting.cancel()
                self.installSelection(resolved, notice: notice ?? self.selectionNotice(resolved, reason: reason))
            } catch {
                guard !Task.isCancelled, let self else { return }
                guard !self.isClosed, !self.switchingEpisode, self.request.id == request.id,
                      reason.outlastsReload || self.timeline.attempt == attempt || self.failedMeanwhile != nil else {
                    self.endLookup()
                    return
                }
                waiting.cancel()
                // The source settings changed under the lookup, which says nothing about this file: ask again with the new ones.
                if error is CancellationError {
                    self.resolveSelection(next, reason: reason, notice: notice)
                    return
                }
                self.lookupFailed(next, reason: reason, notice: notice, message: error.localizedDescription)
            }
        }
    }

    private func resolveLink(_ next: StreamSource, for request: PlaybackRequest, model: AppModel) async throws -> StreamSource {
        #if DEBUG
        if let lookUpForCheck { return try await lookUpForCheck(next) }
        #endif
        return try await model.resolveSwitch(next, for: request)
    }

    private func lookupFailed(_ next: StreamSource, reason: Lookup.Reason, notice: String?, message: String) {
        let failed = endLookup()
        switch reason {
        case .picked:
            show(notice: message)
            if let failed { settleFailure(failed) }
        case .next(let byViewer):
            triedSources.insert(next.id)
            alternatives.removeAll { $0.id == next.id }
            failedMeanwhile = failed
            if !alternatives.isEmpty {
                tryNextSource(notice: notice, byViewer: byViewer)
            } else if byViewer, failed == nil, currentSourceStarted || phase == .playing {
                // The slow one the viewer gave up on got there after all.
                show(notice: message)
            } else {
                failedMeanwhile = nil
                if !waitsForAnotherSource(message) { phase = .failed(message) }
            }
        }
    }

    private func installSelection(_ next: StreamSource, notice: String) {
        endLookup()
        awaitingSource = nil
        prepareSourceChange()
        source = next
        stallRetried = false
        remuxCompatible = false
        remuxWithoutAtmos = false
        remuxMuxed = false
        universalRouted = false
        keptTracks = nil
        show(notice: notice)
        load(next)
    }

    /// Records this episode and moves to `next` on a source like the current one, or back to the picker.
    private func switchEpisode(to next: PlaybackRequest, finished: Bool) async {
        guard let model, !switchingEpisode, !isClosed else { return }
        endLookup()
        switchingEpisode = true
        defer { switchingEpisode = false }
        var next = next
        // Up Next and the episode list build their requests from the show alone.
        next.libraryProviderID = next.libraryProviderID ?? request.libraryProviderID
        countdown.reset()
        // Looked for while the last episode's end is being reported, not after: a slow tracking service or server added its
        // whole answer to the wait for the next picture.
        let playing = source
        let search = Task { await model.matchingSource(for: next, like: playing) }
        await finishCurrent(completed: finished)
        guard !isClosed else { search.cancel(); return }
        if let source = await search.value {
            // The viewer left while a source was being found.
            guard !isClosed else { return }
            extrasTask?.cancel()
            request = next
            self.source = source
            alternatives = []
            sources = [source]
            stallRetried = false
            remuxCompatible = false
            remuxWithoutAtmos = false
            remuxMuxed = false
            universalRouted = false
            upNext = nil
            didStart = false
            skippedSegments = []
            segments = []
            activeSegment = nil
            // Nothing of the last episode carries over: its subtitle and its timing belong to its own file.
            subtitle = nil
            subtitleTrack = nil
            subtitleOffset = model.settings.subtitles.defaultOffsetSeconds
            resumePrompt = nil
            resumeAt = nil
            resumeEstimatedOver = nil
            movedAt = nil
            timeline.resetTitle()
            sessionChoice = nil
            keptTracks = nil
            playedLongEnough = false
            reconnects = ReconnectBudget()
            duration = 0
            load(source)
            extrasTask = Task { [weak self] in await self?.loadExtras() }
        } else {
            close()
            model.sourcePickerRequest = next
        }
    }

    // MARK: Subtitles

    /// `automatic` is Flow's own choice from the rules; otherwise the viewer's.
    func selectSubtitle(_ track: SubtitleTrackInfo?, automatic: Bool = false) async {
        guard let model else { return }
        if !automatic { subtitleChosenByViewer = true }
        guard let track else {
            subtitle = nil; subtitleTrack = nil
            if !automatic, selectedBitmapTrack == nil { remember { $0.subtitleLanguage = nil; $0.subtitlesOff = true } }
            return
        }
        let provider = model.subtitleProviders().first { $0.name == track.provider }
        let loading = request
        let loadingSource = source.id
        do {
            guard let document = try await provider?.download(track) else { return }
            // The viewer moved to another episode, or left, while it downloaded.
            guard !Task.isCancelled, !isClosed, request == loading, source.id == loadingSource, !automatic || !subtitleChosenByViewer else { return }
            if !automatic { remember { $0.subtitleLanguage = LanguageName.bcp47(track.language); $0.subtitlesOff = false } }
            subtitle = document
            subtitleTrack = track
            // A delay worked out for the last file doesn't fit this one.
            subtitleOffset = model.settings.subtitles.defaultOffsetSeconds
            await turnOffStreamSubtitles()
        } catch {
            guard !Task.isCancelled, !isClosed, request == loading, source.id == loadingSource, !automatic || !subtitleChosenByViewer else { return }
            model.showToast("Couldn't load subtitles: \(error.localizedDescription)")
        }
    }

    #if os(tvOS)
    /// The stream's own subtitles and which one shows, for the info panel's Subtitles tab. Forced ones only translate signs
    /// and foreign lines, so they aren't offered as subtitles.
    func streamSubtitles() async -> (options: [AVMediaSelectionOption], selected: AVMediaSelectionOption?) {
        guard let item = player.currentItem, let group = try? await item.asset.loadMediaSelectionGroup(for: .legible),
              item === player.currentItem else { return ([], nil) }
        return (group.options.filter { !$0.hasMediaCharacteristic(.containsOnlyForcedSubtitles) },
                item.currentMediaSelection.selectedMediaOption(in: group))
    }

    /// The same for the top bar's menu, which is built without waiting; a track's id is its place in the stream's own list.
    var streamSubtitleTracks: [PlayerTrack] {
        _ = itemGeneration
        let indexed = (legibleGroup?.options ?? []).enumerated()
            .filter { !$0.element.hasMediaCharacteristic(.containsOnlyForcedSubtitles) }
        let titles = AVMediaSelectionOption.subtitleTitles(indexed.map(\.element))
        return zip(indexed, titles).map { PlayerTrack(id: $0.0.offset, title: $0.1) }
    }

    var selectedStreamSubtitle: Int? {
        _ = itemGeneration
        guard let group = legibleGroup, let option = player.currentItem?.currentMediaSelection.selectedMediaOption(in: group) else { return nil }
        return group.options.firstIndex(of: option)
    }

    func chooseStreamSubtitle(_ id: Int) async {
        guard let options = legibleGroup?.options, options.indices.contains(id) else { return }
        await chooseStreamSubtitle(options[id])
    }

    /// The viewer's pick from the Subtitles tab: one of the stream's own, or nil for none of any kind.
    func chooseStreamSubtitle(_ option: AVMediaSelectionOption?) async {
        noteInteraction()
        await selectSubtitle(nil)
        if option == nil || selectedBitmapTrack != nil { selectBitmapSubtitle(nil) }
        guard let option else { return await turnOffStreamSubtitles() }
        guard let item = player.currentItem, let group = try? await item.asset.loadMediaSelectionGroup(for: .legible),
              item === player.currentItem else { return }
        noteTrackChoice(.legible, option: option)
        item.select(option, in: group)
        itemGeneration += 1
    }

    /// The viewer's pick of a disc's picture subtitles, in place of whatever was showing.
    func chooseDiscSubtitle(_ id: Int) async {
        noteInteraction()
        await selectSubtitle(nil)
        await turnOffStreamSubtitles()
        selectBitmapSubtitle(id)
    }
    #endif

    /// Whether subtitles of any kind are showing: downloaded, drawn from the file, or the stream's own.
    var showsSubtitles: Bool {
        if subtitleTrack != nil || selectedBitmapTrack != nil { return true }
        if let universal { return universal.selectedSubtitle != nil }
        _ = itemGeneration  // The player item's own choice isn't observed; this changes with it.
        guard let group = legibleGroup, let option = player.currentItem?.currentMediaSelection.selectedMediaOption(in: group) else { return false }
        return !option.hasMediaCharacteristic(.containsOnlyForcedSubtitles)
    }

    /// The viewer wants none, whichever kind is showing.
    func turnOffSubtitles() async {
        await selectSubtitle(nil)
        selectBitmapSubtitle(nil)
        await turnOffStreamSubtitles()
    }

    /// Only one kind of subtitle shows at a time: a downloaded one replaces the stream's own and the disc's pictures.
    private func turnOffStreamSubtitles() async {
        if selectedBitmapTrack != nil { showBitmapSubtitle(nil) }
        if let universal {
            if universal.selectedSubtitle != nil { universal.selectSubtitle(nil) }
            itemGeneration += 1
            return
        }
        guard let item = player.currentItem, let group = try? await item.asset.loadMediaSelectionGroup(for: .legible),
              item === player.currentItem, group.allowsEmptySelection,
              item.currentMediaSelection.selectedMediaOption(in: group) != nil else { return }
        item.select(nil, in: group)
        // The options panel reads the selection again.
        itemGeneration += 1
    }

    // MARK: Subtitle auto-sync

    /// True while the soundtrack is being analysed.
    var isAutoSyncing: Bool { subtitleSync.isListening }
    @ObservationIgnored private let subtitleSync = SubtitleListener()
    /// Set once a minute has played, so the action doesn't appear before there's dialogue to listen to.
    private(set) var playedLongEnough = false

    /// Dolby Vision repackaged with its one soundtrack inside the video segments (tvOS's fallback when it turns the
    /// separate renditions down): Marquee draws its text subtitles, and auto-sync stays off so nothing reads the audio out of turn.
    var isMuxedDolbyVision: Bool { remuxMuxed }

    /// Subtitles Flow loaded itself, on a film Flow remuxes (so it can read the audio), once a minute has played.
    var canAutoSync: Bool {
        (model?.settings.subtitles.autoSync ?? false) && usesRemux && remuxer != nil && subtitle != nil && playedLongEnough
    }

    /// Listens to about three minutes of the soundtrack around the playhead and moves the subtitles to fit.
    func autoSyncSubtitles() {
        guard canAutoSync, !isAutoSyncing, let remuxer, let subtitle else { return }
        // The rendition being heard, by the name the HLS playlist gave it.
        let heard = audibleGroup.flatMap { player.currentItem?.currentMediaSelection.selectedMediaOption(in: $0)?.title }
        let previous = subtitleOffset, loaded = subtitleTrack?.id
        let listening = subtitleSync.start(remuxer: remuxer, heard: heard, around: currentTime, subtitle: subtitle) { [weak self] outcome in
            // Picking other subtitles meanwhile makes the answer moot.
            guard let self, self.subtitleTrack?.id == loaded else { return }
            if case .matched(let offset, _) = outcome { self.subtitleOffset = offset }
            self.show(notice: SubtitleListener.notice(outcome, previous: previous))
        }
        show(notice: listening ? "Syncing subtitles…" : "Auto-sync can't read this soundtrack yet.")
    }

    // MARK: Finishing

    private func report(_ state: PlaybackReport.State) async {
        await report(state, source: source, position: displayTime, duration: reportingDuration)
    }

    private func report(_ state: PlaybackReport.State, source: StreamSource, position: Double, duration: Double) async {
        guard let model, !model.settings.mediaServers.trackOnlyWithTracker, source.category == .mediaServers, let server = model.mediaServers.first(where: { $0.config.id == source.providerID }) else { return }
        await server.report(PlaybackReport(state: state, source: source, positionSeconds: position, durationSeconds: duration > 0 ? duration : nil, sessionID: sessionID))
    }

    private func didFinish(attempt: PlaybackTimeline.Attempt) async {
        guard timeline.attempt == attempt else { return }
        // The countdown or a skipped credits segment is already moving on to the next episode (the stream
        // can end while it looks for a source); a second switch would record this episode twice.
        guard !isClosed, !switchingEpisode else { return }
        // An item that ends without ever really playing (bad seek, broken stream) is an error,
        // not a finished viewing — never mark it watched.
        let end = PlayerProgress.endOfStream(didStart: timeline.canFinish(attempt: attempt, started: currentSourceStarted), currentTime: currentTime, duration: duration, sleepEndsWithItem: sleepTimer == .endOfItem, hasUpNext: upNext != nil,
                                             autoPlayNext: model?.settings.playback.autoPlayNextEpisode == true, hasSuggestions: !suggestions.isEmpty)
        if end == .unexpected {
            ScreenshotTour.log("didFinish ignored: started=\(didStart) time=\(currentTime)")
            fail("This stream ended unexpectedly.")
            return
        }
        // Over: a source still being looked up mustn't start it again.
        endLookup()
        phase = .finished
        switch end {
        case .advance:
            await advanceAutomatically()
        case .showSuggestions:
            // End on "Because You Watched" rather than dropping back to where the film was started.
            await finishCurrent(completed: true)
            showsSuggestions = true
        case .finishAndClose, .unexpected:
            await finishCurrent(completed: true)
            close()
        }
    }

    private func finishCurrent(completed: Bool) async {
        await endViewing(completed: completed)?()
    }

    /// Stopped once the credits were rolling and nothing after them was left to see: that is watched, though credits can start
    /// well short of the viewer's Mark Watched At percent. It used to leave a few minutes of credits in Up Next.
    private var leftDuringTheCredits: Bool {
        guard let start = SkipSegmentResolver.moveOnStart(fittingSegments), duration > 0, start > duration * 0.5, creditsScenes?.hidesAScene(timed: fittingSegments) != true else { return false }
        return displayTime >= start
    }

    /// Ends this viewing where it stands, and returns the saving and telling still to do. Everything it needs is read now,
    /// so the player can close, or move on, before any of it has been answered.
    private func endViewing(completed: Bool) -> (() async -> Void)? {
        guard let model, didStart else { return nil }
        let completed = completed || leftDuringTheCredits
        // The time on screen: a seek still on its way counts as arrived, so closing straight after a jump keeps the new place.
        let duration = reportingDuration
        let position = PlayerProgress.stopPosition(completed: completed, currentTime: displayTime, duration: duration)
        let request = request, at = displayTime, source = source
        let scrobbled = scrobble(.stopped(completed: completed))
        if completed, request.episode != nil { finishedDownloads.append(request) }
        didStart = false
        let outcome = PlayerProgress.saveOutcome(position: position, duration: duration, finished: completed,
                                                 watchedThresholdPercent: model.settings.playback.watchedThresholdPercent)
        let save = { await model.recordPlayback(request: request, position: position, duration: duration, finished: completed) }
        return { [self] in
            // A place to come back to is kept on the device first, so a slow service can't lose it. Watched is told in the
            // service's own order: the end of the viewing, then the mark.
            if case .progress = outcome { await save() }
            await scrobbled?.value
            await report(.stopped, source: source, position: at, duration: duration)
            if case .progress = outcome {} else { await save() }
        }
    }

    /// Stops playback, records progress, and dismisses the player.
    func stop() {
        guard !isClosed, !isStopping else { return }
        isStopping = true
        pausePlayback()
        // The player goes at once. Waiting for the tracking service and the server to answer first left the paused
        // picture up for as long as they took, as if Back had done nothing.
        let saving = endViewing(completed: false)
        close()
        Task { await saving?() }
    }

    private func close(_ caller: String = #function) {
        guard !isClosed else { return }
        ScreenshotTour.log("PlaybackSession.close from \(caller) phase=\(phase)")
        isClosed = true
        endLookup()
        trace.ended(engine: traceEngine)
        startup?.mark(.cancelled)
        startup = nil
        #if DEBUG && os(tvOS)
        performanceTask?.cancel()
        performanceTask = nil
        #endif
        searchTask?.cancel()
        countdown.cancel()
        loadTask?.cancel()
        stallTask?.cancel()
        patienceTask?.cancel()
        recoveryTask?.cancel()
        extrasTask?.cancel()
        trackTask?.cancel()
        animeTask?.cancel()
        noticeTask?.cancel()
        sleepTask?.cancel()
        subtitleSync.cancel()
        nowPlaying.end()
        interruptionObservers.forEach(NotificationCenter.default.removeObserver)
        interruptionObservers = []
        player.pause()
        player.replaceCurrentItem(with: nil)
        #if os(tvOS)
        resetDisplayCriteria()
        #endif
        releaseUniversal()
        teardownObservers()
        releaseRemux()
        letGoOfRemuxInput()
        stopBitmapSubtitles()
        releaseFinishedDownloads()
        if model?.activePlayback?.id == id { model?.activePlayback = nil }
    }

    /// Smart Downloads may delete these files, so only once nothing plays from them any more.
    private func releaseFinishedDownloads() {
        guard let model, !finishedDownloads.isEmpty else { return }
        let finished = finishedDownloads
        finishedDownloads = []
        Task { for request in finished { await model.downloadedEpisodeFinished(request) } }
    }

    private func teardownObservers() {
        seekRecoveryTask?.cancel()
        seekRecoveryTask = nil
        seekGeneration += 1
        timeline.endSeek()
        #if os(tvOS)
        cancelNativePreroll()
        #endif
        pictureRecoveryTask?.cancel()
        pictureRecoveryTask = nil
        bufferingRecoveryTask?.cancel()
        bufferingRecoveryTask = nil
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        observations.forEach { $0.invalidate() }
        observations = []
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        if let failureObserver { NotificationCenter.default.removeObserver(failureObserver) }
        failureObserver = nil
        failedItem = nil
        if let selectionObserver { NotificationCenter.default.removeObserver(selectionObserver) }
        selectionObserver = nil
    }

    /// Reloads the stream, continuing from the current position if playback had started.
    func retry() {
        guard !isClosed else { return }
        let position = displayTime
        if didStart, position.isFinite, position > 1 {
            timeline.recover(at: position)
            // Reloading the same stream mustn't undo the audio and subtitle the viewer picked.
            if tracksApplied, let item = player.currentItem, audibleGroup != nil || legibleGroup != nil {
                keptTracks = KeptTracks(audio: audibleGroup.flatMap { item.currentMediaSelection.selectedMediaOption(in: $0) }?.title,
                                        legible: legibleGroup.flatMap { item.currentMediaSelection.selectedMediaOption(in: $0) }?.title,
                                        bitmap: selectedBitmapTrack)
            }
        }
        load(source)
    }

    // MARK: Transport (shared by on-screen controls and the keyboard)

    var isPlaying: Bool {
        if let universal { return !universal.isPaused }
        return player.rate > 0
    }

    /// Twelve-odd seconds of the soundtrack from the playhead, as an MP4, when Flow is remuxing the file itself.
    func soundtrackClip() async -> [UInt8]? {
        guard let remuxer else { return nil }
        return try? await remuxer.audioClip(at: currentTime)
    }

    /// The stream's address, when AVFoundation can read its soundtrack directly: a plain file, not HLS.
    var directSoundtrack: (url: URL, headers: [String: String])? {
        guard !usesRemux, universal == nil, let url = source.location.playableURL else { return nil }
        let address = url.absoluteString.lowercased()
        guard !address.contains(".m3u8"), !address.contains("/hls/"), url.pathExtension.lowercased() != "m3u" else { return nil }
        return (url, source.location.headers)
    }

    func togglePlay() {
        guard phase != .finished else { return }
        noteInteraction()
        if isPlaying { pausePlayback() } else { resumePlayback() }
    }

    func seek(by seconds: Double) {
        noteInteraction()
        // A skip tapped again before the first one lands starts from where that was heading.
        let base = pendingSeek.flatMap { Date().timeIntervalSince($0.at) < 2 ? $0.target : nil } ?? currentTime
        let target = max(0, min(duration > 0 ? duration : .greatestFiniteMagnitude, base + seconds))
        pendingSeek = (target, Date())
        seek(to: target)
    }
}

struct PlayerChapter: Hashable, Identifiable {
    let title: String
    /// Seconds.
    let start: Double
    var id: Double { start }
}

/// A decoded picture subtitle as images ready to draw, each with its rectangle on the subtitle canvas.
struct BitmapOverlay: Equatable, Sendable {
    struct Piece: Equatable, Sendable {
        let image: CGImage
        let rect: CGRect
        static func == (a: Piece, b: Piece) -> Bool { a.image === b.image && a.rect == b.rect }
    }

    let start: Double
    let canvas: CGSize
    /// The video's display size.
    let videoSize: CGSize
    /// Display width over coded width: above 1 for anamorphic video, whose subtitle canvas is
    /// stretched sideways along with the picture.
    let pixelAspect: CGFloat
    let pieces: [Piece]

    init(cue: BitmapSubtitle, videoSize: CGSize, pixelAspect: CGFloat = 1) {
        start = cue.start
        canvas = CGSize(width: cue.canvasWidth, height: cue.canvasHeight)
        self.videoSize = videoSize
        self.pixelAspect = pixelAspect
        pieces = cue.objects.compactMap { object in
            let bytes = cue.rgba(for: object)
            guard let provider = CGDataProvider(data: Data(bytes) as CFData),
                  let image = CGImage(width: object.width, height: object.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: object.width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                      provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
            return Piece(image: image, rect: CGRect(x: object.x, y: object.y, width: object.width, height: object.height))
        }
    }

    static func == (a: BitmapOverlay, b: BitmapOverlay) -> Bool { a.start == b.start && a.pieces == b.pieces }
}

/// A selectable track in Flow's own menus.
struct PlayerTrack: Hashable, Identifiable {
    let id: Int
    let title: String
}

extension AVMediaSelectionOption {
    /// The panel and the transport must distinguish same-language renditions in the same order.
    static func subtitleTitles(_ options: [AVMediaSelectionOption]) -> [String] {
        var counts: [String: Int] = [:]
        return options.map { option in
            var name = option.title
            if option.mediaType == .closedCaption, !name.uppercased().contains("CC") {
                name += " (CC)"
            } else if option.hasMediaCharacteristic(.describesMusicAndSoundForAccessibility),
                      !name.uppercased().contains("SDH"), !name.uppercased().contains("CC") {
                name += " (SDH)"
            }
            counts[name, default: 0] += 1
            let number = counts[name, default: 1]
            return number == 1 ? name : "\(name) · Track \(number)"
        }
    }

    /// The rendition's own name ("English (DTS 5.1)"). For HLS, `displayName` is only the language,
    /// so several English tracks would read alike.
    var title: String {
        AVMetadataItem.metadataItems(from: commonMetadata, filteredByIdentifier: .commonIdentifierTitle).first?.stringValue ?? displayName
    }
}

// MARK: - Built-in decoder

/// The built-in player (libmpv) as a second engine: everything Apple's player and the remuxer can't
/// play lands here. The rest of the session (progress, skips, Up Next, tracking, Now Playing) doesn't
/// care which engine runs; it reads and drives it through these calls.
extension PlaybackSession {
    // MARK: Engine-neutral transport

    func resumePlayback() {
        #if os(tvOS)
        cancelNativePreroll()
        #endif
        interruption.played()
        if let universal { universal.play() } else { player.play() }
    }

    func pausePlayback() {
        #if os(tvOS)
        cancelNativePreroll()
        #endif
        interruption.paused()
        if let universal { universal.pause() } else { player.pause() }
    }

    /// Plays now, at `rate`.
    func playImmediately(rate: Double) {
        #if os(tvOS)
        cancelNativePreroll()
        #endif
        interruption.played()
        if let universal {
            universal.setSpeed(rate)
            universal.play()
        } else {
            player.playImmediately(atRate: Float(rate))
        }
    }

    /// The viewer's chosen speed: kept for when playback is paused and resumed, and applied if it's playing.
    /// Apple's player remembers it also while the built-in one plays: each file gets a built-in player of its own, and another source
    /// or the next episode went back to normal speed.
    func setPlaybackSpeed(_ rate: Double) {
        player.defaultRate = Float(rate)
        if let universal {
            universal.setSpeed(rate)
        } else if player.rate > 0 {
            player.rate = Float(rate)
        }
    }

    /// A speed for the moment only (holding the picture for double speed).
    func setRateNow(_ rate: Double) {
        if let universal { universal.setSpeed(rate) } else { player.rate = Float(rate) }
    }

    /// The speed the viewer chose, which a hold for double speed gives back to.
    var chosenSpeed: Double {
        // Menus are told of a change by the player that is on.
        _ = universal?.speed
        return Double(player.defaultRate)
    }

    var playbackRate: Float {
        if let universal { return universal.isPaused ? 0 : Float(universal.speed) }
        return player.rate
    }

    /// The playhead right now, for what draws on its own clock (subtitles).
    var playbackTime: Double {
        if let universal { return universal.timePosition }
        let now = player.currentTime().seconds
        return now.isFinite ? now : currentTime
    }

    var playbackVolume: Float {
        get { universal.map { Float($0.currentLevel) } ?? player.volume }
        set { if let universal { universal.setLevel(Double(newValue)) } else { player.volume = newValue } }
    }

    /// How much of the film is read ahead of the playhead, as a fraction of its length.
    var bufferedFraction: Double {
        guard duration > 0 else { return 0 }
        if let universal { return min(1, (currentTime + universal.bufferedAhead) / duration) }
        guard let range = player.currentItem?.loadedTimeRanges.last?.timeRangeValue else { return 0 }
        return min(1, (range.start.seconds + range.duration.seconds) / duration)
    }

    /// A downloaded subtitle, or one the built-in player draws, can be moved in time.
    var canDelaySubtitles: Bool { subtitle != nil || fileSubtitle != nil || universal?.selectedSubtitle != nil }

    /// The built-in decoder draws no AirPlay or Picture in Picture; the buttons for them hide while it plays.
    var supportsPictureInPicture: Bool { universal == nil }

    /// The built-in player has no frame to grab, so X-Ray's picture matching and scrub previews step aside.
    var supportsFrameGrabs: Bool { universal == nil }

    func nowPlayingSeek(_ position: Double) {
        if let universal {
            universal.seek(to: position, exact: false)
        } else {
            player.seek(to: CMTime(seconds: position, preferredTimescale: 600))
        }
    }

    // MARK: Routing

    /// An MP4 or TS that loads but whose every soundtrack is in a codec Apple's player has no decoder for.
    func hasOnlyUndecodableAudio(_ asset: AVAsset) async -> Bool {
        guard let tracks = try? await asset.loadTracks(withMediaType: .audio), !tracks.isEmpty else { return false }
        for track in tracks {
            if (try? await track.load(.isPlayable)) == true { return false }
        }
        return true
    }

    /// The built-in decoder takes over at the last requested position.
    func startUniversal(url: URL, headers: [String: String]) {
        guard !isClosed, !isStopping, let model else { return }
        stallTask?.cancel()
        startup?.mark(.cancelled)
        startup = PlaybackStartup.enabled()
        startup?.mark(.opening)
        firstPlayingTick = nil
        timeline.beginAttempt(hasSavedResume: resumeAt != nil)
        // Let go of whatever Apple's player had open.
        player.pause()
        player.replaceCurrentItem(with: nil)
        #if os(tvOS)
        resetDisplayCriteria()
        #endif
        teardownObservers()
        releaseRemux()
        for remuxer in [remuxer, openingRemuxer].compactMap({ $0 }) { Task { await remuxer.close() } }
        stopBitmapSubtitles()
        usesRemux = false
        releaseUniversal()
        universalRouted = true
        // Reuse the redirect only for this handoff. A retry must resolve a fresh link.
        let redirect = headers.isEmpty && !currentSourceStarted && decoderRedirect?.original == url ? decoderRedirect?.destination : nil
        decoderRedirect = nil
        openingRedirect = redirect != nil
        guard let engine = UniversalPlayer(url: redirect ?? url, headers: headers, audioLanguages: audioLanguages,
                                           subtitleLanguages: TrackSelection.subtitleLanguages(model.settings.subtitles, showChoice: showChoice),
                                           subtitles: model.settings.subtitles, boostDB: model.settings.playback.volumeBoostDB) else {
            fail("The built-in decoder couldn't start. Try another source.")
            return
        }
        if subtitleOffset != 0 { engine.setSubtitleDelay(subtitleOffset) }
        if chosenSpeed != 1 { engine.setSpeed(chosenSpeed) }
        startup?.mark(.builtInAttached)
        bindBuiltIn(engine)
        universalOpenedAt = nil
        engine.setLiveStatsEnabled(showsInfo)
        universal = engine
        watchUniversalOpening(engine)
        universalReason = model.settings.playback.playerEngine == .builtIn ? "Chosen in Settings" : "Apple's player can't play this file"
        itemGeneration += 1
        readyAt = nil
        tracksApplied = false
        phase = .connecting(0.4)
        beginNowPlaying()
        trackTask?.cancel()
        trackTask = Task { [weak self] in await self?.applyUniversalTrackSelection() }
        ScreenshotTour.log("built-in decoder selected")
    }

    /// Takes a saved place up from the picture the film can start at just before it. The exact frame means decoding everything
    /// in between first: five seconds or more of a 4K film on Apple TV, behind the loading screen.
    private func openBuiltIn(at seconds: Double) {
        performSeek(to: seconds, exact: false)
        universalOpenedAt = seconds
    }

    /// A file with few places to start from can begin minutes early: that one is worth the wait for the exact frame.
    private func beganTooEarly(_ seconds: Double) -> Bool {
        guard let place = universalOpenedAt, didStart, phase == .playing else { return false }
        universalOpenedAt = nil
        guard ResumeDecision.startsTooEarly(seconds, place: place) ||
                (timeline.replacement != nil && seconds < place / 2) else { return false }
        performSeek(to: place, exact: true)
        return true
    }

    /// Gives the built-in player thirty seconds to show the film before calling it failed.
    private func watchUniversalOpening(_ engine: UniversalPlayer) {
        stallTask?.cancel()
        stallTask = Task { [weak self, weak engine] in
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
            guard let self, let engine, self.universal === engine, !self.isClosed, !self.isStopping,
                  case .connecting = self.phase, self.resumePrompt == nil else { return }
            self.universalFailed("loading failed")
        }
    }

    /// The built-in player's own account of itself, for the player check; nil on Apple's player.
    func builtInDiagnostics() async -> [String]? { await universal?.diagnostics() }

    func releaseUniversal() {
        guard let engine = universal else { return }
        engine.shutdown()
        universal = nil
        universalReason = nil
    }

    // MARK: Engine events

    /// The file is open and its length known: the counterpart of an AVPlayerItem becoming ready.
    private func universalLoaded() {
        openingRedirect = false
        guard let universal else { return }
        if readyAt == nil { readyAt = Date() }
        if case .connecting(let p) = phase { phase = .connecting(max(p, 0.7)) }
        let seconds = universal.duration
        if !currentSourceStarted, seconds > 0, looksLikeSlate(duration: seconds) {
            rejectSlate()
            return
        }
        if seconds > 0 { duration = seconds }
        let (compatible, jump) = timeline.loaded(duration: seconds)
        startup?.mark(.loaded)
        if let jump { openBuiltIn(at: jump) }
        var startsPlaying = true
        if let resumeAt, !didStart {
            self.resumeAt = nil
            let place = compatible ? ResumeDecision.place(resumeAt, estimatedOver: resumeEstimatedOver, duration: seconds) : 0
            switch ResumeDecision.decide(saved: place, duration: seconds, askToResume: asksToResume) {
            case .ask(let position):
                resumePrompt = position
                startsPlaying = false
            case .seek(let position):
                openBuiltIn(at: position)
            case .playFromStart:
                break
            }
        }
        #if DEBUG
        if holdsNextBeforePlay {
            holdsNextBeforePlay = false
            return
        }
        #endif
        if startsPlaying { universal.play() }
    }

    private func universalTransportChanged() {
        guard let universal else { return }
        if universal.isPaused {
            transportChanged(.paused)
        } else if universal.isBuffering || universal.isCoreIdle {
            transportChanged(.waiting)
        } else {
            transportChanged(.playing)
        }
    }

    /// The track list or chapters changed.
    private func universalMediaChanged() {
        guard let universal else { return }
        itemGeneration += 1
        let list = universal.chapters
        guard list != chapters else { return }
        chapters = list
        chapterSegments = SkipSegmentResolver.fromChapters(list.map { ($0.title, $0.start) }, duration: duration)
        if segments.isEmpty { segments = chapterSegments }
    }

    /// Events already queued by an old decoder can arrive after shutdown.
    private func bindBuiltIn(_ engine: UniversalPlayer) {
        let attempt = timeline.attempt
        let active: () -> PlaybackSession? = { [weak self, weak engine] in
            guard let self, let engine, self.universal === engine, self.timeline.attempt == attempt, !self.isClosed else { return nil }
            return self
        }
        engine.startingTracks = { audio, subtitles in active()?.startingTracks(audio: audio, subtitles: subtitles) }
        engine.onLoaded = { active()?.universalLoaded() }
        engine.onTime = { seconds in
            guard let session = active(), !session.beganTooEarly(seconds) else { return }
            session.tick(seconds, attempt: attempt)
        }
        engine.onTransport = { active()?.universalTransportChanged() }
        engine.onEnded = { active()?.universalEnded() }
        engine.onFailed = { active()?.universalFailed($0) }
        engine.onLostPicture = { active()?.pictureLost($0) }
        engine.onTracks = { active()?.universalMediaChanged() }
        engine.onSeekFinished = { active()?.universalSeekFinished() }
    }

    private func universalSeekFinished() {
        guard let target = seekTarget else { return }
        timeline.endSeek(at: target)
    }

    /// mpv reports a connection that stayed down as the end of the file. Only an end near the film's length is one.
    private func universalEnded() {
        guard !isClosed, let universal else { return }
        // Over before it opened: a reconnect that met the same dead connection, whatever the clock still says.
        guard readyAt != nil, currentSourceStarted else { return universalFailed("loading failed") }
        let place = displayTime
        if reconnects.wasCutShort(at: place, duration: universal.duration > 0 ? universal.duration : duration) {
            universalFailed("connection lost")
            return
        }
        let attempt = timeline.attempt
        Task { await didFinish(attempt: attempt) }
    }

    /// Neither player can show this film's picture. Sound over a black screen looks like a fault, so it counts as one.
    private func pictureLost(_ codec: String) {
        guard !isClosed, let universal else { return }
        universal.pause()
        stallTask?.cancel()
        failureDetail = "libmpv · no decoder for \(codec)"
        fail(codec.isEmpty ? "Marquee can't show this file's picture. Try another source."
                           : "Marquee can't show this file's picture, which is in \(codec) format. Try another source.")
    }

    private func universalFailed(_ message: String) {
        guard !isClosed, universal != nil else { return }
        trace.failed(nil, engine: "builtin")
        stallTask?.cancel()
        if openingRedirect, let original = source.location.playableURL {
            openingRedirect = false
            startUniversal(url: original, headers: source.location.headers)
            return
        }
        failureDetail = "libmpv · \(message)"
        ScreenshotTour.log("built-in decoder failed: \(message)")
        // A dropped connection mid-film: reconnect where it stopped, as the Apple path does.
        let decision = PlayerRouting.onBuiltInFailure(didStart: currentSourceStarted, recoveries: reconnects.used,
                                                      secondsSinceLastRecovery: reconnects.secondsSinceLast())
        switch decision.action {
        case .reconnect:
            reconnects.apply(decision)
            let place = displayTime
            if place > 1 { timeline.recover(at: place) }
            scheduleReconnect(after: PlayerRouting.reconnectDelay(attempt: reconnects.used))
        default:
            fail(PlaybackErrors.describeBuiltIn(message))
        }
    }

    // MARK: Tracks

    private func universalDecision(_ model: AppModel, audio: [UniversalTrack], subtitles: [UniversalTrack]) -> TrackSelection.Decision {
        let audioTracks = audio.map {
            TrackSelection.AudioTrack(id: $0.id, language: LanguageName.bcp47($0.language),
                                      isCommentary: $0.title.localizedCaseInsensitiveContains("comment"), isDefault: $0.isDefault)
        }
        let subtitleTracks = subtitles.map {
            TrackSelection.SubtitleTrack(id: $0.id, language: LanguageName.bcp47($0.language), isForced: $0.isForced, isSDH: $0.isSDH)
        }
        return TrackSelection.decide(audio: audioTracks, subtitles: subtitleTracks, playback: model.settings.playback, subtitleSettings: model.settings.subtitles,
                                     isAnime: isAnime, showChoice: showChoice, deviceLanguage: Locale.current.language.languageCode?.identifier,
                                     originalLanguage: request.item.originalLanguage)
    }

    /// The tracks the film starts with, known before it plays so that nothing is loaded twice.
    private func startingTracks(audio: [UniversalTrack], subtitles: [UniversalTrack]) -> (audio: Int?, subtitle: Int?)? {
        guard let model else { return nil }
        let decision = universalDecision(model, audio: audio, subtitles: subtitles)
        // A downloaded subtitle stays through a source switch.
        if case .track(let id) = decision.subtitle, subtitle == nil { return (decision.audio, id) }
        return (decision.audio, nil)
    }

    /// The counterpart of `applyTrackSelection` for the built-in player: the same rules, over mpv's track list.
    private func applyUniversalTrackSelection() async {
        guard let model else { return }
        var waited = 0
        while readyAt == nil, waited < 120 {
            guard universal != nil, !Task.isCancelled else { return }
            switch phase { case .failed, .finished: return; default: break }
            try? await Task.sleep(nanoseconds: 250_000_000)
            waited += 1
        }
        guard let engine = universal, !Task.isCancelled else { return }
        // The track list follows the file's first frames a moment later.
        try? await Task.sleep(nanoseconds: 500_000_000)
        guard universal === engine, !Task.isCancelled else { return }

        // Choosing a track while the file is still starting makes mpv seek to before its beginning and stall, so the choice
        // waits for playback to run (a file that never gets going is the start check's to report; after 20 s it goes out anyway).
        var held = 0
        while !engine.canTakeStartingTracks, held < 80 {
            try? await Task.sleep(nanoseconds: 250_000_000)
            held += 1
            guard universal === engine, !Task.isCancelled else { return }
            switch phase { case .failed, .finished: return; default: break }
        }

        await animeTask?.value
        guard !Task.isCancelled, !isClosed, universal === engine else { return }
        // Most often what `startingTracks` gave already, and then nothing is written.
        let decision = universalDecision(model, audio: engine.audioTracks, subtitles: engine.subtitleTracks)
        if !audioChosenByViewer, let id = decision.audio, engine.selectedAudio != id { engine.selectAudio(id) }
        tracksApplied = true
        // A downloaded subtitle stays through a source switch.
        guard !subtitleChosenByViewer, subtitle == nil else { return }
        switch decision.subtitle {
        case .off:
            engine.selectSubtitle(nil)
        case .track(let id):
            engine.selectSubtitle(id)
        case .search(let languages):
            engine.selectSubtitle(nil)
            itemGeneration += 1
            let tracks = await SubtitleSearch.search(model.subtitleProviders(), request: request, languages: languages,
                                                     hearingImpaired: model.settings.subtitles.subtitleType == .sdh)
            guard !Task.isCancelled, universal === engine, !subtitleChosenByViewer, subtitle == nil,
                  engine.selectedSubtitle == nil, let first = tracks.first else { return }
            await selectSubtitle(first, automatic: true)
            return
        }
        itemGeneration += 1
    }

    func noteTrackChoice(_ characteristic: AVMediaCharacteristic, option: AVMediaSelectionOption?) {
        if characteristic == .audible {
            audioChosenByViewer = true
            if let language = option?.extendedLanguageTag { remember { $0.audioLanguage = language } }
        } else if characteristic == .legible {
            subtitleChosenByViewer = true
            remember {
                $0.subtitleLanguage = option?.extendedLanguageTag
                $0.subtitlesOff = option == nil
            }
        }
    }

    /// The viewer's audio pick from a menu: heard now, and remembered for the show.
    func chooseUniversalAudio(_ id: Int) {
        guard let universal else { return }
        audioChosenByViewer = true
        universal.selectAudio(id)
        let language = universal.audioTracks.first { $0.id == id }?.language
        remember { choice in
            if let language, !language.isEmpty { choice.audioLanguage = LanguageName.bcp47(language) }
        }
        itemGeneration += 1
    }

    /// The viewer's subtitle pick from a menu (nil for off).
    func chooseUniversalSubtitle(_ id: Int?) {
        guard let universal else { return }
        subtitleChosenByViewer = true
        if id != nil {
            // Only one kind shows at a time: the file's own replaces a downloaded one.
            subtitle = nil
            subtitleTrack = nil
        }
        universal.selectSubtitle(id)
        let language = id.flatMap { id in universal.subtitleTracks.first { $0.id == id }?.language }
        remember { choice in
            choice.subtitleLanguage = language.flatMap { $0.isEmpty ? nil : LanguageName.bcp47($0) }
            choice.subtitlesOff = id == nil
        }
        itemGeneration += 1
    }

    /// "What did they say?" with the built-in player: the file's subtitles for ten seconds.
    func replayWithSubtitles(in universal: UniversalPlayer, until: Double) {
        guard subtitle == nil else { return }
        let current = universal.selectedSubtitle
        if let current, universal.subtitleTracks.first(where: { $0.id == current })?.isForced == false { return }
        let preferred = model.map { TrackSelection.subtitleLanguages($0.settings.subtitles) } ?? []
        let options = universal.subtitleTracks.filter { !$0.isForced }
        let pick = options.first { option in
            preferred.contains { LanguageName.bcp47(option.language).hasPrefix(LanguageName.bcp47($0)) }
        } ?? options.first
        guard let pick else {
            show(notice: "This video has no subtitles to show.")
            return
        }
        replayingWithSubtitles = true
        universal.selectSubtitle(pick.id)
        revertReplay(at: until) { [weak self] in
            guard let self, self.universal === universal, universal.selectedSubtitle == pick.id else { return }
            universal.selectSubtitle(current)
        }
    }

}

#if os(tvOS)
/// Listens for the TV changing display mode, for as long as the app runs (see `DisplaySwitchClock`).
@MainActor
private final class DisplaySwitchWatch {
    private var clock = DisplaySwitchClock()
    var now: Double { ProcessInfo.processInfo.systemUptime }

    init() {
        let center = NotificationCenter.default
        center.addObserver(forName: .AVDisplayManagerModeSwitchStart, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { self.clock.begin(at: self.now) } }
        }
        center.addObserver(forName: .AVDisplayManagerModeSwitchEnd, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.clock.end() }
        }
    }

    func isSwitching(requested: Double) -> Bool { clock.isSwitching(requested: requested, now: now) }
}
#endif

/// The sound of anything Marquee plays, films and live channels alike.
enum PlaybackAudio {
    /// Heard with the iPhone on silent, as in every video app. Until this is asked for iOS treats the sound as an extra and
    /// the silent switch mutes it.
    static func begin() {
        #if os(iOS) || os(tvOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
    }
}
