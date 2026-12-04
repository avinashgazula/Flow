import Foundation

/// Repairs the sample description of single-layer Dolby Vision files carried over from a Blu-ray remux.
/// Edits are absolute byte offsets and never change the file length or the encoded samples.
public enum MP4DolbyVision {
    private struct Box {
        let type: String
        let offset: Int
        let payload: Int
        let end: Int
    }

    public static func corrections(in source: any ByteSource, length: Int) async throws -> [Int: UInt8] {
        guard length >= 8 else { return [:] }
        let prefix = try await source.read(0..<Int64(min(length, 64 * 1024)))
        var offset = 0
        for _ in 0..<16 {
            guard offset <= length - 8 else { return [:] }
            let inPrefix = offset <= prefix.count - 16
            let bytes = inPrefix ? prefix : try await source.read(Int64(offset)..<Int64(offset + min(16, length - offset)))
            let base = inPrefix ? 0 : offset
            guard let box = Self.box(in: bytes, at: offset - base, before: length - base) else { return [:] }
            if box.type == "moov" {
                if inPrefix {
                    let result = corrections(in: prefix, movie: box)
                    if result.inspectedVideo || box.end <= prefix.count { return result.bytes }
                }
                let size = box.end - box.offset
                let available = min(size, 4 * 1024 * 1024)
                let movie = try await source.read(Int64(offset)..<Int64(offset + available))
                guard let root = self.box(in: movie, at: 0, before: size) else { return [:] }
                return Dictionary(uniqueKeysWithValues: corrections(in: movie, movie: root).bytes.map { (offset + $0.key, $0.value) })
            }
            offset = base + box.end
        }
        return [:]
    }

    private static func corrections(in bytes: [UInt8], movie: Box) -> (inspectedVideo: Bool, bytes: [Int: UInt8]) {
        var inspected = false
        var edits: [Int: UInt8] = [:]
        for track in children(in: bytes, from: movie.payload, before: movie.end) where track.type == "trak" {
            guard let media = child("mdia", in: track, bytes: bytes),
                  let mediaInfo = child("minf", in: media, bytes: bytes),
                  let table = child("stbl", in: mediaInfo, bytes: bytes),
                  let descriptions = child("stsd", in: table, bytes: bytes), descriptions.end - descriptions.payload >= 8 else { continue }
            for entry in children(in: bytes, from: descriptions.payload + 8, before: descriptions.end) where entry.type == "hvc1" {
                guard entry.end <= bytes.count, entry.end - entry.payload >= 78 else { continue }
                inspected = true
                let attributes = children(in: bytes, from: entry.payload + 78, before: entry.end)
                guard let color = attributes.first(where: { $0.type == "colr" }), color.end - color.payload >= 11,
                      bytes[color.payload..<(color.payload + 10)].elementsEqual([0x6E, 0x63, 0x6C, 0x78, 0, 9, 0, 16, 0, 9]),
                      let record = attributes.first(where: { $0.type == "dvvC" || $0.type == "dvcC" }), record.end - record.payload >= 5 else { continue }
                let settings = record.payload
                // Profile 8 with RPU and base layer present, no enhancement layer, and an HDR10 base.
                // Compatibility 6 belongs to the Blu-ray Profile 7 input, so signal Profile 8.1.
                guard bytes[settings] == 1, bytes[settings + 2] >> 1 == 8, bytes[settings + 3] & 7 == 5,
                      bytes[settings + 4] >> 4 == 6 else { continue }
                for (index, value) in "dvh1".utf8.enumerated() { edits[entry.offset + 4 + index] = value }
                edits[settings + 4] = (bytes[settings + 4] & 15) | 0x10
            }
        }
        return (inspected, edits)
    }

    private static func child(_ type: String, in parent: Box, bytes: [UInt8]) -> Box? {
        children(in: bytes, from: parent.payload, before: parent.end).first { $0.type == type }
    }

    private static func children(in bytes: [UInt8], from start: Int, before end: Int) -> [Box] {
        var results: [Box] = []
        var offset = start
        while let child = box(in: bytes, at: offset, before: end) {
            results.append(child)
            offset = child.end
        }
        return results
    }

    private static func box(in bytes: [UInt8], at offset: Int, before end: Int) -> Box? {
        guard offset <= min(end, bytes.count) - 8 else { return nil }
        let type = String(decoding: bytes[(offset + 4)..<(offset + 8)], as: UTF8.self)
        var size = bytes[offset..<(offset + 4)].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        let headerLength = size == 1 ? 16 : 8
        if size == 1 {
            guard offset <= min(end, bytes.count) - 16 else { return nil }
            size = bytes[(offset + 8)..<(offset + 16)].reduce(0) { ($0 << 8) | UInt64($1) }
        } else if size == 0 {
            size = UInt64(end - offset)
        }
        guard size >= UInt64(headerLength), size <= UInt64(end - offset) else { return nil }
        return Box(type: type, offset: offset, payload: offset + headerLength, end: offset + Int(size))
    }
}
