import Foundation
import Synchronization
import TomTomKit
import XCTest
@testable import WaitItOutCore

/// Holds every traffic request until the test answers it, in any order.
final class ControlledTraffic: AreaTrafficFetching {
    struct Request: Sendable {
        let query: TrafficQuery
        let key: TomTomAPIKey?
        let continuation: CheckedContinuation<Result<[TrafficIncident], TomTomFailure>, Never>
    }

    private let pending = Mutex<[Request]>([])
    private let received = Mutex<[TrafficQuery]>([])

    func incidents(in query: TrafficQuery, key: TomTomAPIKey?) async -> Result<[TrafficIncident], TomTomFailure> {
        await withCheckedContinuation { continuation in
            pending.withLock { $0.append(Request(query: query, key: key, continuation: continuation)) }
            received.withLock { $0.append(query) }
        }
    }

    var pendingQueries: [TrafficQuery] { pending.withLock { $0.map(\.query) } }
    var pendingCount: Int { pending.withLock { $0.count } }
    var totalRequests: Int { received.withLock { $0.count } }
    var receivedQueries: [TrafficQuery] { received.withLock { $0 } }

    /// Answers the oldest pending request that `matches`.
    @discardableResult
    func answer(where matches: (TrafficQuery) -> Bool = { _ in true }, with result: Result<[TrafficIncident], TomTomFailure>) -> Bool {
        let request: Request? = pending.withLock { list in
            guard let index = list.firstIndex(where: { matches($0.query) }) else { return nil }
            return list.remove(at: index)
        }
        request?.continuation.resume(returning: result)
        return request != nil
    }
}

/// Answers every request at once with a fixed result.
final class FixedTraffic: AreaTrafficFetching {
    private let result: Mutex<Result<[TrafficIncident], TomTomFailure>>
    private let received = Mutex<[TrafficQuery]>([])
    private let keys = Mutex<[TomTomAPIKey?]>([])

    init(_ result: Result<[TrafficIncident], TomTomFailure>) {
        self.result = Mutex(result)
    }

    func set(_ newResult: Result<[TrafficIncident], TomTomFailure>) {
        result.withLock { $0 = newResult }
    }

    var requestCount: Int { received.withLock { $0.count } }
    var receivedQueries: [TrafficQuery] { received.withLock { $0 } }
    var receivedKeys: [TomTomAPIKey?] { keys.withLock { $0 } }

    func incidents(in query: TrafficQuery, key: TomTomAPIKey?) async -> Result<[TrafficIncident], TomTomFailure> {
        received.withLock { $0.append(query) }
        keys.withLock { $0.append(key) }
        guard key != nil else { return .failure(.missingAPIKey) }
        return result.withLock { $0 }
    }
}

@MainActor
final class ModelAreaTrafficTests: XCTestCase {
    private let clock = TestClock(Fixtures.monday7AM)
    private let home = Place.sampleHome.coordinate

    private func heavyEast() -> [TrafficIncident] {
        [AreaFixtures.incident("major-east", .major, at: [AreaFixtures.point(from: home, bearing: 90, meters: 5 * AreaFixtures.mile)], delay: 600, roads: ["I-80"])]
    }

    private func moderateNorth() -> [TrafficIncident] {
        [AreaFixtures.incident("slow-north", .moderate, bearing: 0, miles: 4)]
    }

    private func status(_ model: WaitItOutModel) -> AreaTrafficStatus? { model.areaTrafficState.status }

    private func newHome() throws -> Place {
        try XCTUnwrap(Place(name: "Apartment", coordinate: Fixtures.coordinate(38.58, -121.49)))
    }

    // MARK: Loading and success

