import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Lets a test run use someone's real servers without changing anything on them: watch history, favourites, ratings,
/// requests and synced settings stay as they were (the `-FlowReadOnly YES` launch argument, debug builds only).
/// Every request that isn't known to be harmless is refused, so a new kind of write is caught too.
public enum WriteGuard {
    static let isOn: Bool = {
        #if DEBUG
        return UserDefaults.standard.bool(forKey: "FlowReadOnly")
        #else
        return false
        #endif
    }()

    /// Requests that send something and change nothing: signing in, and asking how a file would play.
    private static let harmless = ["/users/authenticatebyname", "/users/authenticatewithquickconnect", "/quickconnect/initiate", "/playbackinfo",
                                   "/api/v2/pins", "/login", "/oauth/token", "/oauth/device/code", "/oauth/device/token",
                                   "/oauth2/token", "/oauth2/device"]

    public static func refuses(_ request: URLRequest) -> Bool {
        let path = (request.url?.path ?? "").lowercased()
        switch (request.httpMethod ?? "GET").uppercased() {
        case "GET", "HEAD", "OPTIONS", "PROPFIND":
            // Plex takes progress and watched marks as plain reads, all under this path.
            return path.contains("/:/")
        case "POST":
            return !harmless.contains { path.hasSuffix($0) }
        default:
            return true
        }
    }
}
