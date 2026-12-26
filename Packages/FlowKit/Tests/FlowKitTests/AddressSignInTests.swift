#if canImport(AVFoundation)
import AVFoundation
import XCTest
@testable import FlowKit

/// Who is told the username and password of a protected playlist or stream: its own server, once, and nobody else.
final class AddressSignInTests: XCTestCase {
    private final class Sender: NSObject, URLAuthenticationChallengeSender, @unchecked Sendable {
        var used: URLCredential?
        func use(_ credential: URLCredential, for challenge: URLAuthenticationChallenge) { used = credential }
        func continueWithoutCredential(for challenge: URLAuthenticationChallenge) {}
        func cancel(_ challenge: URLAuthenticationChallenge) {}
    }

    private let signIn = AddressSignIn(URL(string: "https://name:p%40ss@tv.example/list.m3u")!)!

    private func challenge(host: String = "tv.example", port: Int = 443, method: String = NSURLAuthenticationMethodHTTPBasic,
                           failures: Int = 0, sender: Sender = Sender()) -> URLAuthenticationChallenge {
        let space = URLProtectionSpace(host: host, port: port, protocol: "https", realm: "TV", authenticationMethod: method)
        return URLAuthenticationChallenge(protectionSpace: space, proposedCredential: nil, previousFailureCount: failures,
                                          failureResponse: nil, error: nil, sender: sender)
    }

    func testItsOwnServerIsToldThePasswordAsItWasTyped() {
        let credential = signIn.answer(to: challenge(), keeping: .none)
        XCTAssertEqual(credential?.user, "name")
        XCTAssertEqual(credential?.password, "p@ss")
        XCTAssertEqual(credential?.persistence, URLCredential.Persistence.none)
        XCTAssertNotNil(signIn.answer(to: challenge(method: NSURLAuthenticationMethodHTTPDigest), keeping: .none))
    }

    func testNobodyElseIsToldIt() {
        XCTAssertNil(signIn.answer(to: challenge(host: "elsewhere.example"), keeping: .none), "a redirect to another server")
        XCTAssertNil(signIn.answer(to: challenge(port: 8443), keeping: .none), "another service on the same machine")
        XCTAssertNil(signIn.answer(to: challenge(method: NSURLAuthenticationMethodServerTrust), keeping: .none), "not a question about a password")
        XCTAssertNil(signIn.answer(to: challenge(failures: 1), keeping: .none), "it was refused already")
    }

    func testASessionIsAnsweredOrLeftToItself() {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let task = session.dataTask(with: signIn.address)
        nonisolated(unsafe) var answers: [(URLSession.AuthChallengeDisposition, String?)] = []
        signIn.urlSession(session, task: task, didReceive: challenge()) { answers.append(($0, $1?.user)) }
        signIn.urlSession(session, task: task, didReceive: challenge(host: "elsewhere.example")) { answers.append(($0, $1?.user)) }
        XCTAssertEqual(answers.map(\.0), [.useCredential, .performDefaultHandling])
        XCTAssertEqual(answers.map(\.1), ["name", nil])
    }

    func testThePlayerSignsInToTheStreamsOwnServerOnly() {
        let asset = AVURLAsset.signedIn(url: URL(string: "https://name:p%40ss@tv.example/live.m3u8")!)
        XCTAssertEqual(asset.url.absoluteString, "https://tv.example/live.m3u8", "the password isn't left in the address")
        let delegate = asset.resourceLoader.delegate
        let own = Sender(), other = Sender()
        XCTAssertEqual(delegate?.resourceLoader?(asset.resourceLoader, shouldWaitForResponseTo: challenge(sender: own)), true)
        XCTAssertEqual(own.used?.password, "p@ss")
        XCTAssertEqual(delegate?.resourceLoader?(asset.resourceLoader, shouldWaitForResponseTo: challenge(host: "elsewhere.example", sender: other)), false)
        XCTAssertNil(other.used)
        XCTAssertNil(AVURLAsset.signedIn(url: URL(string: "https://tv.example/live.m3u8")!).resourceLoader.delegate, "nothing to sign in with")
    }
}
#endif