    func testLaunchOnTheTripTabAsksOnceAndShowsLoadingThenTheAnswer() async throws {
        let traffic = ControlledTraffic()
        let model = await makeModel(clock: clock, areaTraffic: traffic)
        XCTAssertEqual(model.areaTrafficState, .loading)
        await expectEventually { traffic.pendingCount == 1 }
        let query = try XCTUnwrap(traffic.pendingQueries.first)
        XCTAssertEqual(query.center, home)
        XCTAssertEqual(query.radiusMeters, TrafficRadius.default.meters, accuracy: 1e-9)
        XCTAssertEqual(model.areaTrafficKey, AreaTrafficKey(home: home, radius: .default))
        XCTAssertEqual(model.trafficRadius, .default)

        traffic.answer(with: .success(heavyEast()))
        await expectEventually { self.status(model) != nil }
        let ready = try XCTUnwrap(status(model))
        XCTAssertEqual(ready.fetchedAt, Fixtures.monday7AM)
        XCTAssertFalse(ready.isOutOfDate)
        XCTAssertFalse(ready.isUpdating)
        XCTAssertNil(ready.issue)
        XCTAssertEqual(ready.summary.level, .heavy)
        XCTAssertEqual(ready.summary.count, 1)
        XCTAssertEqual(ready.summary.headline?.id, "major-east")
        XCTAssertEqual(ready.summary.home, home)
        XCTAssertEqual(ready.summary.radius, .default)
        XCTAssertEqual(traffic.totalRequests, 1)
    }

    func testAnEmptyAnswerIsReadyAndGreenWithNothingReported() async throws {
        let model = await makeModel(clock: clock, areaTraffic: FixedTraffic(.success([])))
        await expectEventually { self.status(model) != nil }
        let summary = try XCTUnwrap(status(model)?.summary)
        XCTAssertEqual(summary.level, .light)
        XCTAssertEqual(summary.count, 0)
    }

    func testTheDefaultFetcherAsksNothingAndSaysTrafficIsUnavailable() async throws {
        let model = await makeModel(clock: clock)
        await expectEventually { model.areaTrafficState == .unavailable(.serviceUnavailable) }
        let keyless = await makeModel(clock: clock, key: nil)
        XCTAssertEqual(keyless.areaTrafficState, .needsKey)
    }

    // MARK: No key

    func testWithoutAKeyNothingIsAskedAndTheStateNeedsAKey() async throws {
        let traffic = FixedTraffic(.success(heavyEast()))
        let model = await makeModel(clock: clock, key: nil, areaTraffic: traffic)
        model.refreshAreaTraffic()
        model.refreshAreaTraffic(force: true)
        model.appDidBecomeActive()
        await settle()
        XCTAssertEqual(traffic.requestCount, 0)
        XCTAssertEqual(model.areaTrafficState, .needsKey)

        XCTAssertTrue(model.saveAPIKey(testAPIKey))
        await settle()
        XCTAssertEqual(traffic.requestCount, 0, "Saving a key asks nothing by itself: the Trip tab asks when shown")
        XCTAssertEqual(model.areaTrafficState, .loading)
        model.refreshAreaTraffic()
        await expectEventually { self.status(model) != nil }
        XCTAssertEqual(traffic.requestCount, 1)
        XCTAssertEqual(traffic.receivedKeys.first??.rawValue, testAPIKey)
    }

    func testRemovingTheKeyForgetsTrafficAndIgnoresALateAnswer() async throws {
        let traffic = ControlledTraffic()
        let model = await makeModel(clock: clock, areaTraffic: traffic)
        await expectEventually { traffic.pendingCount == 1 }
        traffic.answer(with: .success(heavyEast()))
        await expectEventually { self.status(model) != nil }

        clock.advance(by: 11 * 60)
        model.refreshAreaTraffic()
        await expectEventually { traffic.pendingCount == 1 }
        model.removeAPIKey()
        XCTAssertEqual(model.areaTrafficState, .needsKey)
        traffic.answer(with: .success(moderateNorth()))
        await settle()
        XCTAssertEqual(model.areaTrafficState, .needsKey, "An answer to a request from before the key was removed never lands")
    }

