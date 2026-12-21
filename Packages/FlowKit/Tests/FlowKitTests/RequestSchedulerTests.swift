import XCTest
@testable import FlowKit

final class RequestSchedulerTests: XCTestCase {
    /// Holds each request open until the test lets it go.
    private actor Gate {
        var open = false
        func wait() async { while !open { try? await Task.sleep(for: .milliseconds(5)) } }
        func release() { open = true }
    }

    private func eventually(_ check: @escaping () async -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<400 { if await check() { return }; try? await Task.sleep(for: .milliseconds(5)) }
        XCTFail("Timed out", file: file, line: line)
    }

    func testBackgroundWaitsForForegroundOnTheSameServer() async throws {
        let scheduler = RequestScheduler()
        let gate = Gate()
        let order = OrderLog()
        let pressed = Task { try await scheduler.run(host: "server", urgency: nil) { await gate.wait(); await order.add("pressed") } }
        await eventually { await scheduler.runningCount("server").foreground == 1 }
        let ahead = Task { try await scheduler.run(host: "server", urgency: RequestUrgency(scheduler: scheduler)) { await order.add("ahead") } }
        let elsewhere = Task { try await scheduler.run(host: "addon", urgency: RequestUrgency(scheduler: scheduler)) { await order.add("elsewhere") } }
        try await elsewhere.value
        let early = await order.items
        XCTAssertEqual(early, ["elsewhere"], "Another server isn't held up")
        await gate.release()
        try await pressed.value
        try await ahead.value
        let all = await order.items
        XCTAssertEqual(all, ["elsewhere", "pressed", "ahead"])
    }

    func testBackgroundGoesOneAtATime() async throws {
        let scheduler = RequestScheduler()
        let gate = Gate()
        let first = Task { try await scheduler.run(host: "server", urgency: RequestUrgency(scheduler: scheduler)) { await gate.wait() } }
        await eventually { await scheduler.runningCount("server").background == 1 }
        let second = Task { try await scheduler.run(host: "server", urgency: RequestUrgency(scheduler: scheduler)) {} }
        try await Task.sleep(for: .milliseconds(40))
        let during = await scheduler.runningCount("server")
        XCTAssertEqual(during.background, 1)
        await gate.release()
        try await first.value
        try await second.value
    }

    func testForegroundIsNotLimitedByBackground() async throws {
        let scheduler = RequestScheduler()
        let gate = Gate()
        let slow = Task { try await scheduler.run(host: "server", urgency: RequestUrgency(scheduler: scheduler)) { await gate.wait() } }
        await eventually { await scheduler.runningCount("server").background == 1 }
        try await scheduler.run(host: "server", urgency: nil) {}
        await gate.release()
        try await slow.value
    }

    func testACancelledWaiterLeavesTheQueue() async throws {
        let scheduler = RequestScheduler(perHost: 1)
        let gate = Gate()
        let busy = Task { try await scheduler.run(host: "server", urgency: nil) { await gate.wait() } }
        await eventually { await scheduler.runningCount("server").foreground == 1 }
        let waiting = Task { try await scheduler.run(host: "server", urgency: nil) { XCTFail("Shouldn't run") } }
        try await Task.sleep(for: .milliseconds(20))
        waiting.cancel()
        do { try await waiting.value; XCTFail("Expected cancellation") } catch is CancellationError {}
        await gate.release()
        try await busy.value
        let after = await scheduler.runningCount("server")
        XCTAssertEqual(after.foreground, 0)
    }

    func testTheTaskSetsThePriority() async throws {
        let scheduler = RequestScheduler()
        let gate = Gate()
        let busy = Task { try await scheduler.run(host: "server") { await gate.wait() } }
        await eventually { await scheduler.runningCount("server").foreground == 1 }
        let ahead = Task { try await RequestPriority.$urgency.withValue(RequestUrgency(scheduler: scheduler)) { try await scheduler.run(host: "server") {} } }
        try await Task.sleep(for: .milliseconds(30))
        let during = await scheduler.runningCount("server")
        XCTAssertEqual(during.background, 0, "Background waits while the foreground request runs")
        await gate.release()
        try await busy.value
        try await ahead.value
    }

    func testPromotingSendsQueuedBackgroundWorkAhead() async throws {
        let scheduler = RequestScheduler()
        let gate = Gate()
        let busy = Task { try await scheduler.run(host: "server", urgency: nil) { await gate.wait() } }
        await eventually { await scheduler.runningCount("server").foreground == 1 }
        let urgency = RequestUrgency(scheduler: scheduler)
        let ahead = Task { try await scheduler.run(host: "server", urgency: urgency) {} }
        try await Task.sleep(for: .milliseconds(30))
        urgency.promote()
        try await ahead.value
        await gate.release()
        try await busy.value
    }

    /// Pressing Play on a search that waited in the background gives it its whole time limit again.
    func testPromotionRestartsTheTimeLimit() {
        let urgency = RequestUrgency(scheduler: RequestScheduler())
        let limit = Duration.milliseconds(400)
        let began = ContinuousClock.now - .milliseconds(300)
        XCTAssertEqual(urgency.deadline(from: began, limit: limit), began + limit)

        let before = ContinuousClock.now
        urgency.promote()
        let after = ContinuousClock.now
        let end = urgency.deadline(from: began, limit: limit)
        XCTAssertGreaterThanOrEqual(end, before + limit)
        XCTAssertLessThanOrEqual(end, after + limit)
        XCTAssertGreaterThan(end, began + .milliseconds(600))

        urgency.promote()
        XCTAssertEqual(urgency.deadline(from: began, limit: limit), end, "Repeated taps cannot extend the same search forever")
        let later = after + .seconds(1)
        XCTAssertEqual(urgency.deadline(from: later, limit: limit), later + limit, "A new request has its own full budget")
    }

    func testPromotionDuringSleepWaitsForTheExtendedDeadline() async throws {
        let urgency = RequestUrgency(scheduler: RequestScheduler())
        let began = ContinuousClock.now - .seconds(1)
        let limit = Duration.seconds(10)
        var sleeps: [ContinuousClock.Instant] = []
        try await waitForSearchDeadline(from: began, limit: limit, urgency: urgency) { deadline in
            sleeps.append(deadline)
            urgency.promote()
        }
        XCTAssertEqual(sleeps, [began + limit, urgency.deadline(from: began, limit: limit)])
    }

    func testBackgroundWorkStillTimesOut() async {
        let urgency = RequestUrgency(scheduler: RequestScheduler())
        do {
            _ = try await withTimeout(0.2, restartingWhen: urgency) { try await Task.sleep(for: .seconds(2)); return 1 }
            XCTFail("Expected a timeout")
        } catch {
            XCTAssertEqual(error as? FlowError, .timedOut)
        }
    }
}

private actor OrderLog {
    var items: [String] = []
    func add(_ item: String) { items.append(item) }
}
