import XCTest
@testable import FlowKit

final class PerformanceBenchmarkTests: XCTestCase {
    private static let sampleStreams: [String] = [
        """
        AIOStreams
        ⚡️ 2160p REMUX DV HDR10+
        🔊 TrueHD Atmos 7.1 • 📦 68.42 GB
        🌎 English • Japanese • Multi
        Dune.Part.Two.2024.2160p.UHD.BluRay.REMUX.DV.HDR10+.HEVC.TrueHD.Atmos.7.1-FGT.mkv
        """,
        """
        Torrentio [RD+]
        1080p WEB-DL H264 DDP5.1
        👤 142 💾 4.82 GB ⚙️ YTS
        Andor.S02E05.1080p.DSNP.WEB-DL.DDP5.1.H.264-FLUX.mkv
        """,
        """
        Comet [RD download]
        720p BluRay x265 10bit DTS-HD MA
        🇬🇧 English • 🇪🇸 Spanish • 📦 2.15 GB
        Severance.S01E09.720p.BluRay.x265.10bit.DTS-HD.MA.5.1-NTb.mkv
        """,
        """
        MediaFusion [PM+]
        2160p WEB-DL AV1 HDR10 Opus 5.1
        👤 88 💾 12.60 GB 🌐 Hindi • Tamil • Telugu • English
        RRR.2022.2160p.WEB-DL.AV1.HDR10.Opus.5.1-TELESYNC.mp4
        """,
        """
        Living Room Server
        1080p BluRay HEVC FLAC 2.0 • 9.44 GB
        Oppenheimer.2023.1080p.BluRay.HEVC.FLAC.2.0-BHDStudio.mkv
        """,
    ]

    private static let sampleDates: [String] = [
        "2024-05-01",
        "2026-12-10T21:11:16Z",
        "2026-12-10T21:11:16.123Z",
        "2026-12-10T21:11:16.1234567Z",
        "2025-02-28T08:45:30+05:30",
        "2024-11-15 14:22:09",
    ]

