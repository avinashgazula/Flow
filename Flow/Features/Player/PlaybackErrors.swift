import AVFoundation
import Foundation

/// What the player says when a stream won't play: plain sentences for the viewer, and the codes behind them for a report.
enum PlaybackErrors {
    /// "AVFoundationErrorDomain −11829 · CoreMediaErrorDomain −12927": what to quote when reporting a stream that won't play.
    static func detail(_ error: Error?) -> String? {
        guard let error = error as NSError? else { return nil }
        var parts = ["\(error.domain) \(error.code)"]
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError {
            parts.append("\(underlying.domain) \(underlying.code)")
        }
        return parts.joined(separator: " · ")
    }

    /// AVFoundation's errors are terse; say what probably happened.
    static func describe(_ error: Error?) -> String {
        guard let error = error as NSError? else { return "Playback failed." }
        let underlying = (error.userInfo[NSUnderlyingErrorKey] as? NSError)
        switch (error.domain, error.code, underlying?.code) {
        case (NSURLErrorDomain, NSURLErrorNotConnectedToInternet, _), (_, _, NSURLErrorNotConnectedToInternet):
            return "You're offline. Check your connection and try again."
        case (NSURLErrorDomain, NSURLErrorTimedOut, _), (_, _, NSURLErrorTimedOut):
            return "The server took too long to answer."
        case (NSURLErrorDomain, NSURLErrorCannotFindHost, _), (_, _, NSURLErrorCannotFindHost),
             (NSURLErrorDomain, NSURLErrorCannotConnectToHost, _), (_, _, NSURLErrorCannotConnectToHost),
             (NSURLErrorDomain, NSURLErrorDNSLookupFailed, _), (_, _, NSURLErrorDNSLookupFailed):
            return "Couldn't reach this source's server. It may be down, or its address may have changed."
        case (NSURLErrorDomain, NSURLErrorNetworkConnectionLost, _), (_, _, NSURLErrorNetworkConnectionLost):
            return "The connection dropped. Check your connection and try again."
        case (NSURLErrorDomain, NSURLErrorSecureConnectionFailed, _), (_, _, NSURLErrorSecureConnectionFailed),
             (NSURLErrorDomain, NSURLErrorServerCertificateUntrusted, _), (_, _, NSURLErrorServerCertificateUntrusted):
            return "Couldn't make a secure connection to this source. If you're on public Wi-Fi, sign in to it first."
        // CoreMedia reports an HLS server's refusal as -12660 (HTTP 403) and a missing stream as -12938 (HTTP 404).
        case (_, -12660, _), (_, _, -12660), (_, _, 403), (_, _, 401):
            return "The source refused the stream. Its link may have expired; searching again usually finds a fresh one."
        case (AVFoundationErrorDomain, AVError.Code.fileFormatNotRecognized.rawValue, _), (AVFoundationErrorDomain, AVError.Code.decoderNotFound.rawValue, _):
            return "This video's format isn't supported on Apple devices."
        case (AVFoundationErrorDomain, AVError.Code.contentIsUnavailable.rawValue, _), (_, _, 404), (_, -12938, _), (_, _, -12938):
            return "This stream isn't available any more."
        default:
            return error.localizedDescription
        }
    }

    /// mpv's error strings, in words that say what to do.
    static func describeBuiltIn(_ message: String) -> String {
        switch message.lowercased() {
        case let m where m.contains("unrecognized file format"):
            return "Marquee can't read this file. Try another source."
        case let m where m.contains("loading failed"):
            return "Couldn't open this stream. Its link may have expired; searching again usually finds a fresh one."
        case let m where m.contains("connection lost"):
            return "The connection to this source dropped. Check your network, then try again."
        case let m where m.contains("video output"):
            return "The built-in decoder couldn't draw video on this device. Try another source."
        case let m where m.contains("audio output"):
            return "The built-in decoder couldn't open the sound output. Check that nothing else is using it, then try again."
        default:
            return "The built-in decoder couldn't play this file. Try another source."
        }
    }
}
