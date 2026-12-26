import XCTest
@testable import FlowKit

/// What goes to the built-in decoder: containers neither Apple's player nor the remuxer opens.
final class UniversalPlayerRoutingTests: XCTestCase {
    private func url(_ s: String) -> URL { URL(string: s)! }

    func testTheNudgedShapeIsNotAPixelWider() throws {
        for (width, height) in [(3840.0, 1600.0), (1918, 802), (720, 576), (640, 480)] {
            let ratio = try XCTUnwrap(MPVOptions.nudgedAspect(width: width, height: height).flatMap(Double.init))
            XCTAssertGreaterThan(ratio, width / height)
            XCTAssertLessThan(ratio * height, width + 1)
        }
        XCTAssertNil(MPVOptions.nudgedAspect(width: 0, height: 0))
    }

    func testNamesOfContainersTheBuiltInDecoderPlays() {
        for (name, label) in [("a.avi", "AVI"), ("a.divx", "AVI"), ("a.wmv", "Windows Media"), ("a.asf", "Windows Media"), ("a.flv", "Flash Video"),
                              ("a.rmvb", "RealMedia"), ("a.vob", "DVD VOB"), ("a.mpg", "MPEG-PS"), ("a.mpeg", "MPEG-PS"), ("a.ts", "MPEG-TS"),
                              ("a.m2ts", "MPEG-TS"), ("a.mp2", "MPEG Layer II audio"), ("a.ogv", "Ogg"), ("a.ogm", "Ogg")] {
            XCTAssertEqual(ContainerDetector.container(url: url("https://x.test/\(name)"), filename: nil), .unsupported(label), name)
        }
        // The file name an add-on reports counts when the link has no extension.
        XCTAssertEqual(ContainerDetector.container(url: url("https://debrid.test/d/XYZ"), filename: "Movie.2004.DVDRip.XviD.avi"), .unsupported("AVI"))
    }

    func testApplesContainersStayOnApplesPath() {
        for name in ["a.mp4", "a.mov", "a.m4v", "a.m3u8", "a.mp3", "a.flac"] {
            XCTAssertEqual(ContainerDetector.container(url: url("https://x.test/\(name)"), filename: nil), .native, name)
        }
        XCTAssertEqual(ContainerDetector.container(url: url("https://x.test/a.mkv"), filename: nil), .matroska)
        XCTAssertEqual(ContainerDetector.container(url: url("https://x.test/a.webm"), filename: nil), .matroska)
    }

    func testSniffsContainersFromTheirFirstBytes() {
        XCTAssertEqual(ContainerDetector.sniff([0x00, 0x00, 0x01, 0xBA, 0x44, 0x00, 0x04, 0x00]), .unsupported("MPEG-PS"))
        XCTAssertEqual(ContainerDetector.sniff(Array("OggS".utf8) + [0, 2, 0, 0]), .unsupported("Ogg"))
        XCTAssertEqual(ContainerDetector.sniff(Array(".RMF".utf8) + [0, 0, 0, 0x12]), .unsupported("RealMedia"))
        XCTAssertEqual(ContainerDetector.sniff(Array("FLV".utf8) + [1, 5, 0, 0, 0, 9]), .unsupported("Flash Video"))
        XCTAssertEqual(ContainerDetector.sniff([0x30, 0x26, 0xB2, 0x75, 0x8E, 0x66, 0xCF, 0x11]), .unsupported("Windows Media"))
        XCTAssertEqual(ContainerDetector.sniff(Array("RIFF".utf8) + [0x10, 0, 0, 0] + Array("AVI LIST".utf8)), .unsupported("AVI"))
        // A WAVE file is also RIFF, and plays natively.
        XCTAssertEqual(ContainerDetector.sniff(Array("RIFF".utf8) + [0x10, 0, 0, 0] + Array("WAVEfmt ".utf8)), .native)
        // Require multiple sync bytes before classifying a raw transport stream.
        XCTAssertEqual(ContainerDetector.sniff([0x47, 0x40, 0x00, 0x10]), .native)
        var transport = [UInt8](repeating: 0, count: 389)
        for offset in [0, 188, 376] { transport[offset] = 0x47 }
        XCTAssertEqual(ContainerDetector.sniff(transport), .unsupported("MPEG-TS"))
        transport = [UInt8](repeating: 0, count: 389)
        for offset in [4, 196, 388] { transport[offset] = 0x47 }
        XCTAssertEqual(ContainerDetector.sniff(transport), .unsupported("MPEG-TS"))
        XCTAssertEqual(ContainerDetector.sniff([0, 0, 0, 0x20] + Array("ftypisom".utf8)), .native)
    }

