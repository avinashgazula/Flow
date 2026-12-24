import Foundation

/// Frames that hold no sound, in the formats a file's soundtrack is passed on in as it is.
///
/// A dub or a commentary can stop before the film does. Apple's player gives up on the film when it is handed an empty piece of
/// the soundtrack that is on, so the rest is filled with these.
enum SilentAudio {
    /// One silent frame for a track, as long as its others. Nil where none can be made.
    static func frame(for track: MatroskaRemuxer.OutputTrack) -> [UInt8]? {
        switch track.codec {
        case .aac: return aac(channels: track.source.channels)
        case .ac3: return dolby(ac3, channels: track.source.channels, sampleRate: track.timescale)
        case .eac3: return dolby(eac3, channels: track.source.channels, sampleRate: track.timescale)
        case .mp3: return track.openingFrame.flatMap(mp3(like:))
        case .flac: return flac(track)
        default: return nil
        }
    }

    /// Each channel's element with nothing in it: no gain, no bands, no tools.
    static func aac(channels: Int) -> [UInt8]? {
        // Which elements a channel layout has, in order: a single channel (0), a pair (1), the low frequencies (3).
        let layouts: [Int: [UInt32]] = [1: [0], 2: [1], 3: [0, 1], 4: [0, 1, 0], 5: [0, 1, 1], 6: [0, 1, 1, 3], 8: [0, 1, 1, 1, 3]]
        guard let elements = layouts[channels] else { return nil }
        var w = BitWriter()
        var tags: [UInt32: UInt32] = [:]
        for element in elements {
            w.write(element, 3)
            w.write(tags[element, default: 0], 4)
            tags[element, default: 0] += 1
            if element == 1 { w.write(0, 1) }                            // the pair's two windows are their own
            for _ in 0..<(element == 1 ? 2 : 1) {
                w.write(0, 8)                                            // gain
                w.write(0, 11)                                           // a long window with no bands
                w.write(0, 3)                                            // no pulses, no noise shaping, no gain control
            }
        }
        w.write(7, 3)
        return w.bytes
    }

    /// The track's own frame header with nothing after it: no side information means no sound.
    static func mp3(like frame: [UInt8]) -> [UInt8]? {
        guard frame.count > 40, frame[0] == 0xFF, frame[1] & 0xE0 == 0xE0 else { return nil }
        // The low bit of the second byte says there is no checksum, which would no longer be right.
        return [0xFF, frame[1] | 1, frame[2], frame[3]] + [UInt8](repeating: 0, count: frame.count - 4)
    }

    /// A block of zeros in the file's own depth and block size.
    private static func flac(_ track: MatroskaRemuxer.OutputTrack) -> [UInt8]? {
        let count = track.frameSamples
        guard count > 0, count <= 65536, (1...8).contains(track.source.channels) else { return nil }
        // The frame's own header is surer than the container; 0 there means "as the stream says".
        let code = track.openingFrame.flatMap { $0.count > 3 ? Int($0[3] >> 1) & 7 : nil } ?? 0
        let bits = [1: 8, 2: 12, 4: 16, 5: 20, 6: 24, 7: 32][code] ?? track.source.bitDepth ?? 16
        var encoder = FLACEncoder(sampleRate: Int(track.timescale), channels: track.source.channels, bitsPerSample: bits)
        return [Int32](repeating: 0, count: count * track.source.channels).withUnsafeBufferPointer { encoder.encodeFrame($0, count: count) }
    }

    private static func dolby(_ frames: [Int: String], channels: Int, sampleRate: UInt32) -> [UInt8]? {
        guard sampleRate == 48000 else { return nil }
        return frames[channels > 2 ? 6 : max(1, channels)].flatMap { Data(base64Encoded: $0) }.map { [UInt8]($0) }
    }

