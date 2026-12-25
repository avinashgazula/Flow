import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum HTTPMethod: String, Sendable {
    case get = "GET", post = "POST", put = "PUT", delete = "DELETE", patch = "PATCH"
    case propfind = "PROPFIND", head = "HEAD"
}

public enum FlowError: Error, LocalizedError, Equatable, Sendable {
    case invalidURL(String)
    case http(status: Int, body: String?)
    case decoding(String)
    case missingCredential(String)
    case unauthorized
    case notFound
    case rateLimited(retryAfter: TimeInterval?)
    case unsupported(String)
    case cancelled
    case timedOut
    case pending
    /// No connection, or the server couldn't be reached.
    case offline(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL(let url): return "Invalid URL: \(url)"
        case .http(let status, _): return "The server responded with status \(status)."
        case .decoding(let detail): return "Unexpected response: \(detail)"
        case .missingCredential(let name): return "Add your \(name) in Settings to use this feature."
        case .unauthorized: return "Your session expired. Sign in again."
        case .notFound: return "Not found."
        case .rateLimited(let wait):
            // A service that counts by the day says how long is left of it.
            guard let wait, wait >= 600 else { return "Too many requests. Try again in a moment." }
            let hours = Int((wait / 3600).rounded(.up))
            return hours == 1 ? "Too many requests for today. Try again in an hour." : "Too many requests for today. Try again in \(hours) hours."
        case .unsupported(let detail): return detail
        case .cancelled: return "Cancelled."
        case .timedOut: return "That took too long to answer. Check your connection and try again."
        case .pending: return "Waiting for authorization."
        case .offline(let message): return message
        }
    }
}

/// A request description independent of URLSession so services stay testable.
public struct HTTPRequest: Sendable {
    public var method: HTTPMethod
    public var url: URL
    public var query: [URLQueryItem]
    public var headers: [String: String]
    public var body: Data?
    public var timeout: TimeInterval
    /// Nil keeps the session's default, which honours the server's caching headers.
    public var cachePolicy: URLRequest.CachePolicy?

    public init(_ method: HTTPMethod = .get, url: URL, query: [URLQueryItem] = [], headers: [String: String] = [:], body: Data? = nil, timeout: TimeInterval = 20,
                cachePolicy: URLRequest.CachePolicy? = nil) {
        self.method = method
        self.url = url
        self.query = query
        self.headers = headers
        self.body = body
        self.timeout = timeout
        self.cachePolicy = cachePolicy
    }

    public init(_ method: HTTPMethod = .get, _ string: String, query: [String: String?] = [:], headers: [String: String] = [:], body: Data? = nil, timeout: TimeInterval = 20) throws {
        guard let url = URL(string: string) else { throw FlowError.invalidURL(string) }
        let items = query.compactMap { key, value in value.map { URLQueryItem(name: key, value: $0) } }.sorted { $0.name < $1.name }
        self.init(method, url: url, query: items, headers: headers, body: body, timeout: timeout)
    }

    public mutating func setJSONBody<T: Encodable>(_ value: T, encoder: JSONEncoder = .flow) throws {
        body = try encoder.encode(value)
        headers["Content-Type"] = "application/json"
    }

    public var urlRequest: URLRequest {
        var finalURL = url
        if !query.isEmpty, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            components.queryItems = (components.queryItems ?? []) + query
            // `+` is legal in queries but many APIs read it as a space.
            components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            finalURL = components.url ?? url
        }
        var request = URLRequest(url: finalURL, timeoutInterval: timeout)
        request.httpMethod = method.rawValue
        request.httpBody = body
        if let cachePolicy { request.cachePolicy = cachePolicy }
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        if request.value(forHTTPHeaderField: "Accept") == nil {
            request.setValue("application/json", forHTTPHeaderField: "Accept")
        }
        return request
    }
}

public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionTransport: HTTPTransport {
    public let session: URLSession

    public init(session: URLSession = .shared) { self.session = session }

    /// An address with a sign-in in it is asked for without, and the sign-in given when the server wants it.
    private func load(_ request: URLRequest) async throws -> (Data, URLResponse) {
        guard let signIn = AddressSignIn(request.url) else { return try await session.data(for: request) }
        var request = request
        request.url = signIn.address
        #if canImport(FoundationNetworking)
        request.setValue(signIn.basicHeader, forHTTPHeaderField: "Authorization")
        return try await session.data(for: request)
        #else
        return try await session.data(for: request, delegate: signIn)
        #endif
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        if WriteGuard.isOn, WriteGuard.refuses(request) { throw FlowError.http(status: 403, body: nil) }
        do {
            let (data, response) = try await load(request)
            guard let http = response as? HTTPURLResponse else { throw FlowError.decoding("Non-HTTP response") }
            return (data, http)
        } catch let error as URLError {
            switch error.code {
            case .cancelled: throw FlowError.cancelled
            case .timedOut: throw FlowError.timedOut
            default: throw FlowError.from(error)
            }
        }
    }
}