    func testPlayerEngineDefaultsToAutomaticForOldSettings() throws {
        // Settings saved before the picker existed have no key for it.
        let old = try SettingsCodec.decode(PlaybackSettings.self, from: Data("{}".utf8), defaults: PlaybackSettings())
        XCTAssertEqual(old.playerEngine, .automatic)
        var changed = PlaybackSettings()
        changed.playerEngine = .builtIn
        let data = try SettingsCodec.encode(changed)
        let round = try SettingsCodec.decode(PlaybackSettings.self, from: data, defaults: PlaybackSettings())
        XCTAssertEqual(round.playerEngine, .builtIn)
    }
}

final class MPVOptionsTests: XCTestCase {
    func testHeaderFieldsKeepCommasInsideTheirValue() {
        XCTAssertEqual(MPVOptions.headerFields([:]), [])
        XCTAssertEqual(MPVOptions.headerFields(["Referer": "https://a.test/"]), ["Referer: https://a.test/"])
        let fields = MPVOptions.headerFields(["Accept": "a/b,c/d", "Authorization": "Basic Zml4dHVyZQ==", "Cookie": "k=v"])
        XCTAssertEqual(fields, ["Accept: a/b,c/d", "Authorization: Basic Zml4dHVyZQ==", "Cookie: k=v"])
    }

    func testBoostIsDecibelsOnTopOfTheFilesOwnLevel() {
        XCTAssertEqual(MPVOptions.volumePercent(boostDB: 0), 100)
        XCTAssertEqual(MPVOptions.volumePercent(boostDB: 6), 199.53, accuracy: 0.01)
        XCTAssertEqual(MPVOptions.volumePercent(boostDB: 6, level: 0.5), 99.76, accuracy: 0.01)
        XCTAssertEqual(MPVOptions.volumePercent(boostDB: -3), 100, "a negative boost is no boost")
    }

    func testChannelLabels() {
        XCTAssertEqual(MPVOptions.channelLabel(2), "Stereo")
        XCTAssertEqual(MPVOptions.channelLabel(6), "5.1")
        XCTAssertEqual(MPVOptions.channelLabel(8), "7.1")
        XCTAssertEqual(MPVOptions.channelLabel(12), "")
    }

    func testSubtitlesStandAboveTheTransportBar() {
        var settings = SubtitleSettings()
        func position(_ controls: Double = 0) -> String? { MPVOptions.subtitlePlacement(settings, bar: 0, controls: controls).last?.1 }
        settings.verticalPosition = 0
        XCTAssertEqual(position(), "100")
        XCTAssertEqual(position(MPVOptions.transportShare), "69")
        // Already higher than the bar: they don't move when it comes up.
        settings.verticalPosition = 0.5
        XCTAssertEqual(position(MPVOptions.transportShare), position())
    }

    func testATrackerThatCantBeReachedIsAskedAFewTimesMore() {
        let waits = (0..<5).map { LibraryRetry.delay(after: $0) }
        XCTAssertEqual(waits, [4, 15, 60, nil, nil])
    }

