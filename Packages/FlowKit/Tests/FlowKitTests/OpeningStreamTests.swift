import XCTest
@testable import FlowKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The start of a film as one answer read while it comes in, and what happens when that answer is no good.
final class OpeningStreamTests: XCTestCase {
    private static let mb = 1024 * 1024
    private static let film: [UInt8] = (0..<(24 * mb)).map { UInt8(truncatingIfNeeded: $0 / 251 &+ $0) }

    private final class Server: HTTPTransport, MovieStreaming, @unchecked Sendable {
        enum Kind { case whole, breaksOff(after: Int), refuses, silent, steady, slowToBegin, trickles }
        let kind: Kind
        private let lock = NSLock()
        private var asked: [Range<Int>] = []
        private var opened = 0, paused = 0, closed = 0, sentCount = 0, sentAtFirst = 0
        init(_ kind: Kind) { self.kind = kind }

        var ranges: [Range<Int>] { lock.withLock { asked } }
        var streams: Int { lock.withLock { opened } }
        var pauses: Int { lock.withLock { paused } }
        var isClosed: Bool { lock.withLock { closed > 0 } }
        var sent: Int { lock.withLock { sentCount } }
        /// How much of the open connection had come when something was first asked for beside it.
        var sentWhenAsked: Int { lock.withLock { sentAtFirst } }

        private func answer(_ request: URLRequest) -> (Range<Int>, HTTPURLResponse) {
            let range = MovieRangeTransport.byteRange(request.value(forHTTPHeaderField: "Range") ?? "", length: OpeningStreamTests.film.count)!
            return (range, HTTPURLResponse(url: request.url!, statusCode: 206, httpVersion: nil, headerFields: [
                "Content-Range": "bytes \(range.lowerBound)-\(range.upperBound - 1)/\(OpeningStreamTests.film.count)"])!)
        }

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let (range, response) = answer(request)
            lock.withLock {
                if asked.isEmpty { sentAtFirst = sentCount }
                asked.append(range)
            }
            return (Data(OpeningStreamTests.film[range]), response)
        }