    func testForgettingDropsEveryAnswer() async throws {
        let model = await makeModel(clock: clock, areaTraffic: FixedTraffic(.success(heavyEast())))
        await expectEventually { self.status(model) != nil }
        model.forgetAreaTraffic()
        XCTAssertEqual(model.areaTrafficState, .loading)
        XCTAssertTrue(model.areaTrafficEntries.isEmpty)
    }

    func testNothingIsAskedBeforeTheSavedSettingsHaveLoaded() async throws {
        let traffic = FixedTraffic(.success([]))
        let clock = self.clock
        let model = WaitItOutModel(dependencies: .init(
            now: { clock.now }, store: InMemoryScheduleStore(), routes: FixedRoutes(.success(Fixtures.estimate(minutes: 25))),
            places: StubPlaces(), keyStore: InMemoryAPIKeyStore(key: testAPIKey), areaTraffic: traffic
        ))
        model.refreshAreaTraffic()
        model.refreshAreaTraffic(force: true)
        await settle()
        XCTAssertEqual(traffic.requestCount, 0, "Home is not known yet, so the sample home must not be asked about")
    }

    // MARK: When it asks

    func testTheMinuteTickNeverAsksAndTheAnswerOnlyTurnsOutOfDate() async throws {
        let traffic = FixedTraffic(.success(heavyEast()))
        let model = await makeModel(clock: clock, areaTraffic: traffic)
        await expectEventually { self.status(model) != nil }
        XCTAssertEqual(traffic.requestCount, 1)
        for _ in 0..<40 {
            clock.advance(by: 60)
            model.tick()
        }
        await settle()
        XCTAssertEqual(traffic.requestCount, 1, "40 minutes of ticks sent nothing")
        let ready = try XCTUnwrap(status(model))
        XCTAssertTrue(ready.isOutOfDate)
        XCTAssertNil(ready.issue, "Old, not failed")
        XCTAssertEqual(ready.summary.level, .heavy, "The old answer stays visible")
    }

    func testAnAnswerIsCurrentForTenMinutesAndThenAskedAgainOnAppearing() async throws {
        let traffic = FixedTraffic(.success(heavyEast()))
        let model = await makeModel(clock: clock, areaTraffic: traffic)
        await expectEventually { self.status(model) != nil }

        clock.advance(by: 9 * 60 + 59)
        model.tick()
        model.refreshAreaTraffic()
        await settle()
        XCTAssertEqual(traffic.requestCount, 1)
        XCTAssertFalse(try XCTUnwrap(status(model)).isOutOfDate)

        clock.advance(by: 1)
        model.tick()
        XCTAssertTrue(try XCTUnwrap(status(model)).isOutOfDate, "Marked out of date at exactly ten minutes")
        traffic.set(.success(moderateNorth()))
        model.refreshAreaTraffic()
        await expectEventually { self.status(model)?.summary.level == .moderate }
        XCTAssertEqual(traffic.requestCount, 2)
        XCTAssertFalse(try XCTUnwrap(status(model)).isOutOfDate)
        XCTAssertEqual(status(model)?.fetchedAt, clock.now)
    }

    func testAManualRefreshAsksEvenWhenTheAnswerIsFresh() async throws {
        let traffic = FixedTraffic(.success(heavyEast()))
        let model = await makeModel(clock: clock, areaTraffic: traffic)
        await expectEventually { self.status(model) != nil }
        traffic.set(.success(moderateNorth()))
        clock.advance(by: 30)
        model.refreshAreaTraffic(force: true)
        await expectEventually { self.status(model)?.summary.level == .moderate }
        XCTAssertEqual(traffic.requestCount, 2)
    }

    func testOnlyOneRequestIsInFlightPerHomeAndRadius() async throws {
        let traffic = ControlledTraffic()
        let model = await makeModel(clock: clock, areaTraffic: traffic)
        await expectEventually { traffic.pendingCount == 1 }
        model.refreshAreaTraffic()
        model.refreshAreaTraffic(force: true)
        model.appDidBecomeActive()
        await settle()
        XCTAssertEqual(traffic.totalRequests, 1)
    }

