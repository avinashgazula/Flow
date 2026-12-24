import XCTest
#if canImport(CoreMedia)
import CoreMedia
#endif
@testable import FlowKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class RemuxTests: XCTestCase {
    func testMuxedMP4FragmentPointsEachTrackAtItsSamples() throws {
        let picture: [UInt8] = [0x01, 0x02, 0x03]
        let sound: [UInt8] = [0x04, 0x05]
        let media = Data(MP4.fragment(sequence: 1, tracks: [
            .init(id: 1, decodeTime: 8, samples: [.init(data: picture, duration: 10, isSync: true)], isVideo: true),
            .init(id: 2, decodeTime: 9, samples: [.init(data: sound, duration: 12, isSync: true)], isVideo: false),
        ]))
        let trun = Data("trun".utf8)
        let first = try XCTUnwrap(media.range(of: trun))
        let second = try XCTUnwrap(media.range(of: trun, in: first.upperBound..<media.endIndex))
        let payload = try XCTUnwrap(media.range(of: Data("mdat".utf8))).upperBound
        func offset(_ start: Int) -> Int {
            media[(start + 8)..<(start + 12)].reduce(0) { $0 << 8 | Int($1) }
        }
        XCTAssertEqual(offset(first.upperBound), payload)
        XCTAssertEqual(offset(second.upperBound), payload + picture.count)
        XCTAssertEqual(Array(media[payload...]), picture + sound)
    }

    func testAThumbnailBeingReadOutlivesTheRequestThatAskedForIt() async throws {
        let source = GatedByteSource(base: FileByteSource(url: MatroskaTests.fixture("hevc-eac3-ac3")))
        let remuxer = try await MatroskaRemuxer.open(source, targetSegment: 2)
        let path = "\(try XCTUnwrap(remuxer.video).id)/i0.m4s"
        source.shut()
        let first = Task { try await remuxer.respond(to: path) }
        while source.readsHeld == 0 { try await Task.sleep(nanoseconds: 5_000_000) }
        // The player hangs up mid-read and asks again: the read under way answers it.
        first.cancel()
        try await Task.sleep(nanoseconds: 50_000_000)
        let second = Task { try await remuxer.respond(to: path) }
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(source.readsHeld, 1)
        source.open()
        guard case .media(let bytes) = try await second.value else { return XCTFail("No thumbnail") }
        XCTAssertFalse(bytes.isEmpty)
    }

    func testMuxedHDRUsesPreferredSoundtrackWhenThereAreAlternates() async throws {
        let source = FileByteSource(url: MatroskaTests.fixture("hevc-eac3-ac3"))
        let remuxer = try await MatroskaRemuxer.open(source, targetSegment: 2)
        XCTAssertEqual(remuxer.audio.count, 2)
        XCTAssertTrue(remuxer.supportsMuxedHDR)
        let video = try XCTUnwrap(remuxer.video)
        let preferred = try XCTUnwrap(remuxer.audio.first)
        let alternate = remuxer.audio[1]
        guard case .media(let initializer) = try await remuxer.respond(to: "muxed/init.mp4"),
              case .media(let fragment) = try await remuxer.respond(to: "muxed/0.m4s") else {
            return XCTFail("Missing muxed HDR initialization or media segment")
        }
        XCTAssertNotNil(Data(initializer).range(of: Data(preferred.codecString.utf8)))
        XCTAssertNil(Data(initializer).range(of: Data(alternate.codecString.utf8)))
        let videoSegment = try await remuxer.mediaSegment(track: video.id, index: 0)
        let audioSegment = try await remuxer.mediaSegment(track: preferred.id, index: 0)
        func payload(_ bytes: [UInt8]) throws -> Data {
            let data = Data(bytes)
            let box = try XCTUnwrap(data.range(of: Data("mdat".utf8)))
            return data[box.upperBound...]
        }
        XCTAssertEqual(try payload(fragment), try payload(XCTUnwrap(videoSegment)) + payload(XCTUnwrap(audioSegment)))
    }

    func testHEVCRemovesOnlyParameterSetsAlreadyInTheSampleDescription() {
        let parameterSet: [UInt8] = [0x40, 1, 0x11]
        let changedSet: [UInt8] = [0x40, 1, 0x22]
        let rpu: [UInt8] = [0x7c, 1, 0x33]
        let picture: [UInt8] = [0x28, 1, 0x44]
        var config = [UInt8](repeating: 0, count: 22)
        config += [1, 0xa0, 0, 1, 0, 3] + parameterSet
        let sets = HEVCParameterSets(configuration: config, lengthSize: 2)
        func unit(_ bytes: [UInt8]) -> [UInt8] { [0, UInt8(bytes.count)] + bytes }
        let kept = unit(changedSet) + unit(rpu) + unit(picture)
        let original = unit(parameterSet) + kept
        XCTAssertEqual(sets.removingRepeatedUnits(from: original), kept)
        XCTAssertEqual(sets.removingRepeatedUnits(from: kept), kept)
        XCTAssertEqual(sets.removingRepeatedUnits(from: original + [0]), original + [0])
    }

    func testHEVCParameterSetsMissingFromTheHeaderComeFromTheFirstPicture() throws {
        let vps: [UInt8] = [0x40, 1, 0x11]
        let sps: [UInt8] = [0x42, 1, 0x22, 0x23]
        let pps: [UInt8] = [0x44, 1, 0x33]
        let picture: [UInt8] = [0x28, 1, 0x44]
        // Joined from lists rather than with +, which older compilers give up on.
        func joined(_ parts: [[UInt8]]) -> [UInt8] { parts.flatMap { $0 } }
        func unit(_ bytes: [UInt8]) -> [UInt8] { joined([[0, 0, 0, UInt8(bytes.count)], bytes]) }
        func array(_ type: UInt8, _ bytes: [UInt8]) -> [UInt8] { joined([[type, 0, 1, 0, UInt8(bytes.count)], bytes]) }
        var start = [UInt8](repeating: 0, count: 22)
        start[0] = 1
        start[21] = 0x4f
        let config: [UInt8] = joined([start, [0]])
        let sample: [UInt8] = joined([unit(vps), unit(sps), unit(pps), unit(pps), unit(picture)])
        let sets: [UInt8] = joined([array(0xa0, vps), array(0xa1, sps), array(0xa2, pps)])

        let completed = try XCTUnwrap(HEVCParameterSets.completed(config, from: sample))
        XCTAssertEqual(completed, joined([start, [3], sets]))
        // The pictures needn't repeat what the header now says.
        XCTAssertEqual(HEVCParameterSets(configuration: completed, lengthSize: 4).removingRepeatedUnits(from: sample), unit(picture))
        XCTAssertNil(HEVCParameterSets.completed(completed, from: sample), "A header that has them is left alone")
        XCTAssertNil(HEVCParameterSets.completed(config, from: joined([unit(vps), unit(picture)])), "Half a set is no use")
        XCTAssertNil(HEVCParameterSets.completed(config, from: joined([sample, [0, 0, 0, 9, 1]])), "A picture cut short isn't trusted")

        // A header with only some of them takes all three from the picture, and keeps whatever else it had.
        let note: [UInt8] = array(0xa7, [0x4e, 1, 0x55])
        let partial: [UInt8] = joined([start, [2], array(0xa0, [0x40, 1, 0x77]), note])
        XCTAssertEqual(HEVCParameterSets.completed(partial, from: sample), joined([start, [4], sets, note]))
    }

    func testDuplicateRenditionNamesGetUniquePlaylistNames() {
        XCTAssertEqual(MatroskaRemuxer.uniqueRenditionNames([
            "Spanish", "Spanish", "Spanish (2)", "spanish", "Portuguese", "Portuguese",
        ]), ["Spanish", "Spanish (2)", "Spanish (2) (2)", "spanish (3)", "Portuguese", "Portuguese (2)"])
    }

    /// Writes every playlist and segment a player would fetch, so tools can check the output.
    static func dump(_ remuxer: MatroskaRemuxer, to directory: URL) async throws {
        let fm = FileManager.default
        try? fm.removeItem(at: directory)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        func write(_ path: String, _ response: MatroskaRemuxer.Response?) throws {
            let url = directory.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            switch response {
            case .playlist(let s), .text(let s): try Data(s.utf8).write(to: url)
            case .media(let b): try Data(b).write(to: url)
            case nil: XCTFail("no response for \(path)")
            }
        }
        try write("master.m3u8", try await remuxer.respond(to: "master.m3u8"))
        let tracks = [remuxer.video?.id].compactMap { $0 } + remuxer.audio.map(\.id)
        for track in tracks {
            try write("\(track).m3u8", try await remuxer.respond(to: "\(track).m3u8"))
            try write("\(track)/init.mp4", try await remuxer.respond(to: "\(track)/init.mp4"))
            for s in remuxer.segments { try write("\(track)/\(s.index).m4s", try await remuxer.respond(to: "\(track)/\(s.index).m4s")) }
        }
        if let video = remuxer.video, !remuxer.trickPlayFrames.isEmpty {
            try write("iframes.m3u8", try await remuxer.respond(to: "iframes.m3u8"))
            for i in remuxer.trickPlayFrames.indices { try write("\(video.id)/i\(i).m4s", try await remuxer.respond(to: "\(video.id)/i\(i).m4s")) }
        }
        for sub in remuxer.subtitles {
            try write("\(sub.id).m3u8", try await remuxer.respond(to: "\(sub.id).m3u8"))
            for s in remuxer.segments { try write("\(sub.id)/\(s.index).vtt", try await remuxer.respond(to: "\(sub.id)/\(s.index).vtt")) }
        }
    }

    static var outputRoot: URL {
        if let dir = ProcessInfo.processInfo.environment["FLOW_REMUX_OUT"] { return URL(fileURLWithPath: dir) }
        return FileManager.default.temporaryDirectory.appendingPathComponent("flow-remux")
    }

    /// Apple's player reads the whole opening segment before it accepts a jump, so the playlists name the saved place.
    func testPlaylistsStartAtTheSavedPlace() async throws {
        let remuxer = try await MatroskaRemuxer.open(FileByteSource(url: MatroskaTests.fixture("avc-aac-srt")), targetSegment: 2)
        let video = try XCTUnwrap(remuxer.video)
        func starts() async -> [String] {
            var found: [String] = []
            for playlist in [await remuxer.masterPlaylist(), await remuxer.mediaPlaylist(track: video.id) ?? ""] {
                found += playlist.split(separator: "\n").filter { $0.hasPrefix("#EXT-X-START") }.map(String.init)
            }
            return found
        }
        var tags = await starts()
        XCTAssertEqual(tags, [])

        await remuxer.startPlaylists(at: 4.5)
        tags = await starts()
        XCTAssertEqual(tags, Array(repeating: "#EXT-X-START:TIME-OFFSET=4.500,PRECISE=YES", count: 2))

        for place in [nil, 0, 0.5, 60] as [Double?] {
            await remuxer.startPlaylists(at: place)
            tags = await starts()
            XCTAssertEqual(tags, [], "\(String(describing: place)) starts with the first segment")
        }
    }

    func testH264AACWithSubtitles() async throws {
        let remuxer = try await MatroskaRemuxer.open(FileByteSource(url: MatroskaTests.fixture("avc-aac-srt")), targetSegment: 2)
        let video = try XCTUnwrap(remuxer.video)
        XCTAssertTrue(video.codecString.hasPrefix("avc1.64"), video.codecString)
        XCTAssertEqual(remuxer.audio.map(\.codecString), ["mp4a.40.2"])
        XCTAssertEqual(remuxer.subtitles.count, 1)
        XCTAssertEqual(remuxer.segments.count, 3)
        XCTAssertEqual(remuxer.segments.map(\.duration).reduce(0, +), 6, accuracy: 0.1)

        let master = await remuxer.masterPlaylist()
        XCTAssertTrue(master.contains("TYPE=AUDIO"))
        XCTAssertTrue(master.contains("TYPE=SUBTITLES"))
        XCTAssertTrue(master.contains("NAME=\"English (AAC Stereo)\""))
        XCTAssertTrue(master.contains("RESOLUTION=160x90"))

        let vtt = try await remuxer.subtitleSegment(track: 3, index: 0)
        XCTAssertTrue(vtt?.contains("00:00:00.500 --> 00:00:02.000\nHello from <i>Flow</i>.") == true, vtt ?? "")

        // Every video frame lands in exactly one segment.
        var frames = 0
        for s in remuxer.segments {
            let fragment = try await remuxer.mediaSegment(track: video.id, index: s.index)!
            frames += Self.sampleCount(fragment)
        }
        XCTAssertEqual(frames, 144)
        try await Self.dump(remuxer, to: Self.outputRoot.appendingPathComponent("avc"))
    }

    func testTextSubtitlesAreGatheredForTheAppToDraw() async throws {
        let remuxer = try await MatroskaRemuxer.open(FileByteSource(url: MatroskaTests.fixture("avc-aac-srt")), targetSegment: 2)
        let video = try XCTUnwrap(remuxer.video)
        // The last segment first, as after a jump, and one before the track is chosen.
        _ = try await remuxer.mediaSegment(track: video.id, index: 2)
        await remuxer.selectTextSubtitle(remuxer.subtitles[0].id)
        for index in [1, 0, 1] { _ = try await remuxer.mediaSegment(track: video.id, index: index) }
        let cues = await remuxer.textSubtitleCues()
        XCTAssertEqual(cues.first?.text, "Hello from Flow.", "no markup")
        XCTAssertEqual(cues.first?.start ?? 0, 0.5, accuracy: 0.001)
        XCTAssertEqual(cues.first?.end ?? 0, 2, accuracy: 0.001)
        XCTAssertEqual(cues.map(\.start), cues.map(\.start).sorted())
        XCTAssertEqual(Set(cues.map(\.start)).count, cues.count, "each line once")
        XCTAssertEqual(SubtitleDocument(cues: cues).text(at: 1), "Hello from Flow.")
        await remuxer.selectTextSubtitle(nil)
        let none = await remuxer.textSubtitleCues()
        XCTAssertTrue(none.isEmpty)
    }

    func testAudioClipIsAPlayableMP4FromThePlayhead() async throws {
        let remuxer = try await MatroskaRemuxer.open(FileByteSource(url: MatroskaTests.fixture("avc-aac-srt")), targetSegment: 2)
        let audio = try XCTUnwrap(remuxer.audio.first)
        // From 2.5 s: the segment holding that moment and the next one.
        let maybeClip = try await remuxer.audioClip(at: 2.5)
        let clip = try XCTUnwrap(maybeClip)
        XCTAssertEqual(Array(clip[4..<8]), Array("ftyp".utf8))
        let initSegment = await remuxer.initSegment(track: audio.id)
        let second = try await remuxer.mediaSegment(track: audio.id, index: 1)
        let third = try await remuxer.mediaSegment(track: audio.id, index: 2)
        XCTAssertEqual(clip.count, (initSegment?.count ?? 0) + (second?.count ?? 0) + (third?.count ?? 0))
        // Past the end, the last segment rather than nothing.
        let tail = try await remuxer.audioClip(at: 60)
        XCTAssertNotNil(tail)
    }

    func testHEVCWithDolbyAudio() async throws {
        let remuxer = try await MatroskaRemuxer.open(FileByteSource(url: MatroskaTests.fixture("hevc-eac3-ac3")), targetSegment: 2)
        let video = try XCTUnwrap(remuxer.video)
        XCTAssertTrue(video.codecString.hasPrefix("hvc1.2.4.L"), video.codecString)
        XCTAssertEqual(remuxer.audio.map(\.codecString), ["ec-3", "ac-3"])
        let master = await remuxer.masterPlaylist()
        XCTAssertTrue(master.contains("VIDEO-RANGE=PQ"))
        XCTAssertTrue(master.contains("LANGUAGE=\"es\""))
        try await Self.dump(remuxer, to: Self.outputRoot.appendingPathComponent("hevc"))
    }

    func testCodecConfigurations() throws {
        // A 48 kHz, 448 kb/s, 5.1 AC-3 header: fscod 0, frmsizecod 0x1A, bsid 8, bsmod 0, acmod 7, lfe on.
        let frame: [UInt8] = [0x0B, 0x77, 0, 0, 0x1E, 0x40, 0xE1, 0x00]
        let header = try XCTUnwrap(AC3.parse(frame))
        XCTAssertEqual(header.acmod, 7)
        XCTAssertEqual(header.channels, 6)
        XCTAssertEqual(header.frameBytes, 1792)
        XCTAssertEqual(AC3.dac3(header).count, 3)

        XCTAssertEqual(AAC.objectType([0x11, 0x90]), 2)
        XCTAssertEqual(AAC.audioSpecificConfig(codecID: "A_AAC/MPEG4/LC", sampleRate: 48000, channels: 2), [0x11, 0x90])
        XCTAssertEqual(MP4.packedLanguage("eng"), 0x15C7)
        XCTAssertEqual(LanguageName.bcp47("spa"), "es")
        XCTAssertEqual(SubtitleText.fromASSEvent("0,0,Default,,0,0,0,,{\\i1}Hello{\\i0}\\Nthere, friend"), "<i>Hello</i>\nthere, friend")
    }

    /// The keyframe that opens a segment can sit in the middle of a cluster, and the previous segment's bytes
    /// run to the end of that cluster, so its audio used to appear in two segments: played twice, with
    /// timestamps stepping backwards at the join. (Packet counts are what ffprobe reports for the source files.)
    func testAudioFramesBelongToExactlyOneSegment() async throws {
        for (fixture, track, packets, frameSamples) in [("hevc-eac3-ac3", 3, 125, 1536), ("avc-aac-srt", 2, 283, 1024)] {
            let remuxer = try await MatroskaRemuxer.open(FileByteSource(url: MatroskaTests.fixture(fixture)), targetSegment: 2)
            var total = 0
            var expectedNext: UInt64?
            for segment in remuxer.segments {
                let media = try await remuxer.mediaSegment(track: track, index: segment.index)
                let bytes = try XCTUnwrap(media)
                let base = try XCTUnwrap(Self.baseDecodeTime(bytes))
                if let expectedNext { XCTAssertEqual(Int64(base), Int64(expectedNext), accuracy: 24, "\(fixture): segment \(segment.index) starts where the last one ended") }
                let count = Self.sampleCount(bytes)
                total += count
                expectedNext = base + UInt64(count * frameSamples)
            }
            XCTAssertEqual(total, packets, "\(fixture): every audio frame exactly once")
        }
    }

    /// Start-up on a slow link: an audio segment is built from its own bytes alone. One that waited for the next
    /// segment to download (to see where its audio begins) would double the time to the first sound.
    func testAnAudioSegmentNeverWaitsForTheNextSegmentsBytes() async throws {
        let file = FileByteSource(url: MatroskaTests.fixture("hevc-eac3-ac3"))
        let whole = try await MatroskaRemuxer.open(file, targetSegment: 2)
        let segments = whole.segments
        XCTAssertGreaterThan(segments.count, 1)
        let expected = try await whole.mediaSegment(track: 3, index: 0)
        // The same file, but once it is open, a read of any later segment never comes back in time.
        let stalled = StallingByteSource(base: file)
        let remuxer = try await MatroskaRemuxer.open(stalled, targetSegment: 2)
        stalled.stallReadsStartingAfter(segments[0].byteStart)
        let first = try await withThrowingTaskGroup(of: [UInt8]?.self) { group -> [UInt8]? in
            group.addTask { try await remuxer.mediaSegment(track: 3, index: 0) }
            group.addTask { try await Task.sleep(nanoseconds: 3_000_000_000); throw CancellationError() }
            let value = try await group.next()!
            group.cancelAll()
            return value
        }
        XCTAssertEqual(first, expected, "the first audio segment, complete, without the second segment's bytes")
    }

    /// A commentary that stops three seconds into an eight second film. An empty piece of it ended the film on an error in
    /// Apple's player, so where it has nothing it is given frames of silence that stay inside the piece.
    func testASoundtrackThatStopsEarlyStillHasSomethingInEverySegment() async throws {
        let remuxer = try await MatroskaRemuxer.open(FileByteSource(url: MatroskaTests.fixture("short-commentary")), targetSegment: 2)
        XCTAssertEqual(remuxer.audio.count, 2)
        let track = try XCTUnwrap(remuxer.audio.last)
        var end: UInt64 = 0, quiet = 0
        for segment in remuxer.segments {
            let media = try await remuxer.mediaSegment(track: track.id, index: segment.index)
            let bytes = try XCTUnwrap(media)
            XCTAssertGreaterThan(Self.sampleCount(bytes), 0, "segment \(segment.index)")
            let base = try XCTUnwrap(Self.baseDecodeTime(bytes))
            XCTAssertGreaterThanOrEqual(base + 24, end, "segment \(segment.index) never starts inside the one before")
            if Double(segment.start) / 1e9 > 3.2 {
                XCTAssertLessThanOrEqual(Double(base) / 48000 + Double(Self.sampleCount(bytes)) * 0.032, Double(segment.end) / 1e9 + 1.1)
                quiet += 1
            }
            end = base + UInt64(Self.sampleCount(bytes) * 1536)
        }
        XCTAssertGreaterThan(quiet, 0)
    }

    /// A track decoded on the device gets real silence, in whole blocks that stay inside the segment.
    func testADecodedSoundtrackThatStopsEarlyIsSilentForTheSegment() throws {
        var source = MatroskaTrack(number: 2, kind: .audio, codecID: "A_TRUEHD")
        source.channels = 6
        let track = MatroskaRemuxer.OutputTrack(role: .audio, source: source, codecString: "fLaC", timescale: 48000, label: "", sampleEntry: [],
                                                frameSamples: 4096, codec: .decoded)
        let segment = MatroskaRemuxer.Segment(index: 9, start: 60_000_000_000, end: 66_000_000_000, byteStart: 0, byteEnd: 1)
        let (samples, time) = MatroskaRemuxer.quiet(track, segment: segment, delay: 0)
        XCTAssertEqual(samples.count, 69)
        XCTAssertTrue(samples.allSatisfy { $0.duration == 4096 && $0.data.count < 100 })
        XCTAssertGreaterThan(time, 60 * 48000)
        XCTAssertLessThanOrEqual(time + UInt64(samples.count * 4096), 66 * 48000)
    }

    /// Two frames of a commentary's end that the muxer wrote beside pictures half a minute later are not that place's sound.
    func testAFewLateFramesDoNotCountAsASegmentsSound() {
        let segment = MatroskaRemuxer.Segment(index: 7, start: 46_000_000_000, end: 52_000_000_000, byteStart: 0, byteEnd: 1)
        let frame = MP4.Sample(data: [0], duration: 1024, isSync: true)
        func missing(_ count: Int, at seconds: Int) -> Bool {
            MatroskaRemuxer.isMissing(([MP4.Sample](repeating: frame, count: count), UInt64(seconds * 48000)), segment: segment, delay: 0, rate: 48000)
        }
        XCTAssertTrue(missing(0, at: 46))
        XCTAssertTrue(missing(2, at: 10))
        XCTAssertFalse(missing(2, at: 46), "the last moment of the sound")
        XCTAssertFalse(missing(280, at: 36), "a file that keeps all its sound ten seconds late")
    }

    /// The silence is made of whole frames of the track's own format.
    func testSilenceMatchesTheTrack() throws {
        XCTAssertEqual(SilentAudio.aac(channels: 2), [0x20, 0, 0, 0, 0, 0, 0x0E])
        XCTAssertNil(SilentAudio.aac(channels: 7), "a layout with no agreed order")
        for (codec, id) in [(MatroskaRemuxer.Codec.ac3, "A_AC3"), (.eac3, "A_EAC3")] {
            for channels in [1, 2, 6, 8] {
                var source = MatroskaTrack(number: 2, kind: .audio, codecID: id)
                source.channels = channels
                let track = MatroskaRemuxer.OutputTrack(role: .audio, source: source, codecString: "", timescale: 48000, label: "", sampleEntry: [],
                                                        frameSamples: 1536, codec: codec)
                let frame = try XCTUnwrap(SilentAudio.frame(for: track))
                XCTAssertEqual(frame.count, 256)
                XCTAssertEqual(Array(frame.prefix(2)), [0x0B, 0x77])
            }
        }
        var flac = MatroskaTrack(number: 2, kind: .audio, codecID: "A_FLAC")
        flac.channels = 2
        flac.bitDepth = 24
        let lossless = MatroskaRemuxer.OutputTrack(role: .audio, source: flac, codecString: "fLaC", timescale: 48000, label: "", sampleEntry: [],
                                                   frameSamples: 4608, codec: .flac)
        let block = try XCTUnwrap(SilentAudio.frame(for: lossless))
        XCTAssertEqual(FLAC.blockSize(block), 4608)
        XCTAssertLessThan(block.count, 30)
        var frame = [UInt8](repeating: 0x55, count: 384)
        frame.replaceSubrange(0..<4, with: [0xFF, 0xFA, 0xB4, 0x00])
        let quiet = try XCTUnwrap(SilentAudio.mp3(like: frame))
        XCTAssertEqual(quiet.count, 384)
        XCTAssertEqual(Array(quiet.prefix(5)), [0xFF, 0xFB, 0xB4, 0x00, 0])
    }

    /// trun sample_count of a fragment.
    static func sampleCount(_ b: [UInt8]) -> Int {
        guard let range = b.indices.dropLast(12).first(where: { b[$0] == 0x74 && b[$0 + 1] == 0x72 && b[$0 + 2] == 0x75 && b[$0 + 3] == 0x6E }) else { return 0 }
        let i = range + 8
        return Int(b[i]) << 24 | Int(b[i + 1]) << 16 | Int(b[i + 2]) << 8 | Int(b[i + 3])
    }

    /// The fragment's tfdt (version 1) decode time.
    static func baseDecodeTime(_ b: [UInt8]) -> UInt64? {
        guard let at = b.indices.dropLast(16).first(where: { b[$0] == 0x74 && b[$0 + 1] == 0x66 && b[$0 + 2] == 0x64 && b[$0 + 3] == 0x74 }) else { return nil }
        return (0..<8).reduce(UInt64(0)) { $0 << 8 | UInt64(b[at + 8 + $1]) }
    }
}