        func stream(_ request: URLRequest) throws -> MovieStream {
            let (range, response) = answer(request)
            lock.withLock { opened += 1 }
            let (events, feed) = AsyncThrowingStream<MovieStream.Event, Error>.makeStream()
            let kind = kind
            let work = Task {
                switch kind {
                case .refuses: feed.finish(throwing: URLError(.badServerResponse)); return
                case .silent: feed.finish(throwing: URLError(.timedOut)); return
                case .slowToBegin:
                    // Long enough that four new connections are no quicker even when a busy machine sends at a tenth of the speed below.
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    feed.yield(.response(response))
                default: feed.yield(.response(response))
                }
                var at = range.lowerBound
                while at < range.upperBound, !Task.isCancelled {
                    if self.lock.withLock({ self.paused > 0 }) { try? await Task.sleep(nanoseconds: 2_000_000); continue }
                    if case .breaksOff(let after) = kind, at >= after { feed.finish(throwing: URLError(.networkConnectionLost)); return }
                    if case .trickles = kind { try? await Task.sleep(nanoseconds: 60_000_000) }
                    // Fifty megabytes a second. At the speed of memory it was all sent before a busy machine let the reader say stop.
                    switch kind {
                    case .steady, .slowToBegin: try? await Task.sleep(nanoseconds: 5_000_000)
                    default: break
                    }
                    let end = min(at + 256 * 1024, range.upperBound)
                    feed.yield(.data(Data(OpeningStreamTests.film[at..<end])))
                    at = end
                    self.lock.withLock { self.sentCount = at }
                    await Task.yield()
                }
                feed.finish()
            }
            return MovieStream(events: events, pause: { self.lock.withLock { self.paused = 1 } }, carryOn: { self.lock.withLock { self.paused = 0 } },
                               close: { work.cancel(); self.lock.withLock { self.closed += 1 } })
        }
    }

    private func source(_ server: Server) -> HTTPByteSource {
        HTTPByteSource(url: URL(string: "https://example.invalid/film.mkv")!, transport: server, headSize: 64 * 1024, streamsOpening: true)
    }

    func testTheHeaderAndTheOpeningComeInOneAnswer() async throws {
        let server = Server(.whole), source = source(server)
        for range in [0..<64 * 1024, 40..<(2 * Self.mb), (2 * Self.mb)..<(3 * Self.mb), (3 * Self.mb)..<(5 * Self.mb)] {
            let bytes = try await source.read(Int64(range.lowerBound)..<Int64(range.upperBound))
            XCTAssertTrue(bytes == Array(Self.film[range]), "\(range)")
        }
        XCTAssertEqual(server.streams, 1)
        XCTAssertEqual(server.ranges, [], "nothing had to be asked for again")
        let length = try await source.length()
        XCTAssertEqual(length, Int64(Self.film.count))
    }

    func testTheIndexAtTheEndIsAskedForByItself() async throws {
        let server = Server(.whole), source = source(server)
        _ = try await source.read(0..<Int64(64 * 1024))
        let end = (Self.film.count - 1000)..<Self.film.count
        let bytes = try await source.read(Int64(end.lowerBound)..<Int64(end.upperBound))
        XCTAssertTrue(bytes == Array(Self.film[end]))
        XCTAssertEqual(server.ranges, [end])
    }

    func testAnAnswerThatBreaksOffIsCarriedOnFromThere() async throws {
        let server = Server(.breaksOff(after: Self.mb)), source = source(server)
        let bytes = try await source.read(0..<Int64(2 * Self.mb))
        XCTAssertTrue(bytes == Array(Self.film[0..<2 * Self.mb]))
        XCTAssertEqual(server.ranges, [Self.mb..<(2 * Self.mb)])
    }

    func testAServerThatSendsNoPartsIsAskedTheOrdinaryWay() async throws {
        let server = Server(.refuses), source = source(server)
        let bytes = try await source.read(0..<1000)
        XCTAssertTrue(bytes == Array(Self.film[0..<1000]))
        XCTAssertEqual(server.ranges, [0..<64 * 1024])
    }

    func testAServerThatNeverAnswersIsNotAskedTwice() async {
        let server = Server(.silent)
        do {
            _ = try await source(server).read(0..<1000)
            XCTFail("expected a timeout")
        } catch {
            guard case .timedOut = error as? FlowError else { return XCTFail("got \(error)") }
        }
        XCTAssertEqual(server.ranges, [])
    }

    func testOnlyALittleMoreThanWantedIsRead() async throws {
        let server = Server(.steady), source = source(server)
        _ = try await source.read(0..<Int64(64 * 1024))
        for _ in 0..<200 where server.pauses == 0 { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertEqual(server.pauses, 1)
        XCTAssertLessThan(server.sent, 8 * Self.mb)
        // And goes on when more is wanted.
        let bytes = try await source.read(Int64(9 * Self.mb)..<Int64(10 * Self.mb))
        XCTAssertTrue(bytes == Array(Self.film[(9 * Self.mb)..<(10 * Self.mb)]))
        XCTAssertEqual(server.streams, 1)
    }

    /// The first piece of a big film goes on past what the open connection brings. That part is asked for beside it, not after it.
    func testWhatLiesPastTheOpenConnectionDoesNotWaitForItsEnd() async throws {
        let server = Server(.slowToBegin), source = source(server)
        _ = try await source.read(0..<Int64(64 * 1024))
        let bytes = try await source.read(Int64(Self.mb)..<Int64(22 * Self.mb))
        XCTAssertTrue(bytes == Array(Self.film[Self.mb..<(22 * Self.mb)]))
        XCTAssertEqual(server.streams, 1)
        XCTAssertEqual(server.ranges.map(\.lowerBound).min(), 16 * Self.mb)
        XCTAssertEqual(server.ranges.map(\.count).reduce(0, +), 6 * Self.mb)
        XCTAssertLessThan(server.sentWhenAsked, 12 * Self.mb)
    }

    /// A file opened from the source list and chosen a while later. The wait in between counted as the server's slowness, and
    /// the film's first pieces were asked for all over again on new connections.
    func testAWaitBeforePlayDoesNotMakeTheServerLookSlow() async throws {
        let server = Server(.slowToBegin), source = source(server)
        _ = try await source.read(0..<Int64(2 * Self.mb))
        for _ in 0..<200 where server.pauses == 0 { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertEqual(server.pauses, 1)
        try await Task.sleep(nanoseconds: 2_500_000_000)
        let bytes = try await source.read(Int64(2 * Self.mb)..<Int64(14 * Self.mb))
        XCTAssertTrue(bytes == Array(Self.film[(2 * Self.mb)..<(14 * Self.mb)]))
        XCTAssertEqual(server.ranges, [], "it goes on with the connection it has")
    }

    /// About 4 MB a second on the one connection, with no wait to begin another.
    func testAServerThatHoldsOneConnectionBackIsAskedForSeveralParts() async throws {
        let server = Server(.trickles), source = source(server)
        let bytes = try await source.read(0..<Int64(12 * Self.mb))
        XCTAssertTrue(bytes == Array(Self.film[0..<12 * Self.mb]))
        XCTAssertGreaterThan(server.ranges.count, 1)
    }

    func testAReadThatIsCalledOffStopsWaiting() async throws {
        let server = Server(.trickles), source = source(server)
        let read = Task { try await source.read(0..<Int64(16 * Self.mb)) }
        try await Task.sleep(nanoseconds: 50_000_000)
        read.cancel()
        let result = await read.result
        XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is CancellationError, "\($0)") }
    }
}
