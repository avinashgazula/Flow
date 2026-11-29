import Foundation

/// One fact about a track for the player's Details tab: "Frame Rate" and "23.976 fps".
public struct StreamDetail: Hashable, Sendable {
    public let label: String
    public let value: String

    public init(_ label: String, _ value: String) {
        self.label = label
        self.value = value
    }
}

/// What a Matroska file says about its picture and sound, as the rows of Apple TV's Details tab. Only what the file
/// actually records: a field the muxer left out is left out here too, never guessed.
public enum StreamDetails {
    public static func video(_ v: MatroskaTrack, convertedTo81: Bool = false) -> [StreamDetail] {
        var rows = [StreamDetail("Codec", codecName(v.codecID))]
        if v.width > 0, v.height > 0 { rows.append(StreamDetail("Resolution", "\(v.width) × \(v.height)")) }
        if let rate = frameRate(v) { rows.append(StreamDetail("Frame Rate", rate)) }
        rows.append(StreamDetail("Dynamic Range", dynamicRangeName(v)))
        if let depth = v.colour?.bitsPerChannel ?? dolbyVisionBitDepth(v), depth > 0 { rows.append(StreamDetail("Bit Depth", "\(depth)-bit")) }
        if let colour = colourName(v.colour) { rows.append(StreamDetail("Colour", colour)) }
        if let dv = dolbyVision(v) {
            var value = "Profile \(dv.profile)" + (dv.compatibility > 0 ? ".\(dv.compatibility)" : "")
            if dv.level > 0 { value += " · Level \(dv.level)" }
            if convertedTo81 { value += " (plays as 8.1)" }
            rows.append(StreamDetail("Dolby Vision", value))
        }
        return rows
    }

    public static func audio(_ a: MatroskaTrack, isAtmos: Bool = false) -> [StreamDetail] {
        var rows = [StreamDetail("Codec", audioCodecName(a.codecID) + (isAtmos ? " · Atmos" : ""))]
        if a.channels > 0 { rows.append(StreamDetail("Channels", MatroskaRemuxer.channelLayoutName(a.channels))) }
        let rate = a.outputSampleRate ?? a.sampleRate
        if rate > 0 { rows.append(StreamDetail("Sample Rate", String(format: "%.1f kHz", rate / 1000))) }
        rows.append(StreamDetail("Language", LanguageName.display(a.language)))
        return rows
    }

    /// The Dolby Vision configuration record's profile, level and base-layer compatibility.
    public static func dolbyVision(_ v: MatroskaTrack) -> (profile: Int, level: Int, compatibility: Int)? {
        guard let dv = v.dolbyVision, dv.count >= 5 else { return nil }
        let profile = Int(dv[2] >> 1)
        let level = Int((dv[2] & 1) << 5) | Int(dv[3] >> 3)
        let compatibility = Int(dv[4] >> 4)
        return (profile, level, compatibility)
    }

    static func codecName(_ id: String) -> String {
        switch id {
        case "V_MPEG4/ISO/AVC": return "H.264"
        case "V_MPEGH/ISO/HEVC": return "HEVC"
        case "V_AV1": return "AV1"
        case "V_VP9": return "VP9"
        case "V_MPEG2": return "MPEG-2"
        default: return id
        }
    }

    static func audioCodecName(_ id: String) -> String {
        switch id {
        case "A_AC3": return "Dolby Digital"
        case "A_EAC3": return "Dolby Digital Plus"
        case "A_DTS": return "DTS"
        case "A_TRUEHD", "A_MLP": return "Dolby TrueHD"
        case "A_FLAC": return "FLAC"
        case "A_OPUS": return "Opus"
        case "A_VORBIS": return "Vorbis"
        case "A_MPEG/L3": return "MP3"
        default: return id.hasPrefix("A_AAC") ? "AAC" : id.hasPrefix("A_PCM") ? "PCM" : id
        }
    }

    /// "24 fps" for whole rates, "23.976 fps" otherwise.
    static func frameRate(_ v: MatroskaTrack) -> String? {
        guard let frame = v.defaultDuration, frame > 0 else { return nil }
        let fps = 1e9 / Double(frame)
        return (abs(fps - fps.rounded()) < 0.01 ? String(Int(fps.rounded())) : String(format: "%.3f", fps)) + " fps"
    }

    static func dynamicRangeName(_ v: MatroskaTrack) -> String {
        if v.dolbyVision != nil { return "Dolby Vision" }
        if v.colour?.isPQ == true { return v.colour?.maxCLL != nil || v.colour?.mastering != nil ? "HDR10" : "PQ" }
        if v.colour?.isHLG == true { return "HLG" }
        return "SDR"
    }

    /// The record's base-layer bit depth isn't stored, but every Dolby Vision profile a television plays is 10-bit.
    static func dolbyVisionBitDepth(_ v: MatroskaTrack) -> Int? {
        guard let dv = dolbyVision(v), [5, 7, 8].contains(dv.profile) else { return nil }
        return 10
    }

    /// "BT.2020 · PQ (HDR10)": the primaries, then the transfer, from the codes ITU-T H.273 gives them.
    static func colourName(_ colour: MatroskaColour?) -> String? {
        guard let colour else { return nil }
        let primaries: String? = switch colour.primaries {
        case 1: "BT.709"
        case 9: "BT.2020"
        case 12: "Display P3"
        case 5, 6: "BT.601"
        default: nil
        }
        let transfer: String? = switch colour.transfer {
        case 16: "PQ (HDR10)"
        case 18: "HLG"
        case 1, 6, 14, 15: "SDR"
        default: nil
        }
        let parts = [primaries, transfer].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

extension MatroskaRemuxer {
    /// The picture's facts for the Details tab.
    public nonisolated var videoDetails: [StreamDetail] {
        guard let video else { return [] }
        return StreamDetails.video(video.source, convertedTo81: video.convertsToProfile81)
    }

    /// The facts of the soundtrack whose label is `label` (the rendition AVKit picked), or of the first one.
    public nonisolated func audioDetails(label: String?) -> [StreamDetail] {
        guard let track = audio.first(where: { $0.label == label }) ?? audio.first else { return [] }
        return StreamDetails.audio(track.source, isAtmos: track.isAtmos)
    }
}
