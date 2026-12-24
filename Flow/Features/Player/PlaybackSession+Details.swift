import AVFoundation
import FlowKit
import SwiftUI
#if os(tvOS)
import AVKit
#endif

/// The technical details panel: what is playing, how, and what the file says about itself. It only reads the session.
extension PlaybackSession {
    struct InfoRow: Identifiable, Hashable {
        let label: String
        let value: String
        /// Where Apple TV's Details tab files the row; the other players list every row in one column, in order.
        var section: InfoSection = .playback
        var id: String { label }
        /// Inside its own card the section's name is understood: "Video Codec" is just "Codec" under Video.
        var shortLabel: String {
            let prefix = section.rawValue + " "
            return label.hasPrefix(prefix) ? String(label.dropFirst(prefix.count)).capitalized : label
        }
    }

    /// The four cards of Apple TV's Details tab, in reading order.
    enum InfoSection: String, CaseIterable, Identifiable {
        case video = "Video", audio = "Audio", source = "Source", playback = "Playback"
        var id: String { rawValue }
    }

    /// What's playing and how: for the curious, and for working out why a file misbehaves.
    func infoRows() -> [InfoRow] {
        var rows = [InfoRow(label: "Source", value: source.providerName, section: .source)]
        // An address often ends in a number or a long code instead of a name, which says nothing.
        if let file = source.filename ?? source.location.playableURL?.lastPathComponent, file.contains("."), !StreamParser.isLinkCode(file) {
            rows.append(InfoRow(label: "File", value: file, section: .source))
        }
        // What the release says about itself, read from its name. A remuxed file's own headers say more, and win.
        let traits = source.traits
        let quality = [traits.resolution == .unknown ? nil : traits.resolution.label, Distribution.app.releaseLabel(traits)].compactMap { $0 }
        if !quality.isEmpty { rows.append(InfoRow(label: "Quality", value: quality.joined(separator: " "), section: .source)) }
        if let size = traits.sizeBytes { rows.append(InfoRow(label: "File Size", value: StreamParser.formatBytes(size), section: .source)) }
        let fileVideo = usesRemux ? remuxer?.videoDetails ?? [] : []
        if fileVideo.isEmpty {
            if let codec = traits.videoCodec { rows.append(InfoRow(label: "Video Codec", value: codec, section: .video)) }
            if !traits.hdr.isEmpty { rows.append(InfoRow(label: "Dynamic Range", value: traits.hdr.joined(separator: ", "), section: .video)) }
            if let depth = traits.bitDepth { rows.append(InfoRow(label: "Bit Depth", value: "\(depth)-bit", section: .video)) }
        }
        if let universal { return universalInfoRows(rows, universal) }
        let item = player.currentItem
        if usesRemux, remuxer != nil {
            rows.append(InfoRow(label: "Playback", value: "MKV, remuxed on this device"))
            rows += fileVideo.map { InfoRow(label: $0.label == "Codec" ? "Video Codec" : $0.label, value: $0.value, section: .video) }
        } else {
            let isHLS = source.location.playableURL?.pathExtension.lowercased() == "m3u8"
            rows.append(InfoRow(label: "Playback", value: isHLS ? "HLS stream" : "Direct"))
            if let size = item?.presentationSize, size.width > 0 {
                rows.append(InfoRow(label: "Resolution", value: "\(Int(size.width)) × \(Int(size.height))", section: .video))
            }
        }
        // Apple's player decodes the picture in hardware; the built-in decoder's rows say how it decodes.
        if (item?.presentationSize.width ?? 0) > 0 || (usesRemux && remuxer?.video != nil) {
            rows.append(InfoRow(label: "Decoder", value: "Hardware (VideoToolbox)", section: .video))
        }

        var playing: String?
        if usesRemux, remuxMuxed {
            playing = remuxer?.muxedHDRSoundtrack?.label
        } else if let item, let group = audibleGroup, let option = item.currentMediaSelection.selectedMediaOption(in: group) {
            playing = option.title
        }
        let fileAudio = usesRemux ? remuxer?.audioDetails(label: playing) ?? [] : []
        if !fileAudio.isEmpty {
            rows += fileAudio.map { InfoRow(label: $0.label == "Codec" ? "Audio Codec" : $0.label, value: $0.value, section: .audio) }
        } else {
            if let playing { rows.append(InfoRow(label: "Audio", value: playing, section: .audio)) }
            if let codec = traits.audioCodec { rows.append(InfoRow(label: "Audio Codec", value: codec, section: .audio)) }
            if let channels = traits.audioChannels { rows.append(InfoRow(label: "Channels", value: channels, section: .audio)) }
        }
        if let remuxer, !remuxer.decodedSummary.isEmpty {
            rows.append(InfoRow(label: "Output", value: remuxer.decodedSummary.joined(separator: ", ") + " → lossless FLAC, on this device", section: .audio))
        }
        if let remuxer, !remuxer.skippedSummary.isEmpty {
            rows.append(InfoRow(label: "Not Playable", value: remuxer.skippedSummary.joined(separator: ", "), section: .audio))
        }
        #if os(iOS) || os(tvOS)
        let speakers = AVAudioSession.sharedInstance().outputNumberOfChannels
        if speakers > 0 { rows.append(InfoRow(label: "Speakers", value: speakers == 1 ? "1 channel" : "\(speakers) channels", section: .audio)) }
        #endif

        if let event = item?.accessLog()?.events.last {
            if event.indicatedBitrate > 0 {
                rows.append(InfoRow(label: "Bitrate", value: Self.megabits(event.indicatedBitrate)))
            }
            // A remuxed stream arrives over loopback, where the speed means nothing.
            if !usesLocalPlaybackServer, event.observedBitrate > 0 {
                rows.append(InfoRow(label: "Connection", value: Self.megabits(event.observedBitrate)))
            }
            rows.append(InfoRow(label: "Dropped Frames", value: "\(max(0, event.numberOfDroppedVideoFrames))", section: .video))
        }
        if let range = item?.loadedTimeRanges.map(\.timeRangeValue).first(where: { $0.containsTime(player.currentTime()) }) {
            let ahead = max(0, range.end.seconds - player.currentTime().seconds)
            rows.append(InfoRow(label: "Buffered", value: String(format: "%.0f s ahead", ahead)))
        }
        #if os(tvOS)
        if let display = displayMatchDescription() { rows.append(InfoRow(label: "Display", value: display)) }
        #endif
        return rows
    }

