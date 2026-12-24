import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Lets a test run use someone's real servers without changing anything on them: watch history, favourites, ratings,
/// requests and synced settings stay as they were (the `-FlowReadOnly YES` launch argument, debug builds only).
/// Every request that isn't known to be harmless is refused, so a new kind of write is caught too.
public enum WriteGuard {
    public static let isOn: Bool = {
        #if DEBUG
        // The tests' own library is on a public demo server that everyone shares, so they leave nothing on it.
        return UserDefaults.standard.bool(forKey: "FlowReadOnly") || UserDefaults.standard.bool(forKey: "FlowTestServer")
            || isTestCopy(Bundle.main.bundleIdentifier)
        #else
        return false
        #endif
    }()

    /// The copy that is signed in to someone's real account for testing is installed beside their own under this name. It can
    /// never write, however it is opened: from its icon, by a link or by a script that forgot the argument.
    static func isTestCopy(_ bundleID: String?) -> Bool { bundleID?.hasSuffix(".performance") == true }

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
            // Renewing a sign-in can use up the token the person's own devices hold, and the new one would stay here. Those
            // devices renew it, and it arrives with the account.
            if path.hasSuffix("/token"), let body = request.httpBody, String(decoding: body, as: UTF8.self).contains("refresh_token") { return true }
            return !harmless.contains { path.hasSuffix($0) }
        default:
            return true
        }
    }
}
