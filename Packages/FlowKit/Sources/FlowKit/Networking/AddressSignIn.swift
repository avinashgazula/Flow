import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(AVFoundation)
import AVFoundation
#endif

/// A username and password written into an address ("https://name:secret@host/…"), which is how Marquee carries the sign-in
/// of a protected playlist or share to whatever opens it.
///
/// Apple's networking can't be left to read it from there: it sends the password as the address spells it, so "p@ss" goes out
/// as "p%40ss" and is refused. The sign-in is taken out of the address instead and handed over when its own server asks:
/// by URLSession for a playlist or a guide, and by AVPlayer for a stream and each of its pieces.
public final class AddressSignIn: NSObject, Sendable {
    /// The address without the sign-in.
    public let address: URL
    let user: String
    let password: String

    /// nil when the address has no sign-in in it.
    public init?(_ url: URL?) {
        guard let url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              ["http", "https"].contains(parts.scheme?.lowercased() ?? ""),
              parts.user?.isEmpty == false || parts.password?.isEmpty == false else { return nil }
        user = parts.user ?? ""
        password = parts.password ?? ""
        parts.user = nil
        parts.password = nil
        guard let bare = parts.url else { return nil }
        address = bare
    }

    /// `url` with this sign-in written into it.
    public static func adding(user: String, password: String, to url: URL) -> URL {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        parts.user = user
        parts.password = password
        return parts.url ?? url
    }

    /// The header that says the same, for code that sends its own.
    public var basicHeader: String { "Basic " + Data("\(user):\(password)".utf8).base64EncodedString() }

    /// Whether a server asking for a sign-in is the one this belongs to: a redirect elsewhere isn't told it.
    func belongs(toHost host: String, port: Int) -> Bool {
        let own = address.port ?? (address.scheme?.lowercased() == "https" ? 443 : 80)
        return host.lowercased() == address.host?.lowercased() && port == own
    }

    #if !canImport(FoundationNetworking)
    /// What to answer a server that asks for a sign-in, or nil when it isn't this one's to answer. Asked again, the server
    /// has already refused it.
    func answer(to challenge: URLAuthenticationChallenge, keeping persistence: URLCredential.Persistence) -> URLCredential? {
        let space = challenge.protectionSpace
        let methods = [NSURLAuthenticationMethodDefault, NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest]
        guard methods.contains(space.authenticationMethod), !space.isProxy(), belongs(toHost: space.host, port: space.port),
              challenge.previousFailureCount == 0 else { return nil }
        return URLCredential(user: user, password: password, persistence: persistence)
    }
    #endif
}

#if !canImport(FoundationNetworking)
extension AddressSignIn: URLSessionTaskDelegate {
    public func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                           completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        // Kept by nobody: a page opened later on the same server must not be signed in with it.
        let credential = answer(to: challenge, keeping: .none)
        completionHandler(credential == nil ? .performDefaultHandling : .useCredential, credential)
    }
}
#endif

#if canImport(AVFoundation)
extension AddressSignIn: AVAssetResourceLoaderDelegate {
    public func resourceLoader(_ resourceLoader: AVAssetResourceLoader, shouldWaitForResponseTo challenge: URLAuthenticationChallenge) -> Bool {
        // The player asks once and signs the rest of the stream itself, so it has to be allowed to keep it.
        guard let credential = answer(to: challenge, keeping: .forSession) else { return false }
        challenge.sender?.use(credential, for: challenge)
        return true
    }
}

public extension AVURLAsset {
    private static let signInQueue = DispatchQueue(label: "app.flow.address-sign-in")
    private nonisolated(unsafe) static let signInKey = malloc(1)!

    /// An asset for `url` that signs in with the username and password in it, when there are any. The pieces of a stream are
    /// fetched outside Marquee, where a sign-in saved with the system isn't found, so the player has to be able to ask.
    static func signedIn(url: URL, options: [String: Any] = [:]) -> AVURLAsset {
        guard let signIn = AddressSignIn(url) else { return AVURLAsset(url: url, options: options) }
        let asset = AVURLAsset(url: signIn.address, options: options)
        asset.resourceLoader.setDelegate(signIn, queue: signInQueue)
        // The loader doesn't keep its delegate.
        objc_setAssociatedObject(asset, signInKey, signIn, .OBJC_ASSOCIATION_RETAIN)
        return asset
    }
}
#endif
