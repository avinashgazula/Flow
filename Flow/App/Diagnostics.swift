import SwiftUI
import FlowKit
import FlowCrash
import MachO
#if canImport(MetricKit) && !os(tvOS)
import MetricKit
#endif
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// What Share Diagnostics collects while it is on: crashes, moments the app stood still, frames that weren't drawn, how
/// playback and the network went, and which screen each happened on. Numbers and codes only (docs/DIAGNOSTICS.md). Off, none
/// of this runs and nothing is written.
@MainActor
final class Diagnostics {
    static let shared = Diagnostics()

    nonisolated static let network = NetworkTally()
    nonisolated private static let folder = JSONFileStore.caches("FlowDiagnostics").directory
    nonisolated private static let log = DiagnosticLog(directory: folder)
    /// Read from any thread that has something to log.
    nonisolated private static let state = DiagnosticState()

    private(set) var isOn = false
    private var frames: FrameWatch?
    private var hangs: HangWatch?
    private var uploads: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    private var sending = false
    private var hasCatcher = false
    /// The last run crashed and nobody has been told yet.
    private var hasCrash = false

    // MARK: Logging

    nonisolated static func note(_ kind: String, _ numbers: [String: Double] = [:], codes: [String: String] = [:], stack: [String]? = nil) {
        guard state.isOn else { return }
        log.add(DiagnosticEvent(kind, screen: state.screen, numbers: numbers, codes: codes, stack: stack))
    }

    /// The viewer moved to another screen: what was drawn on the last one is counted for it.
    func moved(to screen: String) {
        guard isOn, screen != Self.state.screen else { return }
        noteFrames()
        Self.state.screen = screen
        Self.note("screen", ["memory_mb": Self.memory()])
        saveRun(isInFront: true)
    }

    private func noteFrames() {
        if let count = frames?.take() { Self.note("frames", count) }
    }

    // MARK: On and off

    /// Whether to catch crashes before the settings have been read, as they were when the app last ran.
    private static let armedKey = "flow.diagnosticsArmed"

