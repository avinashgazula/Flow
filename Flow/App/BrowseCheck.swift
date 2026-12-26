#if DEBUG
import FlowKit
import Foundation

/// -FlowNetworkDelay 250: every answer takes that many milliseconds longer, as on a phone's connection. A Mac's is so quick that a page
/// that waits for the network looks like one that doesn't.
struct DelayedTransport: HTTPTransport {
    private let network: HTTPTransport = URLSessionTransport()
    private let delay = UserDefaults.standard.integer(forKey: "FlowNetworkDelay")

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        if delay > 0 { try await Task.sleep(for: .milliseconds(delay)) }
        return try await network.send(request)
    }
}
#endif

#if DEBUG && !os(macOS)
import SwiftUI
import UIKit

/// Times what browsing feels like, on the real screens: how soon Home has something to look at, and how evenly it, a title's
/// page, a search and a long list move. It measures, and passes or fails nothing. scripts/browse-check.sh runs it, several
/// times over, and compares two builds. It drives the pages from inside, so nothing here depends on taps.
///
/// `cpu` is what the main thread itself worked, which a fast Mac and a phone share out alike; dropped frames in the simulator
/// say little about a phone. Diagnostics (docs/DIAGNOSTICS.md) has those from the devices themselves.
@MainActor
enum BrowseCheck {
    static let isRequested = UserDefaults.standard.bool(forKey: "FlowBrowseCheck")
    private static let environment = ProcessInfo.processInfo.environment
    private static let output = FileHandle(forWritingAtPath: environment["FLOW_CHECK_FILE"] ?? "") ?? .standardOutput

    // MARK: Since launch

    /// When pictures came up, by the size they were asked for.
    private static var pictures: [(at: TimeInterval, pixels: Int)] = []
    private static var marks: [String: TimeInterval] = [:]

    static func shown(maxPixel: Int) {
        guard isRequested else { return }
        pictures.append((sinceLaunch, maxPixel))
    }

    static func mark(_ name: String) {
        guard isRequested, marks[name] == nil else { return }
        marks[name] = sinceLaunch
    }

    private static var sinceLaunch: TimeInterval { Date().timeIntervalSince(started) }

    /// The app's first line. What the system does before it is mostly the simulator's own loading of libraries, seconds a phone
    /// doesn't spend, and it drowned out everything after it.
    private static var started = Date()
    private static var cpuAtStart = 0.0

    static func begin() {
        guard isRequested else { return }
        started = Date()
        cpuAtStart = mainThreadTime()
    }

    // MARK: A run