    #if os(tvOS)
    /// The system exposes display matching and the screen's render limit, but not the active HDMI refresh rate here.
    private func displayMatchDescription() -> String? {
        guard let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive })?.keyWindow else { return nil }
        let manager = window.avDisplayManager
        guard manager.isDisplayCriteriaMatchingEnabled else { return "Match Content is off" }
        if isSwitchingDisplay { return "Switching display mode" }
        let maximum = window.screen.maximumFramesPerSecond
        return maximum > 0 ? "Matching enabled · up to \(maximum) fps" : "Matching enabled"
    }
    #endif

    private static func megabits(_ bitsPerSecond: Double) -> String {
        String(format: bitsPerSecond >= 10_000_000 ? "%.0f Mb/s" : "%.1f Mb/s", bitsPerSecond / 1_000_000)
    }

    private func universalInfoRows(_ base: [InfoRow], _ engine: UniversalPlayer) -> [InfoRow] {
        var rows = base
        rows.append(InfoRow(label: "Playback", value: "Built-in decoder"))
        if let reason = universalReason { rows.append(InfoRow(label: "Why", value: reason)) }
        if let format = engine.info["file-format"], !format.isEmpty { rows.append(InfoRow(label: "Container", value: format)) }
        var video: [String] = []
        if engine.videoSize.width > 0 { video.append("\(Int(engine.videoSize.width))×\(Int(engine.videoSize.height))") }
        if let codec = engine.info["video-format"], !codec.isEmpty { video.append(codec.uppercased()) }
        if let hardware = engine.info["hwdec-current"], !hardware.isEmpty, hardware != "no" { video.append("hardware decoded") } else if engine.info["video-format"] != nil { video.append("software decoded") }
        if !video.isEmpty { rows.append(InfoRow(label: "Video", value: video.joined(separator: " · "), section: .video)) }
        if let gamma = engine.info["video-params/gamma"], gamma == "pq" || gamma == "hlg" {
            rows.append(InfoRow(label: "HDR", value: "\(gamma.uppercased()), tone mapped to this display", section: .video))
        }
        if let id = engine.selectedAudio, let track = engine.audioTracks.first(where: { $0.id == id }) {
            rows.append(InfoRow(label: "Audio", value: track.title, section: .audio))
        }
        if let configured = engine.info["vo-configured"] {
            rows.append(InfoRow(label: "Renderer", value: "\(engine.info["current-vo"] ?? "?"), \(configured == "yes" ? "drawing" : "not drawing"), \(engine.info["estimated-vf-fps"] ?? "0") fps, \(engine.info["frame-drop-count"] ?? "0") dropped, window \(engine.info["osd-width"] ?? "?")x\(engine.info["osd-height"] ?? "?")", section: .video))
        }
        if engine.bufferedAhead > 0 { rows.append(InfoRow(label: "Buffered", value: String(format: "%.0f s ahead", engine.bufferedAhead))) }
        return rows
    }
}
