import XCTest
@testable import FlowKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(CryptoKit)
import CryptoKit
#endif

/// The key, derivations, links and payload of Flow Sync (docs/SYNC.md).
final class FlowSyncKeyTests: XCTestCase {
    static let vectorBytes = Data(0..<16)

    func testVectorKeyText() throws {
        let key = try XCTUnwrap(FlowSyncKey(bytes: Self.vectorBytes))
        XCTAssertEqual(key.text, "000G40R40M30E209185GR38E1W")
        XCTAssertEqual(key.grouped, "000G-40R4-0M30-E209-185G-R38E-1W")
        XCTAssertEqual(try FlowSyncKey.parse("000G-40R4-0M30-E209-185G-R38E-1W"), key)
    }

    func testVectorDerivedValues() throws {
        let derived = try XCTUnwrap(FlowSyncKey(bytes: Self.vectorBytes)).derived
        XCTAssertEqual(derived.id, "625ee37823f4fad87a1591ef9038d5c6")
        XCTAssertEqual(derived.auth, "MF8YRcz1DFlJqMdCJgMOrexYxSLXV50cYLJsfg2ts50")
        XCTAssertEqual(derived.enc.map { String(format: "%02x", $0) }.joined(), "7216fa3c9cdb9f4f1cd4b5a76c3aa5414ec5d741e8eb1b5f1f8b242fbad13eca")
        XCTAssertEqual(derived.authHash, "4c921fbf5d2aa65f33ff2423208ef4628a74ddb6f96196e2ff212c073cbd02b0")
    }

    #if canImport(CryptoKit)
    /// The vector's blob, made and opened with CryptoKit. Linux has no AES-GCM here, so this runs on Apple platforms.
    func testVectorBlob() throws {
        let derived = try XCTUnwrap(FlowSyncKey(bytes: Self.vectorBytes)).derived
        let plaintext = Data(#"{"v":1,"sections":{}}"#.utf8)
        let nonce = Data(0..<12)
        let blob = try FlowSyncCrypto.seal(plaintext, derived: derived, sealer: CryptoKitSealer(), nonce: nonce)
        XCTAssertEqual(blob, "AAECAwQFBgcICQoLGAP4YCx3YYoDIGnxPMRrrawbsS-rAxRzm-9OU5yZM8MHg9rlLg")
        XCTAssertEqual(try FlowSyncCrypto.open(blob, derived: derived, sealer: CryptoKitSealer()), plaintext)
    }

    func testBlobBoundToItsRecord() throws {
        let derived = try XCTUnwrap(FlowSyncKey(bytes: Self.vectorBytes)).derived
        let blob = try FlowSyncCrypto.seal(Data("hello".utf8), derived: derived, sealer: CryptoKitSealer())
        // Another key can't open it.
        XCTAssertThrowsError(try FlowSyncCrypto.open(blob, derived: FlowSyncKey.generate().derived, sealer: CryptoKitSealer()))
        // The record id is the additional authenticated data: the same bytes under another id don't open.
        let combined = try XCTUnwrap(FlowSyncBase64URL.decode(blob))
        XCTAssertNoThrow(try CryptoKitSealer().open(combined, key: derived.enc, aad: Data(derived.id.utf8)))
        XCTAssertThrowsError(try CryptoKitSealer().open(combined, key: derived.enc, aad: Data("another-record".utf8)))
    }

    func testEveryUploadUsesAFreshNonce() throws {
        let derived = FlowSyncKey.generate().derived
        let a = try FlowSyncCrypto.seal(Data("same".utf8), derived: derived, sealer: CryptoKitSealer())
        let b = try FlowSyncCrypto.seal(Data("same".utf8), derived: derived, sealer: CryptoKitSealer())
        XCTAssertNotEqual(a, b)
    }

    func testHMACAndHKDFAgreeWithCryptoKit() {
        let key = Data((0..<100).map { UInt8($0) }), message = Data("message".utf8), salt = Data("salt".utf8)
        XCTAssertEqual(FlowSyncKDF.hmacSHA256(key: key, message: message), Data(HMAC<SHA256>.authenticationCode(for: message, using: SymmetricKey(data: key))))
        XCTAssertEqual(FlowSyncKDF.hmacSHA256(key: salt, message: message), Data(HMAC<SHA256>.authenticationCode(for: message, using: SymmetricKey(data: salt))))
        let expected = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: key), salt: salt, info: Data("info".utf8), outputByteCount: 70)
        XCTAssertEqual(FlowSyncKDF.hkdf(key: key, salt: salt, info: Data("info".utf8), length: 70), expected.withUnsafeBytes { Data($0) })
    }
    #endif

    func testGeneratedKeysRoundTripThroughText() throws {
        for _ in 0..<50 {
            let key = FlowSyncKey.generate()
            XCTAssertEqual(key.text.count, 26)
            XCTAssertEqual(key.grouped.count, 32)
            XCTAssertEqual(try FlowSyncKey.parse(key.text), key)
            XCTAssertEqual(try FlowSyncKey.parse(key.grouped.lowercased()), key)
        }
        XCTAssertNotEqual(FlowSyncKey.generate(), FlowSyncKey.generate())
    }

    func testParsingIsForgiving() throws {
        let expected = try XCTUnwrap(FlowSyncKey(bytes: Self.vectorBytes))
        XCTAssertEqual(try FlowSyncKey.parse("  000g 40r4  0m30-e209-185g r38e-1w\n"), expected)
        // O reads as 0, I and L as 1.
        XCTAssertEqual(try FlowSyncKey.parse("OOOG-4OR4-OM3O-E2O9-185G-R38E-1W"), expected)
        let ones = try FlowSyncKey.parse("1111-1111-1111-1111-1111-1111-11")
        XCTAssertEqual(try FlowSyncKey.parse("IIII-LLLL-iiii-llll-1111-1111-11"), ones)
    }

    func testIncompleteKeysAreRefusedInWords() {
        let bad = ["", "000G-40R4", "000G40R40M30E209185GR38E1", "000G40R40M30E209185GR38E1WW", "000G40R40M30E209185GR38E1U", "000G40R40M30E209185GR38E1!",
                   "000G-40R4-0M30-E209-185G-R38E-1W-0000"]
        for text in bad {
            XCTAssertThrowsError(try FlowSyncKey.parse(text), text) { error in
                XCTAssertEqual(error as? FlowSyncError, .incompleteKey)
                XCTAssertEqual((error as? FlowSyncError)?.errorDescription, "That sync key isn't complete. Check it against the one on your other device.")
            }
        }
        XCTAssertFalse(FlowSyncKey.isValid("abc"))
        XCTAssertTrue(FlowSyncKey.isValid("000G-40R4-0M30-E209-185G-R38E-1W"))
        XCTAssertNil(FlowSyncKey(bytes: Data(count: 15)))
    }
}

final class FlowSyncLinkTests: XCTestCase {
    let keyText = "000G40R40M30E209185GR38E1W"

    func testAppLinkRoundTrip() throws {
        let pairing = try FlowSyncPairing(key: keyText, server: "https://flow-stream-proxy.example.workers.dev", token: "to ken&=/+é")
        let link = FlowSyncLink.appLink(pairing)
        XCTAssertTrue(link.hasPrefix("flow://sync?k=000G40R40M30E209185GR38E1W&s=https%3A%2F%2Fflow-stream-proxy.example.workers.dev&t="))
        XCTAssertFalse(link.contains(" "))
        XCTAssertEqual(try FlowSyncLink.parse(link), pairing)
        // As a URL, the way the system hands it to the app.
        XCTAssertEqual(FlowLink(url: URL(string: link)!), .sync(link))
    }

    func testWebLinkRoundTrip() throws {
        let pairing = try FlowSyncPairing(key: keyText, server: "https://p.example.workers.dev", token: "s3cret")
        let link = FlowSyncLink.webLink(pairing, site: "https://flow.example.com/")
        XCTAssertEqual(link, "https://flow.example.com/settings#sync=k=000G40R40M30E209185GR38E1W&s=https%3A%2F%2Fp.example.workers.dev&t=s3cret")
        XCTAssertEqual(try FlowSyncLink.parse(link), pairing)
        XCTAssertEqual(try FlowSyncLink.parse("  " + link + "\n"), pairing)
    }

    func testParseTidiesWhatItReads() throws {
        let parsed = try FlowSyncLink.parse("flow://sync?k=000g-40r4-0m30-e209-185g-r38e-1w&s=Flow.Example.workers.dev%2Fsomething%2F&t=abc")
        XCTAssertEqual(parsed.keyText, keyText)
        XCTAssertEqual(parsed.server, "https://flow.example.workers.dev")
        XCTAssertEqual(parsed.token, "abc")
        // No token is allowed in the link: the Worker may not ask for one.
        XCTAssertEqual(try FlowSyncLink.parse("flow://sync?k=\(keyText)&s=http%3A%2F%2Flocalhost%3A8787").server, "http://localhost:8787")
    }

    func testBadLinksSayWhatIsWrong() {
        XCTAssertThrowsError(try FlowSyncLink.parse("hello")) { XCTAssertEqual($0 as? FlowSyncError, .invalidLink) }
        XCTAssertThrowsError(try FlowSyncLink.parse("flow://setup?d=abc")) { XCTAssertEqual($0 as? FlowSyncError, .invalidLink) }
        XCTAssertThrowsError(try FlowSyncLink.parse("flow://sync?s=https%3A%2F%2Fa.dev&t=x")) { XCTAssertEqual($0 as? FlowSyncError, .invalidLink) }
        XCTAssertThrowsError(try FlowSyncLink.parse("flow://sync?k=000G&s=https%3A%2F%2Fa.dev&t=x")) { XCTAssertEqual($0 as? FlowSyncError, .incompleteKey) }
        XCTAssertThrowsError(try FlowSyncLink.parse("flow://sync?k=\(keyText)&s=ftp%3A%2F%2Fa.dev&t=x")) { XCTAssertEqual($0 as? FlowSyncError, .invalidServer) }
        XCTAssertThrowsError(try FlowSyncPairing(key: keyText, server: "  ", token: "")) { XCTAssertEqual($0 as? FlowSyncError, .invalidServer) }
    }

    func testAKeyWithNoServerJoinsTheBuildsOwn() throws {
        let own = "https://own.example.dev"
        for text in ["flow://sync?k=\(keyText)", "flow://sync?k=\(keyText)&s=&t=abc", keyText] {
            let parsed = try FlowSyncLink.parse(text, defaultServer: own)
            XCTAssertEqual(parsed.server, own)
            XCTAssertEqual(parsed.keyText, try FlowSyncKey.parse(keyText).text)
        }
        XCTAssertEqual(try FlowSyncLink.parse("flow://sync?k=\(keyText)&t=abc", defaultServer: "Own.Example.dev/x").token, "abc")
        // The link's own server wins.
        XCTAssertEqual(try FlowSyncLink.parse("flow://sync?k=\(keyText)&s=https%3A%2F%2Fa.dev", defaultServer: own).server, "https://a.dev")
        // Only a build with no server of its own refuses.
        for blank in [nil, "", "  "] as [String?] {
            XCTAssertThrowsError(try FlowSyncLink.parse("flow://sync?k=\(keyText)", defaultServer: blank)) { XCTAssertEqual($0 as? FlowSyncError, .noServer) }
        }
        XCTAssertThrowsError(try FlowSyncLink.parse(keyText)) { XCTAssertEqual($0 as? FlowSyncError, .noServer) }
        // A server that can't be read is not quietly replaced.
        XCTAssertThrowsError(try FlowSyncLink.parse("flow://sync?k=\(keyText)&s=ftp%3A%2F%2Fa.dev", defaultServer: own)) { XCTAssertEqual($0 as? FlowSyncError, .invalidServer) }
    }

