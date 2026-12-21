import XCTest
@testable import FlowKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class MovieRangeTransportTests: XCTestCase {
    func testOpeningTimeoutDoesNotRetry() async throws {
        let stub = StubTransport()
        stub.fail("/file", with: FlowError.timedOut)
        let source = HTTPByteSource(url: URL(string: "https://example.invalid/file")!, transport: stub,
                                    headSize: 16)
        do {
            _ = try await source.length()
            XCTFail("The initial read must time out")
        } catch FlowError.timedOut {}
        XCTAssertEqual(stub.requests.map(\.timeoutInterval), [20])
    }

    func testPermanentErrorsDoNotRetryTheSameURL() async throws {
        let url = URL(string: "https://example.invalid/file")!
        for status in [400, 401, 403, 404, 405, 410, 451] {
            let stub = StubTransport()
            stub.on("GET", "/file", status: status)
            let source = HTTPByteSource(url: url, transport: stub, headSize: 16)
            do {
                _ = try await source.length()
                XCTFail("Expected HTTP \(status)")
            } catch let FlowError.http(actual, _) { XCTAssertEqual(actual, status) }
            XCTAssertEqual(stub.requests("GET", path: "/file").count, 1)
        }
    }

    /// URLSession may follow a redirect internally. The request URL is still the resolver's.
    private actor RedirectedReply: HTTPTransport {
        var calls = [URLRequest]()
        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            calls.append(request)
            let opening = request.value(forHTTPHeaderField: "Range") == "bytes=0-1"
            let failed = calls.count == 1 || calls.count == 3
            let destination = URL(string: failed ? "https://cdn.invalid/stale" : "https://cdn.invalid/fresh")!
            let status = failed ? (opening ? 403 : 404) : 206
            let fields = ["Content-Range": opening ? "bytes 0-1/4" : "bytes 2-3/4"]
            let response = HTTPURLResponse(url: destination, statusCode: status, httpVersion: nil, headerFields: fields)!
            return (failed ? Data() : Data((opening ? "ab" : "cd").utf8), response)
        }
    }

    func testRefusalAfterRedirectRefreshesTheLink() async throws {
        let original = URL(string: "https://example.invalid/resolve")!
        for headers in [[:], ["X-Test": "sample"]] {
            let transport = RedirectedReply()
            let source = HTTPByteSource(url: original, headers: headers, transport: transport, headSize: 2)
            let start = try await source.read(0..<2)
            XCTAssertEqual(start, Array("ab".utf8))
            if !headers.isEmpty {
                let next = try await source.read(2..<4)
                XCTAssertEqual(next, Array("cd".utf8))
            }
            let requests = await transport.calls
            XCTAssertEqual(requests.count, headers.isEmpty ? 2 : 4)
            XCTAssertTrue(requests.allSatisfy { $0.url == original && $0.value(forHTTPHeaderField: "X-Test") == headers["X-Test"] })
        }
    }

    private actor Redirect: HTTPTransport {
        let destination = URL(string: "https://cdn.invalid/expired")!
        var calls = [String]()
        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let url = request.url!
            calls.append(url.path)
            if url == destination { throw FlowError.http(status: 403, body: nil) }
            let first = calls.count == 1
            let fields = ["Content-Range": first ? "bytes 0-1/4" : "bytes 2-3/4"]
            let response = HTTPURLResponse(url: first ? destination : url, statusCode: 206, httpVersion: nil, headerFields: fields)!
            return (Data((first ? "ab" : "cd").utf8), response)
        }
    }

    func testExpiredRedirectGoesBackToTheResolver() async throws {
        let transport = Redirect()
        let source = HTTPByteSource(url: URL(string: "https://example.invalid/start")!, transport: transport, headSize: 2)
        let head = try await source.read(0..<2)
        let tail = try await source.read(2..<4)
        XCTAssertEqual(String(decoding: head + tail, as: UTF8.self), "abcd")
        let calls = await transport.calls
        XCTAssertEqual(calls, ["/start", "/expired", "/start"])
    }

    #if canImport(Darwin)
    private func send(_ path: String, matroska: Bool = true, range: String = "bytes=0-1") async throws -> Data {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RangeProtocol.self]
        let transport = MovieRangeTransport(matroska: matroska, configuration: configuration)
        var request = URLRequest(url: URL(string: "https://example.invalid/" + path)!, timeoutInterval: 3)
        request.setValue(range, forHTTPHeaderField: "Range")
        return try await transport.send(request).0
    }

    func testRefusesOversizedAndIgnoredRanges() async throws {
        for (path, matroska, range) in [("ignored", false, "bytes=0-1"), ("ignored", true, "bytes=0-1"),
                                       ("oversized", true, "bytes=0-1"), ("chunked", true, "bytes=0-1"),
                                       ("tiny", true, "bytes=4-5")] {
            do {
                _ = try await send(path, matroska: matroska, range: range)
                XCTFail("Accepted \(path) for \(range)")
            } catch is MatroskaError {
                // Rejected before a full response arrived.
            } catch {
                XCTFail("Unexpected error for \(path), matroska=\(matroska), \(range): \(error)")
            }
        }
    }

    func testSmallWholeFileAndPartialReads() async throws {
        for path in ["tiny", "valid"] {
            let data = try await send(path)
            XCTAssertEqual(data, Data("ab".utf8))
        }
        let data = try await send("valid", matroska: false)
        XCTAssertEqual(data, Data("ab".utf8))
    }

    func testLargeRangeIsBoundedOnTheWire() async throws {
        let data = try await send("large", range: "bytes=4-99999999")
        XCTAssertEqual(data, Data("ab".utf8))
    }
    #endif
}

