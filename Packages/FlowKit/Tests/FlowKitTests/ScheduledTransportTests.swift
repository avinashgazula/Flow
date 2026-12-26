import XCTest
@testable import FlowKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class ScheduledTransportTests: XCTestCase {
    /// Says when a request has reached the server, and answers none until it is cancelled.
    private struct Unanswering: HTTPTransport {
        let arrived: AsyncStream<Void>.Continuation
        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            arrived.yield()
            try await Task.sleep(for: .seconds(3600))
            throw URLError(.timedOut)
        }
    }

    func testAnAnswerComesThroughAndItsPlaceIsFreeAgain() async throws {
        let scheduler = RequestScheduler(perHost: 1)
        let transport = ScheduledTransport(StubTransport().on("GET", "/films", json: "[1]"), scheduler: scheduler)
        for _ in 0..<2 {
            let (data, response) = try await transport.send(URLRequest(url: URL(string: "http://server.example:8096/films")!))
            XCTAssertEqual(String(decoding: data, as: UTF8.self), "[1]")
            XCTAssertEqual(response.statusCode, 200)
        }
        let running = await scheduler.runningCount("server.example:8096")
        XCTAssertEqual(running.foreground + running.background, 0)
    }

    func testACancelledRequestSaysSoAndFreesItsPlace() async {
        let scheduler = RequestScheduler(perHost: 1)
        let (arrivals, arrived) = AsyncStream<Void>.makeStream()
        let transport = ScheduledTransport(Unanswering(arrived: arrived), scheduler: scheduler)
        let request = Task { try await transport.send(URLRequest(url: URL(string: "http://server.example:8096/films")!)) }
        for await _ in arrivals { break }
        let during = await scheduler.runningCount("server.example:8096")
        XCTAssertEqual(during.foreground, 1, "the port is part of which server it is")
        request.cancel()
        do {
            _ = try await request.value
            XCTFail("a cancelled request has no answer")
        } catch FlowError.cancelled {
        } catch {
            XCTFail("Marquee's own word for cancelled, not \(error)")
        }
        let after = await scheduler.runningCount("server.example:8096")
        XCTAssertEqual(after.foreground, 0)
    }
}