    func testForegroundAsksOnlyWhileTheTripTabIsOnScreen() async throws {
        let traffic = FixedTraffic(.success(heavyEast()))
        let model = await makeModel(clock: clock, areaTraffic: traffic)
        await expectEventually { self.status(model) != nil }
        clock.advance(by: 11 * 60)
        model.selectedTab = .calendar
        model.appDidBecomeActive()
        await settle()
        XCTAssertEqual(traffic.requestCount, 1, "Another tab is on screen: the free quota is not spent")
        model.selectedTab = .map
        model.appDidBecomeActive()
        await expectEventually { traffic.requestCount == 2 }
    }

    func testForegroundWithAFreshAnswerAsksNothing() async throws {
        let traffic = FixedTraffic(.success(heavyEast()))
        let model = await makeModel(clock: clock, areaTraffic: traffic)
        await expectEventually { self.status(model) != nil }
        clock.advance(by: 5 * 60)
        model.appDidBecomeActive()
        await settle()
        XCTAssertEqual(traffic.requestCount, 1)
    }

    func testOtherPlacesAndSettingsNeverAsk() async throws {
        let traffic = FixedTraffic(.success(heavyEast()))
        let model = await makeModel(clock: clock, areaTraffic: traffic)
        await expectEventually { self.status(model) != nil }
        let library = try XCTUnwrap(Place(name: "Library", coordinate: Fixtures.coordinate(38.5585, -121.4250)))
        model.setPlace(library, for: .campus)
        model.setAppearance(.dark)
        await settle()
        XCTAssertEqual(traffic.requestCount, 1, "Changing the campus is not a new home")
    }

    // MARK: Radius and home

    func testChangingTheRadiusIsRememberedAndAnswersForTheOldRadiusNeverLandOnTheNewOne() async throws {
        let traffic = ControlledTraffic()
        let store = InMemoryScheduleStore()
        let model = await makeModel(clock: clock, store: store, areaTraffic: traffic)
        await expectEventually { traffic.pendingCount == 1 }

        model.setTrafficRadius(.ten)
        XCTAssertEqual(model.trafficRadius, .ten)
        XCTAssertEqual(model.areaTrafficKey.radius, .ten)
        XCTAssertEqual(model.areaTrafficState, .loading, "The 15 mile request is still out; nothing is shown for 10 miles")
        await expectEventually { traffic.pendingCount == 2 }
        XCTAssertEqual(traffic.pendingQueries.last?.radiusMeters ?? 0, TrafficRadius.ten.meters, accuracy: 1e-9)
        await model.flushPendingWrites()
        XCTAssertEqual(store.storedPreferences.trafficRadius, .ten)

        // The late 15 mile answer arrives first: it must not appear under 10 miles.
        traffic.answer(where: { abs($0.radiusMeters - TrafficRadius.default.meters) < 1 }, with: .success(heavyEast()))
        await settle()
        XCTAssertEqual(model.areaTrafficState, .loading)

        traffic.answer(where: { abs($0.radiusMeters - TrafficRadius.ten.meters) < 1 }, with: .success(moderateNorth()))
        await expectEventually { self.status(model) != nil }
        XCTAssertEqual(status(model)?.summary.radius, .ten)
        XCTAssertEqual(status(model)?.summary.level, .moderate)

        // Back to 15 miles within ten minutes: its own answer is still there, nothing is asked.
        model.setTrafficRadius(.default)
        await settle()
        XCTAssertEqual(traffic.totalRequests, 2)
        XCTAssertEqual(status(model)?.summary.radius, .default)
        XCTAssertEqual(status(model)?.summary.level, .heavy)
    }

