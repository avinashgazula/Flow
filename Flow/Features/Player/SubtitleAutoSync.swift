import Foundation
import AVFoundation
import CoreMedia
import FlowKit

/// Lines a loaded subtitle file up with a remuxed film's dialogue: reads a few minutes of the playing
/// soundtrack straight from the remuxer, finds where there is speech, and asks FlowKit which delay makes
/// the cues cover it best.
enum SubtitleAutoSync {
    enum Outcome {
        case matched(offset: Double, confidence: Double)
        case noMatch
        /// The soundtrack couldn't be decoded here.
        case unreadable
    }

    /// Speech detection needs little more than 3.5 kHz of bandwidth.
    private static let sampleRate = 16_000
    /// How much of the film to listen to, centred on the playhead: up to three minutes, less for big
    /// files, since an MKV's audio is read along with the video around it (about 120 MB at most).
    private static func window(_ remuxer: MatroskaRemuxer) -> Double {
        guard remuxer.bytesPerSecond > 0 else { return 180 }
        return min(180, max(60, 120_000_000 / remuxer.bytesPerSecond))
    }

    /// `offset` is the absolute delay to apply to the document's own cue times, not a change to the current one.
    static func analyse(remuxer: MatroskaRemuxer, track: MatroskaRemuxer.OutputTrack, around position: Double,
                        subtitle: SubtitleDocument) async -> Outcome {
        let window = Self.window(remuxer)
        let duration = remuxer.duration > 0 ? remuxer.duration : position + window
        let end = min(duration, max(0, position - window / 2) + window)
        let start = max(0, end - window)
        let indices = remuxer.segments.filter { $0.duration > 0 && Double($0.end) / 1e9 > start && Double($0.start) / 1e9 < end }.map(\.index)
        guard let first = indices.first, let initBytes = await remuxer.initSegment(track: track.id) else { return .unreadable }

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("subtitle-sync-\(UUID().uuidString)", isDirectory: true)
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else { return .unreadable }
        defer { try? FileManager.default.removeItem(at: folder) }

        // One segment at a time, so only its decoded audio is ever in memory; the rest is frame energies.
        var analyzer = SubtitleSync.SpeechAnalyzer(sampleRate: sampleRate)
        var decoded = 0
        for index in indices {
            if Task.isCancelled { return .noMatch }
            let segment = remuxer.segments[index]
            let wanted = Int((segment.duration * Double(sampleRate)).rounded())
            var samples: [Float] = []
            if let fragment = try? await remuxer.mediaSegment(track: track.id, index: index) {
                let file = folder.appendingPathComponent("\(index).mp4")
                if (try? Data(initBytes + fragment).write(to: file)) != nil {
                    samples = (try? await monoSamples(file)) ?? []
                    try? FileManager.default.removeItem(at: file)
                }
            }
            if !samples.isEmpty { decoded += 1 }
            // A segment that fails reads as silence, and each keeps its own length so later ones stay in time.
            if samples.count > wanted { samples.removeLast(samples.count - wanted) }
            else if samples.count < wanted { samples += Array(repeating: 0, count: wanted - samples.count) }
            analyzer.append(samples)
        }
        guard decoded * 2 >= indices.count else { return .unreadable }

        let speech = analyzer.finish()
        let windowStart = remuxer.segments[first].start
        let found = SubtitleSync.bestOffset(speech: speech, start: Double(windowStart) / 1e9, cues: subtitle)
        return found.map { .matched(offset: $0.offset, confidence: $0.confidence) } ?? .noMatch
    }

    /// One fragmented-MP4 file decoded to mono 32-bit float at `sampleRate`; the system decoders handle
    /// AAC, AC-3, E-AC-3 and FLAC, and mix surround down.
    private static func monoSamples(_ file: URL) async throws -> [Float] {
        try await Task.detached(priority: .utility) {
            let asset = AVURLAsset(url: file)
            guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return [] }
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderAudioMixOutput(audioTracks: [track], audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: 1,
            ])
            guard reader.canAdd(output) else { return [] }
            reader.add(output)
            guard reader.startReading() else { return [] }
            var samples: [Float] = []
            while let buffer = output.copyNextSampleBuffer() {
                guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
                var chunk = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / MemoryLayout<Float>.size)
                guard !chunk.isEmpty else { continue }
                let bytes = chunk.count * MemoryLayout<Float>.size
                let status = chunk.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes, destination: $0.baseAddress!) }
                if status == kCMBlockBufferNoErr { samples += chunk }
            }
            return samples
        }.value
    }
}

/// One listen at a time, for the subtitles on screen. The session says what is playing and what to do with the answer.
@MainActor
@Observable
final class SubtitleListener {
    /// True while the soundtrack is being analysed.
    private(set) var isListening = false
    @ObservationIgnored private var task: Task<Void, Never>?

    /// Listens around `position`; false when no soundtrack in the file can be read without disturbing playback.
    func start(remuxer: MatroskaRemuxer, heard: String?, around position: Double, subtitle: SubtitleDocument,
               then finish: @escaping @MainActor (SubtitleAutoSync.Outcome) -> Void) -> Bool {
        guard let track = Self.track(in: remuxer.audio, heard: heard) else { return false }
        isListening = true
        task = Task { [weak self] in
            let outcome = await SubtitleAutoSync.analyse(remuxer: remuxer, track: track, around: position, subtitle: subtitle)
            guard let self, !Task.isCancelled else { return }
            self.isListening = false
            finish(outcome)
        }
        return true
    }

    func cancel() {
        task?.cancel()
        task = nil
        isListening = false
    }

    /// The soundtrack being heard, or another with the same timing. Reading a decoded track's segments out of turn would
    /// reset the decoder the player is listening through.
    private static func track(in audio: [MatroskaRemuxer.OutputTrack], heard: String?) -> MatroskaRemuxer.OutputTrack? {
        let track = audio.first { $0.label == heard } ?? audio.first { !$0.source.isCommentary } ?? audio.first
        guard track?.isDecodedOnDevice == true else { return track }
        return audio.first { !$0.isDecodedOnDevice && !$0.source.isCommentary }
    }

    static func notice(_ outcome: SubtitleAutoSync.Outcome, previous: Double) -> String {
        switch outcome {
        case .matched(let offset, _):
            let change = offset - previous
            return abs(change) < 0.05 ? "Subtitles already line up"
                : String(format: "Subtitles moved %.1f s %@", abs(change), change > 0 ? "later" : "earlier")
        case .noMatch: return "Couldn't find a confident match"
        case .unreadable: return "Couldn't read this soundtrack"
        }
    }
}