    static func run(_ model: AppModel) async {
        let only = Set((environment["FLOW_CHECK_ONLY"] ?? "").split(separator: ",").map(String.init))
        func wants(_ name: String) -> Bool { only.isEmpty || only.contains(name) }
        let rounds = Int(environment["FLOW_CHECK_ROUNDS"] ?? "") ?? 3
        // The first screen has settled: no new picture for a second and a half.
        await settle(atMost: 20)
        report("launch", ["leads": marks["leads"] ?? 0, "started": marks["start"] ?? 0, "asked": marks["asked"] ?? 0, "first_picture": pictures.first?.at ?? 0,
                          "lead_picture": pictures.first { $0.pixels >= 1000 }?.at ?? 0,
                          "sixth_picture": pictures.count > 5 ? pictures[5].at : 0,
                          "first_row": marks["row"] ?? 0, "second_picture": pictures.count > 1 ? pictures[1].at : 0, "third_picture": pictures.count > 2 ? pictures[2].at : 0, "fourth_picture": pictures.count > 3 ? pictures[3].at : 0, "row_asked": marks["row_asked"] ?? 0,
                          "pictures": Double(pictures.count),
                          "main_cpu_ms": (mainThreadTime() - cpuAtStart) * 1000])
        guard AppModel.usesTestServer || WriteGuard.isOn else { return finish("this library is someone's own") }
        // Titles with artwork, the same ones each time for the same day's charts.
        let titles = Array(await model.heroItems().prefix(4))
        guard !titles.isEmpty else { return finish("no titles") }

        if wants("home") {
            for _ in 0..<rounds {
                await measure("home.down") { await scroll(by: 2600) }
                await measure("home.up") { await scroll(by: -2600) }
            }
        }
        if wants("idle") { await measure("home.idle") { await pause(8) } }
        if wants("detail") {
            for round in 0..<rounds {
                for title in titles {
                    let suffix = round == 0 ? ".first" : ""
                    await measure("detail.open" + suffix) { model.paths[.home] = [.detail(title)]; await pause(1.6) }
                    await measure("detail.down" + suffix) { await scroll(by: 1400) }
                    await measure("detail.back" + suffix) { model.paths[.home] = []; await pause(1) }
                }
            }
        }
        if wants("tabs") {
            for round in 0..<rounds {
                for tab in [AppTab.explore, .library, .liveTV, .search, .home] {
                    await measure("tab.\(tab.rawValue)" + (round == 0 ? ".first" : "")) { model.selectedTab = tab; await pause(1) }
                }
            }
            model.selectedTab = .explore
            await pause(1)
            for _ in 0..<rounds {
                await measure("explore.down") { await scroll(by: 2600) }
                await measure("explore.up") { await scroll(by: -2600) }
            }
        }
        if wants("search") {
            model.selectedTab = .search
            await pause(1)
            for word in ["dune part two", "the godfather", "severance"] {
                await measure("search.type") {
                    for length in 1...word.count { model.searchText = String(word.prefix(length)); await pause(0.12) }
                    await pause(1.5)
                }
                await measure("search.clear") { model.searchText = ""; await pause(0.6) }
            }
        }
        if wants("long") {
            // Ten years of watching, made of the titles this device knows already.
            model.selectedTab = .library
            let keys = model.localLibrary.items.values.compactMap(\.key).sorted { $0.description < $1.description }
            let kept = model.history
            if !keys.isEmpty {
                model.history = (0..<6000).map { HistoryEntry(key: keys[$0 % keys.count], watchedAt: Date(timeIntervalSince1970: 1_780_000_000 - Double($0) * 50_000)) }
                for round in 0..<rounds {
                    await measure("history.open" + (round == 0 ? ".first" : "")) { model.paths[.library] = [.library(.history)]; await pause(1.6) }
                    await measure("history.down") { await scroll(by: 6000, speed: 4000) }
                    await measure("history.back") { model.paths[.library] = []; await pause(0.8) }
                }
                model.history = kept
            }
        }
        finish(nil)
    }

    private static func finish(_ problem: String?) {
        if let problem { write("PROBLEM \(problem)") }
        write("DONE")
    }

    private static func settle(atMost seconds: Double) async {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            await pause(0.25)
            if let last = pictures.last, sinceLaunch - last.at > 1.5 { return }
        }
    }

    private static func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

    // MARK: Measuring

    private static func measure(_ name: String, _ work: () async -> Void) async {
        let watch = Watch()
        let cpu = mainThreadTime(), count = pictures.count, began = Date()
        await work()
        let spent = mainThreadTime() - cpu, frames = watch.stop()
        report(name, ["cpu_ms": spent * 1000, "seconds": Date().timeIntervalSince(began), "late": Double(frames.dropped), "stutters": Double(frames.hitches),
                      "worst_ms": frames.worst * 1000, "pictures": Double(pictures.count - count)])
        await pause(0.4)
    }

    /// What the main thread has worked so far, in seconds.
    private static func mainThreadTime() -> Double {
        var info = thread_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { thread_info(pthread_mach_thread_np(pthread_self()), thread_flavor_t(THREAD_BASIC_INFO), $0, &count) }
        }
        guard result == KERN_SUCCESS else { return 0 }
        return Double(info.user_time.seconds + info.system_time.seconds) + Double(info.user_time.microseconds + info.system_time.microseconds) / 1_000_000
    }

    private final class Watch: NSObject {
        private var counter = FrameCounter()
        private var link: CADisplayLink?

        override init() {
            super.init()
            link = CADisplayLink(target: self, selector: #selector(step))
            link?.add(to: .main, forMode: .common)
        }

        func stop() -> FrameCounter { link?.invalidate(); link = nil; return counter }
        @objc private func step(_ link: CADisplayLink) { counter.step(at: link.timestamp, duration: link.targetTimestamp - link.timestamp) }
    }

    // MARK: Scrolling

    /// Moves the page on screen as a steady finger would: where it is goes by the clock, so a late frame has further to go.
    private static func scroll(by distance: Double, speed: Double = 1800) async {
        guard let page = page() else { return write("PROBLEM nothing to scroll") }
        let from = page.contentOffset.y
        let end = min(max(from + distance, -page.adjustedContentInset.top), max(0, page.contentSize.height - page.bounds.height))
        let seconds = abs(end - from) / speed
        guard seconds > 0.05 else { return }
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            Mover(page: page, from: from, to: end, seconds: seconds) { done.resume() }.start()
        }
    }

    private final class Mover: NSObject {
        private let page: UIScrollView, from: Double, to: Double, seconds: Double, done: () -> Void
        private var began: CFTimeInterval?

        init(page: UIScrollView, from: Double, to: Double, seconds: Double, done: @escaping () -> Void) {
            (self.page, self.from, self.to, self.seconds, self.done) = (page, from, to, seconds, done)
        }

        // The link keeps its target until it is told to stop.
        func start() { CADisplayLink(target: self, selector: #selector(step)).add(to: .main, forMode: .common) }

        @objc private func step(_ link: CADisplayLink) {
            let start = began ?? link.timestamp
            began = start
            let part = min(1, (link.timestamp - start) / seconds)
            page.contentOffset.y = from + (to - from) * part
            if part >= 1 { link.invalidate(); done() }
        }
    }

    /// The tallest page that scrolls up and down in the window, the last one in front.
    private static func page() -> UIScrollView? {
        let windows = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }
        var found: [UIScrollView] = []
        func look(_ view: UIView) {
            guard !view.isHidden, view.alpha > 0.01 else { return }
            if let scroll = view as? UIScrollView, scroll.window != nil, scroll.bounds.height > 300, scroll.contentSize.height > scroll.bounds.height + 80,
               let window = scroll.window, scroll.convert(scroll.bounds, to: window).intersects(window.bounds) { found.append(scroll) }
            view.subviews.forEach(look)
        }
        windows.forEach(look)
        return found.last
    }

    private static func report(_ name: String, _ values: [String: Double]) {
        let text = values.sorted { $0.key < $1.key }.map { "\($0.key)=\(String(format: "%.3f", $0.value))" }.joined(separator: " ")
        write("M \(name) \(text)")
    }

    private static func write(_ text: String) {
        output.write(Data((text + "\n").utf8))
    }
}