    // A frame of silence as FFmpeg encodes it at 48 kHz and 64 kb/s, for one, two and six channels.
    private static let ac3 = [
        1: "C3eQMQhAL4QpQ/51fPnz58+fPnz58+fPnz58+fPnz58+fPnz58+fPnz58+fPjL/BEAAAAA2vnz58222228ePHjx48ePHjx48btttvnzWtSgAAAAAbXz58+bbbbbePHjx48ePHjx48eN2223z5rWpQAAAAANr58+fNttttvHjx48ePHjx48ePG7bbb581rUoAAAAAG18+fPm22223jx48ePHjx48ePHjdttt8+a1qUAAAAADa+fPnzbbbbbx48ePHjx48ePHjxu222+fNa1KAAAAABtfPnz5ttttt48ePHjx48ePHjx43bbbfPmtakAAAAAAAAAAAAAAAAAAAAABLCg==",
        2: "C3e0nghAQ+EG8AEICAghAQEEVx8+fPnz58+fPnz7/nV8+fPnz58+fPj/nV8+fPnz58+fPjL/AkSJIAAAAAG18+fPm222228ePAAAAA2vnz58222223jx4YAAAAAABtfPnz5tttttvHjwAAAANr58+fNttttt48eGAAAAAAAbXz58+bbbbbbx48AAAADa+fPnzbbbbbePHhgAAAAAAG18+fPm222228ePAAAAA2vnz58222223jx4YAAAAAABtfPnz5tttttvHjwAAAANr58+fNttttt48eGAAAAAAAbXz58+bbbbbbx48AAAADa+fPnzbbbbbePHgAAAAAAAAADiVg==",
        6: "C3dDuQhA6/hAPv4AQgICCEBAQQgICCEBAQQgICBVXj58+fPnz58+fPn3/Or58+fPnz58+fH/Or58+fPnz58+fH/Or58+fPnz58+fH/Or58+fPnz58+fH/Or58+fPnz58+fH/OuX9tIkSJEiRJAAHeNa0B2tAd41oDta0B3jWgOD4AAAAB3jWtAdrQHeNaA7WtAd41oDg+AAAAAd41rQHa0B3jWgO1rQHeNaA4PgAAAAHeNa0B2tAd41oDta0B3jWgOD4AAAAB3jWtAdrQHeNaA7WtAd41oDg+AAAAAd41rQHa0B3jWgO1rQHeNaA4AAAAAAAAAAAAAAAAAAAAABslA==",
    ]
    private static let eac3 = [
        1: "C3cAfzKHwAAACDAh/zq+fPnz58+fPnz58+fPnz58+fPnz58+fPnz58+fPnz58+fAAAAAN8+fPm222228ePHjx48ePHjx48eNttvnjWta1rWtaAAAAA3z58+bbbbbbx48ePHjx48ePHjx4222+eNa1rWta1oAAAADfPnz5tttttvHjx48ePHjx48ePHjbbb541rWta1rWgAAAAN8+fPm222228ePHjx48ePHjx48eNttvnjWta1rWtaAAAAA3z58+bbbbbbx48ePHjx48ePHjx4222+eNa1rWta1oAAAADfPnz5tttttvHjx48ePHjx48ePHjbbb541rWta1rWgDTfw==",
        2: "C3cAfzSHwAAgAAAAQYAABAQEAQEBAY+fPnz58+fPnz59/zq+fPnz58+fPnx/zq+fPnz58+fPnwAAAAADfPnz5tttttvHjx48AAAADfPnzJtttttvHjx48AAAAABvnz58222223jx48eAAAABvnz5k222223jx48eAAAAAA3z58+bbbbbbx48ePAAAAA3z58ybbbbbbx48ePAAAAAAb58+fNttttt48ePHgAAAAb58+ZNttttt48ePHgAAAAAN8+fPm222228ePHjwAAAAN8+fMm222228ePHjwAAAAAG+fPnzbbbbbePHjx4AAAAG+fPmTbbbbbePHjx4AAAAADODg==",
        6: "C3cAfz+HwAAgAAAAAgAAAANwHwAEBAQBAQEAQEBAEBAQBAQEGPnz58+fPnz58+ff86vnz58+fPnz58f86vnz58+fPnz58f86vnz58+fPnz58f86vnz58+fPnz58f86vnz58+fPnz58f86gAAHjWtaAA1rQAHjWtAAa1rQAHjWtAAAAADxrWtAAa1oADxrWgANa1oADxrWgAAAAB41rWgANa0AB41rQAGta0AB41rQAAAAA8a1rQAGtaAA8a1oADWtaAA8a1oAAAAAeNa1oADWtAAeNa0ABrWtAAeNa0AAAAAPGta0ABrWgAPGtaAA1rWgAPGtaAAAAAAAAAAAADrYA==",
    ]
}
