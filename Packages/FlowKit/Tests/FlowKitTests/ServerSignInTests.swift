import XCTest
@testable import FlowKit

/// The first-launch sign-in: reading an address, finding out what answers there, Jellyfin's Quick Connect and Plex's PIN, and
/// telling apart the failures a person fixes differently. Replies are canned in the shapes the servers send.
final class ServerSignInTests: XCTestCase {
    /// Every Mac is named with a curly apostrophe to begin with. Apple's networking garbles one in a header, and the server
    /// then answered each request after the sign-in with "unauthorized".
    func testADeviceNameIsPlainInTheHeader() {
        for (name, sent) in [("Someone\u{2019}s MacBook Pro", "Someone's MacBook Pro"), ("Zo\u{E9}\u{2019}s Mac", "Zoe's Mac"), ("Den \u{1F3AC} TV", "Den TV"),
                             ("The \"Big\" One\\", "The Big One"), ("\u{5C45}\u{9593}", "Marquee"), ("", "Marquee"), ("iPhone", "iPhone")] {
            XCTAssertEqual(JellyfinClient.headerName(name), sent)
            let header = JellyfinClient.authHeader(deviceID: "d", deviceName: name, token: "t")
            XCTAssertTrue(header.unicodeScalars.allSatisfy { (0x20...0x7E).contains($0.value) }, header)
            XCTAssertTrue(header.contains("Device=\"\(sent)\", DeviceId=\"d\""), header)
        }
    }

    private let base = URL(string: "http://192.168.1.20:8096")!

    // MARK: Addresses

    func testAddressesGainASchemeAndLoseTrailingSlashes() {
        XCTAssertEqual(ServerAddress.normalize("192.168.1.20:8096")?.absoluteString, "http://192.168.1.20:8096")
        XCTAssertEqual(ServerAddress.normalize("  https://media.example.org/jellyfin/// ")?.absoluteString, "https://media.example.org/jellyfin")
        XCTAssertEqual(ServerAddress.normalize("HTTP://Box.local:8920")?.absoluteString, "HTTP://Box.local:8920")
        XCTAssertNil(ServerAddress.normalize(""))
        XCTAssertNil(ServerAddress.normalize("my server"))
        XCTAssertNil(ServerAddress.normalize("ftp://files.example.org"))
        XCTAssertEqual(ServerAddress.normalize("media.example.org/jellyfin")?.absoluteString, "https://media.example.org/jellyfin")
        XCTAssertEqual(ServerAddress.normalize("http://nas.local:8096")?.scheme, "http")
        XCTAssertNil(ServerAddress.normalize("http://media.example.org"))
        XCTAssertNil(ServerAddress.normalize("https://user:password@media.example.org"))
    }

    func testPrivateAddressesAreLocal() {
        for local in ["http://192.168.0.2", "http://10.0.0.5:8096", "http://172.20.1.1", "http://nas.local", "http://localhost:8096"] {
            XCTAssertTrue(ServerAddress.isLocal(URL(string: local)!), local)
        }
        for remote in ["https://media.example.org", "http://172.32.0.1", "http://8.8.8.8"] {
            XCTAssertFalse(ServerAddress.isLocal(URL(string: remote)!), remote)
        }
    }

    // MARK: What answers at an address

    func testProductNamesTellJellyfinFromEmby() {
        XCTAssertEqual(ServerIdentity.kind(productName: "Jellyfin Server", version: "10.10.3"), .jellyfin)
        XCTAssertEqual(ServerIdentity.kind(productName: "Emby Server", version: "4.8.0"), .emby)
        XCTAssertEqual(ServerIdentity.kind(productName: nil, version: "4.7.0"), .emby, "old Emby sends no product name")
        XCTAssertNil(ServerIdentity.kind(productName: "Some Router", version: nil))
    }

