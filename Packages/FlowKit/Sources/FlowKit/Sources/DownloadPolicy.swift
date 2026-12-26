import Foundation

/// What to do when a download stops before its file is whole.
public enum DownloadPolicy {
    public enum Next: Equatable, Sendable {
        /// Carry on by itself after this many seconds, from where it stopped when the server allows it.
        case tryAgain(after: Double)
        /// The link has run out: ask the source it came from for a new one.
        case freshLink
        case stop(String)
    }

    /// Tries by itself before the row says it failed and waits for a tap.
    static let tries = 4

    /// The server answered with an error page instead of the file. `refreshed` is true once a new link has been tried.
    public static func afterStatus(_ status: Int, attempt: Int, refreshed: Bool) -> Next {
        switch status {
        case 401, 403, 404, 410:
            return refreshed ? .stop("This source no longer has the file. Tap to try again, or choose another source.") : .freshLink
        case 408, 429, 500...599:
            return attempt < tries ? .tryAgain(after: wait(attempt)) : .stop("The server isn't answering properly. Tap to try again.")
        default:
            return .stop("The server wouldn't send the file (HTTP \(status)). Tap to try again.")
        }
    }

    public static func afterError(_ error: Error, attempt: Int) -> Next {
        switch (error as? URLError)?.code {
        case .cannotWriteToFile, .cannotCreateFile, .cannotMoveFile:
            return .stop("There isn't enough room for this file. Free up some space, then tap to carry on.")
        case .unsupportedURL, .badURL:
            return .stop("This source can't be downloaded.")
        case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot:
            return .stop("Couldn't make a secure connection to this source.")
        default:
            return attempt < tries ? .tryAgain(after: wait(attempt)) : .stop("The connection keeps dropping. Tap to carry on from where it stopped.")
        }
    }

    /// Longer each time: 5 seconds, then 20, 45, 80.
    static func wait(_ attempt: Int) -> Double { Double((attempt + 1) * (attempt + 1) * 5) }

    /// Which of the downloads that were under way when the app last closed the system isn't carrying on with, so they
    /// have to be started again.
    public static func orphans(underWay: [String], running: Set<String>) -> [String] { underWay.filter { !running.contains($0) } }

    /// An add-on can answer with a short video saying the link has expired; it arrives as if it were the film.
    public static func isSlate(bytes: Int64, expected: Int64?, finalURL: URL?) -> Bool {
        StreamSlate.detect(finalURL: finalURL, bytes: bytes, listedBytes: expected)
    }

    /// The file ending to save under: what the source calls the file says more than an address, which for an add-on or a
    /// server is often a number. A film with neither is taken for an MP4 until its first bytes have arrived.
    public static func fileExtension(url: URL, filename: String?) -> String {
        [filename.map { ($0 as NSString).pathExtension } ?? "", url.pathExtension].map { $0.lowercased() }
            .first(where: ContainerDetector.isFilm) ?? "mp4"
    }

    /// The ending the finished file should have, from its first bytes. Players go by the name, and Apple's won't open a
    /// Matroska film called ".mp4". An ending that already says the same thing is kept.
    public static func fileExtension(firstBytes: [UInt8], named current: String) -> String {
        guard let own = ContainerDetector.fileExtension(firstBytes) else { return current }
        let same = ContainerDetector.container(url: URL(fileURLWithPath: "/film." + own), filename: nil)
            == ContainerDetector.container(url: URL(fileURLWithPath: "/film." + current), filename: nil)
        return same ? current : own
    }

    public enum Arrival: Equatable, Sendable { case film, playlist, page, nothing }

    /// What came instead of a film, when it wasn't one: a playlist holds only addresses, a page is a sign-in or an error sent
    /// as if all was well, and some servers answer an expired link with nothing at all. Every film's first bytes hold some that
    /// no text has, whatever its container, so anything that reads as text is a message.
    public static func arrival(firstBytes: [UInt8]) -> Arrival {
        if firstBytes.isEmpty { return .nothing }
        let start = firstBytes.starts(with: [0xEF, 0xBB, 0xBF]) ? firstBytes.dropFirst(3) : firstBytes[...]
        if start.drop(while: { $0 <= 0x20 }).starts(with: Array("#EXTM3U".utf8)) { return .playlist }
        return isText(start.prefix(1024)) ? .page : .film
    }