extension FlowError {
    /// URLSession's errors in words a viewer can act on ("NSURLErrorDomain error -1009" says nothing).
    public static func from(_ error: URLError) -> Error {
        switch error.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff:
            return FlowError.offline("You're offline. Check your connection and try again.")
        case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
            let host = error.failingURL?.host.map { " \($0)" } ?? ""
            return FlowError.offline("Couldn't reach\(host). Check your connection, or try again in a moment.")
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot:
            return FlowError.offline("Couldn't make a secure connection. If you're on public Wi-Fi, sign in to it first.")
        case .cancelled: return FlowError.cancelled
        case .timedOut: return FlowError.timedOut
        default: return error
        }
    }
}

/// Fails every request as a device with no connection would, for seeing how screens behave
/// offline without turning off the Mac's network (the `-FlowOffline YES` launch argument).
public struct OfflineTransport: HTTPTransport {
    private var end = Date.distantFuture
    private var network: HTTPTransport = URLSessionTransport()
    public init() {}
    /// Offline until `date`, and then the network.
    public static func until(_ date: Date, then network: HTTPTransport = URLSessionTransport()) -> OfflineTransport {
        var transport = OfflineTransport()
        transport.end = date
        transport.network = network
        return transport
    }
    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        if Date() >= end { return try await network.send(request) }
        throw URLError(.notConnectedToInternet)
    }
}

/// Thin JSON-over-HTTP client shared by every service.
public struct HTTPClient: Sendable {
    public var transport: HTTPTransport
    public var userAgent: String

    public init(transport: HTTPTransport = URLSessionTransport(), userAgent: String = "Marquee/1.0") {
        self.transport = transport
        self.userAgent = userAgent
    }

    @discardableResult
    public func data(_ request: HTTPRequest, acceptStatus: Range<Int> = 200..<300) async throws -> (Data, HTTPURLResponse) {
        var urlRequest = request.urlRequest
        if urlRequest.value(forHTTPHeaderField: "User-Agent") == nil {
            urlRequest.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        }
        let data: Data, response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(urlRequest)
        } catch let error as URLError {
            throw FlowError.from(error)
        }
        guard acceptStatus.contains(response.statusCode) else {
            switch response.statusCode {
            case 401, 403: throw FlowError.unauthorized
            case 404: throw FlowError.notFound
            case 429:
                let retry = (response.value(forHTTPHeaderField: "Retry-After")).flatMap(TimeInterval.init)
                throw FlowError.rateLimited(retryAfter: retry)
            default:
                throw FlowError.http(status: response.statusCode, body: String(data: data.prefix(500), encoding: .utf8))
            }
        }
        return (data, response)
    }

    public nonisolated func json<T: Decodable & Sendable>(_ type: T.Type = T.self, _ request: HTTPRequest, decoder: @autoclosure () -> JSONDecoder = .flow) async throws -> T {
        let (data, _) = try await data(request)
        do {
            return try decoder().decode(T.self, from: data)
        } catch {
            throw FlowError.decoding("\(T.self): \(error)")
        }
    }

    public func send(_ request: HTTPRequest) async throws {
        _ = try await data(request)
    }
}

// MARK: - Coders

extension JSONDecoder {
    /// Accepts the date shapes used by TMDb ("2024-05-01"), Trakt (ISO-8601 with fractions) and others.
    public static var flow: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            if let seconds = try? container.decode(Double.self) {
                return Date(timeIntervalSince1970: seconds > 10_000_000_000 ? seconds / 1000 : seconds)
            }
            let string = try container.decode(String.self)
            if let date = FlowDate.parse(string) { return date }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unrecognised date \(string)")
        }
        return decoder
    }
}

extension JSONEncoder {
    public static var flow: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(FlowDate.iso8601String(date))
        }
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}

public enum FlowDate {
    private static let lock = NSLock()
    nonisolated(unsafe) private static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    nonisolated(unsafe) private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    private static let spaceFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    private enum FastParseResult {
        case matched(Date?)
        case fallback
    }

