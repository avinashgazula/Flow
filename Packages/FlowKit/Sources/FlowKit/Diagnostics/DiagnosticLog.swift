import Foundation

/// Events waiting to be sent, in a small file that outlives the app: the ones just before a crash are the ones that explain it.
/// One JSON object a line, so what was written stays readable however the app ended.
public final class DiagnosticLog: @unchecked Sendable {
    /// Past this the older half goes: a device that can't send for weeks shouldn't fill up.
    static let maxBytes = 1_500_000
    /// The most sent at once, well under the server's limit.
    static let batchBytes = 60_000

    private let queue = DispatchQueue(label: "app.flow.diagnostics", qos: .utility)
    private let url: URL
    private var waiting: [DiagnosticEvent] = []
    private var flushIsDue = false

    public init(directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        url = directory.appendingPathComponent("events.jsonl")
    }

    public func add(_ event: DiagnosticEvent) {
        queue.async { [self] in
            waiting.append(event)
            guard !flushIsDue else { return }
            flushIsDue = true
            queue.asyncAfter(deadline: .now() + 2) { self.write() }
        }
    }

    /// Everything so far is in the file when this returns.
    public func flush() { queue.sync { write() } }

    private func write() {
        flushIsDue = false
        guard !waiting.isEmpty else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var data = Data()
        for event in waiting {
            guard let line = try? encoder.encode(event) else { continue }
            data += line
            data.append(0x0A)
        }
        waiting = []
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            let size = (try? handle.seekToEnd()) ?? 0
            try? handle.write(contentsOf: data)
            if Int(size) + data.count > Self.maxBytes { trim() }
        } else {
            try? data.write(to: url, options: .atomic)
            if data.count > Self.maxBytes { trim() }
        }
    }

    private func trim() {
        guard let data = try? Data(contentsOf: url), let cut = data[max(data.count / 2, data.count - Self.maxBytes)...].firstIndex(of: 0x0A) else { return }
        try? Data(data[(cut + 1)...]).write(to: url, options: .atomic)
    }

    /// The oldest events, up to one report's worth, and how much of the file they take up; nil when there are none.
    public func batch() -> (events: [DiagnosticEvent], bytes: Int)? {
        queue.sync {
            write()
            guard let data = try? Data(contentsOf: url), !data.isEmpty else { return nil }
            var end = min(data.count, Self.batchBytes)
            // Whole lines only. One longer than a batch is taken by itself.
            if end < data.count {
                end = (data[..<end].lastIndex(of: 0x0A) ?? data[end...].firstIndex(of: 0x0A)).map { $0 + 1 } ?? data.count
            }
            let decoder = JSONDecoder()
            return (data[..<end].split(separator: 0x0A).compactMap { try? decoder.decode(DiagnosticEvent.self, from: Data($0)) }, end)
        }
    }

    /// Forgets the first `bytes` of the file, once they have been sent.
    public func drop(bytes: Int) {
        queue.sync {
            guard let data = try? Data(contentsOf: url) else { return }
            if bytes >= data.count { try? FileManager.default.removeItem(at: url) } else { try? Data(data[bytes...]).write(to: url, options: .atomic) }
        }
    }

    public func clear() {
        queue.sync {
            waiting = []
            try? FileManager.default.removeItem(at: url)
        }
    }
}

/// Reads what `flow_crash_install`'s handler left behind.
public enum CrashFile {
    public struct Crash: Equatable, Sendable {
        public var signal: Int
        public var code: Int
        public var address: UInt
        public var frames: [UInt]
    }

    public static func read(_ text: String) -> Crash? {
        let lines = text.split(separator: "\n")
        guard let head = lines.first?.split(separator: " "), head.count == 3, let signal = Int(head[0], radix: 16),
              let code = UInt(head[1], radix: 16), let address = UInt(head[2], radix: 16) else { return nil }
        return Crash(signal: signal, code: Int(bitPattern: code), address: address, frames: lines.dropFirst().compactMap { UInt($0, radix: 16) })
    }

    public static func name(ofSignal number: Int) -> String {
        [4: "SIGILL", 5: "SIGTRAP", 6: "SIGABRT", 8: "SIGFPE", 10: "SIGBUS", 11: "SIGSEGV"][number] ?? "signal.\(number)"
    }
}

/// The code loaded into the app and where, to say which image an address is in.
public struct ImageMap: Codable, Equatable, Sendable {
    public struct Image: Codable, Equatable, Sendable {
        public var name: String
        public var uuid: String
        public var start: UInt
        public var end: UInt
        /// Shipped inside the app, so its names are in the build's own symbols.
        public var isOurs: Bool
        public init(name: String, uuid: String, start: UInt, end: UInt, isOurs: Bool) {
            self.name = name
            self.uuid = uuid
            self.start = start
            self.end = end
            self.isOurs = isOurs
        }
    }

    /// In address order.
    public let images: [Image]

    public init(_ images: [Image]) { self.images = images.sorted { $0.start < $1.start } }

    /// `Marquee+0x1a2b`, or the bare address when it is in none of them.
    public func place(_ address: UInt) -> String {
        var low = 0, high = images.count
        while low < high {
            let middle = (low + high) / 2
            if images[middle].start <= address { low = middle + 1 } else { high = middle }
        }
        guard low > 0, address < images[low - 1].end else { return "0x" + String(address, radix: 16) }
        return "\(images[low - 1].name)+0x" + String(address - images[low - 1].start, radix: 16)
    }

    public var ours: [String: String] { Dictionary(images.filter(\.isOurs).map { ($0.name, $0.uuid) }, uniquingKeysWith: { a, _ in a }) }
}