    func testIdentifiesAJellyfinServer() async throws {
        let stub = StubTransport().on("GET", "/System/Info/Public", json: #"{"ServerName":"Den","Version":"10.10.3","ProductName":"Jellyfin Server","Id":"x"}"#)
        let found = try await ServerIdentity.identify(base, http: HTTPClient(transport: stub))
        XCTAssertEqual(found, ServerIdentity(kind: .jellyfin, name: "Den", baseURL: base))
    }

    func testFindsEmbyUnderItsPath() async throws {
        let stub = StubTransport().on("GET", "/emby/System/Info/Public", json: #"{"ServerName":"Attic","Version":"4.8.1","ProductName":"Emby Server"}"#)
        let found = try await ServerIdentity.identify(base, http: HTTPClient(transport: stub))
        XCTAssertEqual(found.kind, .emby)
        XCTAssertEqual(found.baseURL.absoluteString, "http://192.168.1.20:8096/emby")
    }

    func testIdentifiesPlex() async throws {
        let stub = StubTransport().on("GET", "/identity", json: #"{"MediaContainer":{"machineIdentifier":"abc","version":"1.40"}}"#)
        let found = try await ServerIdentity.identify(URL(string: "http://10.0.0.4:32400")!, http: HTTPClient(transport: stub))
        XCTAssertEqual(found.kind, .plex)
    }

    func testNothingAnsweringIsUnreachable() async {
        let stub = StubTransport()
        stub.fail("/System/Info/Public", with: URLError(.cannotConnectToHost))
        await assertThrows(.unreachable(host: "192.168.1.20")) { _ = try await ServerIdentity.identify(self.base, http: HTTPClient(transport: stub)) }
    }

    func testAWebPageIsNotAMediaServer() async {
        // A router's page: 200 with HTML at every path.
        let stub = StubTransport().on("GET", "/System/Info/Public", json: "<html>Router</html>")
        await assertThrows(.notAMediaServer) { _ = try await ServerIdentity.identify(self.base, http: HTTPClient(transport: stub)) }
        let empty = StubTransport()
        await assertThrows(.notAMediaServer) { _ = try await ServerIdentity.identify(self.base, http: HTTPClient(transport: empty)) }
    }

    func testFailuresAreSortedIntoWhatToDoNext() {
        XCTAssertEqual(ServerSignInError.classify(FlowError.unauthorized, host: "h"), .wrongCredentials)
        XCTAssertEqual(ServerSignInError.classify(FlowError.timedOut, host: "h"), .unreachable(host: "h"))
        XCTAssertEqual(ServerSignInError.classify(URLError(.cannotFindHost), host: "h"), .unreachable(host: "h"))
        // Codes FlowError doesn't translate come back as they are: these once sent classify round in circles.
        XCTAssertEqual(ServerSignInError.classify(URLError(.appTransportSecurityRequiresSecureConnection), host: "h"), .unreachable(host: "h"))
        XCTAssertEqual(ServerSignInError.classify(URLError(.unknown), host: "h"), .unreachable(host: "h"))
        XCTAssertEqual(ServerSignInError.classify(URLError(.badServerResponse), host: "h"), .notAMediaServer)
        XCTAssertEqual(ServerSignInError.classify(FlowError.notFound, host: "h"), .notAMediaServer)
        XCTAssertEqual(ServerSignInError.classify(ServerSignInError.quickConnectDisabled, host: "h"), .quickConnectDisabled)
        guard case .other = ServerSignInError.classify(FlowError.http(status: 503, body: nil), host: "h") else { return XCTFail("a server error isn't a wrong address") }
        // Every case says what to do next.
        let all: [ServerSignInError] = [.unreachable(host: "h"), .notAMediaServer, .wrongCredentials,
                                        .codeExpired(.jellyfin), .codeExpired(.plex), .quickConnectDisabled, .noPlexServers]
        for error in all { XCTAssertGreaterThan(error.errorDescription?.count ?? 0, 40, "\(error)") }
        XCTAssertTrue(ServerSignInError.quickConnectDisabled.errorDescription!.contains("username and password"))
        XCTAssertTrue(ServerSignInError.codeExpired(.plex).errorDescription!.contains("plex.tv/link"))
    }

    func testWrongPasswordReadsAsWrongCredentials() async {
        let stub = StubTransport().on("POST", "/Users/AuthenticateByName", status: 401, json: "")
        do {
            _ = try await JellyfinClient.signIn(kind: .emby, baseURL: base, username: "a", password: "x", deviceID: "d", deviceName: "n", http: HTTPClient(transport: stub))
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(ServerSignInError.classify(error, host: "h"), .wrongCredentials)
        }
    }

    // MARK: Quick Connect

    private func quickConnect(_ stub: StubTransport) -> JellyfinQuickConnect {
        JellyfinQuickConnect(baseURL: base, deviceID: "dev-1", deviceName: "Apple TV", http: HTTPClient(transport: stub))
    }

    func testQuickConnectEnabledReadsTheBareBoolean() async throws {
        let value1 = try await quickConnect(StubTransport().on("GET", "/QuickConnect/Enabled", json: "true")).isEnabled()
        XCTAssertTrue(value1)
        let value2 = try await quickConnect(StubTransport().on("GET", "/QuickConnect/Enabled", json: "false")).isEnabled()
        XCTAssertFalse(value2)
        let value3 = try await quickConnect(StubTransport()).isEnabled()
        XCTAssertFalse(value3, "a server without Quick Connect answers 404")
        let value4 = try await quickConnect(StubTransport().on("GET", "/QuickConnect/Enabled", status: 401, json: #"{"error":"Unauthorized"}"#)).isEnabled()
        XCTAssertFalse(value4, "a server that won't say before sign-in goes to the password, not to \"wrong password\"")
    }

    func testInitiatePostsWithTheDeviceAndReturnsTheCode() async throws {
        let stub = StubTransport().on("POST", "/QuickConnect/Initiate", json: #"{"Secret":"AB12","Code":"123456","Authenticated":false,"DeviceId":"dev-1"}"#)
        let pending = try await quickConnect(stub).initiate()
        XCTAssertEqual(pending.code, "123456")
        XCTAssertEqual(pending.secret, "AB12")
        XCTAssertEqual(pending.spokenCode, "123 456")
        let auth = try XCTUnwrap(stub.requests("POST", path: "/QuickConnect/Initiate").first?.value(forHTTPHeaderField: "X-Emby-Authorization"))
        // Jellyfin refuses to start a request without all four.
        for field in ["Client=", "Device=\"Apple TV\"", "DeviceId=\"dev-1\"", "Version="] { XCTAssertTrue(auth.contains(field), field) }
    }

    func testOlderServersInitiateWithAGet() async throws {
        let stub = StubTransport()
            .on("POST", "/QuickConnect/Initiate", status: 405, json: "")
            .on("GET", "/QuickConnect/Initiate", json: #"{"Secret":"S","Code":"654321"}"#)
        let value4 = try await quickConnect(stub).initiate().code
        XCTAssertEqual(value4, "654321")
    }

    func testQuickConnectTurnedOffSaysUseAPassword() async {
        let stub = StubTransport().on("POST", "/QuickConnect/Initiate", status: 401, json: #""Quick connect is disabled""#)
        await assertThrows(.quickConnectDisabled) { _ = try await self.quickConnect(stub).initiate() }
    }

    func testStatusWaitsThenApprovesAndAnUnknownSecretHasExpired() async throws {
        let pending = JellyfinQuickConnect.Request(code: "123456", secret: "AB12")
        let waiting = StubTransport().on("GET", "/QuickConnect/Connect", query: ["secret=AB12"], json: #"{"Authenticated":false}"#)
        let value5 = try await quickConnect(waiting).status(of: pending)
        XCTAssertEqual(value5, .waiting)
        let value6 = try await quickConnect(waiting).status(of: pending, now: pending.expires.addingTimeInterval(1))
        XCTAssertEqual(value6, .expired)
        let approved = StubTransport().on("GET", "/QuickConnect/Connect", json: #"{"Authenticated":true}"#)
        let value7 = try await quickConnect(approved).status(of: pending)
        XCTAssertEqual(value7, .approved)
        let forgotten = StubTransport().on("GET", "/QuickConnect/Connect", status: 404, json: #""Unknown secret""#)
        let value8 = try await quickConnect(forgotten).status(of: pending)
        XCTAssertEqual(value8, .expired)
    }

    func testAnApprovedCodeSignsIn() async throws {
        let stub = StubTransport()
            .on("GET", "/QuickConnect/Connect", json: #"{"Authenticated":true}"#)
            .on("POST", "/Users/AuthenticateWithQuickConnect", json: #"{"User":{"Id":"u-7","Name":"sam"},"AccessToken":"tok-qc"}"#)
        let config = try await quickConnect(stub).waitForApproval(JellyfinQuickConnect.Request(code: "1", secret: "AB12"), name: "Den", interval: 0.01)
        XCTAssertEqual(config.accessToken, "tok-qc")
        XCTAssertEqual(config.userID, "u-7")
        XCTAssertEqual(config.name, "Den")
        XCTAssertFalse(config.isRemote)
        let sent = try XCTUnwrap(stub.requests("POST", path: "/Users/AuthenticateWithQuickConnect").first)
        XCTAssertEqual(StubTransport.body(sent)["Secret"] as? String, "AB12")
    }

    func testWaitingOutTheCodeThrowsExpired() async {
        let stub = StubTransport().on("GET", "/QuickConnect/Connect", status: 404, json: "")
        await assertThrows(.codeExpired(.jellyfin)) {
            _ = try await self.quickConnect(stub).waitForApproval(JellyfinQuickConnect.Request(code: "1", secret: "S"), name: nil, interval: 0.01)
        }
    }

    // MARK: Plex PIN

    func testPlexPinStatus() async throws {
        let pin = PlexClient.Pin(id: 42, code: "ABCD")
        let waiting = StubTransport().on("GET", "/api/v2/pins/42", json: #"{"id":42,"code":"ABCD","authToken":null,"expiresIn":600}"#)
        let value9 = try await PlexClient.pinStatus(pin, clientIdentifier: "c", http: HTTPClient(transport: waiting))
        XCTAssertEqual(value9, .waiting)
        let linked = StubTransport().on("GET", "/api/v2/pins/42", json: #"{"id":42,"code":"ABCD","authToken":"plex-tok"}"#)
        let value10 = try await PlexClient.pinStatus(pin, clientIdentifier: "c", http: HTTPClient(transport: linked))
        XCTAssertEqual(value10, .linked(token: "plex-tok"))
        let gone = StubTransport()
        let value11 = try await PlexClient.pinStatus(pin, clientIdentifier: "c", http: HTTPClient(transport: gone))
        XCTAssertEqual(value11, .expired)
        let ranOut = StubTransport().on("GET", "/api/v2/pins/42", json: #"{"id":42,"authToken":null,"expiresIn":0}"#)
        let value12 = try await PlexClient.pinStatus(pin, clientIdentifier: "c", http: HTTPClient(transport: ranOut))
        XCTAssertEqual(value12, .expired)
    }

    func testPlexPollingAnExpiredPinSaysGetANewCode() async {
        await assertThrows(.codeExpired(.plex)) {
            _ = try await PlexClient.pollPin(PlexClient.Pin(id: 1, code: "X"), clientIdentifier: "c", interval: 0.01, http: HTTPClient(transport: StubTransport()))
        }
    }

    func testPlexLinkCarriesTheCode() {
        XCTAssertEqual(PlexClient.linkURL(code: "AB12").absoluteString, "https://plex.tv/link?pin=AB12")
    }

    func testPlexPinIsCreatedWithTheAppsHeaders() async throws {
        let stub = StubTransport().on("POST", "/api/v2/pins", json: #"{"id":7,"code":"WXYZ","expiresIn":900}"#)
        let (pin, code) = try await PlexClient.createPin(clientIdentifier: "client-1", http: HTTPClient(transport: stub))
        XCTAssertEqual(pin.id, 7)
        XCTAssertEqual(code.userCode, "WXYZ")
        let sent = try XCTUnwrap(stub.requests("POST", path: "/api/v2/pins").first)
        XCTAssertEqual(sent.value(forHTTPHeaderField: "X-Plex-Client-Identifier"), "client-1")
        XCTAssertEqual(sent.value(forHTTPHeaderField: "X-Plex-Product"), "Marquee")
    }

    // MARK: Failures along the way

    func testQuickConnectFailuresKeepTheirMeaningAtEveryStep() async {
        let pending = JellyfinQuickConnect.Request(code: "1", secret: "S")
        // A dropped connection at each step is "couldn't reach", never a wrong password or an expired code.
        for path in ["/QuickConnect/Enabled", "/QuickConnect/Initiate", "/QuickConnect/Connect", "/Users/AuthenticateWithQuickConnect"] {
            let stub = StubTransport()
            stub.fail(path, with: URLError(.cannotConnectToHost))
            let qc = quickConnect(stub)
            await assertThrows(.unreachable(host: "192.168.1.20")) {
                switch path {
                case "/QuickConnect/Enabled": _ = try await qc.isEnabled()
                case "/QuickConnect/Initiate": _ = try await qc.initiate()
                case "/QuickConnect/Connect": _ = try await qc.status(of: pending)
                default: _ = try await qc.authenticate(pending, name: nil)
                }
            }
        }
        // Turned off between asking for a code and approving it.
        let off = StubTransport().on("GET", "/QuickConnect/Connect", status: 401, json: "")
        await assertThrows(.quickConnectDisabled) { _ = try await self.quickConnect(off).status(of: pending) }
        // The secret ran out between the approval and the sign-in.
        let gone = StubTransport().on("POST", "/Users/AuthenticateWithQuickConnect", status: 404, json: "")
        await assertThrows(.codeExpired(.jellyfin)) { _ = try await self.quickConnect(gone).authenticate(pending, name: nil) }
        // An Initiate reply without a code is something else answering.
        let odd = StubTransport().on("POST", "/QuickConnect/Initiate", json: #"{"Authenticated":false}"#)
        await assertThrows(.notAMediaServer) { _ = try await self.quickConnect(odd).initiate() }
    }

    func testAnApprovedCodeKeepsTheServersKindAndFallsBackToItsName() async throws {
        let stub = StubTransport().on("POST", "/Users/AuthenticateWithQuickConnect", json: #"{"User":{"Id":"u","Name":"sam"},"AccessToken":"t"}"#)
        let config = try await quickConnect(stub).authenticate(JellyfinQuickConnect.Request(code: "1", secret: "S"), name: "  ")
        XCTAssertEqual(config.name, "Jellyfin", "a blank server name reads as the kind")
        XCTAssertEqual(config.kind, .jellyfin)
        XCTAssertEqual(JellyfinQuickConnect.Request(code: "12345", secret: "S").spokenCode, "12345", "only six digits are split")
    }

    func testPlexPinThatCantBeCheckedSaysPlexCouldntBeReached() async {
        let stub = StubTransport()
        stub.fail("/api/v2/pins/9", with: URLError(.notConnectedToInternet))
        await assertThrows(.unreachable(host: "plex.tv")) {
            _ = try await PlexClient.pinStatus(PlexClient.Pin(id: 9, code: "X"), clientIdentifier: "c", http: HTTPClient(transport: stub))
        }
    }

    func testOtherFailuresPassTheirOwnWordsThrough() {
        XCTAssertEqual(ServerSignInError.other("Try later.").errorDescription, "Try later.")
        XCTAssertEqual(ServerSignInError.classify(FlowError.rateLimited(retryAfter: nil), host: "h"),
                       .other(FlowError.rateLimited(retryAfter: nil).localizedDescription))
        XCTAssertEqual(ServerSignInError.classify(FlowError.http(status: 418, body: nil), host: "h"), .notAMediaServer)
        let quickConnectHost = JellyfinQuickConnect(baseURL: URL(string: "http://box.local:8096")!, deviceID: "d", deviceName: "n")
        XCTAssertEqual(quickConnectHost.host, "box.local")
    }

    // MARK: Helpers

    private func assertThrows(_ expected: ServerSignInError, file: StaticString = #filePath, line: UInt = #line, _ body: @escaping () async throws -> Void) async {
        do {
            try await body()
            XCTFail("expected \(expected)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? ServerSignInError, expected, "\(error)", file: file, line: line)
        }
    }
}

/// Waiting for a code, through what can happen in the minutes it takes.
final class CodeWaitTests: XCTestCase {
    func testASlowDownAndADroppedConnectionDontEndTheWait() throws {
        var wait = CodeWait(interval: 2)
        let start = Date(timeIntervalSince1970: 1_000)
        try wait.failed(FlowError.rateLimited(retryAfter: nil), now: start)
        XCTAssertEqual(wait.interval, 4)
        try wait.failed(FlowError.rateLimited(retryAfter: 20), now: start)
        XCTAssertEqual(wait.interval, 20)
        try wait.failed(FlowError.rateLimited(retryAfter: 900), now: start)
        XCTAssertEqual(wait.interval, 30, "a code lasts minutes, so not longer than this")
        try wait.failed(FlowError.offline("gone"), now: start)
        try wait.failed(FlowError.http(status: 502, body: nil), now: start.addingTimeInterval(59))
        XCTAssertThrowsError(try wait.failed(FlowError.timedOut, now: start.addingTimeInterval(60)), "a minute without an answer is told")
        wait.answered()
        try wait.failed(FlowError.offline("gone"), now: start.addingTimeInterval(61))
    }

    func testWhatWaitingCantHelpIsToldAtOnce() {
        var wait = CodeWait(interval: 2)
        XCTAssertThrowsError(try wait.failed(FlowError.unauthorized))
        XCTAssertThrowsError(try wait.failed(FlowError.http(status: 400, body: nil)))
        XCTAssertThrowsError(try wait.failed(CancellationError()))
        XCTAssertThrowsError(try wait.failed(ServerSignInError.codeExpired(.plex)))
    }
}