    func testServerAddressesAreReducedToTheirOrigin() throws {
        XCTAssertEqual(try FlowSyncPairing.normalizedServer("flow.example.workers.dev"), "https://flow.example.workers.dev")
        XCTAssertEqual(try FlowSyncPairing.normalizedServer("https://Flow.Example.workers.dev/?url=x#y"), "https://flow.example.workers.dev")
        XCTAssertEqual(try FlowSyncPairing.normalizedServer(" http://192.168.1.5:8787/sync "), "http://192.168.1.5:8787")
    }
}

final class FlowSyncPayloadTests: XCTestCase {
    func testUnknownSectionsAndFieldsSurviveARoundTrip() throws {
        let text = #"{"v":1,"future":{"a":[1,2.5,true,null]},"sections":{"keys":{"updatedAt":"2026-10-24T18:00:00Z","device":"iPhone","data":{"tmdbAPIKey":"abc","newField":{"x":1}},"note":"hi"},"streamProxy":{"updatedAt":"2026-10-23T10:00:00Z","device":"Web","data":{"template":"https://p/?url={url}"}},"brandNew":{"updatedAt":"2026-10-24T18:00:00Z","data":[1,0,false]}}}"#
        let payload = try FlowSyncPayload(plaintext: Data(text.utf8))
        XCTAssertEqual(payload.sections.keys.sorted(), ["brandNew", "keys", "streamProxy"])
        XCTAssertEqual(payload.sections["keys"]?.device, "iPhone")
        XCTAssertEqual(payload.sections["keys"]?.fields["note"], .string("hi"))
        let again = try FlowSyncPayload(plaintext: payload.plaintext())
        XCTAssertEqual(again, payload)
        // Numbers stay numbers and booleans stay booleans, so 1 and 0 don't turn into true and false.
        XCTAssertEqual(again.sections["brandNew"]?.data, .array([.number(1), .number(0), .bool(false)]))
        XCTAssertEqual(again.extra["future"]?["a"], .array([.number(1), .number(2.5), .bool(true), .null]))
    }