    public static func parse(_ raw: String) -> Date? {
        switch parseFastASCII(raw) {
        case .matched(let date): return date
        case .fallback: break
        }
        let string = raw.trimmingCharacters(in: .whitespaces)
        guard !string.isEmpty else { return nil }
        lock.lock(); defer { lock.unlock() }
        if let d = isoFractional.date(from: string) { return d }
        if let d = iso.date(from: string) { return d }
        // Jellyfin emits 7 fractional digits, which ISO8601DateFormatter rejects.
        if string.contains("T"), let dot = string.firstIndex(of: ".") {
            let trimmed = String(string[..<dot]) + (string.hasSuffix("Z") ? "Z" : "")
            if let d = iso.date(from: trimmed.hasSuffix("Z") ? trimmed : trimmed + "Z") { return d }
        }
        if let d = spaceFormatter.date(from: string) { return d }
        if string.count >= 10, let d = dayFormatter.date(from: String(string.prefix(10))) { return d }
        return nil
    }

    public static func day(_ date: Date) -> String {
        let sec = date.timeIntervalSince1970
        if sec.isFinite {
            let days = Int64(floor(sec / 86_400.0))
            let (year, month, day) = civilFromDays(days)
            if (0...9999).contains(year) {
                var bytes = [UInt8](repeating: 0x30, count: 10)
                write4(&bytes, at: 0, year)
                bytes[4] = 0x2D
                write2(&bytes, at: 5, month)
                bytes[7] = 0x2D
                write2(&bytes, at: 8, day)
                return String(decoding: bytes, as: UTF8.self)
            }
        }
        lock.lock(); defer { lock.unlock() }
        return dayFormatter.string(from: date)
    }

    public static func iso8601String(_ date: Date) -> String {
        let sec = date.timeIntervalSince1970
        if sec.isFinite {
            let scaled = (sec * 1000.0).rounded()
            if abs(scaled) < 2.5e14 {
                let totalMs = Int64(scaled)
                let days = totalMs >= 0 ? totalMs / 86_400_000 : (totalMs - 86_399_999) / 86_400_000
                let msOfDay = Int(totalMs - days * 86_400_000)
                let (year, month, day) = civilFromDays(days)
                if (0...9999).contains(year) {
                    let hh = msOfDay / 3_600_000
                    let rem1 = msOfDay % 3_600_000
                    let mm = rem1 / 60_000
                    let rem2 = rem1 % 60_000
                    let ss = rem2 / 1_000
                    let ms = rem2 % 1_000
                    var bytes = [UInt8](repeating: 0x30, count: 24)
                    write4(&bytes, at: 0, year)
                    bytes[4] = 0x2D
                    write2(&bytes, at: 5, month)
                    bytes[7] = 0x2D
                    write2(&bytes, at: 8, day)
                    bytes[10] = 0x54 // 'T'
                    write2(&bytes, at: 11, hh)
                    bytes[13] = 0x3A // ':'
                    write2(&bytes, at: 14, mm)
                    bytes[16] = 0x3A
                    write2(&bytes, at: 17, ss)
                    bytes[19] = 0x2E // '.'
                    write3(&bytes, at: 20, ms)
                    bytes[23] = 0x5A // 'Z'
                    return String(decoding: bytes, as: UTF8.self)
                }
            }
        }
        lock.lock(); defer { lock.unlock() }
        return isoFractional.string(from: date)
    }

    /// Lock-free ASCII parser for ISO-8601 (`YYYY-MM-DD`, `YYYY-MM-DDTHH:MM:SS[.fff][Z|±HH:MM]`)
    /// and SQL timestamps (`YYYY-MM-DD HH:MM:SS`). Returns nil for unrecognized/non-ASCII inputs
    /// so `parse` can fall back cleanly.
    private static func parseFastASCII(_ raw: String) -> FastParseResult {
        if let decided = raw.utf8.withContiguousStorageIfAvailable({ parseASCIIBytes($0) }) {
            return decided
        }
        return raw.withCString { ptr -> FastParseResult in
            let len = raw.utf8.count
            return ptr.withMemoryRebound(to: UInt8.self, capacity: len) { uPtr in
                parseASCIIBytes(UnsafeBufferPointer(start: uPtr, count: len))
            }
        }
    }

