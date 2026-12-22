import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The files this device played, links included, so that carrying on doesn't have to ask a slow server for the same list
/// again. Links can carry keys: this stays in the device's caches, and is never synced, shared or backed up. `LastSource`
/// is the part that travels.
public struct PlayedFiles: Codable, Sendable {
    struct Entry: Codable, Sendable {
        var source: StreamSource
        var date: Date
        /// Found for the next episode while the one before it played, so `LastSource` describes that one's file.
        var isUpcoming: Bool
    }

    static let limit = 40
    static let lifetime: TimeInterval = 7 * 24 * 3600
    var entries: [String: Entry] = [:]

    public init() {}

    /// Files on the web that stay the same file: a transcode belongs to the one viewing the server started it for.
    public static func canKeep(_ source: StreamSource) -> Bool {
        guard case .url(let url, _) = source.location, let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let filename = source.filename, !filename.isEmpty else { return false }
        return url.pathExtension.lowercased() != "m3u8"
    }

    public mutating func store(_ source: StreamSource, for request: PlaybackRequest, isUpcoming: Bool = false, now: Date = Date()) {
        guard Self.canKeep(source) else { entries[request.id] = nil; return }
        var kept = source
        // The server's idea of how far the viewer got was true then, not whenever this is next played.
        kept.serverResumeSeconds = nil
        entries[request.id] = Entry(source: kept, date: now, isUpcoming: isUpcoming)
        entries = entries.filter { now.timeIntervalSince($0.value.date) < Self.lifetime }
        guard entries.count > Self.limit else { return }
        entries = Dictionary(uniqueKeysWithValues: entries.sorted { $0.value.date > $1.value.date }.prefix(Self.limit).map { ($0.key, $0.value) })
    }

    /// The file to carry on with, if it is still what `remembered` (which other devices can change) would choose.
    public func source(for request: PlaybackRequest, remembered: LastSource?, now: Date = Date()) -> StreamSource? {
        guard let remembered, let entry = entries[request.id], now.timeIntervalSince(entry.date) < Self.lifetime else { return nil }
        let agrees = entry.isUpcoming ? remembered.match(in: [entry.source]) != nil : remembered.isSameFile(as: entry.source)
        return agrees ? entry.source : nil
    }

    public mutating func remove(for request: PlaybackRequest) { entries[request.id] = nil }

    /// Whether the link still leads to the film. It reads two bytes: an expired link refuses, and a "link expired" video
    /// gives itself away by its address or its size.
    public static func stillAnswers(_ source: StreamSource, transport: HTTPTransport = MovieRangeTransport(), timeout: TimeInterval = 8) async -> Bool {
        if case .success = await probe(source, transport: transport, timeout: timeout) { return true }
        return false
    }

    public static func probe(_ source: StreamSource, transport: HTTPTransport = MovieRangeTransport(),
                             timeout: TimeInterval = 8) async -> Result<Void, SourceResolutionFailure> {
        guard case .url(let url, let headers) = source.location else { return .failure(.unsupported) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.setValue("Marquee/1.0 (AppleCoreMedia compatible)", forHTTPHeaderField: "User-Agent")
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        request.setValue("bytes=0-1", forHTTPHeaderField: "Range")
        let asked = request
        do {
            let (data, response) = try await withTimeout(timeout) { try await transport.send(asked) }
            if StreamSlate.detect(finalURL: response.url, bytes: nil, listedBytes: source.traits.sizeBytes) {
                return .failure(.expiredRedirect)
            }
            guard response.statusCode == 206 else {
                if response.statusCode == 200 { return .failure(.unsupportedRange) }
                if response.statusCode == 404 || (response.statusCode == 403 && response.url != url) { return .failure(.expiredRedirect) }
                return .failure(SourceResolutionFailure(status: response.statusCode))
            }
            guard data.count == 2, let range = response.value(forHTTPHeaderField: "Content-Range")?.lowercased(),
                  range.hasPrefix("bytes 0-1/") else { return .failure(.unsupportedRange) }
            let size = range.dropFirst("bytes 0-1/".count)
            let total = Int64(size)
            guard size == "*" || (total ?? 0) >= 2 else { return .failure(.unsupportedRange) }
            if StreamSlate.detect(finalURL: response.url, bytes: total, listedBytes: source.traits.sizeBytes) {
                return .failure(.expiredRedirect)
            }
            return .success(())
        } catch MatroskaError.unsupported {
            // MovieRangeTransport rejects an unbounded reply before downloading its body.
            return .failure(.unsupportedRange)
        } catch { return .failure(SourceResolutionFailure(error)) }
    }
}