    func testSettingTheSameRadiusDoesNothing() async throws {
        let traffic = FixedTraffic(.success([]))
        let store = InMemoryScheduleStore()
        let model = await makeModel(clock: clock, store: store, areaTraffic: traffic)
        await expectEventually { self.status(model) != nil }
        let writes = store.preferenceWriteCount
        model.setTrafficRadius(.default)
        await model.flushPendingWrites()
        await settle()
        XCTAssertEqual(store.preferenceWriteCount, writes)
        XCTAssertEqual(traffic.requestCount, 1)
    }

    func testTheRememberedRadiusIsUsedAtLaunch() async throws {
        var snapshot = StoredSnapshot()
        snapshot.preferences.trafficRadius = .ten
        let traffic = FixedTraffic(.success([]))
        let model = await makeModel(clock: clock, store: InMemoryScheduleStore(snapshot: snapshot), areaTraffic: traffic)
        await expectEventually { traffic.requestCount == 1 }
        XCTAssertEqual(traffic.receivedQueries.first?.radiusMeters ?? 0, TrafficRadius.ten.meters, accuracy: 1e-9)
        XCTAssertEqual(model.trafficRadius, .ten)
    }

    func testChangingHomeIsANewAreaAndALateAnswerForTheOldHomeNeverLandsOnIt() async throws {
        let traffic = ControlledTraffic()
        let model = await makeModel(clock: clock, areaTraffic: traffic)
        await expectEventually { traffic.pendingCount == 1 }

        let apartment = try newHome()
        let oldHome = home
        model.setPlace(apartment, for: .home)
        XCTAssertEqual(model.areaTrafficKey.home, apartment.coordinate)
        XCTAssertEqual(model.areaTrafficState, .loading)
        await expectEventually { traffic.pendingCount == 2 }
        XCTAssertEqual(traffic.pendingQueries.last?.center, apartment.coordinate)

        traffic.answer(where: { $0.center == oldHome }, with: .success(heavyEast()))
        await settle()
        XCTAssertEqual(model.areaTrafficState, .loading, "The old home's answer is not shown for the new home")

        traffic.answer(where: { $0.center == apartment.coordinate }, with: .success(moderateNorth()))
        await expectEventually { self.status(model) != nil }
        XCTAssertEqual(status(model)?.summary.home, apartment.coordinate)
        XCTAssertEqual(status(model)?.summary.level, .moderate)
    }

    func testAnOlderAnswerForTheSameAreaIsIgnored() async throws {
        let traffic = ControlledTraffic()
        let model = await makeModel(clock: clock, areaTraffic: traffic)
        await expectEventually { traffic.pendingCount == 1 }
        traffic.answer(with: .success(heavyEast()))
        await expectEventually { self.status(model) != nil }

        clock.advance(by: 11 * 60)
        model.refreshAreaTraffic()
        await expectEventually { traffic.pendingCount == 1 }
        let updating = try XCTUnwrap(status(model))
        XCTAssertTrue(updating.isOutOfDate)
        XCTAssertTrue(updating.isUpdating)

        // A stray answer with an old token changes nothing.
        model.finishAreaTraffic(model.areaTrafficKey, token: UUID(), result: .success([]))
        XCTAssertEqual(status(model)?.summary.level, .heavy)
        traffic.answer(with: .success(moderateNorth()))
        await expectEventually { self.status(model)?.summary.level == .moderate }
        XCTAssertFalse(try XCTUnwrap(status(model)).isUpdating)
    }

