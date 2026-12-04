import Foundation
import XCTest
@testable import TomTomKit

final class RequestGateTests: XCTestCase {
    func testSpacesBackToBackRequests() async {
        let clock = FakeClock()
        let gate = clock.makeGate()
        for _ in 0..<3 {
            let admission = await gate.admit()
            XCTAssertEqual(admission, .granted)
        }
        XCTAssertEqual(clock.sleeps, [0.25, 0.25])
        clock.advance(by: 5)
        let later = await gate.admit()
        XCTAssertEqual(later, .granted)
        XCTAssertEqual(clock.sleeps, [0.25, 0.25], "an idle gate does not wait")
    }

    func testConcurrentCallersReceiveDistinctSlots() async {
        let recorder = FakeClock()
        let gate = TomTomRequestGate(spacing: 1, now: { 1_000 }, sleep: { recorder.record($0) })
        await withTaskGroup(of: TomTomRequestGate.Admission.self) { group in
            for _ in 0..<4 { group.addTask { await gate.admit() } }
            for await admission in group { XCTAssertEqual(admission, .granted) }
        }
        XCTAssertEqual(recorder.sleeps.sorted(), [1, 2, 3], "each later caller waits for its own slot")
    }

    func testCooldownAfterRateLimit() async {
        let clock = FakeClock()
        let gate = clock.makeGate(spacing: 0, cooldown: 60)
        await gate.noteRateLimited()
        let immediately = await gate.admit()
        XCTAssertEqual(immediately, .rateLimited)
        clock.advance(by: 59.5)
        let almost = await gate.admit()
        XCTAssertEqual(almost, .rateLimited)
        clock.advance(by: 0.5)
        let after = await gate.admit()
        XCTAssertEqual(after, .granted)
        XCTAssertTrue(clock.sleeps.isEmpty)
    }

    func testCancelledWaitIsReportedAsCancelled() async {
        let gate = TomTomRequestGate(spacing: 10, now: { 0 }, sleep: { _ in throw CancellationError() })
        let first = await gate.admit()
        XCTAssertEqual(first, .granted)
        let second = await gate.admit()
        XCTAssertEqual(second, .cancelled)
    }

    func testRateLimitAnswerStopsFurtherRequestsUntilTheCooldownEnds() async throws {
        let clock = FakeClock()
        let transport = StubTransport([
            .http(status: 429, body: ""),
            .http(status: 200, body: Fixtures.routeSuccess)
        ])
        let client = TomTomRoutingClient(transport: transport, gate: clock.makeGate())
        let query = try sampleQuery()
        let key = try sampleKey()

        let first = await client.estimate(query, key: key, now: Sample.now)
        XCTAssertEqual(first.failure, .rateLimited)
        let duringCooldown = await client.estimate(query, key: key, now: Sample.now)
        XCTAssertEqual(duringCooldown.failure, .rateLimited)
        XCTAssertEqual(transport.requests.count, 1, "the cooldown fails fast without sending")

        clock.advance(by: 61)
        let afterCooldown = await client.estimate(query, key: key, now: Sample.now)
        XCTAssertEqual(try afterCooldown.get().travelTime, 161)
        XCTAssertEqual(transport.requests.count, 2)
    }

    func testClientsShareTheGateSpacing() async throws {
        let clock = FakeClock()
        let gate = clock.makeGate()
        let transport = StubTransport([
            .http(status: 200, body: Fixtures.routeSuccess),
            .http(status: 200, body: Fixtures.searchSuccess)
        ])
        let routing = TomTomRoutingClient(transport: transport, gate: gate)
        let search = TomTomSearchClient(transport: transport, gate: gate)
        _ = try await routing.estimate(try sampleQuery(), key: try sampleKey(), now: Sample.now).get()
        _ = try await search.suggestions(for: "pizza", near: nil, key: try sampleKey()).get()
        XCTAssertEqual(clock.sleeps, [0.25])
    }

    func testCancellationDuringTheGateWaitSendsNothing() async throws {
        let transport = StubTransport([.http(status: 200, body: Fixtures.routeSuccess)])
        let gate = TomTomRequestGate(spacing: 10, now: { 0 }, sleep: { _ in throw CancellationError() })
        _ = await gate.admit()
        let client = TomTomRoutingClient(transport: transport, gate: gate)
        let result = await client.estimate(try sampleQuery(), key: try sampleKey(), now: Sample.now)
        XCTAssertEqual(result.failure, .cancelled)
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func testRateLimitLandingAfterCancellationStillStartsTheCooldown() async throws {
        let clock = FakeClock()
        let gate = clock.makeGate()
        let transport = StubTransport([.httpAfterCancelling(status: 429, body: "")])
        let client = TomTomRoutingClient(transport: transport, gate: gate)
        let query = try sampleQuery()
        let key = try sampleKey()
        let result = await Task { await client.estimate(query, key: key, now: Sample.now) }.value
        XCTAssertEqual(result.failure, .cancelled)
        let next = await gate.admit()
        XCTAssertEqual(next, .rateLimited)
    }

    func testDefaultClockIsMonotonic() async throws {
        let first = TomTomRequestGate.monotonicNow()
        try await TomTomRequestGate.taskSleep(0.01)
        XCTAssertGreaterThan(TomTomRequestGate.monotonicNow(), first)
    }
}