/// A file whose reads wait at a gate while it is shut, and are counted.
final class GatedByteSource: ByteSource, @unchecked Sendable {
    private let base: FileByteSource
    private let lock = NSLock()
    private var isShut = false
    private var waiting = 0
    init(base: FileByteSource) { self.base = base }
    func shut() { lock.withLock { isShut = true } }
    func open() { lock.withLock { isShut = false } }
    var readsHeld: Int { lock.withLock { waiting } }
    func length() async throws -> Int64? { try await base.length() }
    func read(_ range: Range<Int64>) async throws -> [UInt8] {
        if lock.withLock({ if isShut { waiting += 1 }; return isShut }) {
            while lock.withLock({ isShut }) { try await Task.sleep(nanoseconds: 5_000_000) }
        }
        return try await base.read(range)
    }
}

/// A file whose reads starting after a given offset hang, like a link that has stalled partway.
final class StallingByteSource: ByteSource, @unchecked Sendable {
    private let base: FileByteSource
    private let lock = NSLock()
    private var stallAfter: Int64?
    init(base: FileByteSource) { self.base = base }
    func stallReadsStartingAfter(_ offset: Int64) { lock.lock(); stallAfter = offset; lock.unlock() }
    func length() async throws -> Int64? { try await base.length() }
    func read(_ range: Range<Int64>) async throws -> [UInt8] {
        let limit = lock.withLock { stallAfter }
        if let limit, range.lowerBound > limit { try await Task.sleep(nanoseconds: 10_000_000_000) }
        return try await base.read(range)
    }
}

