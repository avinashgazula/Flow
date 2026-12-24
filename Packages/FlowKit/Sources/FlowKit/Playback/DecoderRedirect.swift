import Foundation

/// Whether a link's destination may be handed to the built-in decoder in place of the link itself.
public enum DecoderRedirect {
    /// Only a secure address, and never one that would be sent the viewer's own headers or carries a login of its own.
    public static func destination(from url: URL, to resolved: URL?, headers: [String: String]) -> URL? {
        guard headers.isEmpty, let resolved, resolved != url, resolved.scheme?.lowercased() == "https",
              resolved.user == nil, resolved.password == nil else { return nil }
        return resolved
    }
}