    func testBenchmarks() async throws {
        // 1. FlowDate.parse + day + iso8601String (20,000 serial + 20,000 concurrent across 8 tasks)
        let dateStart = ContinuousClock.now
        var parsedDates = [Date?](repeating: nil, count: Self.sampleDates.count)
        for idx in 0..<Self.sampleDates.count {
            parsedDates[idx] = FlowDate.parse(Self.sampleDates[idx])
        }
        for d in parsedDates { XCTAssertNotNil(d) }
        var dayOut = ""
        var isoOut = ""
        for i in 0..<20_000 {
            let raw = Self.sampleDates[i % Self.sampleDates.count]
            if let d = FlowDate.parse(raw) {
                if i & 3 == 0 { dayOut = FlowDate.day(d) }
                if i & 7 == 0 { isoOut = FlowDate.iso8601String(d) }
            }
        }
        XCTAssertFalse(dayOut.isEmpty)
        XCTAssertFalse(isoOut.isEmpty)
        let dateSerialMs = Self.elapsedMs(since: dateStart)

        let dateConcurrentStart = ContinuousClock.now
        let dates = Self.sampleDates
        let totalConcurrent = await withTaskGroup(of: Int.self) { group in
            for _ in 0..<8 {
                group.addTask {
                    var count = 0
                    for i in 0..<2_500 {
                        if let d = FlowDate.parse(dates[i % dates.count]) {
                            _ = FlowDate.day(d)
                            count += 1
                        }
                    }
                    return count
                }
            }
            var sum = 0
            for await c in group { sum += c }
            return sum
        }
        XCTAssertEqual(totalConcurrent, 20_000)
        let dateConcurrentMs = Self.elapsedMs(since: dateConcurrentStart)

        // 2. StreamParser.parse (1,000 realistic parses across 200 variants)
        let inputs = (0..<200).map { i -> String in
            let base = Self.sampleStreams[i % Self.sampleStreams.count]
            return "\(base)\n#\((i * 13) % 997)"
        }
        let parserStart = ContinuousClock.now
        var parsedTraits: [StreamTraits] = []
        parsedTraits.reserveCapacity(1000)
        for round in 0..<5 {
            for i in 0..<inputs.count {
                let t = StreamParser.parse(inputs[i])
                if round == 0 { parsedTraits.append(t) }
            }
        }
        XCTAssertEqual(parsedTraits.count, 200)
        XCTAssertEqual(parsedTraits[0].resolution, .uhd4k)
        XCTAssertEqual(parsedTraits[0].audioCodec, "TrueHD Atmos")
        let parserMs = Self.elapsedMs(since: parserStart)

        // 3. ResponseCache cold-disk concurrent load (40 keys of ~20 KB payloads each)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("flow-bench-cache-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = JSONFileStore(directory: dir)
        let warmupCache = ResponseCache(store: store)
        let payload = (0..<80).map { i in
            MediaItem(type: .movie, ids: ExternalIDs(tmdb: 1000 + i), title: "Movie \(i)", overview: String(repeating: "Overview text. ", count: 10))
        }
        for k in 0..<40 {
            await warmupCache.set(payload, for: "bench-page-\(k)")
        }
        await warmupCache.flush()
        let coldCache = ResponseCache(store: store)
        let cacheStart = ContinuousClock.now
        let loaded = await withTaskGroup(of: Int.self) { group in
            for k in 0..<40 {
                group.addTask {
                    let page = await coldCache.value("bench-page-\(k)", maxAge: 3600, as: [MediaItem].self)
                    return page?.count ?? 0
                }
            }
            var sum = 0
            for await c in group { sum += c }
            return sum
        }
        XCTAssertEqual(loaded, 40 * 80)
        let cacheColdMs = Self.elapsedMs(since: cacheStart)

        // Also verify JSONFileStore.contains fast path (stat instead of full JSON read)
        store.save(payload, "exists-check")
        let containsStart = ContinuousClock.now
        let hasExisting = store.contains("exists-check")
        let hasMissing = store.contains("missing-key")
        let containsMs = Self.elapsedMs(since: containsStart)
        XCTAssertTrue(hasExisting)
        XCTAssertFalse(hasMissing)

        // 4. SourceRanker.rank on 200 parsed sources x 50 iterations (default + custom ordering)
        let providers = ["aio", "torrentio", "comet", "mediafusion", "jelly", "plex"]
        let sources: [StreamSource] = (0..<200).map { i in
            let cat: SourceCategory = i % 5 == 0 ? .mediaServers : .addons
            let pid = providers[i % providers.count]
            return StreamSource(
                id: "src-\(i)",
                category: cat,
                providerID: pid,
                providerName: pid,
                title: inputs[i],
                location: .url(URL(string: "https://example.com/\(i)")!, headers: [:]),
                traits: parsedTraits[i]
            )
        }
        var settings = SourceSettings()
        settings.providerOrder[SourceCategory.addons.rawValue] = ["aio", "torrentio", "comet", "mediafusion"]
        settings.providerOrder[SourceCategory.mediaServers.rawValue] = ["jelly", "plex"]
        let rankStart = ContinuousClock.now
        var rankedCount = 0
        for _ in 0..<50 {
            let ranked = SourceRanker.rank(sources, settings: settings, resolutionCap: .uhd4k, decodesAV1: false, decodesLosslessAudio: false, prefersHDR: false, preferredAudioLanguage: "en")
            rankedCount = ranked.count
        }
        XCTAssertEqual(rankedCount, 200)
        let rankMs = Self.elapsedMs(since: rankStart)

        var customSettings = settings
        customSettings.useCustomOrdering = true
        customSettings.filters.preferredLanguages = ["en", "es"]
        customSettings.filters.excludedKeywords = ["cam", "ts"]
        let customRankStart = ContinuousClock.now
        var customRankedCount = 0
        for _ in 0..<50 {
            let ranked = SourceRanker.rank(sources, settings: customSettings, resolutionCap: .uhd4k, decodesAV1: false, decodesLosslessAudio: false, prefersHDR: false, preferredAudioLanguage: "en")
            customRankedCount = ranked.count
        }
        XCTAssertGreaterThan(customRankedCount, 0)
        let customRankMs = Self.elapsedMs(since: customRankStart)

        // Coarse CI-safe regression bounds alongside recorded timing samples.
        XCTAssertLessThan(dateSerialMs, 2_000)
        XCTAssertLessThan(dateConcurrentMs, 3_000)
        XCTAssertLessThan(parserMs, 3_000)
        XCTAssertLessThan(cacheColdMs, 5_000)
        XCTAssertLessThan(containsMs, 500)
        XCTAssertLessThan(rankMs, 3_000)
        XCTAssertLessThan(customRankMs, 3_000)

        print(String(format: "BENCHMARK flowdate_serial_ms=%.2f flowdate_concurrent_ms=%.2f streamparser_ms=%.2f cache_cold_ms=%.2f contains_ms=%.2f sourceranker_ms=%.2f sourceranker_custom_ms=%.2f",
                     dateSerialMs, dateConcurrentMs, parserMs, cacheColdMs, containsMs, rankMs, customRankMs))
    }

