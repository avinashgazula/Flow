import Foundation
import FlowKit

/// How one title's playback went, for Share Diagnostics: how long it took to start, where it stood still and why it failed.
/// The film itself is only a container, a size of picture and a kind of source.
@MainActor
final class PlaybackTrace {
    private var openedAt: Date?
    private var stalledAt: Date?
    private var started = false
    private var stalls = 0
    private var stalledFor = 0.0
    private var playedFrom: Date?
    private var playedFor = 0.0
    private var codes: [String: String] = [:]
    private var droppedSoFar = 0
    private var dropped = 0

    func opened(_ source: StreamSource) {
        settle()
        openedAt = Date()
        stalledAt = nil
        started = false
        droppedSoFar = 0
        codes = ["source": source.category.rawValue, "container": DiagnosticEvent.container(source.location.playableURL),
                 "picture": "\(source.traits.resolution.rawValue)", "quality": source.traits.quality.rawValue]
    }

    /// Count startup once per attempt and stalls only after playback begins.
    func playing(engine: String) {
        codes["engine"] = engine
        if !started, let openedAt {
            started = true
            Diagnostics.note("play.start", ["ms": Date().timeIntervalSince(openedAt) * 1000], codes: codes)
        } else if let stalledAt {
            let seconds = Date().timeIntervalSince(stalledAt)
            stalls += 1
            stalledFor += seconds
            Diagnostics.note("play.stall", ["ms": seconds * 1000], codes: codes)
        }
        stalledAt = nil
        if playedFrom == nil { playedFrom = Date() }
    }

    /// Standing still without having been asked to. A jump does too for a moment, so it says which.
    func waiting(afterJump: Bool) {
        settle()
        guard started, stalledAt == nil else { return }
        codes["jump"] = afterJump ? "yes" : "no"
        stalledAt = Date()
    }

    func paused() {
        settle()
        stalledAt = nil
    }

    private func settle() {
        if let playedFrom { playedFor += Date().timeIntervalSince(playedFrom) }
        playedFrom = nil
    }

    func failed(_ error: Error?, engine: String) {
        codes["engine"] = engine
        Diagnostics.note("play.fail", ["started": started ? 1 : 0, "ms": openedAt.map { Date().timeIntervalSince($0) * 1000 } ?? .nan],
                         codes: codes.merging(["error": error.map(DiagnosticEvent.code(of:)) ?? "unknown"]) { $1 })
    }

    /// This source is done with, whatever the reason: a failure above, a file that isn't the title, a stream that ended early.
    /// The app may go on to the next one.
    func gaveUp(engine: String, why: String = "failed") {
        codes["engine"] = engine
        Diagnostics.note("play.giveup", ["started": started ? 1 : 0, "ms": openedAt.map { Date().timeIntervalSince($0) * 1000 } ?? .nan],
                         codes: codes.merging(["why": why]) { $1 })
        openedAt = nil
    }

    /// The player's own running count of pictures it didn't show in time, which starts again with each file.
    func droppedFrames(_ count: Int?) {
        guard let count else { return }
        dropped += max(0, count - droppedSoFar)
        droppedSoFar = count
    }

    func ended(engine: String) {
        settle()
        // Closed on the loading screen. Someone who waited a minute and left used to leave no trace of it.
        if !started, let openedAt, Date().timeIntervalSince(openedAt) > 5 { gaveUp(engine: engine, why: "closed") }
        guard playedFor > 0 || stalls > 0 else { return }
        Diagnostics.note("play.end", ["seconds": playedFor, "stalls": Double(stalls), "stalled_ms": stalledFor * 1000, "dropped": Double(dropped)], codes: codes)
        playedFor = 0
        stalls = 0
        stalledFor = 0
        dropped = 0
    }
}