/// Serves a file's bytes with Range support, like a real streaming server.
struct RangeServingTransport: HTTPTransport {
    let bytes: [UInt8]
    var honoursRange = true
    var redirectedTo: URL?
    /// Largest response the server sends, like hosts that cap each range reply.
    var cap = Int.max

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = redirectedTo ?? request.url!
        guard honoursRange, let header = request.value(forHTTPHeaderField: "Range") else {
            return (Data(bytes), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let parts = header.dropFirst("bytes=".count).split(separator: "-").compactMap { Int($0) }
        let lower = min(parts[0], bytes.count)
        let upper = min(parts[1] + 1, bytes.count, cap >= bytes.count ? bytes.count : lower + cap)
        let fields = ["Content-Range": "bytes \(lower)-\(upper - 1)/\(bytes.count)"]
        return (Data(bytes[lower..<upper]), HTTPURLResponse(url: url, statusCode: 206, httpVersion: nil, headerFields: fields)!)
    }
}

final class HTTPByteSourceTests: XCTestCase {
    func testDecoderRedirectRequiresHTTPSAndNoCredentialsOrCustomHeaders() async throws {
        let original = URL(string: "https://example.invalid/play")!
        for (address, headers, allowed) in [
            ("https://cdn.invalid/movie.mkv", [String: String](), true),
            ("https://cdn.invalid/movie.mkv", ["Referer": "example"], false),
            ("http://cdn.invalid/movie.mkv", [:], false),
            ("https://user@cdn.invalid/movie.mkv", [:], false)
        ] {
            let destination = try XCTUnwrap(URL(string: address))
            let transport = RangeServingTransport(bytes: [1, 2], redirectedTo: destination)
            let input = HTTPByteSource(url: original, headers: headers, transport: transport)
            _ = try await input.read(0..<1)
            let redirect = await input.decoderRedirect()
            let size = await input.advertisedLength
            XCTAssertEqual(redirect, allowed ? destination : nil)
            XCTAssertEqual(size, 2)
        }
    }

    /// Answers so many requests at once and leaves the rest without a word, as some file hosts do.
    private actor FewAtOnce: HTTPTransport {
        let bytes: [UInt8]
        let limit: Int
        private var serving = 0
        private(set) var ignored = 0
        private(set) var asked = 0

        init(bytes: [UInt8], limit: Int) { self.bytes = bytes; self.limit = limit }

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            asked += 1
            guard serving < limit else {
                ignored += 1
                try await Task.sleep(nanoseconds: UInt64(request.timeoutInterval * 1e9))
                throw FlowError.timedOut
            }
            serving += 1
            defer { serving -= 1 }
            try await Task.sleep(nanoseconds: 20_000_000)
            return try await RangeServingTransport(bytes: bytes).send(request)
        }
    }