    func testResponseCacheFlushEnsuresColdDiskRead() async {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("flow-flush-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = JSONFileStore(directory: dir)
        let warmupCache = ResponseCache(store: store)
        let payload = (0..<20).map { i in
            MediaItem(type: .movie, ids: ExternalIDs(tmdb: 5000 + i), title: "Item \(i)", overview: "Overview \(i)")
        }
        for k in 0..<40 {
            await warmupCache.set(payload, for: "flush-page-\(k)")
        }
        await warmupCache.flush()

        let coldCache = ResponseCache(store: store)
        for k in 0..<40 {
            let loaded = await coldCache.value("flush-page-\(k)", maxAge: 3600, as: [MediaItem].self)
            XCTAssertEqual(loaded?.count, 20, "Expected key flush-page-\(k) on disk immediately after flush()")
        }
    }

    func testFlowDateParityAndEdgeCases() {
        XCTAssertNotNil(FlowDate.parse("2024-02-29")) // leap day
        XCTAssertNotNil(FlowDate.parse("2000-02-29")) // 400-year leap day
        XCTAssertNil(FlowDate.parse("2023-02-29"))    // non-leap year
        XCTAssertNil(FlowDate.parse("2024-04-31"))    // invalid April 31
        XCTAssertNil(FlowDate.parse("2024-13-01"))    // invalid month
        XCTAssertEqual(FlowDate.parse("2026-01-01T14:30:00+02:00"), FlowDate.parse("2026-01-01T12:30:00Z"))
        XCTAssertEqual(FlowDate.parse("2026-01-01T10:30:00-0200"), FlowDate.parse("2026-01-01T12:30:00Z"))
        XCTAssertEqual(FlowDate.parse(" 2024-05-01\n"), FlowDate.parse("2024-05-01"))
        let t0 = FlowDate.parse("1969-12-31T23:59:59.750Z")!
        XCTAssertEqual(FlowDate.day(t0), "1969-12-31")
        XCTAssertEqual(FlowDate.iso8601String(t0), "1969-12-31T23:59:59.750Z")
        let t1 = FlowDate.parse("2026-12-10T21:11:16.1234567Z")!
        XCTAssertEqual(FlowDate.day(t1), "2026-12-10")
        XCTAssertEqual(FlowDate.iso8601String(t1), "2026-12-10T21:11:16.123Z")
    }

    private static func elapsedMs(since start: ContinuousClock.Instant) -> Double {
        let d = start.duration(to: .now)
        return Double(d.components.seconds) * 1000.0 + Double(d.components.attoseconds) / 1e15
    }
}