    /// The app's very first step. The rest waits for the first screen, and an app that crashes while opening never draws one:
    /// it went unreported each time.
    static func begin() -> Date {
        let now = Date()
        if UserDefaults.standard.bool(forKey: armedKey) { shared.catchCrashes() }
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "FlowTestLaunchCrash") { fallOver([]) }
        #endif
        return now
    }

    /// What the last run left behind is read before this one writes over it. Once a run: turned off and on again, the handler
    /// still has its file open.
    private func catchCrashes() {
        guard !hasCatcher else { return }
        hasCatcher = true
        collectLastRun()
        // Written before anything else can go wrong: a crash is only addresses without this run's own map, and the last run's
        // would name the wrong functions. Not on screen yet, as the system also opens the app behind the scenes and closes it.
        try? JSONEncoder().encode(Self.loadedImages()).write(to: Self.folder.appendingPathComponent("images.json"), options: .atomic)
        let run = Run(isInFront: false, screen: "launch", memory: Self.memory(), build: Self.build, at: Date())
        try? JSONEncoder().encode(run).write(to: Self.folder.appendingPathComponent("run.json"), options: .atomic)
        flow_crash_install(Self.folder.appendingPathComponent("crash.txt").path)
    }

    func set(_ on: Bool, launchedAt: Date? = nil) {
        // Turned off on another device since the app last ran: what `begin` started is taken back.
        if !on, !isOn, UserDefaults.standard.bool(forKey: Self.armedKey) { return stop() }
        guard on != isOn else { return }
        isOn = on
        Self.state.isOn = on
        Self.network.isOn = on
        guard on else { return stop() }

        catchCrashes()
        UserDefaults.standard.set(true, forKey: Self.armedKey)
        flow_watch_this_thread()
        // Again, with what has been loaded since the app opened.
        let images = Self.folder.appendingPathComponent("images.json")
        Task.detached(priority: .utility) { try? JSONEncoder().encode(Self.loadedImages()).write(to: images, options: .atomic) }

        let frames = FrameWatch()
        self.frames = frames
        hangs = HangWatch(beat: frames.beat)
        #if canImport(MetricKit) && !os(tvOS)
        MetricReceiver.shared.start()
        #endif
        observe()
        #if DEBUG
        // -FlowTestHang YES and -FlowTestCrash YES: the real thing on purpose, to check that it is caught and sent.
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: "FlowTestHang") { DispatchQueue.main.asyncAfter(deadline: .now() + 6) { Self.standStill() } }
        // -FlowTestDiagnosticsOff YES: off just after launch, as when settings sync turns it off. Many times over: letting go of
        // something still in use crashes only when its memory has been used again.
        if launchedAt != nil, defaults.bool(forKey: "FlowTestDiagnosticsOff") {
            Task {
                for turn in 1...20 {
                    try? await Task.sleep(for: .milliseconds(20))
                    set(false)
                    if turn < 20 { set(true) }
                }
            }
        }
        if defaults.bool(forKey: "FlowTestCrash") { DispatchQueue.main.asyncAfter(deadline: .now() + 10) { Self.fallOver([]) } }
        #endif
        Self.note("launch", ["memory_mb": Self.memory(), "start_ms": launchedAt.map { Date().timeIntervalSince($0) * 1000 } ?? .nan])
        saveRun(isInFront: true)
    }

    #if DEBUG
    @inline(never) private static func standStill() { Thread.sleep(forTimeInterval: 1.5) }
    @inline(never) private static func fallOver(_ list: [Int]) { print(list[3]) }
    #endif

    private func stop() {
        frames?.stop()
        frames = nil
        hangs?.stop()
        hangs = nil
        uploads?.cancel()
        uploads = nil
        #if canImport(MetricKit) && !os(tvOS)
        MetricReceiver.shared.stop()
        #endif
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        // Turning it off takes back what hadn't been sent, and the id with it.
        Self.log.clear()
        UserDefaults.standard.removeObject(forKey: Self.installKey)
        UserDefaults.standard.removeObject(forKey: Self.armedKey)
        hasCrash = false
        for name in ["run.json", "images.json"] { try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent(name)) }
    }

    private func observe() {
        func on(_ name: Notification.Name, _ body: @escaping @MainActor () -> Void) {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in MainActor.assumeIsolated(body) })
        }
        on(ProcessInfo.thermalStateDidChangeNotification) { Self.note("thermal", ["state": Double(ProcessInfo.processInfo.thermalState.rawValue)]) }
        #if canImport(UIKit)
        on(UIApplication.didReceiveMemoryWarningNotification) { Self.note("memory.warning", ["memory_mb": Self.memory()]) }
        #endif
    }

    func appChanged(isInFront: Bool) {
        guard isOn else { return }
        if isInFront {
            frames?.resume()
        } else {
            noteFrames()
            frames?.pause()
        }
        saveRun(isInFront: isInFront)
        if !isInFront { Self.log.flush() }
    }

    // MARK: The last run

    private struct Run: Codable {
        var isInFront: Bool
        var screen: String?
        var memory: Double
        var build: String
        var at: Date
    }

    private func saveRun(isInFront: Bool) {
        let run = Run(isInFront: isInFront, screen: Self.state.screen, memory: Self.memory(), build: Self.build, at: Date())
        let url = Self.folder.appendingPathComponent("run.json")
        guard let data = try? JSONEncoder().encode(run) else { return }
        Self.state.files.async { try? data.write(to: url, options: .atomic) }
    }

    /// The app is about to quit the ordinary way (the Mac), which mustn't read as having vanished.
    func quitting() {
        guard isOn else { return }
        saveRun(isInFront: false)
        Self.state.files.sync {}
        Self.log.flush()
    }

    private func collectLastRun() {
        let crashURL = Self.folder.appendingPathComponent("crash.txt")
        let run = (try? Data(contentsOf: Self.folder.appendingPathComponent("run.json"))).flatMap { try? JSONDecoder().decode(Run.self, from: $0) }
        let at = run?.at ?? Date()
        if let crash = (try? String(contentsOf: crashURL, encoding: .utf8)).flatMap(CrashFile.read) {
            let map = (try? Data(contentsOf: Self.folder.appendingPathComponent("images.json"))).flatMap { try? JSONDecoder().decode(ImageMap.self, from: $0) } ?? ImageMap([])
            // The crashed run's own images: after an update, this one's are another build's.
            let codes = ["signal": CrashFile.name(ofSignal: crash.signal), "build": run?.build ?? "", "image": map.ours["Marquee"] ?? ""]
            Self.log.add(DiagnosticEvent("crash", screen: run?.screen, numbers: ["code": Double(crash.code), "memory_mb": run?.memory ?? .nan], codes: codes,
                                         stack: crash.frames.map(map.place), at: at))
            hasCrash = true
        } else if let run, run.isInFront {
            // It ended on screen without crashing: the system took it for its memory or for standing still, or the power went.
            Self.log.add(DiagnosticEvent("vanished", screen: run.screen, numbers: ["memory_mb": run.memory], codes: ["build": run.build], at: run.at))
        }
        try? FileManager.default.removeItem(at: crashURL)
    }

    // MARK: Sending

    private static let installKey = "flow.diagnosticsInstall"
    private var install: String {
        if let id = UserDefaults.standard.string(forKey: Self.installKey) { return id }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: Self.installKey)
        return id
    }

    /// Sends what is waiting shortly after launch and every quarter of an hour. `client` is nil while there is no account to
    /// vouch for the report, and it waits on the device until there is.
    func sendRegularly(_ client: @escaping @MainActor () async -> AccountClient?) {
        uploads?.cancel()
        guard isOn else { return }
        uploads = Task { [weak self] in
            // A crash goes at once: an app that crashes each time it opens may not be there in fifteen seconds.
            if self?.hasCrash != true { try? await Task.sleep(for: .seconds(15)) }
            self?.hasCrash = false
            while !Task.isCancelled {
                await self?.send(client)
                try? await Task.sleep(for: .seconds(15 * 60))
            }
        }
    }

    func send(_ client: @MainActor () async -> AccountClient?) async {
        guard isOn, !sending, let client = await client() else { return }
        sending = true
        defer { sending = false }
        noteFrames()
        for event in Self.network.take() { Self.log.add(event) }
        // A few at a time, so a long wait's worth doesn't all go at once.
        for _ in 0..<6 {
            let batch = await Task.detached(priority: .utility) { Self.log.batch() }.value
            guard isOn, let batch else { return }
            let report = DiagnosticReport(install: install, platform: Platform.osName, os: Self.osVersion, device: Self.model, build: Self.build,
                                          images: Self.state.images, events: batch.events)
            // Kept for next time when it can't go now; the file has its own limit.
            guard (try? await client.send(report)) == true else { return }
            await Task.detached(priority: .utility) { Self.log.drop(bytes: batch.bytes) }.value
        }
    }

    // MARK: About this device

    nonisolated static let build: String = {
        let info = Bundle.main.infoDictionary ?? [:]
        return "\(info["CFBundleShortVersionString"] as? String ?? "?") (\(info["CFBundleVersion"] as? String ?? "?"))"
    }()

    private static let osVersion: String = {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }()

    private static let model: String = {
        #if targetEnvironment(simulator)
        return "simulator " + (ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? "")
        #else
        #if os(macOS)
        let name = "hw.model"
        #else
        let name = "hw.machine"
        #endif
        var size = 0
        sysctlbyname(name, nil, &size, nil, 0)
        var bytes = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname(name, &bytes, &size, nil, 0)
        return String(cString: bytes)
        #endif
    }()

    /// The app's memory as the system counts it against the limit, in MB.
    nonisolated static func memory() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? (Double(info.phys_footprint) / 1_048_576).rounded() : .nan
    }

    nonisolated static func loadedImages() -> ImageMap {
        let home = Bundle.main.bundlePath
        var images: [ImageMap.Image] = []
        for index in 0..<_dyld_image_count() {
            guard let raw = _dyld_get_image_header(index), let path = _dyld_get_image_name(index).map({ String(cString: $0) }) else { continue }
            let header = UnsafeRawPointer(raw)
            var uuid = "", size: UInt64 = 0
            var command = header + MemoryLayout<mach_header_64>.size
            for _ in 0..<raw.pointee.ncmds {
                let load = command.load(as: load_command.self)
                if load.cmd == UInt32(LC_SEGMENT_64) {
                    let segment = command.load(as: segment_command_64.self)
                    let isText = withUnsafeBytes(of: segment.segname) { $0.prefix(7).elementsEqual("__TEXT\0".utf8) }
                    if isText { size = segment.vmsize }
                } else if load.cmd == UInt32(LC_UUID) {
                    uuid = UUID(uuid: command.load(as: uuid_command.self).uuid).uuidString
                }
                command += Int(load.cmdsize)
            }
            let start = UInt(bitPattern: header)
            images.append(.init(name: (path as NSString).lastPathComponent, uuid: uuid, start: start, end: start + UInt(size), isOurs: path.hasPrefix(home)))
        }
        let map = ImageMap(images)
        state.images = map.ours
        return map
    }
}