    private static func parseASCIIBytes(_ bytes: UnsafeBufferPointer<UInt8>) -> FastParseResult {
        var s = 0
        var e = bytes.count
        while s < e, isWhitespaceByte(bytes[s]) { s += 1 }
        while e > s, isWhitespaceByte(bytes[e - 1]) { e -= 1 }
        let len = e - s
        // Non-ASCII whitespace or multi-byte characters at edges fall back to String trimmer.
        guard len >= 10 else { return len == 0 ? .matched(nil) : .fallback }
        guard bytes[s] < 0x80, bytes[e - 1] < 0x80 else { return .fallback }

        guard let year = readDigits(bytes, s, 4),
              bytes[s + 4] == 0x2D,
              let month = readDigits(bytes, s + 5, 2),
              bytes[s + 7] == 0x2D,
              let day = readDigits(bytes, s + 8, 2) else { return .fallback }
        guard (1...12).contains(month), (1...daysInMonth(year: year, month: month)).contains(day) else {
            return .matched(nil)
        }
        let daySeconds = Double(daysFromCivil(year: year, month: month, day: day)) * 86_400.0
        if len == 10 { return .matched(Date(timeIntervalSince1970: daySeconds)) }

        let sep = bytes[s + 10]
        guard sep == 0x54 || sep == 0x20 else { return .fallback }
        guard len >= 19,
              let hour = readDigits(bytes, s + 11, 2),
              bytes[s + 13] == 0x3A,
              let minute = readDigits(bytes, s + 14, 2),
              bytes[s + 16] == 0x3A,
              let second = readDigits(bytes, s + 17, 2) else { return .fallback }
        guard (0...23).contains(hour), (0...59).contains(minute), (0...59).contains(second) else {
            return .matched(nil)
        }

        var idx = s + 19
        var frac = 0.0
        var sawDot = false
        if sep == 0x20 {
            guard idx == e else { return .fallback }
            return .matched(Date(timeIntervalSince1970: daySeconds + Double(hour * 3600 + minute * 60 + second)))
        }

        if idx < e, bytes[idx] == 0x2E {
            sawDot = true
            idx += 1
            var digits = 0
            var num = 0
            var scale = 1.0
            while idx < e {
                let b = bytes[idx]
                guard b >= 0x30 && b <= 0x39 else { break }
                if digits < 9 {
                    num = num * 10 + Int(b - 0x30)
                    scale *= 10.0
                }
                digits += 1
                idx += 1
            }
            guard digits > 0 else { return .fallback }
            frac = Double(num) / scale
        }

        var offsetSeconds = 0
        if idx < e {
            let tz = bytes[idx]
            if tz == 0x5A {
                idx += 1
                guard idx == e else { return .fallback }
            } else if tz == 0x2B || tz == 0x2D {
                let sign = tz == 0x2B ? 1 : -1
                idx += 1
                guard let oh = readDigits(bytes, idx, 2), oh <= 23 else { return .fallback }
                idx += 2
                if idx < e, bytes[idx] == 0x3A { idx += 1 }
                guard let om = readDigits(bytes, idx, 2), om <= 59 else { return .fallback }
                idx += 2
                guard idx == e else { return .fallback }
                offsetSeconds = sign * (oh * 3600 + om * 60)
            } else {
                return .fallback
            }
        } else if !sawDot {
            return .fallback
        }

        let total = daySeconds + Double(hour * 3600 + minute * 60 + second) + frac - Double(offsetSeconds)
        return .matched(Date(timeIntervalSince1970: total))
    }

    @inline(__always)
    private static func isWhitespaceByte(_ b: UInt8) -> Bool {
        b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D
    }

    @inline(__always)
    private static func readDigits(_ bytes: UnsafeBufferPointer<UInt8>, _ offset: Int, _ count: Int) -> Int? {
        guard offset + count <= bytes.count else { return nil }
        var value = 0
        for i in 0..<count {
            let b = bytes[offset + i]
            guard b >= 0x30 && b <= 0x39 else { return nil }
            value = value * 10 + Int(b - 0x30)
        }
        return value
    }