    /// Asking for more than the server serves used to leave the film standing for half a minute, again and again.
    func testAServerThatServesFewAtOnceIsAskedForFewer() async throws {
        let megabyte = Int(HTTPByteSource.parallelChunk)
        let bytes = (0..<(24 * megabyte)).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 >> 12) }
        let transport = FewAtOnce(bytes: bytes, limit: 3)
        let source = HTTPByteSource(url: URL(string: "https://example.invalid/movie.mkv")!, transport: transport, headSize: 16, patience: 0.2)
        _ = try await source.read(0..<16)
        func pieces(_ numbers: Range<Int>) async throws {
            try await withThrowingTaskGroup(of: Bool.self) { group in
                for index in numbers {
                    let range = (index * 4 * megabyte)..<((index + 1) * 4 * megabyte)
                    group.addTask { try await source.read(Int64(range.lowerBound)..<Int64(range.upperBound)) == Array(bytes[range]) }
                }
                for try await isRight in group { XCTAssertTrue(isRight) }
            }
        }
        try await pieces(0..<3)
        let allowed = await source.allowed, before = await transport.ignored
        XCTAssertLessThanOrEqual(allowed, 3)
        XCTAssertGreaterThan(before, 0)
        try await pieces(3..<6)
        let after = await transport.ignored
        XCTAssertEqual(after, before, "nothing more is asked for than the server serves")
    }

    /// With most connections busy a read goes out in two parts, not in four of which two would wait their turn.
    func testAReadIsSplitIntoAsManyPartsAsThereAreConnectionsFor() async throws {
        let megabyte = Int(HTTPByteSource.parallelChunk)
        let bytes = [UInt8](repeating: 7, count: 12 * megabyte)
        let transport = FewAtOnce(bytes: bytes, limit: 6)
        let source = HTTPByteSource(url: URL(string: "https://example.invalid/movie.mkv")!, transport: transport, headSize: 16)
        _ = try await source.read(0..<16)
        async let index = source.read(Int64(8 * megabyte)..<Int64(12 * megabyte))
        while await transport.asked < 5 { await Task.yield() }
        async let opening = source.read(Int64(4 * megabyte)..<Int64(8 * megabyte))
        let sizes = try await [index.count, opening.count]
        XCTAssertEqual(sizes, [4 * megabyte, 4 * megabyte])
        let asked = await transport.asked
        XCTAssertEqual(asked, 1 + 4 + 2)
    }

    private actor RecordedRanges: HTTPTransport {
        let bytes: [UInt8]
        var requests: [String] = []

        init(bytes: [UInt8]) { self.bytes = bytes }

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            requests.append(request.value(forHTTPHeaderField: "Range") ?? "")
            return try await RangeServingTransport(bytes: bytes).send(request)
        }
    }

    func testPrefetchServesTheOpeningAndSavedSegmentsWithoutAnotherRequest() async throws {
        let bytes = [UInt8](try Data(contentsOf: MatroskaTests.fixture("avc-aac-srt")))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = MatroskaHeaderCache(directory: directory)
        let header = try await MatroskaReader.readHeader(MemoryByteSource(bytes))
        let track = try XCTUnwrap(header.tracks.first { $0.kind == .video })
        let plan = try MatroskaRemuxer.plan(header: header, anchorTrack: track.number,
                                            target: MatroskaRemuxer.segmentLength(header: header))
        XCTAssertGreaterThanOrEqual(plan.count, 3)
        for position in [0.0, 3.0] {
            let transport = RecordedRanges(bytes: bytes)
            let input = HTTPByteSource(url: URL(string: "https://example.invalid/movie.mkv")!, transport: transport, headSize: 4096)
            try await MatroskaRemuxer.prefetchOpening(input, headerProbeSize: 4096, cache: cache, resumeAt: position)
            let before = await transport.requests
            let index = MatroskaRemuxer.resumeIndex(in: plan, seconds: position) ?? 0
            XCTAssertEqual(index, position == 0 ? 0 : 1)
            for segment in plan.dropFirst(index).prefix(2) {
                let part = try await input.read(segment.byteStart..<segment.byteEnd)
                XCTAssertEqual(part, Array(bytes[Int(segment.byteStart)..<Int(segment.byteEnd)]))
            }
            let after = await transport.requests
            XCTAssertEqual(after, before)
        }
        await cache.clear()
        let cleared = await cache.header(for: MatroskaHeaderCache.key(head: Array(bytes.prefix(4096)), length: Int64(bytes.count)))
        XCTAssertNil(cleared)
    }

    /// Play pressed while the index is still on its way: the player waits for that answer, even though whoever asked has left.
    func testIndexAlreadyOnItsWayIsNotAskedForAgain() async throws {
        actor Held: HTTPTransport {
            let bytes: [UInt8]
            private(set) var tails = 0
            private var gate: CheckedContinuation<Void, Never>?
            private var isOpen = false
            init(bytes: [UInt8]) { self.bytes = bytes }
            func open() { isOpen = true; gate?.resume(); gate = nil }
            func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
                if request.value(forHTTPHeaderField: "Range") == "bytes=100-119" {
                    tails += 1
                    if !isOpen { await withCheckedContinuation { gate = $0 } }
                    try Task.checkCancellation()
                }
                return try await RangeServingTransport(bytes: bytes).send(request)
            }
        }
        let bytes = Array(UInt8(0)...UInt8(127))
        let transport = Held(bytes: bytes)
        let source = HTTPByteSource(url: URL(string: "https://example.invalid/movie.mkv")!, transport: transport, headSize: 32)
        _ = try await source.length()
        let ahead = Task { try await source.readIndex(100..<120) }
        while await transport.tails == 0 { await Task.yield() }
        ahead.cancel()
        let player = Task { try await source.readIndex(100..<120) }
        for _ in 0..<50 { await Task.yield() }
        await transport.open()
        let index = try await player.value
        XCTAssertEqual(index, Array(bytes[100..<120]))
        let asked = await transport.tails
        XCTAssertEqual(asked, 1)
    }

    /// Holds back every answer for one range until it is let through.
    private actor HeldRange: HTTPTransport {
        let bytes: [UInt8]
        let held: String
        private(set) var requests: [String] = []
        private var gate: CheckedContinuation<Void, Never>?
        private var isOpen = false
        init(bytes: [UInt8], held: String) { self.bytes = bytes; self.held = held }
        func open() { isOpen = true; gate?.resume(); gate = nil }
        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let range = request.value(forHTTPHeaderField: "Range") ?? ""
            requests.append(range)
            if range == held, !isOpen { await withCheckedContinuation { gate = $0 } }
            try Task.checkCancellation()
            return try await RangeServingTransport(bytes: bytes).send(request)
        }
    }

    /// Play pressed while the viewer's place is still coming in: the player goes on with it, and nothing is asked for twice.
    func testASavedPlaceOnItsWayIsCarriedOnWith() async throws {
        let bytes = Array(UInt8(0)...UInt8(127))
        let transport = HeldRange(bytes: bytes, held: "bytes=80-107")
        let source = HTTPByteSource(url: URL(string: "https://example.invalid/movie.mkv")!, transport: transport, headSize: 16)
        _ = try await source.length()
        let ahead = Task { try await source.warmResume(80..<108) }
        while await transport.requests.count < 2 { await Task.yield() }
        ahead.cancel()
        let player = Task { try await source.read(88..<120) }
        for _ in 0..<50 { await Task.yield() }
        await transport.open()
        let read = try await player.value
        XCTAssertEqual(read, Array(bytes[88..<120]))
        let requests = await transport.requests
        XCTAssertEqual(requests, ["bytes=0-15", "bytes=80-107", "bytes=108-119"])
    }

    /// A place that begins inside what is held of the opening is read to its end without waiting for itself.
    func testASavedPlaceThatOverlapsTheOpeningIsRead() async throws {
        let bytes = Array(UInt8(0)...UInt8(127))
        let transport = RecordedRanges(bytes: bytes)
        let source = HTTPByteSource(url: URL(string: "https://example.invalid/movie.mkv")!, transport: transport, headSize: 32)
        _ = try await source.length()
        try await source.warmResume(24..<60)
        let read = try await source.read(24..<60)
        XCTAssertEqual(read, Array(bytes[24..<60]))
        let requests = await transport.requests
        XCTAssertEqual(requests, ["bytes=0-31", "bytes=32-59"])
    }

    /// More of the opening wanted while a first stretch is on its way, and a piece of it read by the player meanwhile.
    func testTheRestOfAnOpeningOnItsWayIsAllThatIsSentFor() async throws {
        let bytes = Array(UInt8(0)...UInt8(127))
        let transport = HeldRange(bytes: bytes, held: "bytes=40-59")
        let source = HTTPByteSource(url: URL(string: "https://example.invalid/movie.mkv")!, transport: transport, headSize: 16)
        _ = try await source.length()
        let guess = Task { try await source.readOpeningCluster(40..<60) }
        while await transport.requests.count < 2 { await Task.yield() }
        let exact = Task { try await source.readOpeningCluster(40..<90) }
        while await transport.requests.count < 3 { await Task.yield() }
        let player = Task { try await source.read(50..<80) }
        for _ in 0..<50 { await Task.yield() }
        await transport.open()
        let first = try await guess.value, whole = try await exact.value, piece = try await player.value
        XCTAssertEqual(first, Array(bytes[40..<60]))
        XCTAssertEqual(whole, Array(bytes[40..<90]))
        XCTAssertEqual(piece, Array(bytes[50..<80]))
        // A part from inside what is held doesn't take its place.
        _ = try await source.readOpeningCluster(60..<100)
        let again = try await source.read(40..<100)
        XCTAssertEqual(again, Array(bytes[40..<100]))
        let requests = await transport.requests
        XCTAssertEqual(requests, ["bytes=0-15", "bytes=40-59", "bytes=60-89", "bytes=90-99"])
    }

    func testAPlaceNobodyWantsAnyMoreIsLetGo() async throws {
        let bytes = Array(UInt8(0)...UInt8(127))
        let transport = HeldRange(bytes: bytes, held: "bytes=80-107")
        let source = HTTPByteSource(url: URL(string: "https://example.invalid/movie.mkv")!, transport: transport, headSize: 16)
        _ = try await source.length()
        let ahead = Task { try await source.warmResume(80..<108) }
        while await transport.requests.count < 2 { await Task.yield() }
        await source.letGo()
        await transport.open()
        do { try await ahead.value; XCTFail("the read was cancelled") } catch {}
        // It can still be read afterwards.
        let read = try await source.read(80..<108)
        XCTAssertEqual(read, Array(bytes[80..<108]))
    }

    /// A file opened before is known by its link, so its place is asked for while the server is still answering the first request.
    func testAKnownFilesPlaceIsAskedForBeforeTheServerHasAnswered() async throws {
        let bytes = [UInt8](try Data(contentsOf: MatroskaTests.fixture("avc-aac-srt")))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let link = URL(string: "https://example.invalid/movie.mkv?key=secret")!
        let first = HTTPByteSource(url: link, transport: RangeServingTransport(bytes: bytes), headSize: 4096)
        try await MatroskaRemuxer.prefetchOpening(first, headerProbeSize: 4096, cache: MatroskaHeaderCache(directory: directory), indexOnly: true)
        let kept = try String(decoding: Data(contentsOf: directory.appendingPathComponent("links")), as: UTF8.self)
        XCTAssertFalse(kept.contains("secret") || kept.contains("example"), "a link is only kept as a hash")

        // Another launch of the app: only what is on disk.
        let cache = MatroskaHeaderCache(directory: directory)
        let transport = HeldRange(bytes: bytes, held: "bytes=0-4095")
        let source = HTTPByteSource(url: link, transport: transport, headSize: 4096)
        let opening = Task { try await MatroskaRemuxer.prefetchOpening(source, headerProbeSize: 4096, cache: cache, resumeAt: 3) }
        while await transport.requests.isEmpty { await Task.yield() }
        await MatroskaRemuxer.prefetchKnownPlace(source, cache: cache, resumeAt: 3)
        let early = await transport.requests
        XCTAssertEqual(early.count, 2)
        await transport.open()
        try await opening.value
        let all = await transport.requests
        XCTAssertEqual(Set(all).count, all.count, "nothing is fetched twice")

        // An unknown link has no place to ask for.
        let stranger = RecordedRanges(bytes: bytes)
        await MatroskaRemuxer.prefetchKnownPlace(HTTPByteSource(url: URL(string: "https://example.invalid/other.mkv")!, transport: stranger, headSize: 4096),
                                                 cache: cache, resumeAt: 3)
        let asked = await stranger.requests
        XCTAssertTrue(asked.isEmpty)
    }

    /// Fonts before the film take a trip to jump over. The index is asked for alongside, not after it.
    func testTheIndexIsAskedForWhileFontsAreJumpedOver() async throws {
        let sample = [UInt8](try Data(contentsOf: MatroskaTests.fixture("avc-aac-srt")))
        let plain = try await MatroskaReader.readHeader(MemoryByteSource(sample))
        let (bytes, added) = try MatroskaAttachmentTests.withFonts(sample, header: plain)
        let jump = Int(try XCTUnwrap(plain.firstClusterPosition)) + added
        // The index is the last thing in the file.
        let index = try XCTUnwrap(bytes.indices.last { bytes[$0...].starts(with: [0x1C, 0x53, 0xBB, 0x6B]) })
        let transport = HeldRange(bytes: bytes, held: "bytes=\(jump)-\(jump + 1023)")
        let source = HTTPByteSource(url: URL(string: "https://example.invalid/movie.mkv")!, transport: transport, headSize: 1024)
        let reading = Task { try await MatroskaReader.readHeader(source, probeSize: 1024) }
        for _ in 0..<2000 where await transport.requests.count < 3 { try await Task.sleep(nanoseconds: 1_000_000) }
        let early = await transport.requests
        XCTAssertEqual(Set(early.dropFirst()), ["bytes=\(jump)-\(jump + 1023)", "bytes=\(index)-\(bytes.count - 1)"],
                       "the whole index, up to the end of the file, before the jump is answered")
        await transport.open()
        let header = try await reading.value
        XCTAssertEqual(header.cues.count, plain.cues.count)
        XCTAssertEqual(header.firstClusterPosition, Int64(jump))
        let all = await transport.requests
        XCTAssertEqual(all.count, 3, "nothing is asked for again")
    }

    /// Played from its beginning, a file's first piece comes with what describes its tracks, not on a trip of its own.
    func testAFilmFromItsBeginningHasItsFirstPieceOnceItIsOpen() async throws {
        let bytes = [UInt8](try Data(contentsOf: MatroskaTests.fixture("avc-aac-srt")))
        for fromStart in [true, false] {
            let transport = RecordedRanges(bytes: bytes)
            let source = HTTPByteSource(url: URL(string: "https://example.invalid/movie.mkv")!, transport: transport, headSize: 1024)
            let remuxer = try await MatroskaRemuxer.open(source, headerProbeSize: 1024, clusterProbeSize: 1024, fromStart: fromStart)
            let first = try XCTUnwrap(remuxer.segments.first), video = try XCTUnwrap(remuxer.video)
            let before = await transport.requests.count
            let piece = try await remuxer.mediaSegment(track: video.id, index: 0)
            XCTAssertNotNil(piece)
            // Later pieces are read ahead. Only a request that starts inside the first one was a trip for it.
            let trips = await transport.requests.dropFirst(before).compactMap { Int64($0.dropFirst(6).prefix { $0 != "-" }) }
            XCTAssertEqual(trips.contains { (first.byteStart..<first.byteEnd).contains($0) }, !fromStart)
        }
    }

    func testOpeningSegmentReusesCachedHeaderBytes() async throws {
        let bytes = Array(UInt8(0)...UInt8(127))
        let transport = RecordedRanges(bytes: bytes)
        let source = HTTPByteSource(url: URL(string: "https://example.invalid/movie.mkv")!, transport: transport, headSize: 32)
        let header = try await source.read(0..<8)
        let segment = try await source.read(12..<60)
        let requests = await transport.requests
        XCTAssertEqual(header, Array(bytes[0..<8]))
        XCTAssertEqual(segment, Array(bytes[12..<60]))
        XCTAssertEqual(requests, ["bytes=0-31", "bytes=32-59"])
    }

    func testOpeningClusterAtHeaderBoundaryIsReusedByFirstSegment() async throws {
        let bytes = Array(UInt8(0)...UInt8(127))
        let transport = RecordedRanges(bytes: bytes)
        let source = HTTPByteSource(url: URL(string: "https://example.invalid/movie.mkv")!, transport: transport, headSize: 32)
        _ = try await source.length()
        let probe = try await source.readOpeningCluster(32..<60)
        let segment = try await source.read(32..<80)
        let requests = await transport.requests
        XCTAssertEqual(probe, Array(bytes[32..<60]))
        XCTAssertEqual(segment, Array(bytes[32..<80]))
        XCTAssertEqual(requests, ["bytes=0-31", "bytes=32-59", "bytes=60-79"])
    }

    func testResumeProbeSurvivesCodecProbeAndReadsOnlyMissingBytes() async throws {
        let bytes = Array(UInt8(0)...UInt8(127))
        let transport = RecordedRanges(bytes: bytes)
        let source = HTTPByteSource(url: URL(string: "https://example.invalid/movie.mkv")!, transport: transport, headSize: 16)
        _ = try await source.length()
        try await source.warmResume(80..<108)
        _ = try await source.readOpeningCluster(32..<48)
        let data = try await source.read(88..<120)
        let requests = await transport.requests
        XCTAssertEqual(data, Array(bytes[88..<120]))
        XCTAssertEqual(requests, ["bytes=0-15", "bytes=80-107", "bytes=32-47", "bytes=108-119"])
    }

    func testTheSegmentAfterTheSavedPlaceJoinsWhatIsHeld() async throws {
        let bytes = Array(UInt8(0)...UInt8(127))
        let transport = RecordedRanges(bytes: bytes)
        let source = HTTPByteSource(url: URL(string: "https://example.invalid/movie.mkv")!, transport: transport, headSize: 16)
        _ = try await source.length()
        try await source.warmResume(60..<80)
        try await source.warmResume(80..<100)
        let both = try await source.read(64..<100)
        let second = try await source.read(80..<100)
        XCTAssertEqual(both, Array(bytes[64..<100]))
        XCTAssertEqual(second, Array(bytes[80..<100]))
        let requests = await transport.requests
        XCTAssertEqual(requests, ["bytes=0-15", "bytes=60-79", "bytes=80-99"], "nothing is fetched twice")
    }

    func testResumeProbeUsesTheSegmentContainingTheSavedTime() {
        let segments = [
            MatroskaRemuxer.Segment(index: 0, start: 0, end: 2_000_000_000, byteStart: 100, byteEnd: 200),
            MatroskaRemuxer.Segment(index: 1, start: 2_000_000_000, end: 5_000_000_000, byteStart: 200, byteEnd: 400)
        ]
        XCTAssertEqual(MatroskaRemuxer.resumeIndex(in: segments, seconds: 1.99), 0)
        XCTAssertEqual(MatroskaRemuxer.resumeIndex(in: segments, seconds: 2), 1)
        for time in [0.0, -1, 5, .nan, .infinity] {
            XCTAssertNil(MatroskaRemuxer.resumeIndex(in: segments, seconds: time))
        }
    }

    func testOpeningClusterAfterAttachmentsStaysCachedAcrossTheSmallerPlaybackProbe() async throws {
        let bytes = Array(UInt8(0)...UInt8(127))
        let transport = RecordedRanges(bytes: bytes)
        let source = HTTPByteSource(url: URL(string: "https://example.invalid/movie.mkv")!, transport: transport, headSize: 16)
        _ = try await source.length()
        _ = try await source.readOpeningCluster(40..<100)
        _ = try await source.readOpeningCluster(40..<56)
        let firstSegment = try await source.read(40..<112)
        let requests = await transport.requests
        XCTAssertEqual(firstSegment, Array(bytes[40..<112]))
        XCTAssertEqual(requests, ["bytes=0-15", "bytes=40-99", "bytes=100-111"])
    }

    func testLargeCueIndexFitsInOneRequestWithTheNextIndexedPosition() async throws {
        let offset: Int64 = 64
        let payloadSize = 3 * 1024 * 1024
        let elementHeader: [UInt8] = [0x1c, 0x53, 0xbb, 0x6b, 0x10, 0x30, 0x00, 0x00]
        let span = Int64(elementHeader.count + payloadSize)
        let bytes = [UInt8](repeating: 0, count: Int(offset)) + elementHeader + [UInt8](repeating: 0, count: payloadSize)
        let transport = RecordedRanges(bytes: bytes)
        let source = HTTPByteSource(url: URL(string: "https://example.invalid/movie.mkv")!, transport: transport, headSize: 32)

        let cues = try await MatroskaReader.readTopLevel(source, at: offset, expecting: 0x1c53bb6b, indexedSpan: span)
        let requests = await transport.requests
        XCTAssertEqual(cues?.bytes.count, Int(span))
        XCTAssertEqual(requests, ["bytes=\(offset)-\(offset + span - 1)"])
    }

    func testRemuxesOverRangeRequests() async throws {
        let bytes = [UInt8](try Data(contentsOf: MatroskaTests.fixture("avc-aac-srt")))
        let source = HTTPByteSource(url: URL(string: "https://example.invalid/movie.mkv")!, transport: RangeServingTransport(bytes: bytes))
        let length = try await source.length()
        XCTAssertEqual(length, Int64(bytes.count))
        let remuxer = try await MatroskaRemuxer.open(source, targetSegment: 2)
        let fragment = try await remuxer.mediaSegment(track: 1, index: 1)
        XCTAssertGreaterThan(RemuxTests.sampleCount(fragment ?? []), 0)
        XCTAssertEqual(HTTPByteSource.total(from: "bytes 0-1/146515"), 146515)
    }

    func testServerThatCapsRangeResponses() async throws {
        let bytes = [UInt8](try Data(contentsOf: MatroskaTests.fixture("avc-aac-srt")))
        let source = HTTPByteSource(url: URL(string: "https://example.invalid/movie.mkv")!, transport: RangeServingTransport(bytes: bytes, cap: 10_000), headSize: 1024)
        let remuxer = try await MatroskaRemuxer.open(source, targetSegment: 2)
        let read = try await source.read(20_000..<70_000)
        XCTAssertEqual(read, Array(bytes[20_000..<70_000]))
        let fragment = try await remuxer.mediaSegment(track: 1, index: 1)
        XCTAssertGreaterThan(RemuxTests.sampleCount(fragment ?? []), 0)
    }

    func testSeekRejectsARepeatedOrTruncatedRange() async throws {
        let url = URL(string: "https://example.invalid/movie.mkv")!
        for (status, header, body) in [(206, "bytes 0-3/100", "abcd"), (206, "bytes 20-23/100", "ab"), (416, "bytes */100", "")] {
            let transport = StubTransport().on(nil, "/movie.mkv") { request in
                if request.value(forHTTPHeaderField: "Range") == "bytes=0-3" {
                    return (206, Data("abcd".utf8), ["Content-Range": "bytes 0-3/100"])
                }
                return (status, Data(body.utf8), ["Content-Range": header])
            }
            let source = HTTPByteSource(url: url, transport: transport, headSize: 4)
            _ = try await source.length()
            do {
                _ = try await source.read(20..<24)
                XCTFail("Accepted invalid range response \(status) \(header)")
            } catch is MatroskaError {}
        }
    }

    func testServerWithoutRangesCantSeek() async throws {
        let bytes = [UInt8](try Data(contentsOf: MatroskaTests.fixture("avc-aac-srt")))
        let source = HTTPByteSource(url: URL(string: "https://example.invalid/movie.mkv")!, transport: RangeServingTransport(bytes: bytes, honoursRange: false), headSize: 1024)
        do {
            _ = try await source.read(1000..<2000)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? MatroskaError, .unsupported("this server doesn't support seeking (no range requests)"))
        }
    }
}

/// Runs only when FLOW_REMUX_SAMPLE points at a file: remuxes it into FLOW_REMUX_OUT for inspection.
final class RemuxSampleTests: XCTestCase {
    func testRemuxSampleFile() async throws {
        guard let path = ProcessInfo.processInfo.environment["FLOW_REMUX_SAMPLE"] else { throw XCTSkip("no sample") }
        let remuxer = try await MatroskaRemuxer.open(FileByteSource(url: URL(fileURLWithPath: path)))
        print("video:", remuxer.video?.codecString ?? "-", "audio:", remuxer.audio.map(\.label), "subs:", remuxer.subtitles.map(\.label),
              "skipped:", remuxer.skipped.map(\.reason), "segments:", remuxer.segments.count, "delay:", remuxer.presentationDelay)
        try await RemuxTests.dump(remuxer, to: RemuxTests.outputRoot.appendingPathComponent("sample"))
        if let pgs = remuxer.bitmapSubtitles.first {
            await remuxer.selectBitmapSubtitle(pgs.id)
            for s in remuxer.segments { _ = try await remuxer.mediaSegment(track: remuxer.video!.id, index: s.index) }
            for t in [1.0, 3.0, 7.0, 11.9] {
                let cue = await remuxer.bitmapSubtitle(at: t)
                print("pgs at", t, ":", cue.map { "start \($0.start) end \($0.end ?? -1) forced \($0.isForced) objects \($0.objects.map { "\($0.width)x\($0.height)@\($0.x),\($0.y)" })" } ?? "none")
            }
        }
    }
}