/// What the logging needs to know from any thread.
private final class DiagnosticState: @unchecked Sendable {
    private let lock = NSLock()
    private var on = false
    private var place: String?
    private var ours: [String: String] = [:]
    let files = DispatchQueue(label: "app.flow.diagnostics.run", qos: .utility)

    var isOn: Bool { get { lock.withLock { on } } set { lock.withLock { on = newValue } } }
    var screen: String? { get { lock.withLock { place } } set { lock.withLock { place = newValue } } }
    var images: [String: String] { get { lock.withLock { ours } } set { lock.withLock { ours = newValue } } }
}

// MARK: - Frames

/// When the main thread last answered the display, for `HangWatch` to look at from its own.
private final class Beat: @unchecked Sendable {
    private let lock = NSLock()
    private var last: ContinuousClock.Instant?
    func mark() { lock.withLock { last = .now } }
    func stop() { lock.withLock { last = nil } }
    /// Seconds since; nil while nothing is being watched.
    var age: Double? {
        lock.withLock { last }.map { let d = (ContinuousClock.now - $0).components; return Double(d.seconds) + Double(d.attoseconds) / 1e18 }
    }
}

/// Counts missed frames with the display's own clock.
@MainActor
private final class FrameWatch: NSObject {
    let beat = Beat()
    private var counter = FrameCounter()
    private var link: CADisplayLink?