#if canImport(Darwin)
private final class RangeProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        let name = url.lastPathComponent
        if name == "large", request.value(forHTTPHeaderField: "Range") != "bytes=4-16777219" {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let oversized = name == "ignored" || name == "oversized"
        let status = name == "ignored" || name == "tiny" ? 200 : 206
        var headers = ["Content-Type": "application/octet-stream"]
        if oversized { headers["Content-Length"] = "8000000000" }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        // No body will ever arrive. The response headers must be enough to reject it.
        if oversized { return }
        client?.urlProtocol(self, didLoad: Data("ab".utf8))
        if name == "chunked" { client?.urlProtocol(self, didLoad: Data("c".utf8)) }
        client?.urlProtocolDidFinishLoading(self)
    }
}
#endif

extension MovieRangeTransportTests {
    func testSingleByteRangeParsing() {
        for (header, expected) in [
            ("bytes=2-5", 2..<6), ("bytes=8-99", 8..<10), ("bytes=3-", 3..<10),
            ("bytes=-2", 8..<10), ("bytes=-20", 0..<10), ("bytes=0-0", 0..<1)
        ] {
            XCTAssertEqual(MovieRangeTransport.byteRange(header, length: 10), expected, header)
        }
        for header in ["bytes=10-", "bytes=6-5", "bytes=0-1,4-5", "bytes=-0", "bytes=2", "items=2-4", "bytes=-"] {
            XCTAssertNil(MovieRangeTransport.byteRange(header, length: 10), header)
        }
    }

    #if os(Linux) || os(macOS)
    /// Use real URLSession delegate callbacks on both Foundation implementations.
    func testMovieReadsOverLoopback() async throws {
        let server = Process()
        let pipe = Pipe(), lifetime = Pipe()
        server.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Resources/movie_ranges.py")
        server.arguments = ["python3", script.path]
        server.standardOutput = pipe
        server.standardInput = lifetime
        try server.run()
        defer {
            lifetime.fileHandleForWriting.closeFile()
            server.waitUntilExit()
        }
        let port = try XCTUnwrap(Int(String(decoding: pipe.fileHandleForReading.availableData, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)))
        let base = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/"))
        let movie = MovieRangeTransport(matroska: true)
        let probe = MovieRangeTransport()

        func request(_ path: String, range: String = "bytes=0-1") -> URLRequest {
            var result = URLRequest(url: base.appendingPathComponent(path), timeoutInterval: 3)
            result.setValue(range, forHTTPHeaderField: "Range")
            return result
        }

        for path in ["partial", "whole"] {
            let (data, response) = try await movie.send(request(path))
            XCTAssertEqual(data, Data("ab".utf8))
            XCTAssertEqual(response.statusCode, path == "whole" ? 200 : 206)
        }
        let (missing, response) = try await movie.send(request("missing"))
        XCTAssertEqual(response.statusCode, 404)
        XCTAssertTrue(missing.isEmpty)
        for (transport, path, range) in [(probe, "whole", "bytes=0-1"), (movie, "ignored", "bytes=0-1"),
                                         (movie, "overflow", "bytes=0-1"), (probe, "missing", "bytes=0-65535"),
                                         (probe, "disconnect", "bytes=0-65535")] {
            do {
                _ = try await transport.send(request(path, range: range))
                XCTFail("Accepted unexpected response from \(path)")
            } catch is MatroskaError {}
        }
        // Both delays are shorter than the idle limit, but together exceed it.
        #if canImport(Darwin)
        let slow = HTTPByteSource(url: base.appendingPathComponent("slow"), headSize: 2, openingTimeout: 2)
        let bytes = try await slow.read(0..<2)
        XCTAssertEqual(bytes, Array("ab".utf8))
        #endif
        let stalled = HTTPByteSource(url: base.appendingPathComponent("stall"), openingTimeout: 2)
        do {
            _ = try await stalled.length()
            XCTFail("Opening did not time out")
        } catch FlowError.timedOut {}
        let recovered = try await movie.send(request("partial", range: "bytes=0-20000000"))
        XCTAssertEqual(recovered.0, Data("ab".utf8))
    }
    #endif
}
