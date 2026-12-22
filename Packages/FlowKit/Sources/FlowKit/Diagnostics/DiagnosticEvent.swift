import Foundation

/// One thing that happened, as numbers and short codes. There is deliberately nowhere to put a sentence: a title, an address
/// or an error's own words could say what someone watches or where from, and none of that may leave the device
/// (docs/DIAGNOSTICS.md).
public struct DiagnosticEvent: Codable, Equatable, Sendable {
    /// Milliseconds since 1970.
    public var t: Int
    /// What kind of thing, such as "hang" or "play.stall".
    public var k: String
    /// The screen it happened on, such as "home" or "player".
    public var s: String?
    public var n: [String: Double]?
    public var x: [String: String]?
    /// Return addresses as `image+offset`, innermost first, for a crash or a hang.
    public var stack: [String]?

    public init(_ kind: String, screen: String? = nil, numbers: [String: Double] = [:], codes: [String: String] = [:], stack: [String]? = nil, at date: Date = Date()) {
        t = Int(date.timeIntervalSince1970 * 1000)
        k = kind
        s = screen.map(Self.code)
        let finite = numbers.filter(\.value.isFinite).mapValues { ($0 * 1000).rounded() / 1000 }
        n = finite.isEmpty ? nil : finite
        let short = codes.mapValues(Self.code)
        x = short.isEmpty ? nil : short
        self.stack = stack.map { $0.prefix(64).map { String($0.prefix(160)) } }
    }

    /// A code is one short word. Anything else (a message, an address, a file name that slipped in) loses the characters that
    /// would make it readable as one, and most of its length.
    static func code(_ text: String) -> String {
        guard !text.contains("://"), !text.contains("@") else { return "withheld" }
        return String(text.unicodeScalars.filter { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "-_.:+/ ".unicodeScalars.contains($0)) }.prefix(48).map(Character.init))
    }

    /// The last path component may end in a title or a signed token instead of a format.
    /// Only known media extensions can leave the device.
    public static func container(_ url: URL?) -> String {
        guard let ext = url?.pathExtension.lowercased(),
              ContainerDetector.nativeExtensions.contains(ext) || ContainerDetector.matroskaExtensions.contains(ext)
                || ContainerDetector.unsupportedExtensions[ext] != nil else { return "unknown" }
        return ext
    }

    /// An error as its domain and number, never its words.
    public static func code(of error: Error) -> String {
        if let error = error as? FlowError {
            switch error {
            case .http(let status, _): return "http.\(status)"
            case .invalidURL: return "flow.url"
            case .decoding: return "flow.decoding"
            case .missingCredential: return "flow.credential"
            case .unauthorized: return "http.401"
            case .notFound: return "http.404"
            case .rateLimited: return "http.429"
            case .unsupported: return "flow.unsupported"
            case .cancelled: return "flow.cancelled"
            case .timedOut: return "flow.timeout"
            case .pending: return "flow.pending"
            case .offline: return "flow.offline"
            }
        }
        let error = error as NSError
        return "\(error.domain.split(separator: ".").last.map(String.init) ?? error.domain).\(error.code)"
    }
}

/// A batch of events as the server takes it.
public struct DiagnosticReport: Codable, Equatable, Sendable {
    public var v = 1
    /// Made up by the app when sharing is turned on, so reports from one device can be told from another's and nothing more.
    public var install: String
    public var platform: String
    public var os: String
    /// The model, such as "AppleTV11,1".
    public var device: String
    public var build: String
    /// The app's own code images by name, to turn a stack into function names with the build's symbols.
    public var images: [String: String]
    public var events: [DiagnosticEvent]

    public init(install: String, platform: String, os: String, device: String, build: String, images: [String: String], events: [DiagnosticEvent]) {
        self.install = install
        self.platform = platform
        self.os = os
        self.device = device
        self.build = build
        self.images = images
        self.events = events
    }
}