    override init() {
        super.init()
        resume()
    }

    func resume() {
        guard link == nil else { return }
        #if os(macOS)
        link = (NSApp.mainWindow?.screen ?? NSScreen.main)?.displayLink(target: self, selector: #selector(step))
        #else
        link = CADisplayLink(target: self, selector: #selector(step))
        #endif
        link?.add(to: .main, forMode: .common)
    }

    func pause() {
        link?.invalidate()
        link = nil
        counter.pause()
        beat.stop()
    }

    func stop() { pause() }
    func take() -> [String: Double]? { counter.take() }

    @objc private func step(_ link: CADisplayLink) {
        counter.step(at: link.timestamp, duration: link.targetTimestamp - link.timestamp)
        beat.mark()
    }
}

/// Notices the main thread standing still, and looks at what it is doing while it still is.
private final class HangWatch: @unchecked Sendable {
    /// Shorter than this is a dropped frame or two, and counted as those.
    static let threshold = 0.4
    private let timer: DispatchSourceTimer
    private var stack: [String]?
    private var longest = 0.0

    init(beat: Beat) {
        timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "app.flow.diagnostics.hang", qos: .userInitiated))
        timer.schedule(deadline: .now() + 2, repeating: .milliseconds(200), leeway: .milliseconds(50))
        timer.setEventHandler { [weak self] in self?.look(at: beat) }
        timer.resume()
    }

    func stop() { timer.cancel() }

    private func look(at beat: Beat) {
        guard let age = beat.age else { return reset() }
        if age >= Self.threshold {
            // Once a hang, near its start: what it was stuck on, not what it did next.
            if stack == nil { stack = Self.sample() }
            longest = max(longest, age)
        } else if let stack {
            Diagnostics.note("hang", ["ms": longest * 1000, "memory_mb": Diagnostics.memory()], stack: stack)
            reset()
        }
    }

    private func reset() {
        stack = nil
        longest = 0
    }

    private static func sample() -> [String] {
        var frames = [UInt](repeating: 0, count: 64)
        let count = Int(flow_sample_watched_thread(&frames, 64))
        let map = Diagnostics.loadedImages()
        return frames.prefix(count).map { address in
            // The system's functions have names here and nowhere later; the app's own are looked up in the build's symbols.
            var info = Dl_info()
            let place = map.place(address)
            guard dladdr(UnsafeRawPointer(bitPattern: address), &info) != 0, let name = info.dli_sname, map.ours[place.components(separatedBy: "+0x")[0]] == nil else { return place }
            return place + " " + String(cString: name).prefix(90)
        }
    }
}

// MARK: - The system's own measurements

#if canImport(MetricKit) && !os(tvOS)
/// iPhone, iPad and Mac keep their own record of hangs, crashes and scrolling smoothness, including what an app can't see of
/// itself, and hand it over about once a day. Apple TV has no such thing.
///
/// There is one, and it is never let go. MetricKit still holds a receiver for a moment after it is removed, so one that removed
/// itself as it was destroyed crashed the app: at every launch, where settings sync turned Share Diagnostics off just after.
private final class MetricReceiver: NSObject, MXMetricManagerSubscriber {
    static let shared = MetricReceiver()

    func start() { MXMetricManager.shared.add(self) }
    func stop() { MXMetricManager.shared.remove(self) }

