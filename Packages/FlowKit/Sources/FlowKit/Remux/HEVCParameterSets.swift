/// The parameter sets already carried by the HEVC sample description.
struct HEVCParameterSets: Sendable {
    private var units: [[UInt8]] = []
    private let lengthSize: Int

    init(configuration: [UInt8], lengthSize: Int) {
        self.lengthSize = lengthSize
        guard configuration.count >= 23 else { return }
        var offset = 23
        for _ in 0..<Int(configuration[22]) {
            guard offset + 3 <= configuration.count else { break }
            let type = configuration[offset] & 0x3f
            let count = Int(configuration[offset + 1]) << 8 | Int(configuration[offset + 2])
            offset += 3
            for _ in 0..<count {
                guard offset + 2 <= configuration.count else { return }
                let size = Int(configuration[offset]) << 8 | Int(configuration[offset + 1])
                offset += 2
                guard size <= configuration.count - offset else { return }
                if size > 0, (32...34).contains(type) {
                    units.append(Array(configuration[offset..<(offset + size)]))
                }
                offset += size
            }
        }
    }

    static func isMissing(from configuration: [UInt8]) -> Bool {
        guard configuration.count >= 23 else { return false }
        let types = HEVCParameterSets(configuration: configuration, lengthSize: 4).units.map { ($0[0] >> 1) & 0x3f }
        return Set(types).count < 3
    }

    /// Some releases leave the parameter sets out of the file's header and carry them only with the pictures. Apple's
    /// decoder wants them before the first one and refuses the film otherwise, so they are copied from its first keyframe.
    /// All three come from there, as one from the header might belong to another encode. Anything else the header has stays.
    static func completed(_ configuration: [UInt8], from keyframe: [UInt8]) -> [UInt8]? {
        guard isMissing(from: configuration) else { return nil }
        let lengthSize = Int(configuration[21] & 3) + 1
        var found: [UInt8: [[UInt8]]] = [:]
        var offset = 0
        while offset < keyframe.count {
            let start = offset + lengthSize
            guard start <= keyframe.count else { return nil }
            let size = keyframe[offset..<start].reduce(0) { ($0 << 8) | Int($1) }
            guard size >= 2, size <= keyframe.count - start else { return nil }
            let type = (keyframe[start] >> 1) & 0x3f
            if (32...34).contains(type), size <= Int(UInt16.max) {
                let unit = Array(keyframe[start..<(start + size)])
                if found[type]?.contains(unit) != true { found[type, default: []].append(unit) }
            }
            offset = start + size
        }
        guard found.count == 3 else { return nil }
        let others = otherArrays(in: configuration)
        var out = Array(configuration[..<22]) + [UInt8(truncatingIfNeeded: 3 + others.count)]
        for type in UInt8(32)...34 {
            let units = found[type] ?? []
            out += [0x80 | type, UInt8(truncatingIfNeeded: units.count >> 8), UInt8(truncatingIfNeeded: units.count)]
            for unit in units { out += [UInt8(unit.count >> 8), UInt8(unit.count & 0xff)] + unit }
        }
        return others.reduce(out, +)
    }

    /// The header's arrays of anything but parameter sets, such as HDR notes, each as it was written.
    private static func otherArrays(in configuration: [UInt8]) -> [[UInt8]] {
        var arrays: [[UInt8]] = []
        var offset = 23
        for _ in 0..<Int(configuration[22]) {
            let start = offset
            guard offset + 3 <= configuration.count else { break }
            let count = Int(configuration[offset + 1]) << 8 | Int(configuration[offset + 2])
            offset += 3
            for _ in 0..<count {
                guard offset + 2 <= configuration.count else { return arrays }
                offset += 2 + (Int(configuration[offset]) << 8 | Int(configuration[offset + 1]))
                guard offset <= configuration.count else { return arrays }
            }
            if !(32...34).contains(configuration[start] & 0x3f) { arrays.append(Array(configuration[start..<offset])) }
        }
        return arrays
    }

    /// Remove exact duplicates of the VPS, SPS and PPS from hvc1/dvh1 samples. Retain unknown
    /// parameter sets, video data, and Dolby Vision RPUs. Unchanged samples reuse their original storage.
    func removingRepeatedUnits(from data: [UInt8]) -> [UInt8] {
        guard !units.isEmpty, (1...4).contains(lengthSize) else { return data }
        var result: [UInt8]?
        var offset = 0
        var keptFrom = 0
        while offset + lengthSize <= data.count {
            let start = offset + lengthSize
            let size = data[offset..<start].reduce(0) { ($0 << 8) | Int($1) }
            guard size >= 2, size <= data.count - start else { return data }
            let end = start + size
            if (32...34).contains((data[start] >> 1) & 0x3f),
               units.contains(where: { data[start..<end].elementsEqual($0) }) {
                if result == nil { result = [] }
                result?.append(contentsOf: data[keptFrom..<offset])
                keptFrom = end
            }
            offset = end
        }
        guard offset == data.count, var result else { return data }
        result.append(contentsOf: data[keptFrom...])
        return result
    }
}
