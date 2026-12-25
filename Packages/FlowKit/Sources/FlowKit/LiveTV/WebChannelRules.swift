import Foundation

/// Where a channel's web page may go while it is open inside Marquee: around its own site, and nowhere else.
public enum WebChannelRules {
    public enum Decision: Equatable, Sendable {
        case open
        /// Another site, which the viewer chose to go to: their browser's business.
        case browser
        case refuse
    }

    /// - Parameters:
    ///   - site: the page that is open, or the channel's own address before anything is.
    ///   - isMainFrame: false for a player or an advert the page holds, which come from other sites by their nature.
    ///   - wasTapped: the viewer followed a link, rather than the page moving by itself.
    ///   - hasOpened: false until the first page is up, when a site may still be sending the viewer to where it really is.
    public static func decide(_ url: URL, site: URL, isMainFrame: Bool, wasTapped: Bool, hasOpened: Bool) -> Decision {
        let scheme = url.scheme?.lowercased() ?? ""
        guard isMainFrame else { return ["http", "https", "about", "blob", "data"].contains(scheme) ? .open : .refuse }
        if scheme == "about" { return .open }
        // Anything else would open another app, or a file.
        guard ["http", "https"].contains(scheme), url.host != nil else { return .refuse }
        if !hasOpened, !wasTapped { return site.scheme?.lowercased() == "https" && scheme == "http" ? .refuse : .open }
        if isSameSite(url, site) { return .open }
        return wasTapped ? .browser : .refuse
    }

    /// The same host, or one under the other ("www." aside).
    static func isSameSite(_ a: URL, _ b: URL) -> Bool {
        func name(_ url: URL) -> String {
            let host = url.host?.lowercased() ?? ""
            return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        }
        let (one, other) = (name(a), name(b))
        guard !one.isEmpty, !other.isEmpty else { return false }
        return one == other || one.hasSuffix("." + other) || other.hasSuffix("." + one)
    }
}