    #if os(iOS)
    func didReceive(_ payloads: [MXMetricPayload]) {
        for payload in payloads {
            var numbers: [String: Double] = [:]
            if let scrolling = payload.animationMetrics?.scrollHitchTimeRatio { numbers["scroll_hitch_ms_per_s"] = scrolling.value }
            if let peak = payload.memoryMetrics?.peakMemoryUsage { numbers["peak_memory_mb"] = peak.converted(to: .megabytes).value }
            if let exits = payload.applicationExitMetrics?.foregroundExitData {
                numbers["exits_memory"] = Double(exits.cumulativeMemoryResourceLimitExitCount)
                numbers["exits_watchdog"] = Double(exits.cumulativeAppWatchdogExitCount)
                numbers["exits_abnormal"] = Double(exits.cumulativeAbnormalExitCount)
            }
            Diagnostics.note("system.day", numbers)
        }
    }
    #endif

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for payload in payloads {
            for hang in payload.hangDiagnostics ?? [] {
                Diagnostics.note("system.hang", ["ms": hang.hangDuration.converted(to: .milliseconds).value], stack: Self.frames(hang.callStackTree))
            }
            for crash in payload.crashDiagnostics ?? [] {
                Diagnostics.note("system.crash", ["signal": crash.signal?.doubleValue ?? .nan, "type": crash.exceptionType?.doubleValue ?? .nan],
                                 codes: ["build": crash.metaData.applicationBuildVersion], stack: Self.frames(crash.callStackTree))
            }
        }
    }

    /// The first thread's frames, innermost first, out of the nested form they come in.
    private static func frames(_ tree: MXCallStackTree) -> [String] {
        guard let root = try? JSONSerialization.jsonObject(with: tree.jsonRepresentation()) as? [String: Any],
              let stacks = root["callStacks"] as? [[String: Any]],
              let stack = stacks.first(where: { $0["threadAttributed"] as? Bool == true }) ?? stacks.first else { return [] }
        var out: [String] = []
        var level = stack["callStackRootFrames"] as? [[String: Any]]
        while let frame = level?.first, out.count < 64 {
            out.append("\(frame["binaryName"] as? String ?? "?")+0x" + String((frame["offsetIntoBinaryTextSegment"] as? Int) ?? 0, radix: 16))
            level = frame["subFrames"] as? [[String: Any]]
        }
        return out
    }
}
#endif

// MARK: - In the app

extension AppModel {
    /// The tests share nothing, unless a check asks (`-FlowDiagnostics YES`, debug builds).
    private var sharesDiagnostics: Bool {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "FlowDiagnostics") { return true }
        #endif
        return !Self.usesTestServer && settings.general.shareDiagnostics
    }

    func applyDiagnostics(launchedAt: Date? = nil) {
        Diagnostics.shared.set(sharesDiagnostics, launchedAt: launchedAt)
        Diagnostics.shared.sendRegularly { [weak self] in await self?.diagnosticsClient() }
    }

    /// In the few seconds the system gives a leaving app. What doesn't make it goes next time.
    func sendDiagnosticsOnLeaving() {
        guard Diagnostics.shared.isOn, account != nil else { return }
        #if os(iOS) || os(tvOS)
        let box = AccountBackgroundTask()
        box.id = UIApplication.shared.beginBackgroundTask(withName: "Marquee Diagnostics") {
            UIApplication.shared.endBackgroundTask(box.id)
            box.id = .invalid
        }
        #endif
        Task {
            await Diagnostics.shared.send { await self.diagnosticsClient() }
            #if os(iOS) || os(tvOS)
            if box.id != .invalid { UIApplication.shared.endBackgroundTask(box.id) }
            #endif
        }
    }

    func diagnosticsClient() async -> AccountClient? {
        guard let account else { return nil }
        return try? await accountClient(for: account)
    }

    /// The screen in front, by kind: never which title, person or channel it shows.
    var diagnosticScreen: String {
        if activePlayback != nil { return "player" }
        if sourcePickerRequest != nil { return "sources" }
        if needsOnboarding { return "welcome" }
        switch paths[selectedTab]?.last {
        case nil: return selectedTab.rawValue
        case .detail: return "detail"
        case .person: return "person"
        case .shelf: return "shelf"
        case .library(let list): return "library." + list.rawValue
        case .collection: return "collection"
        case .settings(let page): return "settings." + page.rawValue
        case .sports: return "sports"
        case .downloads: return "downloads"
        case .calendar: return "calendar"
        case .stats: return "stats"
        case .channelGroup: return "live.group"
        }
    }
}
