import Foundation
import FlowKit

@main enum AudioQualityRunner {
    static func main() async {
        do { try await run() }
        catch {
            print("FAIL audio reference could not be measured (\(error))")
            exit(1)
        }
    }

    private static func run() async throws {
        verifyDetector()
        MatroskaRemuxer.audioDecoders = FFmpegAudioDecoders()
        let results = try await AudioQualityCheck.run(fixture: URL(fileURLWithPath: CommandLine.arguments[1]))
        for result in results { print(result.passed ? "PASS" : "FAIL", result.detail) }
        if !results.allSatisfy(\.passed) { exit(1) }
    }

    // Faults target one half-second join. A short click should fail even with excellent overall SNR.
    private static func verifyDetector() {
        var pcm = [Float]()
        for frame in 0..<144_000 {
            for frequency in [441, 621, 821, 80, 1001, 1161] {
                pcm.append(Float(0.1 * sin(2 * Double.pi * Double(frame * frequency) / 48000)))
            }
        }
        func accepts(_ input: [Float]) -> Bool {
            AudioQualityCheck.measure(input, channels: 6, lossy: false, start: 0, timestamp: 0, label: "control").passed
        }
        let join = 24_000 * 6
        guard accepts(pcm) else { print("FAIL clean control"); exit(1) }
        var corrupted = pcm
        corrupted[join] = 1
        guard !accepts(corrupted) else { print("FAIL missed clipping"); exit(1) }
        corrupted = pcm
        corrupted[join] += 0.001
        guard !accepts(corrupted) else { print("FAIL missed boundary click"); exit(1) }
        corrupted = pcm
        for i in join..<(join + 480 * 6) { corrupted[i] = 0 }
        guard !accepts(corrupted) else { print("FAIL missed silence"); exit(1) }
        corrupted = pcm
        for i in stride(from: 0, to: pcm.count, by: 6) { corrupted.swapAt(i, i + 1) }
        guard !accepts(corrupted) else { print("FAIL missed channel swap"); exit(1) }
        print("PASS rejected clipping, boundary click, silence and swapped channels")
    }
}
