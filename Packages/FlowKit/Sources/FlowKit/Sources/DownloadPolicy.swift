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
}
