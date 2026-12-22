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

    public enum Arrival: Equatable, Sendable { case film, playlist, page }

    /// What came instead of a film, when it wasn't one: a playlist holds only addresses, and a page is a sign-in or an error
    /// sent as if all was well.
    public static func arrival(firstBytes: [UInt8]) -> Arrival {
        if firstBytes.starts(with: Array("#EXTM3U".utf8)) { return .playlist }
        guard let text = String(bytes: firstBytes.prefix(64), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else { return .film }
        return ["<!doctype", "<html", "<?xml", "{\"", "[{"].contains(where: text.hasPrefix) ? .page : .film
    }

    /// What to say when a file won't fit beside what is already on its way, nil when it does or its size isn't known.
    /// A little is left over: a device filled to the last byte stops working properly.
    public static func shortage(needs bytes: Int64?, promised: Int64, free: Int64?) -> String? {
        guard let bytes, bytes > 0, let free, bytes + promised + 500_000_000 > free else { return nil }
        let room = Swift.max(0, free - promised)
        return "This file is \(StreamParser.formatBytes(bytes)) and there is room for \(StreamParser.formatBytes(room)). Free up some space or choose a smaller source."
    }
}