    func testSubtitleLookBecomesMPVOptions() {
        var settings = SubtitleSettings()
        var options = Dictionary(uniqueKeysWithValues: MPVOptions.subtitleOptions(settings))
        XCTAssertEqual(options["sub-scale"], "1.00")
        XCTAssertEqual(options["sub-font"], "Bricolage Title SemiBold", "subtitles are set in Marquee's typeface unless chosen otherwise")
        XCTAssertEqual(options["sub-color"], "#FFFFFFFF")
        XCTAssertEqual(MPVOptions.subtitlePlacement(settings, bar: 0).last?.1, "100")
        XCTAssertEqual(options["sub-border-size"], "0.0")
        XCTAssertEqual(options["sub-shadow-offset"], "1.5")
        XCTAssertEqual(options["sub-ass-override"], "strip")
        XCTAssertEqual(options["sub-border-style"], "outline-and-shadow")

        settings.fontScale = 1.5
        settings.color = .yellow
        settings.edgeStyle = .outline
        settings.background = .translucent
        settings.backgroundOpacity = 0.5
        settings.verticalPosition = 0.1
        settings.keepASSStyling = true
        settings.weight = .bold
        options = Dictionary(uniqueKeysWithValues: MPVOptions.subtitleOptions(settings))
        XCTAssertEqual(options["sub-scale"], "1.50")
        XCTAssertEqual(options["sub-color"], "#FFFFD60A")
        XCTAssertEqual(options["sub-border-size"], "2.5")
        XCTAssertEqual(options["sub-shadow-offset"], "0.0")
        XCTAssertEqual(options["sub-border-style"], "background-box")
        XCTAssertEqual(options["sub-back-color"], "#80000000")
        XCTAssertEqual(MPVOptions.subtitlePlacement(settings, bar: 0).last?.1, "90")
        XCTAssertEqual(options["sub-ass-override"], "no")
        XCTAssertEqual(options["sub-font"], "Bricolage Title Bold", "Marquee's own typeface, in its bold cut")
        XCTAssertEqual(options["sub-bold"], "no", "which is bold already")
        let families = SubtitleFont.allCases.map { font -> String in
            settings.font = font
            return MPVOptions.subtitleOptions(settings).first { $0.0 == "sub-font" }?.1 ?? ""
        }
        XCTAssertEqual(Set(families).count, SubtitleFont.allCases.count, "every choice is a font of its own")
        for edge in SubtitleEdgeStyle.allCases { settings.edgeStyle = edge; XCTAssertFalse(MPVOptions.subtitleOptions(settings).isEmpty) }
        for color in SubtitleColor.allCases { settings.color = color; XCTAssertFalse(MPVOptions.subtitleOptions(settings).isEmpty) }
        XCTAssertEqual(SubtitleWeight.allCases.map(SubtitleFont.marqueeFamily), ["Bricolage Text Regular", "Bricolage Title SemiBold", "Bricolage Title SemiBold", "Bricolage Title Bold", "Bricolage Title Bold"])
        settings.font = .device
        options = Dictionary(uniqueKeysWithValues: MPVOptions.subtitleOptions(settings))
        XCTAssertEqual(options["sub-font"], "Helvetica Neue")
        for (weight, bold) in [(SubtitleWeight.regular, "no"), (.bold, "yes"), (.heavy, "yes")] {
            settings.weight = weight
            XCTAssertEqual(MPVOptions.subtitleOptions(settings).first { $0.0 == "sub-bold" }?.1, bold, "a font without a cut for each weight is made bold")
        }
        XCTAssertEqual(options["sub-bold"], "yes")
    }
}


final class RemoteDialTests: XCTestCase {
    func testRimTracksBothDirectionsAcrossAngleWrapAndReleases() {
        var dial = RemoteDial()
        XCTAssertEqual(dial.sample(x: 0, y: 1, time: 0), 0)
        XCTAssertEqual(dial.sample(x: 0, y: 1, time: 0.2), 0)
        XCTAssertTrue(dial.engaged)
        var time = 0.2
        for sign in [1.0, -1.0] {
            var turns = 0.0
            for i in 1...24 {
                let angle = sign * .pi * Double(i) / 12
                time += 0.03
                turns += dial.sample(x: sin(angle), y: cos(angle), time: time)
            }
            XCTAssertEqual(turns, sign, accuracy: 0.0001)
        }
        XCTAssertEqual(dial.sample(x: 0, y: 0, time: 2), 0)
        XCTAssertFalse(dial.engaged)
        XCTAssertEqual(dial.sample(x: -1, y: 0, time: 3), 0)
        XCTAssertFalse(dial.engaged)
    }

    func testTurningAtOnceEngagesWithoutARest() {
        var dial = RemoteDial()
        var turns = 0.0
        for i in 0...30 {
            let angle = 2 * .pi * Double(i) / 30
            turns += dial.sample(x: sin(angle), y: cos(angle), time: Double(i) * 0.033)
        }
        XCTAssertTrue(dial.engaged)
        XCTAssertGreaterThan(turns, 0.8, "Only the first part of the circle goes to telling it from a swipe")
        XCTAssertTrue(dial.isTouched)
        _ = dial.sample(x: 0, y: 0, time: 2)
        XCTAssertFalse(dial.isTouched)
    }

    func testSwipeAcrossCentreDoesNotSeek() {
        var dial = RemoteDial()
        for i in -10...10 {
            XCTAssertEqual(dial.sample(x: Double(i) / 10, y: 0.1, time: Double(i + 10) / 50), 0)
            XCTAssertFalse(dial.engaged)
        }
    }
}