    func testResetPlacesAsksOnlyWhenHomeChangesAndOnlyIfTheOldAnswerIsDue() async throws {
        let traffic = FixedTraffic(.success([]))
        let model = await makeModel(clock: clock, areaTraffic: traffic)
        await expectEventually { self.status(model) != nil }
        model.setPlace(try newHome(), for: .home)
        await expectEventually { traffic.requestCount == 2 }

        // Back to the sample home within ten minutes: its own answer is still current, so nothing is asked.
        model.resetPlaces()
        await settle()
        XCTAssertEqual(traffic.requestCount, 2)
        XCTAssertEqual(status(model)?.summary.home, home)

        // Changed again and reset after the sample home's answer went out of date: asked again.
        model.setPlace(try newHome(), for: .home)
        await settle()
        clock.advance(by: 11 * 60)
        model.resetPlaces()
        await expectEventually { traffic.requestCount == 3 }
        XCTAssertEqual(traffic.receivedQueries.last?.center, home)
        model.resetPlaces()
        await settle()
        XCTAssertEqual(traffic.requestCount, 3, "Nothing changed")
    }

    // MARK: Failures

    func testAFailedUpdateKeepsTheLastAnswerMarkedOutOfDate() async throws {
        let traffic = FixedTraffic(.success(heavyEast()))
        let model = await makeModel(clock: clock, areaTraffic: traffic)
        await expectEventually { self.status(model) != nil }
        let fetchedAt = try XCTUnwrap(status(model)).fetchedAt

        traffic.set(.failure(.offline))
        clock.advance(by: 11 * 60)
        model.refreshAreaTraffic()
        await expectEventually { self.status(model)?.issue == .offline }
        let kept = try XCTUnwrap(status(model))
        XCTAssertTrue(kept.isOutOfDate)
        XCTAssertFalse(kept.isUpdating)
        XCTAssertEqual(kept.fetchedAt, fetchedAt, "Shows when it was last updated")
        XCTAssertEqual(kept.summary.level, .heavy)
        XCTAssertEqual(traffic.requestCount, 2)

        // Offline is retried, but not within a minute...
        clock.advance(by: 30)
        model.refreshAreaTraffic()
        await settle()
        XCTAssertEqual(traffic.requestCount, 2)
        // ...and a minute later it is, and success clears the issue.
        traffic.set(.success(moderateNorth()))
        clock.advance(by: 31)
        model.refreshAreaTraffic()
        await expectEventually { self.status(model)?.issue == nil && self.status(model)?.summary.level == .moderate }
        XCTAssertFalse(try XCTUnwrap(status(model)).isOutOfDate)
        XCTAssertEqual(traffic.requestCount, 3)
    }

    func testEachTomTomFailureBecomesAnUnavailableState() async throws {
        let cases: [(TomTomFailure, TrafficIssue)] = [
            (.invalidAPIKey, .invalidKey),
            (.notPermitted, .notEnabled),
            (.rateLimited, .rateLimited),
            (.offline, .offline),
            (.timedOut, .timedOut),
            (.serviceUnavailable(status: 503), .serviceUnavailable),
            (.unexpectedResponse, .unreadableAnswer),
            (.invalidRequest(code: "BadRequest"), .rejected)
        ]
        for (failure, issue) in cases {
            let model = await makeModel(clock: clock, areaTraffic: FixedTraffic(.failure(failure)))
            await expectEventually("\(failure)") { model.areaTrafficState == .unavailable(issue) }
        }
    }

    func testACancelledRequestLeavesNoIssueAndCanBeAskedAgain() async throws {
        let traffic = FixedTraffic(.failure(.cancelled))
        let model = await makeModel(clock: clock, areaTraffic: traffic)
        await expectEventually { traffic.requestCount == 1 }
        await settle()
        XCTAssertEqual(model.areaTrafficState, .loading)
        traffic.set(.success([]))
        model.refreshAreaTraffic()
        await expectEventually { self.status(model) != nil }
        XCTAssertEqual(traffic.requestCount, 2)
    }