/// Runs only when FLOW_REMUX_URL is set: remuxes a remote MKV over range requests and times it.
final class RemoteRemuxTests: XCTestCase {
    func testRemoteFile() async throws {
        guard let raw = ProcessInfo.processInfo.environment["FLOW_REMUX_URL"], let url = URL(string: raw) else { throw XCTSkip("no remote file") }
        let started = Date()
        let source = TimingSource(inner: HTTPByteSource(url: url))
        let remuxer = try await MatroskaRemuxer.open(source)
        for line in await source.log { print(line) }
        print(String(format: "opened in %.1fs", Date().timeIntervalSince(started)))
        print("duration:", remuxer.duration, "segments:", remuxer.segments.count, "delay(ns):", remuxer.presentationDelay)
        print("video:", remuxer.video.map { "\($0.codecString) \($0.source.width)x\($0.source.height) dv=\($0.source.dolbyVision != nil) transfer=\($0.source.colour?.transfer ?? -1)" } ?? "none")
        print("audio:", remuxer.audio.map { "\($0.label) [\($0.codecString)]" })
        print("subtitles:", remuxer.subtitles.map(\.label))
        print("skipped:", remuxer.skipped.map { "\($0.track.codecID): \($0.reason)" })
        print("chapters:", remuxer.header.chapters.count, "soundtrack playable:", remuxer.hasPlayableSoundtrack)
        let master = await remuxer.masterPlaylist()
        print(master)
        let out = RemuxTests.outputRoot.appendingPathComponent("remote")
        try? FileManager.default.removeItem(at: out)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        try Data(master.utf8).write(to: out.appendingPathComponent("master.m3u8"))
        if ProcessInfo.processInfo.environment["FLOW_REMUX_PGS"] != nil, let pgs = remuxer.bitmapSubtitles.first {
            print("bitmap tracks:", remuxer.bitmapSubtitles.map(\.label))
            await remuxer.selectBitmapSubtitle(pgs.id)
            let first = remuxer.segments.count / 3
            var seen = Set<Double>()
            for index in first..<(first + 12) {
                _ = try await remuxer.mediaSegment(track: remuxer.video!.id, index: index)
                let segment = remuxer.segments[index]
                var t = Double(segment.start) / 1e9
                while t < Double(segment.end) / 1e9 {
                    if let cue = await remuxer.bitmapSubtitle(at: t), !seen.contains(cue.start), let object = cue.objects.first {
                        seen.insert(cue.start)
                        let name = String(format: "cue-%.2f-%dx%d-at-%d-%d-of-%dx%d.rgba", cue.start, object.width, object.height, object.x, object.y, cue.canvasWidth, cue.canvasHeight)
                        try Data(cue.rgba(for: object)).write(to: out.appendingPathComponent(name))
                        print("cue", String(format: "%.2f–%.2f", cue.start, cue.end ?? -1), "objects:", cue.objects.count, "forced:", cue.isForced)
                    }
                    t += 0.25
                }
            }
            print("picture subtitles decoded:", seen.count)
            return
        }
        let tracks = [remuxer.video?.id].compactMap { $0 } + remuxer.audio.prefix(1).map(\.id)
        for index in [0, remuxer.segments.count / 2] {
            for track in tracks {
                let t0 = Date()
                let bytes = try await remuxer.mediaSegment(track: track, index: index) ?? []
                print(String(format: "segment %d track %d: %.1f MB in %.1fs, %d samples", index, track, Double(bytes.count) / 1e6, Date().timeIntervalSince(t0), RemuxTests.sampleCount(bytes)))
                let dir = out.appendingPathComponent("\(track)")
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try Data(await remuxer.initSegment(track: track) ?? []).write(to: dir.appendingPathComponent("init.mp4"))
                try Data(bytes).write(to: dir.appendingPathComponent("\(index).m4s"))
            }
        }
    }
}

actor TimingSource: ByteSource {
    let inner: ByteSource
    var log: [String] = []
    init(inner: ByteSource) { self.inner = inner }
    func length() async throws -> Int64? {
        let t = Date(); let v = try await inner.length()
        log.append(String(format: "length %.2fs", Date().timeIntervalSince(t)))
        return v
    }
    func read(_ range: Range<Int64>) async throws -> [UInt8] {
        let t = Date(); let v = try await inner.read(range)
        log.append("read \(range.lowerBound)..+\(range.count) -> \(v.count) bytes " + String(format: "%.2fs", Date().timeIntervalSince(t)))
        return v
    }
}

final class SoundtrackTests: XCTestCase {
    /// A commentary track is never a stand-in for a soundtrack Apple devices can't decode.
    func testCommentaryAloneIsNotASoundtrack() async throws {
        let url = Bundle.module.url(forResource: "dts-commentary", withExtension: "mkv", subdirectory: "Resources")!
        let remuxer = try await MatroskaRemuxer.open(FileByteSource(url: url))
        XCTAssertEqual(remuxer.audio.map(\.codecString), ["ac-3"])
        XCTAssertTrue(remuxer.audio[0].source.isCommentary)
        XCTAssertEqual(remuxer.skipped.filter { $0.track.kind == .audio }.map(\.reason), ["DTS audio"])
        XCTAssertFalse(remuxer.hasPlayableSoundtrack)

        let sample = try await MatroskaRemuxer.open(FileByteSource(url: MatroskaTests.fixture("hevc-eac3-ac3")))
        XCTAssertTrue(sample.hasPlayableSoundtrack)
    }
}

final class PrefetchTests: XCTestCase {
    actor RecordingSource: ByteSource {
        let inner: FileByteSource
        var ranges: [Range<Int64>] = []
        var heldRange: Range<Int64>?
        var heldRead: CheckedContinuation<Void, Never>?
        init(_ inner: FileByteSource) { self.inner = inner }
        func length() async throws -> Int64? { try await inner.length() }
        func hold(_ range: Range<Int64>) { heldRange = range }
        func release() {
            heldRange = nil
            heldRead?.resume()
            heldRead = nil
        }
        func read(_ range: Range<Int64>) async throws -> [UInt8] {
            ranges.append(range)
            if range == heldRange {
                await withCheckedContinuation { heldRead = $0 }
            }
            return try await inner.read(range)
        }
    }

    /// A film can open on more picture than the first read holds. Its Dolby sound was then left out, and the film with it went to
    /// the other player.
    func testTheFirstSoundIsLookedForFurtherIn() async throws {
        let file = FileByteSource(url: MatroskaTests.fixture("hevc-eac3-ac3"))
        let usual = try await MatroskaRemuxer.open(file)
        let late = try await MatroskaRemuxer.open(file, clusterProbeSize: 64)
        XCTAssertEqual(usual.audio.map(\.codecString), ["ec-3", "ac-3"])
        XCTAssertEqual(late.audio.map(\.codecString), usual.audio.map(\.codecString))
        XCTAssertEqual(late.presentationDelay, usual.presentationDelay)
    }

    /// A picture this device can't show goes to the other player from the list of tracks alone. The index, at the far end of the
    /// file, took seconds to fetch from a distant server for nothing.
    func testAPictureItCannotShowIsTurnedDownBeforeTheIndexIsRead() async throws {
        let file = FileByteSource(url: MatroskaTests.fixture("avc-aac-srt"))
        let whole = RecordingSource(file)
        _ = try await MatroskaRemuxer.open(whole, headerProbeSize: 4096, canShow: { _, _ in true })
        let source = RecordingSource(file)
        do {
            _ = try await MatroskaRemuxer.open(source, headerProbeSize: 4096, canShow: { id, codec in
                XCTAssertEqual(id, "V_MPEG4/ISO/AVC")
                XCTAssertTrue(codec.hasPrefix("avc1."))
                return false
            })
            XCTFail("a picture that can't be shown was opened")
        } catch MatroskaError.unsupported {}
        let needed = await whole.ranges, asked = await source.ranges
        XCTAssertLessThan(asked.count, needed.count)
        XCTAssertLessThan(asked.map(\.upperBound).max() ?? 0, needed.map(\.upperBound).max() ?? 0)
    }

    func testReadsNextSegmentBeforeCurrentReadFinishes() async throws {
        let source = RecordingSource(FileByteSource(url: MatroskaTests.fixture("avc-aac-srt")))
        let remuxer = try await MatroskaRemuxer.open(source, targetSegment: 2)
        let first = remuxer.segments[0]
        let next = remuxer.segments[1]
        let nextRange = next.byteStart..<next.byteEnd
        let following = remuxer.segments[2]
        let followingRange = following.byteStart..<following.byteEnd
        await source.hold(first.byteStart..<first.byteEnd)
        async let fragment = remuxer.mediaSegment(track: 1, index: 0)
        for _ in 0..<100 {
            if await source.ranges.contains(nextRange), await source.ranges.contains(followingRange) { break }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        let fetched = await source.ranges.contains(nextRange)
        await source.release()
        XCTAssertTrue(fetched)
        let fetchedFollowing = await source.ranges.contains(followingRange)
        XCTAssertTrue(fetchedFollowing)
        _ = try await fragment
        _ = try await remuxer.mediaSegment(track: 1, index: 1)
        let fetches = await source.ranges.filter { $0 == nextRange }.count
        XCTAssertEqual(fetches, 1, "segment 1 is served from the prefetch, not fetched again")
    }
}

final class AbandonedReadTests: XCTestCase {
    /// Reads inside `slow` take for ever, unless they are cancelled.
    actor SlowSource: ByteSource {
        let inner: FileByteSource
        var slow: Range<Int64>?
        var started = 0, cancelled = 0
        init(_ inner: FileByteSource) { self.inner = inner }
        func length() async throws -> Int64? { try await inner.length() }
        func slow(_ range: Range<Int64>?) { slow = range }
        func read(_ range: Range<Int64>) async throws -> [UInt8] {
            if let slow, slow == range {
                started += 1
                do { try await Task.sleep(nanoseconds: 60_000_000_000) } catch { cancelled += 1; throw error }
            }
            return try await inner.read(range)
        }
    }

