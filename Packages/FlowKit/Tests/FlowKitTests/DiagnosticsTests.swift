import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import FlowCrash
@testable import FlowKit

final class DiagnosticsTests: XCTestCase {
    private func directory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    // MARK: Nothing personal

    func testWordsAndAddressesNeverGetIntoAnEvent() throws {
        let event = DiagnosticEvent("play.fail", screen: "home", numbers: ["ms": 12.34567, "bad": .nan], codes: [
            "a": "https://user:pass@media.example.com/file.mkv?token=abc", "b": "me@example.com", "c": "Couldn’t reach “media”\n<x>", "d": String(repeating: "z", count: 500),
        ])
        XCTAssertEqual(event.n, ["ms": 12.346])
        XCTAssertEqual(event.x?["a"], "withheld")
        XCTAssertEqual(event.x?["b"], "withheld")
        XCTAssertEqual(event.x?["d"]?.count, 48)
        let text = String(decoding: try JSONEncoder().encode(event), as: UTF8.self)
        for secret in ["example.com", "token", "pass"] { XCTAssertFalse(text.contains(secret)) }
    }

    func testContainerDoesNotIncludeAnArbitraryURLSuffix() {
        XCTAssertEqual(DiagnosticEvent.container(URL(string: "https://example.invalid/file.MKV?q=private")), "mkv")
        XCTAssertEqual(DiagnosticEvent.container(URL(string: "https://example.invalid/stream.private-token")), "unknown")
        XCTAssertEqual(DiagnosticEvent.container(nil), "unknown")
    }

    func testErrorsAreCodes() {
        XCTAssertEqual(DiagnosticEvent.code(of: FlowError.offline("Couldn't reach media.example.com")), "flow.offline")
        XCTAssertEqual(DiagnosticEvent.code(of: FlowError.http(status: 503, body: "secret")), "http.503")
        XCTAssertEqual(DiagnosticEvent.code(of: NSError(domain: "com.example.Player", code: -11800, userInfo: [NSLocalizedDescriptionKey: "secret"])), "Player.-11800")
    }