    private static func isText(_ bytes: ArraySlice<UInt8>) -> Bool {
        guard bytes.allSatisfy({ $0 >= 0x20 && $0 != 0x7F || $0 == 0x09 || $0 == 0x0A || $0 == 0x0D }) else { return false }
        // The last letter may be cut through the middle, by up to three bytes.
        return (0...min(3, bytes.count)).contains { String(bytes: bytes.dropLast($0), encoding: .utf8) != nil }
    }

    /// How long the whole file is by the server's own account: a part says it after the slash, and a compressed answer's length
    /// is not the file's.
    public static func wholeSize(status: Int, header: (String) -> String?) -> Int64? {
        if status == 206 { return header("Content-Range")?.split(separator: "/").last.flatMap { Int64($0.trimmingCharacters(in: .whitespaces)) } }
        if let encoding = header("Content-Encoding")?.lowercased(), !encoding.isEmpty, encoding != "identity" { return nil }
        return header("Content-Length").flatMap { Int64($0.trimmingCharacters(in: .whitespaces)) }.flatMap { $0 > 0 ? $0 : nil }
    }

    /// What to do with something that arrived whole as far as the system is concerned: nil keeps it, anything else throws it away.
    /// `whole` is the length the server gave, `listed` the one the source did.
    public static func afterArrival(status: Int, firstBytes: [UInt8], bytes: Int64, whole: Int64?, listed: Int64?, finalURL: URL?, attempt: Int, refreshed: Bool) -> Next? {
        guard (200..<300).contains(status) else { return afterStatus(status, attempt: attempt, refreshed: refreshed) }
        let arrival = bytes > 0 ? arrival(firstBytes: firstBytes) : .nothing
        if arrival == .playlist { return .stop("This source is a stream (HLS) and can't be saved. Pick a file source instead.") }
        if arrival != .film || isSlate(bytes: bytes, expected: listed, finalURL: finalURL) { return afterStatus(410, attempt: attempt, refreshed: refreshed) }
        if let whole, bytes < whole { return refreshed ? .stop("Only part of the file arrived. Tap to try again, or choose another source.") : .freshLink }
        return nil
    }

    /// One try at one download. A session numbers its tasks from 1, so the number alone is also the other session's.
    public struct Attempt: Hashable, Sendable {
        public let session: String
        public let task: Int
        public init(session: String, task: Int) {
            self.session = session
            self.task = task
        }
    }

    /// Whether a report is about the try in hand: one from before a retry or a change of connection must not undo it. After a
    /// relaunch, or between one connection and the other, there may be none in hand yet.
    public static func isCurrent(_ report: Attempt, inHand: Attempt?) -> Bool { inHand.map { $0 == report } ?? true }

    /// How far a download is, 0 to 1. A server that doesn't say how long the file is leaves the size the source was listed with,
    /// which is near enough to show and never enough to call it done; with neither it isn't known.
    public static func progress(written: Int64, expected: Int64, listed: Int64?) -> Double? {
        if expected > 0 { return Swift.min(1, Double(written) / Double(expected)) }
        guard let listed, listed > 0 else { return nil }
        return Swift.min(0.99, Double(written) / Double(listed))
    }

    /// "42% of 3.1 GB", or how much there is so far when nothing says how much is coming.
    public static func amount(progress: Double, written: Int64?, total: Int64?) -> String {
        guard total == nil, let written, written > 0 else {
            return "\(Int(progress * 100))%" + (total.map { " of " + StreamParser.formatBytes($0) } ?? "")
        }
        return StreamParser.formatBytes(written) + " so far"
    }

    /// What to say when a file won't fit beside what is already on its way, nil when it does or its size isn't known.
    /// A little is left over: a device filled to the last byte stops working properly.
    public static func shortage(needs bytes: Int64?, promised: Int64, free: Int64?) -> String? {
        guard let bytes, bytes > 0, let free, bytes + promised + 500_000_000 > free else { return nil }
        let room = Swift.max(0, free - promised)
        return "This file is \(StreamParser.formatBytes(bytes)) and there is room for \(StreamParser.formatBytes(room)). Free up some space or choose a smaller source."
    }
}