    private func wait(_ condition: () async -> Bool) async {
        for _ in 0..<200 {
            if await condition() { return }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    /// The built-in decoder has the film now, and the link to itself: nothing more is read, and what was asked for is dropped.
    func testAClosedRemuxerReadsNothingMore() async throws {
        let source = TimingSource(inner: FileByteSource(url: MatroskaTests.fixture("avc-aac-srt")))
        let remuxer = try await MatroskaRemuxer.open(source, targetSegment: 2)
        let video = try XCTUnwrap(remuxer.video)
        await remuxer.close()
        let before = await source.log.count
        let answer = try? await remuxer.respond(to: "\(video.id)/1.m4s")
        XCTAssertNil(answer)
        let after = await source.log.count
        XCTAssertEqual(after, before)
    }

    /// After a skip the segment left behind stops downloading, so the one the viewer wants doesn't wait behind it. A request
    /// the player only gave up on for being slow joins the same read when it asks again.
    func testASegmentSkippedPastStopsDownloading() async throws {
        let source = SlowSource(FileByteSource(url: MatroskaTests.fixture("avc-aac-srt")))
        let remuxer = try await MatroskaRemuxer.open(source, targetSegment: 1)
        let far = remuxer.segments.count - 1
        XCTAssertGreaterThan(far, 3)
        let first = remuxer.segments[0]
        await source.slow(first.byteStart..<first.byteEnd)

        let request = Task { try await remuxer.respond(to: "1/0.m4s") }
        await wait { await source.started == 1 }
        request.cancel()
        let again = Task { try await remuxer.respond(to: "1/0.m4s") }
        try await Task.sleep(nanoseconds: 100_000_000)
        var counts = await (source.started, source.cancelled)
        XCTAssertEqual(counts.0, 1, "asking again joins the read under way")
        XCTAssertEqual(counts.1, 0, "and doesn't lose it")

        again.cancel()
        let skippedTo = try await remuxer.respond(to: "1/\(far).m4s")
        XCTAssertNotNil(skippedTo)
        await wait { await source.cancelled == 1 }
        counts = await (source.started, source.cancelled)
        XCTAssertEqual(counts.1, 1, "the segment left behind is no longer read")

        await source.slow(nil)
        let back = try await remuxer.respond(to: "1/0.m4s")
        XCTAssertNotNil(back, "and can be asked for again")
    }
}

final class SegmentLengthTests: XCTestCase {
    func header(megabitsPerSecond: Double) -> MatroskaHeader {
        var h = MatroskaHeader(docType: "matroska", segmentDataStart: 100)
        let seconds = 7200.0
        h.duration = Int64(seconds * 1e9)
        h.segmentEnd = 100 + Int64(megabitsPerSecond * 1_000_000 / 8 * seconds)
        return h
    }

    func testHighBitrateFilesGetShorterSegments() {
        XCTAssertEqual(MatroskaRemuxer.segmentLength(header: header(megabitsPerSecond: 8)), 6)
        XCTAssertEqual(MatroskaRemuxer.segmentLength(header: header(megabitsPerSecond: 20)), 4)
        XCTAssertEqual(MatroskaRemuxer.segmentLength(header: header(megabitsPerSecond: 80)), 2)
        XCTAssertEqual(MatroskaRemuxer.segmentLength(header: MatroskaHeader(docType: "matroska", segmentDataStart: 0)), 6)
    }
}

final class AudioOrderTests: XCTestCase {
    func testPreferredLanguageLeads() async throws {
        let remuxer = try await MatroskaRemuxer.open(FileByteSource(url: MatroskaTests.fixture("hevc-eac3-ac3")), targetSegment: 2)
        let languages = remuxer.audio.map(\.language)
        XCTAssertEqual(languages.count, 2)
        let spanish = try await MatroskaRemuxer.open(FileByteSource(url: MatroskaTests.fixture("hevc-eac3-ac3")), targetSegment: 2, preferredAudioLanguage: "es")
        XCTAssertEqual(LanguageName.bcp47(spanish.audio[0].language), "es")
        let master = await spanish.masterPlaylist()
        let defaultLine = master.split(separator: "\n").first { $0.contains("TYPE=AUDIO") && $0.contains("DEFAULT=YES") } ?? ""
        XCTAssertTrue(defaultLine.contains("LANGUAGE=\"es\""), String(defaultLine))
    }
}

final class TrickPlayTests: XCTestCase {
    func testDumpFixtures() async throws {
        guard ProcessInfo.processInfo.environment["FLOW_REMUX_OUT"] != nil else { throw XCTSkip("set FLOW_REMUX_OUT to inspect output") }
        for name in ["hevc-eac3-ac3", "avc-aac-srt"] {
            let remuxer = try await MatroskaRemuxer.open(FileByteSource(url: MatroskaTests.fixture(name)), targetSegment: 2)
            try await RemuxTests.dump(remuxer, to: RemuxTests.outputRoot.appendingPathComponent(name))
        }
    }

    func testIFramePlaylistServesSingleKeyframes() async throws {
        let remuxer = try await MatroskaRemuxer.open(FileByteSource(url: MatroskaTests.fixture("hevc-eac3-ac3")), targetSegment: 2)
        let frames = remuxer.trickPlayFrames
        XCTAssertGreaterThanOrEqual(frames.count, 2)
        let master = await remuxer.masterPlaylist()
        XCTAssertTrue(master.contains("#EXT-X-I-FRAME-STREAM-INF:"), master)
        let maybePlaylist = await remuxer.iframePlaylist()
        let playlist = try XCTUnwrap(maybePlaylist)
        XCTAssertTrue(playlist.contains("#EXT-X-I-FRAMES-ONLY"))
        XCTAssertEqual(playlist.components(separatedBy: "#EXTINF").count - 1, frames.count)
        for i in frames.indices {
            let maybeFragment = try await remuxer.iframeSegment(index: i)
            let fragment = try XCTUnwrap(maybeFragment)
            XCTAssertEqual(RemuxTests.sampleCount(fragment), 1)
        }
        let nothing = try await remuxer.iframeSegment(index: frames.count)
        XCTAssertNil(nothing)
    }

    func testCutOffKeyframeIsReadAgainInFull() {
        // A cluster (unknown children) whose second child, a 300-byte SimpleBlock, is cut off at 100 bytes.
        let child1: [UInt8] = [0xE7, 0x81, 0x00]
        let child2: [UInt8] = [0xA3, 0x41, 0x2C] + [UInt8](repeating: 0, count: 300)
        let body = child1 + child2
        let cluster: [UInt8] = [0x1F, 0x43, 0xB6, 0x75, 0x40 | UInt8(body.count >> 8), UInt8(body.count & 0xFF)]
        let full = cluster + body
        let cut = Array(full.prefix(100))
        XCTAssertEqual(MatroskaRemuxer.firstIncompleteChildEnd(cut), full.count)
        XCTAssertNil(MatroskaRemuxer.firstIncompleteChildEnd(full))
    }
}

final class PreviewFrameTests: XCTestCase {
    func testPreviewFrameIsTheKeyframeBefore() async throws {
        let remuxer = try await MatroskaRemuxer.open(FileByteSource(url: MatroskaTests.fixture("avc-aac-srt")), targetSegment: 2)
        let frames = remuxer.trickPlayFrames
        XCTAssertGreaterThanOrEqual(frames.count, 2)
        let late = Double(frames[1].time) / 1e9 + 0.5
        XCTAssertEqual(remuxer.trickPlayIndex(at: late), 1)
        XCTAssertEqual(remuxer.trickPlayIndex(at: 0), 0)
        let frame = try await remuxer.previewFrame(at: late)
        XCTAssertEqual(frame?.time ?? -1, Double(frames[1].time) / 1e9, accuracy: 0.05)
        // Length-prefixed NAL units: the first unit's length fits inside the picture.
        let data = try XCTUnwrap(frame?.data)
        let first = Int(data[0]) << 24 | Int(data[1]) << 16 | Int(data[2]) << 8 | Int(data[3])
        XCTAssertLessThanOrEqual(first + 4, data.count)
    }
}

final class SubtitleTextTests: XCTestCase {
    func testASSFormattingBecomesWebVTT() {
        XCTAssertEqual(SubtitleText.fromASSEvent(#"1,0,Default,,0,0,0,,{\i1}Whispering{\i0} loudly\Nnext line"#), "<i>Whispering</i> loudly\nnext line")
        XCTAssertEqual(SubtitleText.fromASSEvent(#"1,0,Default,,0,0,0,,{\b1\i1}Both"#), "<b><i>Both</i></b>")
        XCTAssertEqual(SubtitleText.fromASSEvent(#"1,0,Default,,0,0,0,,{\b1\i1}Both{\b0} italic"#), "<b><i>Both</i></b><i> italic</i>")
        XCTAssertEqual(SubtitleText.fromASSEvent(#"1,0,Default,,0,0,0,,{\pos(10,20)\fad(200,200)}Plain"#), "Plain")
        XCTAssertEqual(SubtitleText.fromASSEvent(#"1,0,Sign,,0,0,0,,{\p1}m 0 0 l 100 0 100 100 0 100{\p0}"#), "")
        XCTAssertEqual(SubtitleText.fromASSEvent(#"1,0,Default,,0,0,0,,Tom & Jerry <3"#), "Tom &amp; Jerry &lt;3")
    }

    func testSRTKeepsSimpleTagsAndEscapesTheRest() {
        XCTAssertEqual(SubtitleText.cleanSRT("<i>Hello</i> <font color=\"red\">there</font> & a --> b"), "<i>Hello</i> there &amp; a --&gt; b")
        XCTAssertEqual(SubtitleText.cleanSRT("<B>Loud</B>"), "<b>Loud</b>")
    }
}

final class SummaryTests: XCTestCase {
    func testVideoSummary() async throws {
        let hevc = try await MatroskaRemuxer.open(FileByteSource(url: MatroskaTests.fixture("hevc-eac3-ac3")), targetSegment: 2)
        let summary = try XCTUnwrap(hevc.videoSummary)
        XCTAssertTrue(summary.hasPrefix("HEVC · 160×90"), summary)
        XCTAssertTrue(summary.hasSuffix("HDR10") || summary.hasSuffix("PQ"), summary)
        let dts = try await MatroskaRemuxer.open(FileByteSource(url: MatroskaTests.fixture("dts-commentary")), targetSegment: 2)
        XCTAssertTrue(dts.skippedSummary.contains { $0.hasPrefix("DTS audio") }, "\(dts.skippedSummary)")
    }

    func testDolbyVisionNaming() {
        var t = MatroskaTrack(number: 1, kind: .video, codecID: "V_MPEGH/ISO/HEVC")
        t.dolbyVision = [1, 0, 8 << 1, 0, 1 << 4]
        XCTAssertEqual(MatroskaRemuxer.dynamicRange(t), "Dolby Vision 8.1")
        t.dolbyVision = [1, 0, 5 << 1, 0, 0]
        XCTAssertEqual(MatroskaRemuxer.dynamicRange(t), "Dolby Vision 5")
    }
}

final class AtmosTests: XCTestCase {
    /// An independent 5.1 E-AC-3 frame header whose addbsi flags Atmos with complexity 16.
    static func atmosFrame(mixingMetadata: Bool) -> [UInt8] {
        var w = BitWriter()
        w.write(0x0B77, 16)
        w.write(0, 2)        // strmtyp: independent
        w.write(0, 3)        // substreamid
        w.write(383, 11)     // frmsiz: 768 bytes
        w.write(0, 2)        // fscod: 48 kHz
        w.write(3, 2)        // numblkscod: 6 blocks
        w.write(7, 3)        // acmod: 3/2
        w.write(1, 1)        // lfeon
        w.write(16, 5)       // bsid
        w.write(27, 5)       // dialnorm
        w.write(0, 1)        // compre
        w.write(mixingMetadata ? 1 : 0, 1) // mixmdate
        if mixingMetadata {
            w.write(1, 2)    // dmixmod
            w.write(0b100100, 6) // ltrtcmixlev, lorocmixlev
            w.write(0b101101, 6) // ltrtsurmixlev, lorosurmixlev
            w.write(1, 1); w.write(10, 5) // lfemixlevcode, lfemixlevcod
            w.write(0, 1)    // pgmscle
            w.write(0, 1)    // extpgmscle
            w.write(3, 2); w.write(0, 5); w.write(0xABCD, 16) // mixdef 3 with two bytes of mixdata
            w.write(0, 1)    // frmmixcfginfoe
        }
        w.write(1, 1)        // infomdate
        w.write(0, 3); w.write(0, 1); w.write(1, 1) // bsmod, copyrightb, origbs
        w.write(0, 2)        // dsurexmod (acmod 7 is 3/2, so it has one)
        w.write(0, 1)        // audprodie
        w.write(0, 1)        // sourcefscod
        w.write(1, 1)        // addbsie
        w.write(1, 6)        // addbsil: two bytes
        w.write(1, 8)        // ...0000001: flag_ec3_extension_type_a
        w.write(16, 8)       // complexity_index_type_a
        var bytes = w.bytes
        bytes += [UInt8](repeating: 0, count: 768 - bytes.count)
        return bytes
    }

    func testAtmosIsDetectedAndSignalled() throws {
        for mixing in [false, true] {
            let frame = Self.atmosFrame(mixingMetadata: mixing)
            XCTAssertEqual(EAC3.parse(frame)?.atmosComplexity, 16, "mixing metadata: \(mixing)")
            XCTAssertTrue(EAC3.isAtmos(frame))
            let dec3 = try XCTUnwrap(EAC3.dec3(frame))
            XCTAssertEqual(dec3.count, 5 + 2, "header, one substream, then the Atmos extension")
            XCTAssertEqual(Array(dec3.suffix(2)), [0x01, 16])
        }
    }

    func testOrdinaryDolbyDigitalPlusIsNotAtmos() async throws {
        let remuxer = try await MatroskaRemuxer.open(FileByteSource(url: MatroskaTests.fixture("hevc-eac3-ac3")), targetSegment: 2)
        let eac3 = try XCTUnwrap(remuxer.audio.first { $0.codecString == "ec-3" })
        XCTAssertFalse(eac3.isAtmos)
        let master = await remuxer.masterPlaylist()
        XCTAssertFalse(master.contains("JOC"))
    }
}

final class OpusTests: XCTestCase {
    override func tearDown() { MatroskaRemuxer.audioDecoders = nil }

    /// AVPlayer won't play Opus through HLS, so Opus is decoded and handed over as FLAC; while decoding is off, it is reported, not played silently.
    func testOpusTracksAreSkippedWithAReasonWhileDecodingIsOff() async throws {
        MatroskaRemuxer.audioDecoders = nil
        let remuxer = try await MatroskaRemuxer.open(FileByteSource(url: MatroskaTests.fixture("opus")), targetSegment: 2)
        XCTAssertTrue(remuxer.audio.isEmpty)
        XCTAssertEqual(remuxer.skipped.map(\.reason), ["Opus audio", "Opus audio"])
        XCTAssertFalse(remuxer.hasPlayableSoundtrack, "the player says why instead of playing silence")
    }
}

final class ResyncTests: XCTestCase {
    func testSegmentStartingMidClusterResynchronises() throws {
        let bytes = [UInt8](try Data(contentsOf: MatroskaTests.fixture("avc-aac-srt")))
        // Find the second cluster and start reading a few bytes before it, as a sloppy cue would.
        let id: [UInt8] = [0x1F, 0x43, 0xB6, 0x75]
        var clusters: [Int] = []
        var i = 0
        while i + 4 <= bytes.count { if Array(bytes[i..<(i + 4)]) == id { clusters.append(i) }; i += 1 }
        XCTAssertGreaterThanOrEqual(clusters.count, 2)
        let sloppy = Array(bytes[(clusters[1] - 37)...])
        let header = MatroskaHeader(docType: "matroska", segmentDataStart: 0)
        XCTAssertTrue((try? MatroskaClusterParser.blocks(sloppy, timecodeScale: header.timecodeScale, tracks: [])).map(\.isEmpty) ?? true)
        let fixed = MatroskaRemuxer.fromFirstCluster(sloppy)
        XCTAssertEqual(Array(fixed.prefix(4)), id)
        XCTAssertFalse(try MatroskaClusterParser.blocks(fixed, timecodeScale: header.timecodeScale, tracks: []).isEmpty)
    }
}

final class DolbyVisionProfileTests: XCTestCase {
    // Core Media reads the colour from the HEVC parameter sets, so this runs where Core Media exists: the Apple
    // platforms the app ships on, and FlowKit's macOS test run.
    #if canImport(CoreMedia)
    func testHEVCSPSProvidesColourWhenMatroskaOmitsIt() throws {
        // VPS, SPS and PPS from the web HDR10 test fixture.
        let configuration = "AQIgAAAAkAAAAAAAPPAA/P36+gAADwMgAAEAGEABDAH//wIgAAADAJAAAAMAAAMAPJWU"
            + "CSEAAQAuQgEBAiAAAAMAkAAAAwAAAwA8oAoIDB87ZZWVKTC8BahIgEggAAADACAAAAMB4SIAAQAGRAHAc8GJ"
        var track = MatroskaTrack(number: 1, kind: .video)
        track.codecID = "V_MPEGH/ISO/HEVC"
        track.codecPrivate = Array(try XCTUnwrap(Data(base64Encoded: configuration)))
        track.width = 320
        track.height = 192
        track.colour = MatroskaColour(transfer: 2, maxCLL: 1000)

        let output = try MatroskaRemuxer.output(for: track, firstFrame: nil).get()
        XCTAssertEqual(output.source.colour?.transfer, 16)
        XCTAssertEqual(output.source.colour?.primaries, 9)
        XCTAssertEqual(output.source.colour?.matrix, 9)
        XCTAssertEqual(output.source.colour?.maxCLL, 1000)
        XCTAssertEqual(MatroskaRemuxer.dynamicRange(output.source), "HDR10")
        let entry = Data(output.sampleEntry)
        let box = try XCTUnwrap(entry.range(of: Data("colr".utf8)))
        XCTAssertEqual(Array(entry[box.upperBound..<(box.upperBound + 10)]), Array("nclx".utf8) + [0, 9, 0, 16, 0, 9])

        track.colour = MatroskaColour(matrix: 1, transfer: 1, primaries: 1)
        let explicit = try MatroskaRemuxer.output(for: track, firstFrame: nil).get()
        XCTAssertEqual(explicit.source.colour, track.colour)
    }
    #endif

    func testProfile7PlaysAsHDR10AndProfile8KeepsDolbyVision() async throws {
        let header = try await MatroskaReader.readHeader(FileByteSource(url: MatroskaTests.fixture("hevc-eac3-ac3")))
        var track = try XCTUnwrap(header.tracks.first { $0.kind == .video })
        func entry(profile: UInt8, compatibility: UInt8, convertProfile7: Bool = false) throws -> (output: MatroskaRemuxer.OutputTrack, hasDV: Bool) {
            track.dolbyVision = [1, 0, profile << 1, 0x10, compatibility << 4] + [UInt8](repeating: 0, count: 19)
            track.dolbyVisionBoxType = "dvcC"
            guard case .success(let out) = MatroskaRemuxer.output(for: track, firstFrame: nil, convertProfile7: convertProfile7) else {
                throw MatroskaError.unsupported("HEVC fixture")
            }
            let bytes = out.sampleEntry
            let hasDV = (0..<(bytes.count - 3)).contains { Array(bytes[$0..<($0 + 4)]) == Array("dvcC".utf8) }
            return (out, hasDV)
        }
        let hdr10 = try entry(profile: 8, compatibility: 1)
        XCTAssertTrue(hdr10.hasDV)
        XCTAssertTrue(hdr10.output.canStripDolbyVision)
        XCTAssertTrue(hdr10.output.codecString.hasPrefix("hvc1."))
        XCTAssertEqual(hdr10.output.supplementalCodec, "dvh1.08.02/db1p")
        XCTAssertEqual(try entry(profile: 8, compatibility: 4).output.supplementalCodec, "dvh1.08.02/db4h")
        let profile7 = try entry(profile: 7, compatibility: 6)
        XCTAssertFalse(profile7.hasDV)
        XCTAssertNil(profile7.output.supplementalCodec)
        XCTAssertEqual(MatroskaRemuxer.dynamicRange(track), "Dolby Vision 7.6 (plays as HDR10)")
        let converted = try entry(profile: 7, compatibility: 6, convertProfile7: true)
        XCTAssertTrue(converted.output.convertsToProfile81)
        XCTAssertEqual(converted.output.supplementalCodec, "dvh1.08.02/db1p")
        let p5 = try entry(profile: 5, compatibility: 0)
        XCTAssertTrue(p5.hasDV)
        XCTAssertFalse(p5.output.canStripDolbyVision)
        XCTAssertTrue(p5.output.codecString.hasPrefix("dvh1.05"))
        XCTAssertNil(p5.output.supplementalCodec)
        #if canImport(CoreMedia)
        let format = try XCTUnwrap(MP4.videoFormatDescription(sampleEntry: p5.output.sampleEntry))
        XCTAssertEqual(CMFormatDescriptionGetMediaSubType(format), kCMVideoCodecType_DolbyVisionHEVC)
        #endif
        let entry = Data(p5.output.sampleEntry)
        let colour = try XCTUnwrap(entry.range(of: Data("colr".utf8)))
        XCTAssertEqual(Array(entry[colour.upperBound..<(colour.upperBound + 10)]), Array("nclx".utf8) + [0, 2, 0, 2, 0, 2])
    }

    /// WEB-DLs often carry no Matroska colour: the base layer's colour comes from the Dolby Vision
    /// record, and compatible mode (Flow's retry when a stream won't play) keeps it while dropping Dolby Vision.
    func testColourFromDolbyVisionAndCompatibleMode() async throws {
        let header = try await MatroskaReader.readHeader(FileByteSource(url: MatroskaTests.fixture("hevc-eac3-ac3")))
        var track = try XCTUnwrap(header.tracks.first { $0.kind == .video })
        track.colour = nil
        track.dolbyVision = [1, 0, 8 << 1, 0x10, 1 << 4] + [UInt8](repeating: 0, count: 19)
        track.dolbyVisionBoxType = "dvvC"
        func boxes(_ compatible: Bool) throws -> (dv: Bool, colr: [UInt8]?, supplementalCodec: String?) {
            guard case .success(let out) = MatroskaRemuxer.output(for: track, firstFrame: nil, compatible: compatible) else { throw XCTSkip("unsupported") }
            let b = out.sampleEntry
            func find(_ type: String) -> Int? { (0..<(b.count - 3)).first { Array(b[$0..<($0 + 4)]) == Array(type.utf8) } }
            return (find("dvvC") != nil, find("colr").map { Array(b[($0 + 4)..<($0 + 14)]) }, out.supplementalCodec)
        }
        let normal = try boxes(false)
        XCTAssertTrue(normal.dv)
        // nclx, BT.2020 primaries (9), PQ transfer (16), BT.2020 matrix (9).
        XCTAssertEqual(normal.colr, Array("nclx".utf8) + [0, 9, 0, 16, 0, 9])
        let compatible = try boxes(true)
        XCTAssertFalse(compatible.dv)
        XCTAssertNil(compatible.supplementalCodec)
        XCTAssertEqual(compatible.colr, normal.colr)
        XCTAssertEqual(MatroskaRemuxer.colourFromDolbyVision([1, 0, 8 << 1, 0, 4 << 4])?.isHLG, true)
        XCTAssertNil(MatroskaRemuxer.colourFromDolbyVision([1, 0, 5 << 1, 0, 0]))
    }
}

final class ParallelReadTests: XCTestCase {
    /// Serves ranges after a short delay and records how many were in flight at once.
    final class SlowTransport: HTTPTransport, @unchecked Sendable {
        let inner: RangeServingTransport
        private let lock = NSLock()
        private var inFlight = 0
        private(set) var peak = 0
        private(set) var requests = 0
        init(bytes: [UInt8], cap: Int = .max) { inner = RangeServingTransport(bytes: bytes, cap: cap) }
        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            lock.withLock { inFlight += 1; requests += 1; peak = max(peak, inFlight) }
            try await Task.sleep(nanoseconds: 30_000_000)
            defer { lock.withLock { inFlight -= 1 } }
            return try await inner.send(request)
        }
    }

    func testBigReadsGoOutInParallelAndReassembleInOrder() async throws {
        // Position-dependent bytes, so any misplaced piece shows.
        var bytes = [UInt8](repeating: 0, count: 24 * 1024 * 1024)
        bytes.withUnsafeMutableBufferPointer { buffer in
            for i in buffer.indices { buffer[i] = UInt8(truncatingIfNeeded: (i &* 2_654_435_761) >> 13) }
        }
        let transport = SlowTransport(bytes: bytes)
        let source = HTTPByteSource(url: URL(string: "https://example.invalid/big.mkv")!, transport: transport, headSize: 1024)
        _ = try await source.length()
        let range: Range<Int64> = 1_000_000..<(1_000_000 + 18 * 1024 * 1024)
        let read = try await source.read(range)
        XCTAssertEqual(read.count, 18 * 1024 * 1024)
        XCTAssertTrue(read == Array(bytes[1_000_000..<(1_000_000 + 18 * 1024 * 1024)]))
        XCTAssertGreaterThan(transport.peak, 1)

        // Servers that cap each response still deliver the whole range.
        let capped = HTTPByteSource(url: URL(string: "https://example.invalid/big.mkv")!, transport: SlowTransport(bytes: bytes, cap: 3 * 1024 * 1024), headSize: 1024)
        _ = try await capped.length()
        let cappedRead = try await capped.read(range)
        XCTAssertTrue(cappedRead == Array(bytes[1_000_000..<(1_000_000 + 18 * 1024 * 1024)]))
    }

    /// Refuses a second simultaneous connection, as some hosts do.
    final class OneConnectionTransport: HTTPTransport, @unchecked Sendable {
        let inner: RangeServingTransport
        private let lock = NSLock()
        private var inFlight = 0
        private(set) var requests = 0
        init(bytes: [UInt8]) { inner = RangeServingTransport(bytes: bytes) }
        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let busy = lock.withLock {
                requests += 1
                inFlight += 1
                return inFlight > 1
            }
            defer { lock.withLock { inFlight -= 1 } }
            try await Task.sleep(nanoseconds: 20_000_000)
            if busy { return (Data(), HTTPURLResponse(url: request.url!, statusCode: 429, httpVersion: nil, headerFields: nil)!) }
            return try await inner.send(request)
        }
    }

    func testHostsAllowingOneConnectionStillWork() async throws {
        var bytes = [UInt8](repeating: 0, count: 12 * 1024 * 1024)
        bytes.withUnsafeMutableBufferPointer { b in for i in b.indices { b[i] = UInt8(truncatingIfNeeded: i >> 7) } }
        let transport = OneConnectionTransport(bytes: bytes)
        let source = HTTPByteSource(url: URL(string: "https://example.invalid/one.mkv")!, transport: transport, headSize: 1024)
        _ = try await source.length()
        let read = try await source.read(100..<(100 + 10 * 1024 * 1024))
        XCTAssertTrue(read == Array(bytes[100..<(100 + 10 * 1024 * 1024)]))
        XCTAssertLessThanOrEqual(transport.requests, 6, "One header, four parallel requests and one serial fallback")
    }

    /// Holds every read until told to go on, and notes where each began.
    final class HeldTransport: HTTPTransport, @unchecked Sendable {
        let inner: RangeServingTransport
        private let lock = NSLock()
        private var starts: [Int] = []
        private var open = false
        init(bytes: [UInt8]) { inner = RangeServingTransport(bytes: bytes) }
        var started: [Int] { lock.withLock { starts } }
        func release() { lock.withLock { open = true } }
        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let range = MovieRangeTransport.byteRange(request.value(forHTTPHeaderField: "Range")!, length: .max)!
            lock.withLock { starts.append(range.lowerBound) }
            while !lock.withLock({ open }), range.lowerBound > 0 { try await Task.sleep(nanoseconds: 2_000_000) }
            return try await inner.send(request)
        }
    }

    private func wait(_ what: String, _ done: () -> Bool) async throws {
        for _ in 0..<500 where !done() { try await Task.sleep(nanoseconds: 4_000_000) }
        XCTAssertTrue(done(), what)
    }

    /// The player is stopped at the earliest part of the film, so what is read ahead waits for it.
    func testTheEarliestPartOfTheFilmGoesFirstAndConnectionsAreBounded() async throws {
        let mb = 1024 * 1024
        let transport = HeldTransport(bytes: [UInt8](repeating: 7, count: 40 * mb))
        let source = HTTPByteSource(url: URL(string: "https://example.invalid/held.mkv")!, transport: transport, headSize: 1024)
        _ = try await source.length()
        func read(_ start: Int) -> Task<Int, Error> { Task { try await source.read(Int64(start * mb)..<Int64((start + 4) * mb)).count } }
        let later = read(30)
        try await wait("the first piece takes four") { transport.started.count == 5 }
        let last = read(20)
        try await wait("the next has the two that are left") { transport.started.count == 7 }
        let behind = read(24)
        try await Task.sleep(nanoseconds: 30_000_000)
        let wanted = read(4)
        let stopped = read(12)
        try await Task.sleep(nanoseconds: 60_000_000)
        XCTAssertEqual(transport.started.count, 7, "no more than six connections")
        // One that is no longer wanted leaves the queue instead of holding up the rest.
        stopped.cancel()
        let result = await stopped.result
        XCTAssertThrowsError(try result.get())
        transport.release()
        for task in [later, last, behind, wanted] {
            let count = try await task.value
            XCTAssertEqual(count, 4 * mb)
        }
        XCTAssertEqual(transport.started.count, 11)
        XCTAssertEqual(transport.started.dropFirst(7).map { $0 / mb }.prefix(2).sorted(), [4, 6], "the earliest part first, though it asked last")
        XCTAssertFalse(transport.started.contains { (12..<16).contains($0 / mb) })
    }

    func testEachBigReadTakesTheQuietestLane() {
        let traffic = Traffic()
        XCTAssertEqual((0..<4).map { _ in traffic.join("a", lanes: 3) }, [0, 1, 2, 0])
        XCTAssertEqual(traffic.join("b", lanes: 3), 0, "another server has lanes of its own")
        traffic.leave("a", lane: 1)
        XCTAssertEqual(traffic.join("a", lanes: 3), 1)
    }
}

final class FLACEncoderTests: XCTestCase {
    /// 5.1, 24-bit: a sine, silence, noise, a ramp, a square wave and a quiet sine.
    static func testSignal(frames: Int, channels: Int = 6) -> [Int32] {
        var out = [Int32](repeating: 0, count: frames * channels)
        var seed: UInt32 = 12345
        for i in 0..<frames {
            let t = Double(i) / 48000
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let values: [Int32] = [
                Int32(sin(2 * .pi * 440 * t) * 4_000_000),
                0,
                Int32(Int32(bitPattern: seed) >> 9),
                Int32((i * 37) % 8_000_000 - 4_000_000),
                (i / 100) % 2 == 0 ? 3_000_000 : -3_000_000,
                Int32(sin(2 * .pi * 60 * t) * 2000),
            ]
            for c in 0..<channels { out[i * channels + c] = values[c % values.count] }
        }
        return out
    }

    func testEncodesFramesWithValidHeaders() throws {
        var encoder = FLACEncoder(sampleRate: 48000, channels: 6, bitsPerSample: 24)
        let pcm = Self.testSignal(frames: 4096 * 3 + 1000)
        var file: [UInt8] = Array("fLaC".utf8) + encoder.dfLa
        try pcm.withUnsafeBufferPointer { buffer in
            var offset = 0
            while offset < pcm.count / 6 {
                let count = min(FLACEncoder.blockSize, pcm.count / 6 - offset)
                let slice = UnsafeBufferPointer(rebasing: buffer[(offset * 6)..<((offset + count) * 6)])
                let frame = encoder.encodeFrame(slice, count: count)
                XCTAssertEqual(Array(frame.prefix(2)), [0xFF, 0xF8])
                XCTAssertEqual(FLAC.blockSize(frame), count)
                XCTAssertLessThan(frame.count, count * 6 * 3, "smaller than raw PCM")
                file += frame
                offset += count
            }
            if let dir = ProcessInfo.processInfo.environment["FLOW_REMUX_OUT"] {
                try Data(file).write(to: URL(fileURLWithPath: dir).appendingPathComponent("encoded.flac"))
                try Data(pcm.flatMap { v -> [UInt8] in let u = UInt32(bitPattern: v); return [UInt8(u & 0xFF), UInt8((u >> 8) & 0xFF), UInt8((u >> 16) & 0xFF)] })
                    .write(to: URL(fileURLWithPath: dir).appendingPathComponent("encoded.s24le"))
            }
        }
        XCTAssertEqual(FLACEncoder.crc8(Array("123456789".utf8)), 0xF4)
        XCTAssertEqual(FLACEncoder.crc16(Array("123456789".utf8)), 0xFEE8)
    }

    func testEncodingRunsFarAheadOfPlaybackInADebugBuild() {
        // The simulator and CI play debug builds. Unoptimized, a second of 5.1 sound took more than a second to
        // encode, so decoded DTS never caught up: starts that never finished, playback stuck at the end of the first
        // segment, and track changes the player gave up on. The package is built optimized in every configuration.
        var encoder = FLACEncoder(sampleRate: 48000, channels: 6, bitsPerSample: 24)
        let pcm = Self.testSignal(frames: 48000 * 2)
        let began = Date()
        pcm.withUnsafeBufferPointer { buffer in
            var offset = 0
            while offset < pcm.count / 6 {
                let count = min(FLACEncoder.blockSize, pcm.count / 6 - offset)
                _ = encoder.encodeFrame(UnsafeBufferPointer(rebasing: buffer[(offset * 6)..<((offset + count) * 6)]), count: count)
                offset += count
            }
        }
        let seconds = Date().timeIntervalSince(began)
        XCTAssertLessThan(seconds, 0.5, String(format: "two seconds of 5.1 took %.2f s to encode", seconds))
    }
}

final class DecodedAudioTests: XCTestCase {
    /// Stands in for FFmpeg: every frame decodes to 512 samples per channel, and the first
    /// `warmUp` frames after a reset produce nothing (as TrueHD does before a major sync).
    final class FakeDecoder: AudioDecoding {
        let channels: Int
        let warmUp: Int
        var sinceReset = 0
        var resets = 0
        init(channels: Int, warmUp: Int) { self.channels = channels; self.warmUp = warmUp }
        func decode(_ frame: [UInt8]) -> [Int32] {
            sinceReset += 1
            guard sinceReset > warmUp else { return [] }
            return [Int32](repeating: Int32(frame.count), count: 512 * channels)
        }
        func reset() { sinceReset = 0; resets += 1 }
    }

    final class FakeProvider: AudioDecoderProvider, @unchecked Sendable {
        var made: [FakeDecoder] = []
        let warmUp: Int
        init(warmUp: Int) { self.warmUp = warmUp }
        func makeDecoder(codecID: String, codecPrivate: [UInt8], sampleRate: Int, channels: Int) -> AudioDecoding? {
            guard codecID == "A_DTS" || codecID == "A_TRUEHD" else { return nil }
            let decoder = FakeDecoder(channels: channels, warmUp: warmUp)
            made.append(decoder)
            return decoder
        }
    }

    override func tearDown() { MatroskaRemuxer.audioDecoders = nil }

    func testOpeningChecksActualDecoderOutputWithoutRejectingPriming() async throws {
        for warmUp in [0, 3, Int.max] {
            MatroskaRemuxer.audioDecoders = FakeProvider(warmUp: warmUp)
            let input = FileByteSource(url: MatroskaTests.fixture("truehd-clock"))
            let remuxer = try await MatroskaRemuxer.open(input, targetSegment: 2)
            let usable = await remuxer.prepareStart(segments: 1)
            XCTAssertEqual(usable, warmUp != Int.max)
        }
    }

    func testTrueHDWithTwoBoundaryCuesInOneCluster() async throws {
        let provider = FakeProvider(warmUp: 0)
        MatroskaRemuxer.audioDecoders = provider
        let input = FileByteSource(url: MatroskaTests.fixture("truehd-clock"))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = MatroskaHeaderCache(directory: directory)
        var header = try await MatroskaReader.readHeader(input)
        // Model a second indexed keyframe halfway through the first cluster.
        // The audio packets and all cluster bytes stay identical to the original file.
        var extra = try XCTUnwrap(header.cues.first)
        extra.time = 250_000_000
        extra.relativePosition = 10_000
        header.cues.insert(extra, at: 1)
        let key = try XCTUnwrap(header.fileIdentity)
        await cache.store(header, for: key)
        let remuxer = try await MatroskaRemuxer.open(input, targetSegment: 0.25, headerCache: cache)
        XCTAssertEqual(remuxer.header.cues.count, header.cues.count)
        let audio = try XCTUnwrap(remuxer.audio.first)
        for segment in remuxer.segments {
            _ = try await remuxer.mediaSegment(track: audio.id, index: segment.index)
        }
        let decoder = try XCTUnwrap(provider.made.last)
        XCTAssertEqual(decoder.sinceReset, 2_400)
        XCTAssertEqual(Set(remuxer.segments.map(\.byteStart)).count, remuxer.segments.count)
    }

    func testTrueHDKeepsEveryPacketAcrossSegmentsWithMillisecondTimestamps() async throws {
        // ffmpeg: two seconds of 48 kHz stereo sine, 40 samples/packet, 24 fps black video, GOP 12.
        // ffprobe counts 2,400 audio packets, but the file has only 2,000 distinct millisecond ticks.
        let provider = FakeProvider(warmUp: 0)
        MatroskaRemuxer.audioDecoders = provider
        let input = FileByteSource(url: MatroskaTests.fixture("truehd-clock"))
        let remuxer = try await MatroskaRemuxer.open(input, targetSegment: 0.5)
        let audio = try XCTUnwrap(remuxer.audio.first)
        XCTAssertGreaterThan(remuxer.segments.count, 1)
        for segment in remuxer.segments {
            _ = try await remuxer.mediaSegment(track: audio.id, index: segment.index)
        }
        let decoder = try XCTUnwrap(provider.made.last)
        XCTAssertEqual(decoder.sinceReset, 2_400)
    }

    func testDTSBecomesFLACAndConsecutiveSegmentsContinue() async throws {
        let provider = FakeProvider(warmUp: 0)
        MatroskaRemuxer.audioDecoders = provider
        let remuxer = try await MatroskaRemuxer.open(FileByteSource(url: MatroskaTests.fixture("dts-commentary")), targetSegment: 2)
        let dts = try XCTUnwrap(remuxer.audio.first { $0.source.codecID == "A_DTS" })
        XCTAssertEqual(dts.codecString, "fLaC")
        XCTAssertFalse(remuxer.skipped.contains { $0.reason == "DTS audio" })
        XCTAssertFalse(dts.source.isCommentary)
        XCTAssertEqual(remuxer.audio.first?.id, dts.id, "the soundtrack leads again, ahead of the commentary")

        var total = 0
        for s in remuxer.segments {
            let fragment = try await remuxer.mediaSegment(track: dts.id, index: s.index) ?? []
            total += RemuxTests.sampleCount(fragment)
        }
        XCTAssertGreaterThan(total, 0)
        let decoder = try XCTUnwrap(provider.made.last)
        XCTAssertEqual(decoder.resets, 1, "one reset at the start, none between consecutive segments")
    }

    func testSeekingRestartsTheDecoderAndTimesFromItsFirstOutput() async throws {
        // The same seek with a decoder that outputs at once, and one that swallows three frames first.
        func seekTime(warmUp: Int) async throws -> UInt64 {
            MatroskaRemuxer.audioDecoders = FakeProvider(warmUp: warmUp)
            let remuxer = try await MatroskaRemuxer.open(FileByteSource(url: MatroskaTests.fixture("dts-commentary")), targetSegment: 2)
            let dts = try XCTUnwrap(remuxer.audio.first { $0.source.codecID == "A_DTS" })
            let fragment = try await remuxer.mediaSegment(track: dts.id, index: remuxer.segments.count - 1) ?? []
            XCTAssertGreaterThan(RemuxTests.sampleCount(fragment), 0)
            let time = try XCTUnwrap(RemuxTests.baseDecodeTime(fragment))
            let bytes = Data(fragment)
            let payload = try XCTUnwrap(bytes.range(of: Data("mdat".utf8))).upperBound
            XCTAssertEqual(bytes[payload + 1] & 1, 1, "FLAC uses sample numbers for segments produced on demand")
            let lead = bytes[payload + 4]
            let length = max(1, (~lead).leadingZeroBitCount)
            var sampleNumber = UInt64(lead & (0xFF >> (length == 1 ? 1 : length + 1)))
            for continuation in bytes[(payload + 5)..<(payload + 4 + length)] {
                sampleNumber = (sampleNumber << 6) | UInt64(continuation & 0x3F)
            }
            XCTAssertEqual(sampleNumber, time, "an out-of-order fragment starts at its MP4 decode timestamp")
            return time
        }
        let immediate = try await seekTime(warmUp: 0)
        let delayed = try await seekTime(warmUp: 3)
        // Three DTS frames of 512 samples at 48 kHz.
        XCTAssertEqual(Int(delayed) - Int(immediate), 3 * 512, accuracy: 48)
    }

    /// A decoder slow enough to stand for DTS on a slow device: its first frame waits on `gate` (at most five seconds).
    final class GatedProvider: AudioDecoderProvider, @unchecked Sendable {
        final class Decoder: AudioDecoding {
            let channels: Int
            let provider: GatedProvider
            init(channels: Int, provider: GatedProvider) { self.channels = channels; self.provider = provider }
            func decode(_ frame: [UInt8]) -> [Int32] {
                if provider.lock.withLock({ () -> Bool in defer { provider.started = true }; return !provider.started }) {
                    _ = provider.gate.wait(timeout: .now() + 5)
                }
                return [Int32](repeating: 0, count: 512 * channels)
            }
            func reset() {}
        }
        let gate = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var started = false
        var hasStarted: Bool { lock.withLock { started } }
        func makeDecoder(codecID: String, codecPrivate: [UInt8], sampleRate: Int, channels: Int) -> AudioDecoding? {
            codecID == "A_DTS" ? Decoder(channels: channels, provider: self) : nil
        }
    }

    func testPictureIsServedWhileTheSoundIsStillDecoding() async throws {
        // Apple's player gives up on a segment after about two seconds. On a slow device decoding a DTS segment took
        // that long, and the picture segment the player was waiting for queued behind it.
        let provider = GatedProvider()
        MatroskaRemuxer.audioDecoders = provider
        let remuxer = try await MatroskaRemuxer.open(FileByteSource(url: MatroskaTests.fixture("dts-commentary")), targetSegment: 2)
        let video = try XCTUnwrap(remuxer.video)
        let dts = try XCTUnwrap(remuxer.audio.first { $0.source.codecID == "A_DTS" })
        let sound = Task { try await remuxer.mediaSegment(track: dts.id, index: 0) }
        for _ in 0..<300 where !provider.hasStarted { try? await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(provider.hasStarted)
        let began = Date()
        let picture = try await remuxer.mediaSegment(track: video.id, index: 0)
        let waited = Date().timeIntervalSince(began)
        provider.gate.signal()
        XCTAssertNotNil(picture)
        XCTAssertLessThan(waited, 2, "the picture didn't wait for the sound")
        let fragment = try await sound.value ?? []
        XCTAssertGreaterThan(RemuxTests.sampleCount(fragment), 0)
        // A second request for the same sound, and the next segment after it, still come out whole.
        let again = try await remuxer.mediaSegment(track: dts.id, index: 0)
        XCTAssertEqual(again, fragment)
        let next = try await remuxer.mediaSegment(track: dts.id, index: 1) ?? []
        XCTAssertGreaterThan(RemuxTests.sampleCount(next), 0)
    }

    func testWithoutADecoderDTSStaysUnplayable() async throws {
        MatroskaRemuxer.audioDecoders = nil
        let remuxer = try await MatroskaRemuxer.open(FileByteSource(url: MatroskaTests.fixture("dts-commentary")), targetSegment: 2)
        XCTAssertTrue(remuxer.skipped.contains { $0.reason == "DTS audio" })
    }
}