    func testAViewersOwnServerIsNeverNamed() async throws {
        struct Answers: HTTPTransport {
            func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
                if request.url!.path == "/cancel" { throw FlowError.cancelled }
                return (Data(), HTTPURLResponse(url: request.url!, statusCode: request.url!.path == "/down" ? 503 : 200, httpVersion: nil, headerFields: nil)!)
            }
        }
        let tally = NetworkTally()
        let transport = MeasuredTransport(Answers(), tally: tally)
        _ = try await transport.send(URLRequest(url: URL(string: "https://media.example.com/off")!))
        XCTAssertEqual(tally.take(), [], "nothing is counted while sharing is off")
        tally.isOn = true
        _ = try await transport.send(URLRequest(url: URL(string: "https://media.example.com/down")!))
        _ = try await transport.send(URLRequest(url: URL(string: "https://api.themoviedb.org/3/movie/1")!))
        _ = try? await transport.send(URLRequest(url: URL(string: "https://api.themoviedb.org/cancel")!))
        let events = tally.take()
        XCTAssertEqual(events.map { $0.x?["service"] }, ["own", "tmdb"])
        XCTAssertEqual(events.map { $0.n?["failed"] }, [1, 0])
        XCTAssertEqual(events.map { $0.n?["requests"] }, [1, 1])
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(events), as: UTF8.self).contains("example"))
    }

    // MARK: The log

    func testEventsOutliveTheAppAndLeaveOnceSent() throws {
        let folder = directory()
        let first = DiagnosticLog(directory: folder)
        for i in 0..<3 { first.add(DiagnosticEvent("e\(i)")) }
        first.flush()
        let next = DiagnosticLog(directory: folder)
        let batch = try XCTUnwrap(next.batch())
        XCTAssertEqual(batch.events.map(\.k), ["e0", "e1", "e2"])
        next.add(DiagnosticEvent("late"))
        next.drop(bytes: batch.bytes)
        XCTAssertEqual(next.batch()?.events.map(\.k), ["late"])
        next.clear()
        XCTAssertNil(next.batch())
    }

    func testBatchesAreWholeLinesAndTheFileStaysSmall() throws {
        let log = DiagnosticLog(directory: directory())
        let stack = Array(repeating: String(repeating: "a", count: 150), count: 60)
        for i in 0..<400 { log.add(DiagnosticEvent("hang", numbers: ["i": Double(i)], stack: stack)) }
        var seen: [Double] = []
        while let batch = log.batch() {
            XCTAssertLessThanOrEqual(batch.bytes, DiagnosticLog.batchBytes)
            XCTAssertFalse(batch.events.isEmpty)
            seen += batch.events.compactMap { $0.n?["i"] }
            log.drop(bytes: batch.bytes)
        }
        XCTAssertEqual(seen, seen.sorted())
        XCTAssertEqual(seen.last, 399, "the newest are kept")
        XCTAssertLessThan(seen.count, 400, "the oldest go when there is too much")
    }

    // MARK: Frames

    func testASmoothScreenDropsNothing() {
        var counter = FrameCounter()
        for i in 0...120 { counter.step(at: Double(i) / 60 + (i % 2 == 0 ? 0.002 : 0), duration: 1 / 60) }
        XCTAssertEqual(counter.dropped, 0)
        XCTAssertEqual(counter.frames, 120)
    }

    func testAStutterIsCountedInFrames() {
        var counter = FrameCounter()
        for t in [0, 1, 2, 6, 7, 19].map({ Double($0) / 60 }) { counter.step(at: t, duration: 1 / 60) }
        XCTAssertEqual(counter.dropped, 3 + 11)
        XCTAssertEqual(counter.hitches, 2)
        XCTAssertEqual(counter.worst, 0.2, accuracy: 0.0001)
        counter.pause()
        counter.step(at: 100, duration: 1 / 60)
        XCTAssertEqual(counter.dropped, 14, "time off screen isn't a stutter")
        XCTAssertNil(counter.take(), "a third of a second says nothing")
    }

    // MARK: Crashes

    func testACrashFileReadsBack() {
        XCTAssertEqual(CrashFile.read("b 2 dead\n10\n2f\n"), CrashFile.Crash(signal: 11, code: 2, address: 0xdead, frames: [0x10, 0x2f]))
        XCTAssertNil(CrashFile.read(""))
        XCTAssertEqual(CrashFile.name(ofSignal: 5), "SIGTRAP")
    }

    func testAnAddressIsPlacedInItsImage() {
        let map = ImageMap([.init(name: "B", uuid: "2", start: 200, end: 300, isOurs: false), .init(name: "A", uuid: "1", start: 100, end: 150, isOurs: true)])
        XCTAssertEqual([100, 149, 150, 255, 300, 5].map { map.place($0) }, ["A+0x0", "A+0x31", "0x96", "B+0x37", "0x12c", "0x5"])
        XCTAssertEqual(map.ours, ["A": "1"])
    }

    #if canImport(Darwin)
    func testAHungThreadCanBeLookedAt() async {
        let started = expectation(description: "watched"), done = expectation(description: "done")
        let stop = NSLock()
        stop.lock()
        Thread.detachNewThread {
            flow_watch_this_thread()
            started.fulfill()
            stop.lock()
            stop.unlock()
            done.fulfill()
        }
        await fulfillment(of: [started], timeout: 5)
        var frames = [UInt](repeating: 0, count: 64)
        let count = flow_sample_watched_thread(&frames, 64)
        XCTAssertGreaterThan(count, 3)
        stop.unlock()
        await fulfillment(of: [done], timeout: 5)
    }
    #endif

    // MARK: Sending

    func testAReportGoesUpUnderTheAccountsKeyAndNamesNobody() async throws {
        final class Recorder: HTTPTransport, @unchecked Sendable {
            var request: URLRequest?
            var status = 204
            func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
                self.request = request
                return (Data(), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
            }
        }
        let recorder = Recorder()
        let keys = await AccountKeys.derive(number: "0123456789012345", iterations: 1)
        let client = AccountClient(server: URL(string: "https://accounts.example")!, keys: keys, http: HTTPClient(transport: recorder))
        let report = DiagnosticReport(install: UUID().uuidString, platform: "tvOS", os: "27.1", device: "AppleTV11,1", build: "1 (2)", images: [:], events: [DiagnosticEvent("launch")])
        let sent = try await client.send(report)
        XCTAssertTrue(sent)
        XCTAssertEqual(recorder.request?.url?.path, "/diagnostics/" + keys.id)
        XCTAssertEqual(recorder.request?.value(forHTTPHeaderField: "Authorization"), "Bearer " + keys.auth)
        let body = String(decoding: recorder.request?.httpBody ?? Data(), as: UTF8.self)
        XCTAssertFalse(body.contains(keys.id) || body.contains("0123456789012345"))
        recorder.status = 405
        let old = try await client.send(report)
        XCTAssertFalse(old, "a server from before this answers 405")
    }
}