    func testAKeyProblemWaitsForAChangeInsteadOfSpendingTheQuota() async throws {
        let traffic = FixedTraffic(.failure(.notPermitted))
        let model = await makeModel(clock: clock, areaTraffic: traffic)
        await expectEventually { model.areaTrafficState == .unavailable(.notEnabled) }
        clock.advance(by: 30 * 60)
        model.tick()
        model.refreshAreaTraffic()
        model.appDidBecomeActive()
        await settle()
        XCTAssertEqual(traffic.requestCount, 1, "Appearing again does not ask again while Traffic is not enabled")
        XCTAssertEqual(model.areaTrafficState, .unavailable(.notEnabled))

        // The refresh button does ask.
        traffic.set(.success(heavyEast()))
        model.refreshAreaTraffic(force: true)
        await expectEventually { self.status(model) != nil }
        XCTAssertEqual(traffic.requestCount, 2)
    }

    func testANewKeyForgetsTheKeyProblem() async throws {
        let traffic = FixedTraffic(.failure(.invalidAPIKey))
        let model = await makeModel(clock: clock, areaTraffic: traffic)
        await expectEventually { model.areaTrafficState == .unavailable(.invalidKey) }
        traffic.set(.success(heavyEast()))
        XCTAssertTrue(model.saveAPIKey("AnotherKey0000000000000000000wxyz"))
        XCTAssertEqual(model.areaTrafficState, .loading)
        model.refreshAreaTraffic()
        await expectEventually { self.status(model) != nil }
    }

    func testARateLimitPausesRequestsEvenForTheRefreshButtonAndSaysSo() async throws {
        let traffic = FixedTraffic(.failure(.rateLimited))
        let model = await makeModel(clock: clock, areaTraffic: traffic)
        await expectEventually { model.areaTrafficState == .unavailable(.rateLimited) }
        XCTAssertEqual(traffic.requestCount, 1)

        clock.advance(by: 20)
        model.refreshAreaTraffic()
        model.refreshAreaTraffic(force: true)
        await settle()
        XCTAssertEqual(traffic.requestCount, 1, "No request during the cooldown, forced or not")
        XCTAssertEqual(model.areaTrafficState, .unavailable(.rateLimited))

        traffic.set(.success(heavyEast()))
        clock.advance(by: 61)
        model.refreshAreaTraffic()
        await expectEventually { self.status(model) != nil }
        XCTAssertEqual(traffic.requestCount, 2)
    }

    func testARateLimitedRefreshKeepsTheKeptAnswerAndMarksItOutOfDate() async throws {
        let traffic = FixedTraffic(.success(heavyEast()))
        let model = await makeModel(clock: clock, areaTraffic: traffic)
        await expectEventually { self.status(model) != nil }
        traffic.set(.failure(.rateLimited))
        clock.advance(by: 11 * 60)
        model.refreshAreaTraffic()
        await expectEventually { self.status(model)?.issue == .rateLimited }
        XCTAssertTrue(try XCTUnwrap(status(model)).isOutOfDate)
        XCTAssertEqual(status(model)?.summary.level, .heavy)

        clock.advance(by: 10)
        model.refreshAreaTraffic(force: true)
        await settle()
        XCTAssertEqual(traffic.requestCount, 2, "Still cooling down")
        XCTAssertEqual(status(model)?.issue, .rateLimited)
    }

    // MARK: Memory only

    func testTrafficIsNeverWrittenToTheStore() async throws {
        let store = InMemoryScheduleStore()
        let model = await makeModel(clock: clock, store: store, areaTraffic: FixedTraffic(.success(heavyEast())))
        await expectEventually { self.status(model) != nil }
        await model.flushPendingWrites()
        XCTAssertEqual(store.preferenceWriteCount, 0, "Receiving traffic writes nothing")
        XCTAssertEqual(store.activityWriteCount, 0)
        model.setTrafficRadius(.ten)
        await model.flushPendingWrites()
        let encoded = String(decoding: try JSONEncoder().encode(store.storedPreferences), as: UTF8.self)
        XCTAssertTrue(encoded.contains("\"trafficRadius\":10"))
        XCTAssertFalse(encoded.contains("major-east"))
        XCTAssertFalse(encoded.contains("incident"))
    }
}