/// -FlowFrameLog YES: how long every frame lasted and every move of focus, with the screen it was on, in Caches/frames.log. The remote can only
/// be pressed from outside the app, by a person or by TVRemoteTimingUITests, so this looks on while they do.
@MainActor
final class FrameLog: NSObject {
    static let isRequested = UserDefaults.standard.bool(forKey: "FlowFrameLog")
    private static var running: FrameLog?
    private let model: AppModel
    private var link: CADisplayLink?
    private var last: CFTimeInterval?
    private var lines: [String] = []
    private var screen = ""
    private var frames = 0
    private var written: CFTimeInterval = 0
    /// Every frame since the last write, in tenths of a millisecond, for the median: the late ones have a line of their own.
    private var gaps: [Int] = []
    private let file = URL.cachesDirectory.appending(path: "frames.log")

    static func start(_ model: AppModel) { if isRequested, running == nil { running = FrameLog(model) } }

    private init(_ model: AppModel) {
        self.model = model
        super.init()
        try? Data().write(to: file)
        link = CADisplayLink(target: self, selector: #selector(step))
        link?.add(to: .main, forMode: .common)
        NotificationCenter.default.addObserver(self, selector: #selector(moved), name: UIFocusSystem.didUpdateNotification, object: nil)
    }

    @objc private func moved(_ note: Notification) { add("F") }

    @objc private func step(_ link: CADisplayLink) {
        defer { last = link.timestamp }
        // Asked a few times a second: every frame, the question was work of its own in what it measures.
        frames += 1
        if frames % 12 == 0 {
            let now = model.diagnosticScreen
            if now != screen { addGaps(); screen = now; add("S \(now)") }
        }
        guard let last else { return }
        let gap = link.timestamp - last, frame = link.targetTimestamp - link.timestamp
        gaps.append(Int(gap * 10_000))
        if gap > frame * 1.5 { add("L \(Int((gap * 1000).rounded()))") }
        // Written out while nothing moves: once every few seconds.
        if lines.count > 80 || (!lines.isEmpty && link.timestamp - written > 5) { addGaps(); write(); written = link.timestamp }
    }

    private func addGaps() {
        guard !gaps.isEmpty else { return }
        add("G " + gaps.map(String.init).joined(separator: ","))
        gaps.removeAll(keepingCapacity: true)
    }

    private func add(_ text: String) { lines.append(String(format: "%.3f ", Date().timeIntervalSince1970) + text) }

    private func write() {
        guard let handle = try? FileHandle(forWritingTo: file) else { return }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Data((lines.joined(separator: "\n") + "\n").utf8))
        try? handle.close()
        lines = []
    }
}
#endif