    func testPlaintextIsStable() throws {
        let a = FlowSyncPayload(sections: ["a": FlowSyncSection(updatedAt: Date(timeIntervalSince1970: 1_700_000_000), device: "Mac", data: .object(["z": .number(1), "b": .string("x/y")]))])
        XCTAssertEqual(String(data: try a.plaintext(), encoding: .utf8)?.contains(#""b":"x/y""#), true)
        XCTAssertEqual(try a.plaintext(), try FlowSyncPayload(plaintext: a.plaintext()).plaintext())
        let empty = String(data: try FlowSyncPayload().plaintext(), encoding: .utf8) ?? ""
        XCTAssertTrue(empty.hasPrefix(#"{"sections":{},"v":1"#), empty)
    }

    func testTimesAreWholeSecondsInUTC() {
        XCTAssertEqual(FlowSyncTime.string(Date(timeIntervalSince1970: 1_761_328_800)), "2025-10-24T18:00:00Z")
        XCTAssertEqual(FlowSyncTime.date("2025-10-24T18:00:00Z"), Date(timeIntervalSince1970: 1_761_328_800))
        XCTAssertEqual(FlowSyncTime.date("2025-10-24T18:00:00.500Z"), Date(timeIntervalSince1970: 1_761_328_800.5))
        XCTAssertNil(FlowSyncSection(fields: ["updatedAt": .string("nonsense")]).updatedAtText.flatMap(FlowSyncTime.date))
        XCTAssertEqual(FlowSyncSection(fields: [:]).updatedAt, .distantPast)
    }

    func testUnreadablePlaintextIsRefused() {
        XCTAssertThrowsError(try FlowSyncPayload(plaintext: Data("not json".utf8))) { XCTAssertEqual($0 as? FlowSyncError, .unreadable) }
        XCTAssertThrowsError(try FlowSyncPayload(plaintext: Data("[1]".utf8))) { XCTAssertEqual($0 as? FlowSyncError, .unreadable) }
    }
}

final class FlowSyncMappingTests: XCTestCase {
    func fullCredentials() -> Credentials {
        var c = Credentials()
        c.tmdbAPIKey = "tmdb"; c.tvdbAPIKey = "tvdb"; c.mdblistAPIKey = "mdb"
        c.openSubtitlesAPIKey = "os"; c.openSubtitlesUsername = "user"; c.openSubtitlesPassword = "pw"
        c.subdlAPIKey = "subdl"; c.subSourceAPIKey = "subsource"; c.wyzieAPIKey = "wyzie"; c.rpdbAPIKey = "rpdb"
        c.introDBAPIKey = "intro"; c.publicMetaDBAPIKey = "pmdb"
        c.traktClientID = "tid"; c.traktClientSecret = "tsecret"; c.simklClientID = "sid"
        c.traktToken = OAuthToken(accessToken: "ta", refreshToken: "tr", expiresAt: Date(timeIntervalSince1970: 1_800_000_000), redirectURI: "flow://trakt-callback")
        c.simklToken = OAuthToken(accessToken: "sa")
        return c
    }

    func testKeysAndAccountsRoundTrip() {
        let credentials = fullCredentials()
        let sections = FlowSyncMapping.sections(credentials: credentials, settings: AppSettings())
        var restored = Credentials()
        var settings = AppSettings()
        for name in [FlowSyncSectionName.keys, FlowSyncSectionName.accounts] {
            FlowSyncMapping.apply(sections[name]!, to: name, credentials: &restored, settings: &settings)
        }
        XCTAssertEqual(restored, credentials)
        XCTAssertEqual(sections["keys"]?.object?.keys.sorted(), ["introDBAPIKey", "mdblistAPIKey", "openSubtitlesAPIKey", "openSubtitlesPassword", "openSubtitlesUsername", "publicMetaDBAPIKey", "rpdbAPIKey", "simklClientID", "subSourceAPIKey", "subdlAPIKey", "traktClientID", "traktClientSecret", "tmdbAPIKey", "tvdbAPIKey", "wyzieAPIKey"].sorted())
        XCTAssertEqual(sections["accounts"]?["trakt"]?["accessToken"], .string("ta"))
        XCTAssertEqual(sections["accounts"]?["trakt"]?["expiresAt"], .string("2027-01-15T08:00:00Z"))
        XCTAssertEqual(sections["accounts"]?["simkl"]?["refreshToken"], .null)
    }

    func testWyzieKeySyncsBothWays() {
        var local = Credentials()
        local.wyzieAPIKey = "wk"
        let sections = FlowSyncMapping.sections(credentials: local, settings: AppSettings())
        XCTAssertEqual(sections["keys"]?["wyzieAPIKey"], .string("wk"))

        // The website's key comes in; a record that doesn't mention it leaves it alone, and a null clears it.
        var other = Credentials()
        var settings = AppSettings()
        FlowSyncMapping.apply(.object(["wyzieAPIKey": .string("from-web")]), to: FlowSyncSectionName.keys, credentials: &other, settings: &settings)
        XCTAssertEqual(other.wyzieAPIKey, "from-web")
        FlowSyncMapping.apply(.object(["tmdbAPIKey": .string("t")]), to: FlowSyncSectionName.keys, credentials: &other, settings: &settings)
        XCTAssertEqual(other.wyzieAPIKey, "from-web")
        FlowSyncMapping.apply(.object(["wyzieAPIKey": .null]), to: FlowSyncSectionName.keys, credentials: &other, settings: &settings)
        XCTAssertNil(other.wyzieAPIKey)
    }

    func testSkipSegmentKeysSyncBothWays() {
        var local = Credentials()
        local.publicMetaDBAPIKey = "pmdb"
        local.introDBAPIKey = "intro"
        let data = FlowSyncMapping.keysData(local)
        XCTAssertEqual(data["introDBAPIKey"], .string("intro"))
        XCTAssertEqual(data["publicMetaDBAPIKey"], .string("pmdb"))
        var other = Credentials()
        var settings = AppSettings()
        FlowSyncMapping.apply(data, to: "keys", credentials: &other, settings: &settings)
        XCTAssertEqual(other.introDBAPIKey, "intro")
        XCTAssertEqual(other.publicMetaDBAPIKey, "pmdb")
        // A key a field is missing for is left as it was.
        FlowSyncMapping.apply(FlowSyncJSON.object(["tmdbAPIKey": .string("new")]), to: "keys", credentials: &other, settings: &settings)
        XCTAssertEqual(other.tmdbAPIKey, "new")
        XCTAssertEqual(other.introDBAPIKey, "intro")
    }

    func testClearingAKeyIsAChangeButAbsenceIsNot() {
        var credentials = fullCredentials()
        var settings = AppSettings()
        FlowSyncMapping.apply(FlowSyncJSON.object(["tmdbAPIKey": .null, "tvdbAPIKey": .string(""), "mdblistAPIKey": .number(3)]), to: "keys", credentials: &credentials, settings: &settings)
        XCTAssertNil(credentials.tmdbAPIKey)
        XCTAssertNil(credentials.tvdbAPIKey)
        XCTAssertEqual(credentials.mdblistAPIKey, "mdb")
        XCTAssertEqual(credentials.openSubtitlesAPIKey, "os")
    }

    func testSigningOutElsewhereClearsATokenButJunkDoesNot() {
        var credentials = fullCredentials()
        var settings = AppSettings()
        FlowSyncMapping.apply(FlowSyncJSON.object(["trakt": .null, "simkl": .object(["refreshToken": .string("x")])]), to: "accounts", credentials: &credentials, settings: &settings)
        XCTAssertNil(credentials.traktToken)
        XCTAssertEqual(credentials.simklToken?.accessToken, "sa")
    }

    func testAddonsRoundTripInOrder() throws {
        var settings = AppSettings()
        settings.sources.addons = [
            AddonConfig(manifestURL: URL(string: "https://a.example/x/manifest.json")!, name: "A", enabled: true),
            AddonConfig(manifestURL: URL(string: "https://b.example/manifest.json")!, name: "B", enabled: false),
        ]
        let data = FlowSyncMapping.sections(credentials: Credentials(), settings: settings)["addons"]!
        XCTAssertEqual(data.array?.first?["url"], .string("https://a.example/x/manifest.json"))
        XCTAssertEqual(data.array?.last?["enabled"], .bool(false))
        var restored = AppSettings()
        var credentials = Credentials()
        FlowSyncMapping.apply(data, to: "addons", credentials: &credentials, settings: &restored)
        XCTAssertEqual(restored.sources.addons, settings.sources.addons)
        FlowSyncMapping.apply(.array([]), to: "addons", credentials: &credentials, settings: &restored)
        XCTAssertEqual(restored.sources.addons, [])
    }

    func testServersMapTheirFieldsAndKeepTheRestLocal() throws {
        var jellyfin = MediaServerConfig(id: "j1", kind: .jellyfin, name: "Home", baseURL: URL(string: "http://nas.local:8096")!, userID: "u1", accessToken: "tok", username: "me", enabled: true, isRemote: true)
        let plex = MediaServerConfig(id: "p1", kind: .plex, name: "Plex", baseURL: URL(string: "https://plex.example")!, accessToken: "ptok", machineID: "machine")
        var settings = AppSettings()
        settings.mediaServers.servers = [jellyfin, plex]
        let data = FlowSyncMapping.sections(credentials: Credentials(), settings: settings)["servers"]!
        let first = try XCTUnwrap(data.array?.first)
        XCTAssertEqual(first["url"], .string("http://nas.local:8096"))
        XCTAssertEqual(first["token"], .string("tok"))
        XCTAssertEqual(first["userId"], .string("u1"))
        XCTAssertEqual(data.array?.last?["machineId"], .string("machine"))
        XCTAssertNil(first["baseURL"])
        XCTAssertNil(first["enabled"])

        // On another device, the same server is switched off and on the local network; a token change arrives, those stay.
        jellyfin.enabled = false
        jellyfin.isRemote = false
        jellyfin.accessToken = "stale"
        var other = AppSettings()
        other.mediaServers.servers = [jellyfin]
        var credentials = Credentials()
        FlowSyncMapping.apply(data, to: "servers", credentials: &credentials, settings: &other)
        XCTAssertEqual(other.mediaServers.servers.map(\.id), ["j1", "p1"])
        XCTAssertEqual(other.mediaServers.servers[0].accessToken, "tok")
        XCTAssertFalse(other.mediaServers.servers[0].enabled)
        XCTAssertFalse(other.mediaServers.servers[0].isRemote)
        XCTAssertEqual(other.mediaServers.servers[1].machineID, "machine")
        // Servers the synced list no longer has are gone.
        FlowSyncMapping.apply(.array([]), to: "servers", credentials: &credentials, settings: &other)
        XCTAssertTrue(other.mediaServers.servers.isEmpty)
    }

    func testPlaybackMapsLanguagesAndSubtitleStyle() throws {
        var settings = AppSettings()
        settings.playback.preferredAudioLanguage = "ja"
        settings.playback.audioFallbackLanguage = "en"
        settings.subtitles.preferredLanguages = ["en", "fr"]
        settings.subtitles.fontScale = 1.4
        settings.subtitles.font = .serif
        settings.subtitles.weight = .bold
        settings.subtitles.color = .yellow
        settings.subtitles.edgeStyle = .outline
        settings.subtitles.background = .translucent
        settings.subtitles.backgroundOpacity = 0.3
        settings.subtitles.verticalPosition = 0.2
        let data = FlowSyncMapping.sections(credentials: Credentials(), settings: settings)["playback"]!
        XCTAssertEqual(data["audioLanguages"], .array([.string("ja"), .string("en")]))
        XCTAssertEqual(data["subtitleLanguages"], .array([.string("en"), .string("fr")]))
        XCTAssertEqual(data["subtitleStyle"]?.object?.keys.sorted(), ["background", "backgroundOpacity", "color", "edgeStyle", "font", "fontScale", "verticalPosition", "weight"])
        XCTAssertEqual(data["subtitleStyle"]?["edgeStyle"], .string("outline"))
        XCTAssertEqual(data["subtitleStyle"]?["fontScale"], .number(1.4))

        var restored = AppSettings()
        restored.subtitles.autoSelect = .never
        restored.subtitles.defaultOffsetSeconds = 2
        var credentials = Credentials()
        FlowSyncMapping.apply(data, to: "playback", credentials: &credentials, settings: &restored)
        XCTAssertEqual(restored.playback.preferredAudioLanguage, "ja")
        XCTAssertEqual(restored.playback.audioFallbackLanguage, "en")
        XCTAssertEqual(restored.subtitles.preferredLanguages, ["en", "fr"])
        XCTAssertEqual(restored.subtitles.font, .serif)
        XCTAssertEqual(restored.subtitles.backgroundOpacity, 0.3)
        // Not part of the section: left alone.
        XCTAssertEqual(restored.subtitles.autoSelect, .never)
        XCTAssertEqual(restored.subtitles.defaultOffsetSeconds, 2)
    }

    func testAStyleValueThisVersionCannotReadCostsOnlyThatValue() {
        var settings = AppSettings()
        var credentials = Credentials()
        FlowSyncMapping.apply(FlowSyncJSON.object(["subtitleStyle": FlowSyncJSON.object(["font": .string("comicSansFromTheFuture"), "color": .string("cyan"), "fontScale": .string("big")])]),
                              to: "playback", credentials: &credentials, settings: &settings)
        XCTAssertEqual(settings.subtitles.font, .system)
        XCTAssertEqual(settings.subtitles.color, .cyan)
        XCTAssertEqual(settings.subtitles.fontScale, 1.0)
    }

    func testASignInThatArrivesSwitchesTrackingOnlyOnADeviceStillTrackingLocally() {
        let none = Credentials()
        var trakt = Credentials()
        trakt.traktToken = OAuthToken(accessToken: "t")
        var simkl = Credentials()
        simkl.simklToken = OAuthToken(accessToken: "s")

        var account = AccountSettings()
        FlowSyncMapping.adoptTracker(&account, before: none, after: trakt)
        XCTAssertEqual(account.tracker, .trakt)
        XCTAssertEqual(account.watchlistDestination, .trakt)

        account = AccountSettings()
        FlowSyncMapping.adoptTracker(&account, before: none, after: simkl)
        XCTAssertEqual(account.tracker, .simkl)
        XCTAssertEqual(account.watchlistDestination, .simkl)

        // A choice already made stays.
        account = AccountSettings()
        account.tracker = .mdblist
        FlowSyncMapping.adoptTracker(&account, before: none, after: trakt)
        XCTAssertEqual(account.tracker, .mdblist)
        XCTAssertEqual(account.watchlistDestination, .local)

        // A sign-in that was already here, refreshed or changed, doesn't pull a device back from Local.
        account = AccountSettings()
        FlowSyncMapping.adoptTracker(&account, before: trakt, after: trakt)
        XCTAssertEqual(account.tracker, .local)

        // Both at once: Trakt first.
        var both = trakt
        both.simklToken = simkl.simklToken
        account = AccountSettings()
        FlowSyncMapping.adoptTracker(&account, before: none, after: both)
        XCTAssertEqual(account.tracker, .trakt)
    }

    // MARK: requests and sports

    func testSeerrRoundTripsUnderTheDocumentsNames() {
        var settings = AppSettings()
        settings.mediaServers.seerr = SeerrConfig(baseURL: URL(string: "https://seerr.example.com")!, apiKey: "KEY")
        let sections = FlowSyncMapping.sections(credentials: Credentials(), settings: settings)
        XCTAssertEqual(sections["requests"], FlowSyncJSON.object(["seerr": FlowSyncJSON.object(["url": .string("https://seerr.example.com"), "apiKey": .string("KEY")])]))

        var other = AppSettings()
        var credentials = Credentials()
        FlowSyncMapping.apply(sections["requests"]!, to: "requests", credentials: &credentials, settings: &other)
        XCTAssertEqual(other.mediaServers.seerr, settings.mediaServers.seerr)
        XCTAssertEqual(FlowSyncMapping.sections(credentials: credentials, settings: other)["requests"], sections["requests"])
    }

    func testASeerrSectionThatIsAbsentOrUnreadableLeavesTheConnectionAlone() {
        var settings = AppSettings()
        settings.mediaServers.seerr = SeerrConfig(baseURL: URL(string: "https://seerr.example.com")!, apiKey: "KEY")
        var credentials = Credentials()
        let junk: [JSONValue] = [
            .object([:]), .string("x"), .null,
            FlowSyncJSON.object(["seerr": .string("x")]),
            FlowSyncJSON.object(["seerr": FlowSyncJSON.object(["url": .string("ftp://s.example.com"), "apiKey": .string("k")])]),
            FlowSyncJSON.object(["seerr": FlowSyncJSON.object(["url": .string("https://s.example.com")])]),
            FlowSyncJSON.object(["seerr": FlowSyncJSON.object(["url": .string("https://s.example.com"), "apiKey": .string(" ")])]),
        ]
        for value in junk { FlowSyncMapping.apply(value, to: "requests", credentials: &credentials, settings: &settings) }
        XCTAssertEqual(settings.mediaServers.seerr?.apiKey, "KEY")
        // No section at all in a record changes nothing either: apply is only called for sections that exist.
        XCTAssertTrue(FlowSyncMapping.isBlank(FlowSyncMapping.requestsData(nil), section: "requests"))
        XCTAssertFalse(FlowSyncMapping.isBlank(FlowSyncMapping.requestsData(settings.mediaServers.seerr), section: "requests"))
    }

    func testDisconnectingSeerrElsewhereIsAChange() {
        var settings = AppSettings()
        settings.mediaServers.seerr = SeerrConfig(baseURL: URL(string: "https://seerr.example.com")!, apiKey: "KEY")
        var credentials = Credentials()
        FlowSyncMapping.apply(FlowSyncJSON.object(["seerr": .null]), to: "requests", credentials: &credentials, settings: &settings)
        XCTAssertNil(settings.mediaServers.seerr)
        FlowSyncMapping.apply(FlowSyncJSON.object(["seerr": FlowSyncJSON.object(["url": .string("https://new.example.com"), "apiKey": .string(" K2 "), "extra": .string("x")])]), to: "requests", credentials: &credentials, settings: &settings)
        XCTAssertEqual(settings.mediaServers.seerr, SeerrConfig(baseURL: URL(string: "https://new.example.com")!, apiKey: "K2"))
    }

    func sportsSettings() -> SportsSettings {
        var sports = SportsSettings()
        sports.followedTeams = [
            SportsTeam(id: "133604", name: "Arsenal", league: "English Premier League", sport: "Soccer", badgeURL: URL(string: "https://img.example.com/arsenal.png"), country: "England"),
            SportsTeam(id: "9", name: "Bare"),
        ]
        sports.apiKey = "abc"
        sports.showScoreSpoilers = false
        sports.chooseChannelOnTap = true
        return sports
    }

    func testSportsRoundTripUnderTheAppsNames() {
        var settings = AppSettings()
        settings.sports = sportsSettings()
        let sections = FlowSyncMapping.sections(credentials: Credentials(), settings: settings)
        let data = sections["sports"]!
        XCTAssertEqual(data["apiKey"], .string("abc"))
        XCTAssertEqual(data["showScoreSpoilers"], .bool(false))
        XCTAssertEqual(data["chooseChannelOnTap"], .bool(true))
        XCTAssertEqual(data["followedTeams"]?.array?.count, 2)
        // A team with nothing to say about its league writes no league at all.
        XCTAssertNil(data["followedTeams"]?.array?[1].object?["league"])

        var other = AppSettings()
        var credentials = Credentials()
        FlowSyncMapping.apply(data, to: "sports", credentials: &credentials, settings: &other)
        XCTAssertEqual(other.sports, settings.sports)
        XCTAssertEqual(FlowSyncMapping.sections(credentials: credentials, settings: other)["sports"], data)
    }

    func testSportsFieldsAreTakenOneAtATimeAndAbsenceChangesNothing() {
        var settings = AppSettings()
        settings.sports = sportsSettings()
        var credentials = Credentials()
        // Fields the section doesn't carry, or carries as the wrong type, stay as they are.
        FlowSyncMapping.apply(FlowSyncJSON.object(["showScoreSpoilers": .bool(true), "apiKey": .number(7), "chooseChannelOnTap": .string("yes")]), to: "sports", credentials: &credentials, settings: &settings)
        XCTAssertTrue(settings.sports.showScoreSpoilers)
        XCTAssertEqual(settings.sports.apiKey, "abc")
        XCTAssertTrue(settings.sports.chooseChannelOnTap)
        XCTAssertEqual(settings.sports.followedTeams.count, 2)
        FlowSyncMapping.apply(.string("x"), to: "sports", credentials: &credentials, settings: &settings)
        XCTAssertEqual(settings.sports.followedTeams.count, 2)
    }

    func testClearingSportsElsewhereClearsTeamsAndAnUnsetKeyReadsAsTheFreeKey() {
        var settings = AppSettings()
        settings.sports = sportsSettings()
        var credentials = Credentials()
        FlowSyncMapping.apply(FlowSyncJSON.object(["followedTeams": .array([]), "apiKey": .null]), to: "sports", credentials: &credentials, settings: &settings)
        XCTAssertTrue(settings.sports.followedTeams.isEmpty)
        XCTAssertEqual(settings.sports.apiKey, "123")
        let teams: JSONValue = .array([
            FlowSyncJSON.object(["id": .string("1"), "name": .string("A"), "league": .null, "colour": .string("red")]),
            FlowSyncJSON.object(["id": .string(""), "name": .string("No id")]),
            FlowSyncJSON.object(["name": .string("Also no id")]),
        ])
        FlowSyncMapping.apply(FlowSyncJSON.object(["followedTeams": teams]), to: "sports", credentials: &credentials, settings: &settings)
        XCTAssertEqual(settings.sports.followedTeams, [SportsTeam(id: "1", name: "A")])
    }

    func testSportsAtTheirDefaultsAreBlankAndAnyChangeIsNot() {
        XCTAssertTrue(FlowSyncMapping.isBlank(FlowSyncMapping.sportsData(SportsSettings()), section: "sports"))
        XCTAssertFalse(FlowSyncMapping.isBlank(FlowSyncMapping.sportsData(sportsSettings()), section: "sports"))
        var spoilers = SportsSettings()
        spoilers.showScoreSpoilers = false
        XCTAssertFalse(FlowSyncMapping.isBlank(FlowSyncMapping.sportsData(spoilers), section: "sports"))
    }

    func testChangeDetectionSeesSeerrAndSports() {
        let settings = AppSettings()
        var changed = settings
        changed.mediaServers.seerr = SeerrConfig(baseURL: URL(string: "https://seerr.example.com")!, apiKey: "KEY")
        XCTAssertTrue(FlowSyncMapping.changed(from: settings, to: changed))
        var teams = settings
        teams.sports.followedTeams = [SportsTeam(id: "1", name: "A")]
        XCTAssertTrue(FlowSyncMapping.changed(from: settings, to: teams))
    }

    func testChangeDetectionSeesOnlySyncedValues() {
        var settings = AppSettings()
        var changed = settings
        // What stays on this device: light or dark, the external player, the download folder, recent channels.
        changed.general.appearance = .dark
        changed.playback.externalPlayer = .vlc
        changed.downloads.location = .files
        changed.liveTV.recentChannelIDs = ["c1"]
        changed.sync.iCloudEnabled.toggle()
        XCTAssertFalse(FlowSyncMapping.changed(from: settings, to: changed))
        // Everything else does sync now.
        var preference = settings
        preference.playback.autoPlayNextEpisode.toggle()
        XCTAssertTrue(FlowSyncMapping.changed(from: settings, to: preference))
        preference = settings
        preference.general.haptics.toggle()
        XCTAssertTrue(FlowSyncMapping.changed(from: settings, to: preference))
        changed.subtitles.verticalPosition = 0.3
        XCTAssertTrue(FlowSyncMapping.changed(from: settings, to: changed))
        settings.sources.addons = [AddonConfig(manifestURL: URL(string: "https://a.example/manifest.json")!, name: "A")]
        XCTAssertTrue(FlowSyncMapping.changed(from: AppSettings(), to: settings))

        var credentials = Credentials()
        var other = credentials
        other.openSubtitlesAPIKey = "synced"
        XCTAssertTrue(FlowSyncMapping.changed(from: credentials, to: other))
        credentials = other
        XCTAssertFalse(FlowSyncMapping.changed(from: credentials, to: other))
        credentials.traktToken = OAuthToken(accessToken: "a")
        XCTAssertTrue(FlowSyncMapping.changed(from: other, to: credentials))
    }

    func testNormalizedIgnoresWhatThisVersionDoesNotKnow() {
        let local = FlowSyncMapping.sections(credentials: fullCredentials(), settings: AppSettings())["keys"]!
        var withExtra = local.object!
        withExtra["somethingNew"] = .string("x")
        XCTAssertEqual(FlowSyncMapping.normalized(.object(withExtra), section: "keys"), local)
        XCTAssertTrue(FlowSyncMapping.isBlank(FlowSyncMapping.keysData(Credentials()), section: "keys"))
        XCTAssertFalse(FlowSyncMapping.isBlank(local, section: "keys"))
        XCTAssertTrue(FlowSyncMapping.isBlank(.array([]), section: "servers"))
        XCTAssertFalse(FlowSyncMapping.isBlank(FlowSyncMapping.playbackData(AppSettings()), section: "playback"))
    }
}

final class FlowSyncMergeTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_760_999_900)
    let t1 = Date(timeIntervalSince1970: 1_761_000_000)
    let t2 = Date(timeIntervalSince1970: 1_761_000_100)
    let t3 = Date(timeIntervalSince1970: 1_761_000_200)

    func keys(_ tmdb: String?) -> JSONValue {
        var c = Credentials()
        c.tmdbAPIKey = tmdb
        return FlowSyncMapping.keysData(c)
    }

    func local(tmdb: String?, settings: AppSettings = AppSettings()) -> [String: JSONValue] {
        var c = Credentials()
        c.tmdbAPIKey = tmdb
        return FlowSyncMapping.sections(credentials: c, settings: settings)
    }

    func state(_ sections: [String: JSONValue], at time: Date, device: String = "iPad") -> FlowSyncState {
        var s = FlowSyncState()
        for (name, data) in sections { s.sections[name] = .init(updatedAt: time, dataHash: FlowSyncJSON.hash(data), device: device) }
        return s
    }

    func remote(_ sections: [String: (Date, JSONValue)], device: String = "Web") -> FlowSyncPayload {
        FlowSyncPayload(sections: sections.mapValues { FlowSyncSection(updatedAt: $0.0, device: device, data: $0.1) })
    }

    func testRequestsAndSportsFollowTheNewestSectionAndKeepUnknownFields() {
        var settings = AppSettings()
        settings.mediaServers.seerr = SeerrConfig(baseURL: URL(string: "https://seerr.example.com")!, apiKey: "KEY")
        settings.sports.followedTeams = [SportsTeam(id: "1", name: "A")]
        let mine = FlowSyncMapping.sections(credentials: Credentials(), settings: settings)

        // Newer elsewhere: the record wins and is applied.
        let cleared = remote(["requests": (t2, FlowSyncJSON.object(["seerr": .null])), "sports": (t2, FlowSyncMapping.sportsData(SportsSettings()))])
        let pulled = FlowSyncMerge.merge(local: mine, state: state(mine, at: t1), remote: cleared, device: "iPhone", now: t3)
        XCTAssertEqual(pulled.apply["requests"], FlowSyncJSON.object(["seerr": .null]))
        XCTAssertEqual(pulled.apply["sports"]?["followedTeams"]?.array?.count, 0)

        // Newer here: the local value wins, and what only the record's copy carries stays.
        let theirs = remote(["requests": (t0, FlowSyncJSON.object(["seerr": FlowSyncJSON.object(["url": .string("https://old.example.com"), "apiKey": .string("old"), "future": .bool(true)])])),
                             "sports": (t0, FlowSyncJSON.object(["followedTeams": .array([FlowSyncJSON.object(["id": .string("1"), "name": .string("A"), "colour": .string("red")])]), "other": .number(1)]))])
        let pushed = FlowSyncMerge.merge(local: mine, state: state(mine, at: t1), remote: theirs, device: "iPhone", now: t3)
        XCTAssertTrue(pushed.apply.isEmpty)
        XCTAssertEqual(pushed.payload.sections["requests"]?.data["seerr"]?["url"], .string("https://seerr.example.com"))
        XCTAssertEqual(pushed.payload.sections["requests"]?.data["seerr"]?["future"], .bool(true))
        XCTAssertEqual(pushed.payload.sections["sports"]?.data["followedTeams"]?.array?.first?.object?["colour"], .string("red"))
        XCTAssertEqual(pushed.payload.sections["sports"]?.data["other"], .number(1))

        // A record with neither section leaves this device's values alone, and nothing here is applied.
        let none = FlowSyncMerge.merge(local: mine, state: state(mine, at: t1), remote: remote(["keys": (t1, keys(nil))]), device: "iPhone", now: t2)
        XCTAssertNil(none.apply["requests"])
        XCTAssertNil(none.apply["sports"])
    }

    func testNewerSectionWins() {
        let mine = local(tmdb: "old")
        let result = FlowSyncMerge.merge(local: mine, state: state(mine, at: t1), remote: remote(["keys": (t2, keys("new"))]), device: "iPhone", now: t3)
        XCTAssertEqual(result.apply["keys"], keys("new"))
        XCTAssertEqual(result.payload.sections["keys"]?.data, keys("new"))
        XCTAssertEqual(result.payload.sections["keys"]?.device, "Web")
        XCTAssertEqual(result.stamps["keys"]?.updatedAt, t2)
    }

    func testALocalChangeIsStampedNowAndWinsOverAnOlderServerCopy() {
        let before = local(tmdb: "old")
        let now = local(tmdb: "typed")
        let result = FlowSyncMerge.merge(local: now, state: state(before, at: t1), remote: remote(["keys": (t2, keys("old"))]), device: "iPhone", now: t3)
        XCTAssertNil(result.apply["keys"])
        XCTAssertEqual(result.payload.sections["keys"]?.data, keys("typed"))
        XCTAssertEqual(result.payload.sections["keys"]?.updatedAtText, FlowSyncTime.string(t3))
        XCTAssertEqual(result.payload.sections["keys"]?.device, "iPhone")
    }

    func testAChangeInTheSameSecondAsTheLastIsStampedASecondLater() {
        let before = local(tmdb: "old")
        let result = FlowSyncMerge.merge(local: local(tmdb: "typed"), state: state(before, at: t1), remote: remote(["keys": (t1, keys("old"))]), device: "iPhone", now: t1)
        XCTAssertEqual(result.payload.sections["keys"]?.updatedAt, t1.addingTimeInterval(1))
        XCTAssertEqual(result.payload.sections["keys"]?.data, keys("typed"))
    }

    func testDataThatCarriesOnlySomeKeysLeavesTheRestAlone() {
        // The website writes a keys section with its TMDB key alone; the others on this device are not cleared.
        var mine = Credentials()
        mine.tmdbAPIKey = "old"
        mine.mdblistAPIKey = "keep"
        let local = FlowSyncMapping.keysData(mine)
        let theirs = FlowSyncJSON.object(["tmdbAPIKey": .string("web")])
        var expected = mine
        expected.tmdbAPIKey = "web"
        XCTAssertEqual(FlowSyncMapping.normalized(theirs, section: "keys", over: local), FlowSyncMapping.keysData(expected))
        // Same key as here: nothing to apply, so no needless write comes of it.
        let same = FlowSyncJSON.object(["tmdbAPIKey": .string("old")])
        let result = FlowSyncMerge.merge(local: ["keys": local], state: FlowSyncState(), remote: FlowSyncPayload(sections: ["keys": FlowSyncSection(updatedAt: t2, device: "Web", data: same)]), device: "Mac", now: t3)
        XCTAssertTrue(result.apply.isEmpty)
        XCTAssertEqual(result.stamps["keys"]?.dataHash, FlowSyncJSON.hash(local))
    }

    func testALocalChangeLosesToANewerServerCopy() {
        let before = local(tmdb: "old")
        let now = local(tmdb: "typed")
        let result = FlowSyncMerge.merge(local: now, state: state(before, at: t1), remote: remote(["keys": (t3, keys("elsewhere"))]), device: "iPhone", now: t2)
        XCTAssertEqual(result.apply["keys"], keys("elsewhere"))
        XCTAssertEqual(result.payload.sections["keys"]?.data, keys("elsewhere"))
    }

    func testPullingDoesNotBumpASection() {
        let mine = local(tmdb: "same")
        let theirs = remote(["keys": (t2, keys("same"))])
        // Applying and not changing: this device's stamp takes the server's time, and the payload stays as it was.
        let result = FlowSyncMerge.merge(local: mine, state: state(mine, at: t1), remote: theirs, device: "iPhone", now: t3)
        XCTAssertEqual(result.payload.sections["keys"], theirs.sections["keys"])
        XCTAssertEqual(result.stamps["keys"]?.updatedAt, t2)
        XCTAssertNil(result.apply["keys"])
        // And a section nobody touched keeps the time it had, however late the sync runs.
        let again = FlowSyncMerge.merge(local: mine, state: state(mine, at: t2), remote: theirs, device: "iPhone", now: t3)
        XCTAssertEqual(again.payload.sections["keys"], theirs.sections["keys"])
    }

    func testUnknownSectionsAreKeptExactlyAndStreamProxyIsUntouched() throws {
        let proxy = FlowSyncSection(fields: ["updatedAt": .string("2026-10-20T09:00:00Z"), "device": .string("Web"), "data": FlowSyncJSON.object(["template": .string("https://p/?url={url}&token=t"), "extra": .number(1)]), "why": .string("kept")])
        var theirs = FlowSyncPayload(version: 1, sections: ["streamProxy": proxy, "tomorrow": FlowSyncSection(fields: ["updatedAt": .string("2030-01-01T00:00:00Z"), "data": .array([.number(1)])])], extra: ["hint": .bool(true)])
        theirs.sections["keys"] = FlowSyncSection(updatedAt: t1, device: "Web", data: keys("old"))
        let before = local(tmdb: "old")
        let result = FlowSyncMerge.merge(local: local(tmdb: "typed"), state: state(before, at: t1), remote: theirs, device: "iPhone", now: t2)
        XCTAssertEqual(result.payload.sections["streamProxy"], proxy)
        XCTAssertEqual(result.payload.sections["tomorrow"], theirs.sections["tomorrow"])
        XCTAssertEqual(result.payload.extra, ["hint": .bool(true)])
        XCTAssertTrue(result.apply.isEmpty)
        XCTAssertNil(result.stamps["streamProxy"])
        // Through the wire format too.
        XCTAssertEqual(try FlowSyncPayload(plaintext: result.payload.plaintext()).sections["streamProxy"], proxy)
    }

    func testUnknownFieldsInKnownSectionsSurviveALocalWin() {
        let serverRow: JSONValue = FlowSyncJSON.object(["id": .string("j1"), "kind": .string("jellyfin"), "name": .string("Home"), "url": .string("http://nas"), "token": .string("a"), "userId": .null, "username": .null, "machineId": .null, "flavor": .string("vanilla")])
        let theirs = remote(["servers": (t1, .array([serverRow]))])
        var settings = AppSettings()
        settings.mediaServers.servers = [MediaServerConfig(id: "j1", kind: .jellyfin, name: "Home", baseURL: URL(string: "http://nas")!, accessToken: "b")]
        let mine = local(tmdb: nil, settings: settings)
        var old = AppSettings()
        old.mediaServers.servers = [MediaServerConfig(id: "j1", kind: .jellyfin, name: "Home", baseURL: URL(string: "http://nas")!, accessToken: "a")]
        let result = FlowSyncMerge.merge(local: mine, state: state(local(tmdb: nil, settings: old), at: t1), remote: theirs, device: "Mac", now: t2)
        let row = result.payload.sections["servers"]?.data.array?.first
        XCTAssertEqual(row?["token"], .string("b"))
        XCTAssertEqual(row?["flavor"], .string("vanilla"))
        XCTAssertEqual(result.payload.sections["servers"]?.device, "Mac")
    }

    /// A theme from a newer version reads as the default here. Changing something else must not send the default back.
    func testAValueOnlyANewerVersionReadsSurvivesAnotherChangeHere() {
        func general(_ settings: AppSettings, theme: String? = nil) -> JSONValue {
            guard case .object(var fields)? = FlowSyncMapping.preferencesData(settings)["general"] else { return .null }
            if let theme { fields["themeChoice"] = .string(theme) }
            return .object(fields)
        }
        let theirs = remote(["general": (t1, general(AppSettings(), theme: "greenVelvet"))])
        let first = FlowSyncMerge.merge(local: ["general": general(AppSettings())], state: FlowSyncState(), remote: theirs, device: "Mac", now: t2)
        XCTAssertEqual(first.payload.sections["general"]?.data["themeChoice"], .string("greenVelvet"))
        var synced = FlowSyncState()
        synced.sections = first.stamps

        // Another setting changes here: it goes up, and the theme stays.
        var changed = AppSettings()
        changed.general.showPosterTitles.toggle()
        let second = FlowSyncMerge.merge(local: ["general": general(changed)], state: synced, remote: first.payload, device: "Mac", now: t3)
        XCTAssertEqual(second.payload.sections["general"]?.data["themeChoice"], .string("greenVelvet"))
        XCTAssertEqual(second.payload.sections["general"]?.data["showPosterTitles"], .bool(changed.general.showPosterTitles))

        // The same when another device changed something in between.
        var elsewhere = AppSettings()
        elsewhere.general.showReleaseYear.toggle()
        let between = remote(["general": (t3, general(elsewhere, theme: "greenVelvet"))])
        let third = FlowSyncMerge.merge(local: ["general": general(changed)], state: synced, remote: between, device: "Mac", now: t3.addingTimeInterval(100))
        XCTAssertEqual(third.payload.sections["general"]?.data["themeChoice"], .string("greenVelvet"))
        XCTAssertEqual(third.payload.sections["general"]?.data["showReleaseYear"], .bool(elsewhere.general.showReleaseYear))
        XCTAssertEqual(third.payload.sections["general"]?.data["showPosterTitles"], .bool(changed.general.showPosterTitles))

        // A theme chosen here is a change like any other.
        changed.general.themeChoice = .sherbet
        let chosen = FlowSyncMerge.merge(local: ["general": general(changed)], state: synced, remote: first.payload, device: "Mac", now: t3)
        XCTAssertEqual(chosen.payload.sections["general"]?.data["themeChoice"], .string("sherbet"))
    }

    func testClearingIsAChange() {
        let before = local(tmdb: "key")
        let cleared = local(tmdb: nil)
        let result = FlowSyncMerge.merge(local: cleared, state: state(before, at: t1), remote: remote(["keys": (t1, keys("key"))]), device: "Mac", now: t2)
        XCTAssertEqual(result.payload.sections["keys"]?.data, keys(nil))
        XCTAssertEqual(result.payload.sections["keys"]?.data["tmdbAPIKey"], .null)
        // And a clear that arrives is applied.
        let there = FlowSyncMerge.merge(local: before, state: state(before, at: t1), remote: remote(["keys": (t2, keys(nil))]), device: "Mac", now: t3)
        XCTAssertEqual(there.apply["keys"], keys(nil))
    }

    /// Two devices with the same share and playlist, one of which clears a login: the other must lose it too, and not hand it back.
    func testClearingALoginInsideAListReachesTheOtherDevices() throws {
        var before = AppSettings()
        before.webDAV = [WebDAVConfig(id: "nas", name: "NAS", baseURL: URL(string: "https://nas.example.com")!, username: "me", password: "pw")]
        before.liveTV.providers = [IPTVProviderConfig(id: "tv", name: "TV", kind: .m3u, url: URL(string: "https://tv.example.com/list.m3u")!, epgURL: URL(string: "https://tv.example.com/guide.xml"), username: "me", password: "pw")]
        let start = Date(timeIntervalSince1970: 1_780_000_000)
        let then = local(tmdb: nil, settings: before)
        let sections = [FlowSyncSectionName.webDAV, FlowSyncSectionName.liveTV]

        // A newer app also wrote a field this one doesn't know, which has to stay.
        var held: [String: (Date, JSONValue)] = [:]
        for name in sections { held[name] = (start, try XCTUnwrap(then[name])) }
        guard case .array(let shares) = try XCTUnwrap(held[FlowSyncSectionName.webDAV]).1, case .object(var share) = shares[0] else { return XCTFail("No share") }
        share["colour"] = .string("blue")
        held[FlowSyncSectionName.webDAV] = (start, .array([.object(share)]))

        var after = before
        after.webDAV[0].username = nil
        after.webDAV[0].password = nil
        after.liveTV.providers[0].username = nil
        after.liveTV.providers[0].password = nil
        after.liveTV.providers[0].epgURL = nil
        let sent = FlowSyncMerge.merge(local: local(tmdb: nil, settings: after), state: state(then, at: start), remote: remote(held), device: "iPhone", now: start.addingTimeInterval(60))
        let text = try XCTUnwrap(String(data: FlowSyncJSON.canonical(try XCTUnwrap(sent.payload.sections[FlowSyncSectionName.webDAV]).data), encoding: .utf8))
        XCTAssertFalse(text.contains("pw") || text.contains("username"), text)
        XCTAssertTrue(text.contains("blue"), text)

        // The other device, which still has them.
        let got = FlowSyncMerge.merge(local: then, state: state(then, at: start), remote: sent.payload, device: "Apple TV", now: start.addingTimeInterval(120))
        var credentials = Credentials()
        var settings = before
        for name in sections { FlowSyncMapping.apply(try XCTUnwrap(got.apply[name]), to: name, credentials: &credentials, settings: &settings) }
        XCTAssertNil(settings.webDAV[0].password)
        XCTAssertNil(settings.webDAV[0].username)
        XCTAssertNil(settings.liveTV.providers[0].password)
        XCTAssertNil(settings.liveTV.providers[0].username)
        XCTAssertNil(settings.liveTV.providers[0].epgURL)

        // And it settles: nothing more to say on either.
        let again = FlowSyncMerge.merge(local: local(tmdb: nil, settings: settings), state: state(local(tmdb: nil, settings: after), at: start.addingTimeInterval(60)), remote: got.payload, device: "Apple TV", now: start.addingTimeInterval(180))
        for name in sections { XCTAssertNil(again.apply[name]) }
    }

    func testANewDeviceJoiningDoesNotWipeTheSyncWithItsEmptySettings() {
        let theirs = remote(["keys": (t1, keys("real")), "servers": (t1, FlowSyncMapping.serversData([MediaServerConfig(id: "s", kind: .emby, name: "E", baseURL: URL(string: "http://e")!)])), "playback": (t1, FlowSyncMapping.playbackData(AppSettings()))])
        let result = FlowSyncMerge.merge(local: local(tmdb: nil), state: FlowSyncState(), remote: theirs, device: "Apple TV", now: t3)
        XCTAssertEqual(result.apply["keys"], keys("real"))
        XCTAssertEqual(result.apply["servers"]?.array?.count, 1)
        XCTAssertEqual(result.payload.sections["keys"]?.updatedAt, t1)
        XCTAssertEqual(result.stamps["keys"]?.updatedAt, t1)
    }

    func testAFirstDevicePushesWhatItHasAndSkipsWhatIsEmpty() {
        let result = FlowSyncMerge.merge(local: local(tmdb: "mine"), state: FlowSyncState(), remote: nil, device: "iPhone", now: t1)
        XCTAssertEqual(result.payload.sections.keys.sorted(), ["keys", "playback"])
        XCTAssertEqual(result.payload.sections["keys"]?.device, "iPhone")
        XCTAssertEqual(result.payload.sections["keys"]?.updatedAt, t1)
        XCTAssertTrue(result.apply.isEmpty)
    }

    func testADeviceWithKeysFillsSectionsTheServerHasEmpty() {
        let theirs = remote(["keys": (t1, keys(nil))])
        let result = FlowSyncMerge.merge(local: local(tmdb: "mine"), state: FlowSyncState(), remote: theirs, device: "Mac", now: t2)
        XCTAssertEqual(result.payload.sections["keys"]?.data, keys("mine"))
        XCTAssertEqual(result.payload.sections["keys"]?.updatedAt, t2)
    }

    func testSameMomentDifferentDataSettlesTheSameOnBothDevices() {
        let a = local(tmdb: "aaa"), b = local(tmdb: "bbb")
        let blank = local(tmdb: nil)
        // Both devices changed their keys in the same second.
        let onA = FlowSyncMerge.merge(local: a, state: state(blank, at: t1), remote: remote(["keys": (t2, keys("bbb"))]), device: "A", now: t2)
        let onB = FlowSyncMerge.merge(local: b, state: state(blank, at: t1), remote: remote(["keys": (t2, keys("aaa"))]), device: "B", now: t2)
        XCTAssertEqual(onA.payload.sections["keys"]?.data, onB.payload.sections["keys"]?.data)
    }

    func testMergeIsIdempotent() {
        let mine = local(tmdb: "x")
        let first = FlowSyncMerge.merge(local: mine, state: FlowSyncState(), remote: nil, device: "Mac", now: t1)
        var next = FlowSyncState()
        next.sections = first.stamps
        let second = FlowSyncMerge.merge(local: mine, state: next, remote: first.payload, device: "Mac", now: t3)
        XCTAssertEqual(second.payload, first.payload)
        XCTAssertTrue(second.apply.isEmpty)
    }
}

// MARK: - Client

/// A stand-in for AES-GCM that is reversible and checks the additional data, so the client and engine are
/// tested the same on Linux as on Apple platforms.
struct FakeSealer: FlowSyncSealer {
    func seal(_ plaintext: Data, key: Data, aad: Data, nonce: Data?) throws -> Data { Data([0x53]) + key.prefix(4) + aad + plaintext }
    func open(_ combined: Data, key: Data, aad: Data) throws -> Data {
        let head = Data([0x53]) + key.prefix(4) + aad
        guard combined.starts(with: head) else { throw FlowSyncError.unreadable }
        return combined.dropFirst(head.count)
    }
}

extension FakeSyncWorker.Record {
    var asRecord: FlowSyncRecord { FlowSyncRecord(rev: rev, blob: blob) }
}

/// The Worker's rules from docs/SYNC.md, in memory.
final class FakeSyncWorker: HTTPTransport, @unchecked Sendable {
    struct Record { var authHash: String; var rev: Int; var blob: String }
    private let lock = NSLock()
    var token = "tok"
    var record: Record?
    var requests: [URLRequest] = []
    /// When set, the next PUT first finds another device's write in place.
    var interferences: [String] = []
    var forcedStatus: Int?
    var puts = 0

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) { handle(request) }

    private func handle(_ request: URLRequest) -> (Data, HTTPURLResponse) {
        lock.lock(); defer { lock.unlock() }
        requests.append(request)
        func reply(_ status: Int, _ body: String = "") -> (Data, HTTPURLResponse) {
            (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
        if let forcedStatus { return reply(forcedStatus, "no") }
        guard request.url?.path.hasPrefix("/sync/") == true, let id = request.url?.lastPathComponent, id.count == 32 else { return reply(404) }
        guard request.value(forHTTPHeaderField: "X-Flow-Token") == token else { return reply(401, "The token is missing or wrong.") }
        let auth = (request.value(forHTTPHeaderField: "Authorization") ?? "").replacingOccurrences(of: "Bearer ", with: "")
        let hash = FlowSyncKDF.sha256Hex(Data(auth.utf8))
        func putNew(_ hash: String, _ blob: String) -> (Data, HTTPURLResponse) {
            record = Record(authHash: hash, rev: 1, blob: blob)
            return reply(200, #"{"rev":1}"#)
        }
        func body(_ r: Record) -> String { #"{"rev":\#(r.rev),"blob":"\#(r.blob)","updatedAt":"2026-10-24T18:00:00Z"}"# }
        switch request.httpMethod {
        case "GET":
            guard let record else { return reply(404) }
            return record.authHash == hash ? reply(200, body(record)) : reply(403, "This sync key doesn't match.")
        case "PUT":
            puts += 1
            if let existing = record, existing.authHash != hash { return reply(403, "This sync key doesn't match.") }
            let sent = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data())) as? [String: Any]
            guard let rev = sent?["rev"] as? Int, let blob = sent?["blob"] as? String else { return reply(400) }
            if blob.count > 200_000 { return reply(413) }
            if !interferences.isEmpty {
                let other = interferences.removeFirst()
                record = Record(authHash: hash, rev: (record?.rev ?? 0) + 1, blob: other)
            }
            guard let current = record else {
                return rev == 0 ? putNew(hash, blob) : reply(404, "This sync was erased from another device. Turn sync on again to start a new one.")
            }
            if current.rev != rev { return reply(409, body(current)) }
            record = Record(authHash: hash, rev: rev + 1, blob: blob)
            return reply(200, #"{"rev":\#(rev + 1)}"#)
        case "DELETE":
            guard let record else { return reply(204) }
            if record.authHash != hash { return reply(403) }
            self.record = nil
            return reply(204)
        default:
            return reply(405)
        }
    }
}

final class FlowSyncClientTests: XCTestCase {
    let pairing = try! FlowSyncPairing(key: "000G40R40M30E209185GR38E1W", server: "https://sync.example.workers.dev", token: "tok")

    func client(_ worker: FakeSyncWorker, pairing: FlowSyncPairing? = nil) throws -> FlowSyncClient {
        try FlowSyncClient(pairing: pairing ?? self.pairing, http: HTTPClient(transport: worker), sealer: FakeSealer())
    }

    func testRequestsCarryTheDocumentedHeadersAndPath() async throws {
        let worker = FakeSyncWorker()
        let c = try client(worker)
        let none = try await c.get()
        XCTAssertNil(none)
        let request = try XCTUnwrap(worker.requests.first)
        XCTAssertEqual(request.url?.absoluteString, "https://sync.example.workers.dev/sync/625ee37823f4fad87a1591ef9038d5c6")
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Flow-Token"), "tok")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer MF8YRcz1DFlJqMdCJgMOrexYxSLXV50cYLJsfg2ts50")
        let written = try await c.put(rev: 0, blob: "abc")
        XCTAssertEqual(written, .written(rev: 1))
        let put = try XCTUnwrap(worker.requests.last)
        XCTAssertEqual(put.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual((try JSONSerialization.jsonObject(with: put.httpBody!) as? [String: Any])?["rev"] as? Int, 0)
        let read = try await c.get()
        XCTAssertEqual(read, FlowSyncRecord(rev: 1, blob: "abc", updatedAt: "2026-10-24T18:00:00Z"))
        XCTAssertEqual(worker.record?.authHash, "4c921fbf5d2aa65f33ff2423208ef4628a74ddb6f96196e2ff212c073cbd02b0")
    }

    func testAStaleWriteComesBackAsAConflict() async throws {
        let worker = FakeSyncWorker()
        let c = try client(worker)
        _ = try await c.put(rev: 0, blob: "one")
        _ = try await c.put(rev: 1, blob: "two")
        guard case .conflict(let latest) = try await c.put(rev: 1, blob: "late") else { return XCTFail("expected a conflict") }
        XCTAssertEqual(latest.rev, 2)
        XCTAssertEqual(latest.blob, "two")
    }

    func testStatusesBecomeSentencesToActOn() async throws {
        let worker = FakeSyncWorker()
        let c = try client(worker)
        _ = try await c.put(rev: 0, blob: "x")

        // Another key is another record, so the 403 is met by changing who the record says owns it.
        worker.record?.authHash = "somebody else"
        do { _ = try await c.get(); XCTFail() } catch { XCTAssertEqual(error as? FlowSyncError, .keyMismatch) }
        XCTAssertEqual(FlowSyncError.keyMismatch.errorDescription, "This sync key doesn't match.")

        let badToken = try FlowSyncPairing(key: pairing.keyText, server: pairing.server, token: "nope")
        do { _ = try await client(worker, pairing: badToken).get(); XCTFail() } catch { XCTAssertEqual(error as? FlowSyncError, .unreachable) }
        XCTAssertEqual(FlowSyncError.unreachable.errorDescription, "Couldn't reach your sync server. Check its address and token.")

        worker.forcedStatus = 413
        do { _ = try await c.put(rev: 1, blob: "big"); XCTFail() } catch { XCTAssertEqual(error as? FlowSyncError, .tooLarge) }
        worker.forcedStatus = 501
        do { _ = try await c.get(); XCTFail() } catch { XCTAssertEqual(error as? FlowSyncError, .needsKV) }
        XCTAssertEqual(FlowSyncError.needsKV.errorDescription, "Sync needs a KV namespace bound as SYNC. See web/proxy/README.md.")
        worker.forcedStatus = 503
        do { _ = try await c.get(); XCTFail() } catch { XCTAssertEqual(error as? FlowSyncError, .server(status: 503)) }
    }

    func testAnUnreachableServerIsSaidInWords() async throws {
        struct Down: HTTPTransport {
            func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) { throw FlowError.decoding("boom") }
        }
        let c = try FlowSyncClient(pairing: pairing, http: HTTPClient(transport: Down()), sealer: FakeSealer())
        do { _ = try await c.get(); XCTFail() } catch { XCTAssertEqual(error as? FlowSyncError, .unreachable) }
        let offline = try FlowSyncClient(pairing: pairing, http: HTTPClient(transport: OfflineTransport()), sealer: FakeSealer())
        do { _ = try await offline.get(); XCTFail() } catch { XCTAssertEqual((error as? FlowError)?.errorDescription, "You're offline. Check your connection and try again.") }
    }

    func testAWriteOnAnErasedRecordIsTold() async throws {
        let worker = FakeSyncWorker()
        let c = try client(worker)
        do { _ = try await c.put(rev: 3, blob: "x"); XCTFail() } catch { XCTAssertEqual(error as? FlowSyncError, .erased) }
        XCTAssertNil(worker.record)
        XCTAssertEqual(FlowSyncError.erased.errorDescription, "This sync was erased from another device. Turn sync on again to start a new one.")
        let created = try await c.put(rev: 0, blob: "x")
        XCTAssertEqual(created, .written(rev: 1))
    }

    func testDeleteRemovesTheRecord() async throws {
        let worker = FakeSyncWorker()
        let c = try client(worker)
        _ = try await c.put(rev: 0, blob: "x")
        try await c.delete()
        XCTAssertNil(worker.record)
        try await c.delete()
    }
}

final class FlowSyncEngineTests: XCTestCase {
    let pairing = try! FlowSyncPairing(key: "000G40R40M30E209185GR38E1W", server: "https://sync.example.workers.dev", token: "tok")
    let t1 = Date(timeIntervalSince1970: 1_761_000_000)
    let t2 = Date(timeIntervalSince1970: 1_761_000_100)
    let t3 = Date(timeIntervalSince1970: 1_761_000_200)

    func engine(_ worker: FakeSyncWorker, device: String) throws -> FlowSyncEngine {
        FlowSyncEngine(client: try FlowSyncClient(pairing: pairing, http: HTTPClient(transport: worker), sealer: FakeSealer()), device: device)
    }

    func sections(tmdb: String?) -> [String: JSONValue] {
        var c = Credentials()
        c.tmdbAPIKey = tmdb
        return FlowSyncMapping.sections(credentials: c, settings: AppSettings())
    }

    func testTwoDevicesConverge() async throws {
        let worker = FakeSyncWorker()
        let phone = try engine(worker, device: "iPhone"), tv = try engine(worker, device: "Apple TV")

        let first = try await phone.sync(local: sections(tmdb: "key-1"), state: FlowSyncState(), now: t1)
        XCTAssertTrue(first.pushed)
        XCTAssertEqual(first.state.rev, 1)

        let joined = try await tv.sync(local: sections(tmdb: nil), state: FlowSyncState(), now: t2)
        XCTAssertFalse(joined.pushed)
        XCTAssertEqual(joined.apply["keys"]?["tmdbAPIKey"], .string("key-1"))
        XCTAssertEqual(joined.state.rev, 1)

        // The phone changes its key; the next sync on the TV applies it.
        let second = try await phone.sync(local: sections(tmdb: "key-2"), state: first.state, now: t2)
        XCTAssertTrue(second.pushed)
        let pulled = try await tv.sync(local: sections(tmdb: "key-1"), state: joined.state, now: t3)
        XCTAssertEqual(pulled.apply["keys"]?["tmdbAPIKey"], .string("key-2"))
        XCTAssertFalse(pulled.pushed)
    }

    func testNothingIsSentWhenNothingDiffers() async throws {
        let worker = FakeSyncWorker()
        let phone = try engine(worker, device: "iPhone")
        let first = try await phone.sync(local: sections(tmdb: "k"), state: FlowSyncState(), now: t1)
        XCTAssertEqual(worker.puts, 1)
        let again = try await phone.sync(local: sections(tmdb: "k"), state: first.state, now: t2)
        XCTAssertFalse(again.pushed)
        XCTAssertEqual(worker.puts, 1)
        // Even from a device that lost its stamps: the merge comes out as the server's copy, so no write.
        let reinstalled = try await phone.sync(local: sections(tmdb: "k"), state: FlowSyncState(), now: t3)
        XCTAssertFalse(reinstalled.pushed)
        XCTAssertEqual(worker.puts, 1)
    }

    func testAConflictIsMergedAndWrittenAgain() async throws {
        let worker = FakeSyncWorker()
        let phone = try engine(worker, device: "iPhone")
        let first = try await phone.sync(local: sections(tmdb: nil), state: FlowSyncState(), now: t1)

        // Another device's write lands between the phone's read and its write.
        let client = try FlowSyncClient(pairing: pairing, http: HTTPClient(transport: worker), sealer: FakeSealer())
        var theirs = try client.open(try XCTUnwrap(worker.record).asRecord)
        var settings = AppSettings()
        settings.sources.addons = [AddonConfig(manifestURL: URL(string: "https://a.example/manifest.json")!, name: "A")]
        theirs.sections["addons"] = FlowSyncSection(updatedAt: t2, device: "Mac", data: FlowSyncMapping.addonsData(settings.sources.addons))
        worker.interferences = [try client.seal(theirs.plaintext())]

        let result = try await phone.sync(local: sections(tmdb: "typed"), state: first.state, now: t3)
        XCTAssertTrue(result.pushed)
        // The first write, the one that met a conflict, and the merged one.
        XCTAssertEqual(worker.puts, 3)
        XCTAssertEqual(result.apply["addons"]?.array?.count, 1)
        let final = try client.open(try XCTUnwrap(worker.record).asRecord)
        XCTAssertEqual(final.sections["keys"]?.data["tmdbAPIKey"], .string("typed"))
        XCTAssertEqual(final.sections["addons"]?.data.array?.count, 1)
    }

    func testGivesUpAfterThreeTriesAndSaysSo() async throws {
        let worker = FakeSyncWorker()
        let phone = try engine(worker, device: "iPhone")
        _ = try await phone.sync(local: sections(tmdb: nil), state: FlowSyncState(), now: t1)
        let state = try await phone.sync(local: sections(tmdb: nil), state: FlowSyncState(), now: t1).state
        // Someone else writes before every one of this device's tries.
        let blob = worker.record!.blob
        worker.interferences = [blob, blob, blob, blob, blob]
        do {
            _ = try await phone.sync(local: sections(tmdb: "typed"), state: state, now: t2)
            XCTFail("expected it to give up")
        } catch {
            XCTAssertEqual(error as? FlowSyncError, .tooManyConflicts)
        }
        XCTAssertEqual(worker.puts, 1 + FlowSyncEngine.maxAttempts)
    }

    func testARecordErasedElsewhereIsNotWrittenBack() async throws {
        let worker = FakeSyncWorker()
        let phone = try engine(worker, device: "iPhone")
        let first = try await phone.sync(local: sections(tmdb: "k"), state: FlowSyncState(), now: t1)
        worker.record = nil
        do {
            _ = try await phone.sync(local: sections(tmdb: "k"), state: first.state, now: t2)
            XCTFail("expected it to refuse")
        } catch {
            XCTAssertEqual(error as? FlowSyncError, .erased)
        }
        XCTAssertNil(worker.record)
    }

    func testJoiningAKeyWithNoRecordIsRefusedInsteadOfStartingAnotherSync() async throws {
        let worker = FakeSyncWorker()
        let tv = try engine(worker, device: "Apple TV")
        do {
            _ = try await tv.sync(local: sections(tmdb: "mine"), state: FlowSyncState(), createIfMissing: false, now: t1)
            XCTFail("expected it to refuse")
        } catch {
            XCTAssertEqual(error as? FlowSyncError, .noSuchSync)
        }
        XCTAssertNil(worker.record)
        XCTAssertEqual(worker.puts, 0)
    }

    #if canImport(CryptoKit)
    func testTheServerNeverSeesPlaintext() async throws {
        let worker = FakeSyncWorker()
        let real = FlowSyncEngine(client: try FlowSyncClient(pairing: pairing, http: HTTPClient(transport: worker), sealer: CryptoKitSealer()), device: "iPhone")
        _ = try await real.sync(local: sections(tmdb: "super-secret-key"), state: FlowSyncState(), now: t1)
        let body = String(data: worker.requests.last?.httpBody ?? Data(), encoding: .utf8) ?? ""
        XCTAssertFalse(body.isEmpty)
        XCTAssertFalse(body.contains("super-secret-key"))
        XCTAssertFalse(worker.record?.blob.contains("super") ?? true)
        // And it opens again with the key.
        let again = try await real.sync(local: sections(tmdb: nil), state: FlowSyncState(), now: t2)
        XCTAssertEqual(again.apply["keys"]?["tmdbAPIKey"], .string("super-secret-key"))
    }
    #endif
}

final class FlowSyncStoreTests: XCTestCase {
    func testPairingSurvivesTheStores() throws {
        let pairing = try FlowSyncPairing(key: "000G40R40M30E209185GR38E1W", server: "https://x.example", token: "t")
        let memory = InMemoryFlowSyncPairingStore()
        XCTAssertNil(memory.load())
        memory.save(pairing)
        XCTAssertEqual(memory.load(), pairing)
        memory.save(nil)
        XCTAssertNil(memory.load())

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("flow-sync-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = FileFlowSyncPairingStore(store: JSONFileStore(directory: directory))
        file.save(pairing)
        XCTAssertEqual(file.load(), pairing)
        file.save(nil)
        XCTAssertNil(file.load())
        XCTAssertEqual(pairing.key, FlowSyncKey(bytes: Data(0..<16)))
    }

    func testStateRoundTripsThroughJSON() throws {
        var state = FlowSyncState()
        state.rev = 4
        state.lastPushedHash = "abc"
        state.sections["keys"] = .init(updatedAt: Date(timeIntervalSince1970: 1_761_000_000), dataHash: "h", device: "Mac")
        let data = try JSONEncoder.flow.encode(state)
        XCTAssertEqual(try JSONDecoder.flow.decode(FlowSyncState.self, from: data), state)
    }
}

final class TraktTokenBeforeRefreshTests: XCTestCase {
    func testANewerTokenFromSyncSpendsNoRefreshToken() async throws {
        let mock = MockTransport()
        mock.routes["/sync/playback"] = (200, "[]")
        mock.routes["/oauth/token"] = (200, #"{"access_token":"fresh","refresh_token":"r2","expires_in":7200}"#)
        let expired = OAuthToken(accessToken: "old", refreshToken: "r1", expiresAt: Date().addingTimeInterval(-100))
        let newer = OAuthToken(accessToken: "elsewhere", refreshToken: "r9", expiresAt: Date().addingTimeInterval(7000))
        let changes = TokenLog()
        let trakt = TraktClient(clientID: "id", token: expired, http: HTTPClient(transport: mock), onTokenChange: { changes.add($0) }, tokenBeforeRefresh: { current in
            XCTAssertEqual(current, expired)
            return newer
        })
        _ = try await trakt.playbackProgress()
        XCTAssertFalse(mock.requests.contains { $0.url?.path.hasSuffix("/oauth/token") == true })
        XCTAssertEqual(mock.requests.last?.value(forHTTPHeaderField: "Authorization"), "Bearer elsewhere")
        XCTAssertEqual(changes.values.last.flatMap { $0 }?.accessToken, "elsewhere")
    }

    func testWithNothingNewerTheTokenIsRefreshedAsBefore() async throws {
        let mock = MockTransport()
        mock.routes["/sync/playback"] = (200, "[]")
        mock.routes["/oauth/token"] = (200, #"{"access_token":"fresh","refresh_token":"r2","expires_in":7200}"#)
        let expired = OAuthToken(accessToken: "old", refreshToken: "r1", expiresAt: Date().addingTimeInterval(-100))
        let trakt = TraktClient(clientID: "id", token: expired, http: HTTPClient(transport: mock), tokenBeforeRefresh: { _ in nil })
        _ = try await trakt.playbackProgress()
        XCTAssertTrue(mock.requests.contains { $0.url?.path.hasSuffix("/oauth/token") == true })
        XCTAssertEqual(mock.requests.last?.value(forHTTPHeaderField: "Authorization"), "Bearer fresh")
    }

    func testTheAppleTVRefusalIsFriendly() {
        XCTAssertEqual(TraktOAuth.deviceSignInRefused, "Trakt didn't finish the Apple TV sign-in. Sign in on your iPhone, iPad, Mac or the website and turn on Sync to bring it here.")
    }
}

final class TokenLog: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [OAuthToken?] = []
    func add(_ token: OAuthToken?) { lock.lock(); storage.append(token); lock.unlock() }
    var values: [OAuthToken?] { lock.lock(); defer { lock.unlock() }; return storage }
}

/// The rest of Settings, one section per group (docs/SYNC.md, "The rest of Settings").
final class FlowSyncPreferenceTests: XCTestCase {
    private func sections(_ settings: AppSettings) -> [String: JSONValue] {
        FlowSyncMapping.sections(credentials: Credentials(), settings: settings)
    }

    func testEveryGroupHasASectionAndNothingLocalTravels() {
        var settings = AppSettings()
        settings.general.appearance = .dark
        settings.playback.externalPlayer = .vlc
        settings.downloads.location = .files
        settings.liveTV.recentChannelIDs = ["c1"]
        let all = sections(settings)
        for name in FlowSyncSectionName.preferences { XCTAssertNotNil(all[name], name) }
        XCTAssertNil(all[FlowSyncSectionName.general]?.object?["appearance"])
        XCTAssertNil(all[FlowSyncSectionName.player]?.object?["externalPlayer"])
        XCTAssertNil(all[FlowSyncSectionName.downloads]?.object?["location"])
        XCTAssertNil(all[FlowSyncSectionName.liveTV]?.object?["recentChannelIDs"])
        // What other sections carry isn't repeated.
        XCTAssertNil(all[FlowSyncSectionName.library]?.object?["servers"])
        XCTAssertNil(all[FlowSyncSectionName.sourceRules]?.object?["addons"])
        XCTAssertNil(all[FlowSyncSectionName.subtitles]?.object?["fontScale"])
    }

    func testThemeTravelsAndFontsStayLocal() {
        var settings = AppSettings()
        settings.general.themeChoice = .sherbet
        let general = sections(settings)[FlowSyncSectionName.general]?.object ?? [:]
        XCTAssertEqual(general["themeChoice"], .string("sherbet"))
        XCTAssertNil(general["font"])
        XCTAssertNil(general["titleFont"])
    }

    func testApplyingAGroupKeepsWhatStaysHereAndIgnoresLegacyFonts() {
        var settings = AppSettings()
        settings.general.appearance = .light
        settings.mediaServers.servers = [MediaServerConfig(id: "s1", kind: .jellyfin, name: "Home", baseURL: URL(string: "https://jf.example.com")!)]
        let fromWeb: JSONValue = .object(["font": .string("hostGrotesk"), "titleFont": .null, "themeChoice": .string("pistachio"), "appearance": .string("dark")])
        var credentials = Credentials()
        FlowSyncMapping.apply(fromWeb, to: FlowSyncSectionName.general, credentials: &credentials, settings: &settings)
        XCTAssertEqual(settings.general.font, .system)
        XCTAssertNil(settings.general.titleFont)
        XCTAssertEqual(settings.general.themeChoice, .pistachio)
        XCTAssertEqual(settings.general.appearance, .light, "light or dark stays on each device")
        // A library section never touches the servers, which travel in their own section.
        FlowSyncMapping.apply(.object(["showBadgeOnPosters": .bool(false)]), to: FlowSyncSectionName.library, credentials: &credentials, settings: &settings)
        XCTAssertFalse(settings.mediaServers.showBadgeOnPosters)
        XCTAssertEqual(settings.mediaServers.servers.map(\.id), ["s1"])
    }

    func testAFieldThisVersionCantReadCostsOnlyThatField() {
        var settings = AppSettings()
        var credentials = Credentials()
        let data: JSONValue = .object(["haptics": .bool(false), "startTab": .object(["unexpected": .bool(true)])])
        FlowSyncMapping.apply(data, to: FlowSyncSectionName.general, credentials: &credentials, settings: &settings)
        XCTAssertFalse(settings.general.haptics)
        XCTAssertEqual(settings.general.startTab, AppSettings().general.startTab)
    }

    func testDefaultsAreBlankSoANewDeviceDoesntOverwriteTheAccount() {
        let defaults = sections(AppSettings())
        for name in FlowSyncSectionName.preferences {
            XCTAssertTrue(FlowSyncMapping.isBlank(defaults[name] ?? .null, section: name), name)
        }
        var settings = AppSettings()
        settings.metadata.language = "fr-FR"
        XCTAssertFalse(FlowSyncMapping.isBlank(sections(settings)[FlowSyncSectionName.metadata]!, section: FlowSyncSectionName.metadata))
    }

    func testTwoDevicesMergeThroughTheAccount() throws {
        // A phone changes the theme; a TV that last synced before then takes it, keeping its own light or dark.
        var phone = AppSettings()
        phone.general.themeChoice = .pistachio
        let state = FlowSyncState()
        let first = FlowSyncMerge.merge(local: sections(phone), state: state, remote: nil, device: "iPhone", now: Date(timeIntervalSince1970: 1_000))
        var tv = AppSettings()
        tv.general.appearance = .dark
        let second = FlowSyncMerge.merge(local: sections(tv), state: FlowSyncState(), remote: first.payload, device: "Apple TV", now: Date(timeIntervalSince1970: 2_000))
        var credentials = Credentials()
        for (name, data) in second.apply { FlowSyncMapping.apply(data, to: name, credentials: &credentials, settings: &tv) }
        XCTAssertEqual(tv.general.themeChoice, .pistachio)
        XCTAssertEqual(tv.general.appearance, .dark)
    }
}

final class FlowSyncBothChangedTests: XCTestCase {
    private func general(_ change: (inout AppSettings) -> Void) -> JSONValue {
        var settings = AppSettings()
        // Something already changed: settings nobody has touched aren't sent.
        settings.general.upcomingWithinDays = 7
        settings.general.haptics.toggle()
        change(&settings)
        return FlowSyncMapping.sections(credentials: Credentials(), settings: settings)[FlowSyncSectionName.general]!
    }

    private func value(_ data: JSONValue?, _ key: String) -> JSONValue? {
        guard case .object(let object)? = data else { return nil }
        return object[key]
    }

    /// Share Diagnostics turned on on the Apple TV, then the languages switch turned off on an iPhone that hadn't synced since.
    func testTwoDevicesChangingDifferentSettingsKeepBoth() throws {
        let name = FlowSyncSectionName.general
        let start = Date(timeIntervalSince1970: 1_000)
        let first = FlowSyncMerge.merge(local: [name: general { _ in }], state: FlowSyncState(), remote: nil, device: "phone", now: start)
        var state = FlowSyncState()
        state.sections = first.stamps
        var remote = first.payload
        remote.sections[name] = FlowSyncSection(updatedAt: start.addingTimeInterval(60), device: "tv", data: general { $0.general.shareDiagnostics = true })

        let phone = general { $0.general.heroOnlyMyLanguages = false }
        let result = FlowSyncMerge.merge(local: [name: phone], state: state, remote: remote, device: "phone", now: start.addingTimeInterval(120))
        let sent = result.payload.sections[name]
        XCTAssertEqual(value(sent?.data, "shareDiagnostics"), .bool(true))
        XCTAssertEqual(value(sent?.data, "heroOnlyMyLanguages"), .bool(false))
        XCTAssertEqual(value(result.apply[name], "shareDiagnostics"), .bool(true), "the phone takes the Apple TV's change")
        XCTAssertGreaterThan(try XCTUnwrap(sent?.updatedAt), start.addingTimeInterval(60))

        // Settled: the next round changes nothing.
        state.sections = result.stamps
        let again = FlowSyncMerge.merge(local: [name: try XCTUnwrap(result.apply[name])], state: state, remote: result.payload, device: "phone", now: start.addingTimeInterval(180))
        XCTAssertTrue(again.apply.isEmpty)
        XCTAssertEqual(again.payload.sections[name]?.updatedAt, sent?.updatedAt)
    }

    /// The same setting changed on both keeps this device's, and a state from before settings had hashes merges as it used to.
    func testOneSettingChangedOnBothAndOldState() {
        let base = FlowSyncMerge.fieldHashes(general { _ in }, section: FlowSyncSectionName.general)
        let here = general { $0.general.shareDiagnostics = true }
        XCTAssertEqual(FlowSyncMerge.bothChanges(local: here, remote: general { _ in }, since: base), here)
        XCTAssertNil(FlowSyncMerge.bothChanges(local: here, remote: here, since: nil))
        XCTAssertNil(FlowSyncMerge.fieldHashes(here, section: FlowSyncSectionName.servers))
    }
}