    @inline(__always)
    private static func daysInMonth(year: Int, month: Int) -> Int {
        switch month {
        case 1, 3, 5, 7, 8, 10, 12: return 31
        case 4, 6, 9, 11: return 30
        case 2: return (year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)) ? 29 : 28
        default: return 0
        }
    }

    @inline(__always)
    private static func daysFromCivil(year: Int, month: Int, day: Int) -> Int64 {
        let y = Int64(year) - (month <= 2 ? 1 : 0)
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (Int64(month) + (month > 2 ? -3 : 9)) + 2) / 5 + Int64(day) - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    @inline(__always)
    private static func civilFromDays(_ z: Int64) -> (year: Int, month: Int, day: Int) {
        let z1 = z + 719_468
        let era = (z1 >= 0 ? z1 : z1 - 146_096) / 146_097
        let doe = z1 - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365
        let y = yoe + era * 400
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = Int(doy - (153 * mp + 2) / 5 + 1)
        let m = Int(mp + (mp < 10 ? 3 : -9))
        return (Int(y) + (m <= 2 ? 1 : 0), m, d)
    }

    @inline(__always)
    private static func write2(_ bytes: inout [UInt8], at i: Int, _ value: Int) {
        bytes[i] = UInt8(0x30 + (value / 10) % 10)
        bytes[i + 1] = UInt8(0x30 + value % 10)
    }

    @inline(__always)
    private static func write3(_ bytes: inout [UInt8], at i: Int, _ value: Int) {
        bytes[i] = UInt8(0x30 + (value / 100) % 10)
        bytes[i + 1] = UInt8(0x30 + (value / 10) % 10)
        bytes[i + 2] = UInt8(0x30 + value % 10)
    }

    @inline(__always)
    private static func write4(_ bytes: inout [UInt8], at i: Int, _ value: Int) {
        bytes[i] = UInt8(0x30 + (value / 1000) % 10)
        bytes[i + 1] = UInt8(0x30 + (value / 100) % 10)
        bytes[i + 2] = UInt8(0x30 + (value / 10) % 10)
        bytes[i + 3] = UInt8(0x30 + value % 10)
    }
}

/// Decodes a value that may arrive as a number or a numeric string.
public struct LossyInt: Codable, Hashable, Sendable {
    public var value: Int?
    public init(_ value: Int?) { self.value = value }
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let i = try? c.decode(Int.self) {
            value = i
        } else if let d = try? c.decode(Double.self) {
            guard d.isFinite, d >= Double(Int.min), d < Double(Int.max) else {
                throw DecodingError.dataCorruptedError(in: c, debugDescription: "Integer value out of range: \(d)")
            }
            value = Int(d)
        } else if let s = try? c.decode(String.self) {
            if let exact = Int(s) {
                value = exact
            } else if let d = Double(s) {
                guard d.isFinite, d >= Double(Int.min), d < Double(Int.max) else {
                    throw DecodingError.dataCorruptedError(in: c, debugDescription: "Integer value out of range: \(s)")
                }
                value = Int(d)
            } else {
                value = nil
            }
        } else {
            value = nil
        }
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(value)
    }
}

public struct LossyDouble: Codable, Hashable, Sendable {
    public var value: Double?
    public init(_ value: Double?) { self.value = value }
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let d = try? c.decode(Double.self) { value = d }
        else if let s = try? c.decode(String.self) { value = Double(s) }
        else { value = nil }
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(value)
    }
}

/// Decodes any JSON value; handy for loosely specified APIs.
public enum JSONValue: Codable, Hashable, Sendable {
    case string(String), number(Double), bool(Bool), object([String: JSONValue]), array([JSONValue]), null

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let s): try c.encode(s)
        case .number(let n): try c.encode(n)
        case .bool(let b): try c.encode(b)
        case .object(let o): try c.encode(o)
        case .array(let a): try c.encode(a)
        case .null: try c.encodeNil()
        }
    }

    public subscript(key: String) -> JSONValue? {
        if case .object(let o) = self { return o[key] }
        return nil
    }

    public var string: String? {
        switch self {
        case .string(let s): return s
        case .number(let n): return n.rounded() == n && abs(n) < 9e18 ? String(Int(n)) : String(n)
        default: return nil
        }
    }

    public var double: Double? {
        switch self {
        case .number(let n): return n
        case .string(let s): return Double(s)
        default: return nil
        }
    }

    /// Nil for NaN and values too large for an Int, which would otherwise trap.
    public var int: Int? { double.flatMap { abs($0) < 9e18 ? Int($0) : nil } }
    public var array: [JSONValue]? { if case .array(let a) = self { return a }; return nil }
    public var object: [String: JSONValue]? { if case .object(let o) = self { return o }; return nil }
    public var bool: Bool? {
        switch self {
        case .bool(let b): return b
        case .number(let n): return n != 0
        case .string(let s): return ["1", "true", "yes"].contains(s.lowercased())
        default: return nil
        }
    }
}
