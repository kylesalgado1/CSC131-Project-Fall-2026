import Foundation
import Synchronization
import TomTomKit
import XCTest
@testable import WaitItOutCore

/// Answers like the real API: only the incidents that have a point inside the requested box. Records every
/// query, how many were in flight at once, and can fail chosen requests (counted from zero).
final class BoxedTraffic: AreaTrafficFetching {
    private struct State {
        var world: [TrafficIncident]
        var queries: [TrafficQuery] = []
        var answered: [[String]] = []
        var failures: [Int: TomTomFailure] = [:]
        var inFlight = 0
        var peak = 0
    }

    private let state: Mutex<State>

    init(world: [TrafficIncident]) {
        state = Mutex(State(world: world))
    }

    var queries: [TrafficQuery] { state.withLock { $0.queries } }
    var requestCount: Int { state.withLock { $0.queries.count } }
    var peakInFlight: Int { state.withLock { $0.peak } }
    /// The incident ids each request returned, in request order.
    var answered: [[String]] { state.withLock { $0.answered } }

    /// The request that will be the `index`th overall (from zero) fails with `failure`.
    func fail(requestAt index: Int, with failure: TomTomFailure) {
        state.withLock { $0.failures[index] = failure }
    }

    func incidents(in query: TrafficQuery, key: TomTomAPIKey?) async -> Result<[TrafficIncident], TomTomFailure> {
        let index = state.withLock { state -> Int in
            state.queries.append(query)
            state.inFlight += 1
            state.peak = max(state.peak, state.inFlight)
            return state.queries.count - 1
        }
        await Task.yield()
        return state.withLock { state in
            state.inFlight -= 1
            guard key != nil else { return .failure(.missingAPIKey) }
            if let failure = state.failures[index] {
                state.answered.append([])
                return .failure(failure)
            }
            let box = query.boundingBox
            let found = state.world.filter { incident in
                incident.geometry.contains { point in
                    (box.minLongitude...box.maxLongitude).contains(point.longitude)
                        && (box.minLatitude...box.maxLatitude).contains(point.latitude)
                }
            }
            state.answered.append(found.map(\.id))
            return .success(found)
        }
    }
}

@MainActor
final class ModelMultiBoxTrafficTests: XCTestCase {
    private let clock = TestClock(Fixtures.monday7AM)
    private let home = Place.sampleHome.coordinate
    private let mile = AreaFixtures.mile

    private func position(_ bearing: Double, _ miles: Double) -> GeoCoordinate {
        AreaFixtures.point(from: home, bearing: bearing, meters: miles * mile)
    }

    /// Incidents at fixed bearings and distances from home, 2 to 45 miles out, so a larger radius includes more
    /// of them, plus one road that runs from 2 miles north to 2 miles south of home (it lies in several boxes
    /// of a multi-box plan) and one in the square's corner, 40 miles northeast.
    private func world() -> [TrafficIncident] {
        [
            AreaFixtures.incident("near-north", .minor, bearing: 0, miles: 2),
            AreaFixtures.incident("east-8", .moderate, bearing: 90, miles: 8, delay: 300),
            AreaFixtures.incident("south-14", .major, bearing: 180, miles: 14, delay: 600),
            AreaFixtures.incident("west-19", .minor, bearing: 270, miles: 19),
            AreaFixtures.incident("northwest-24", .moderate, bearing: 315, miles: 24),
            AreaFixtures.incident("southeast-29", .undefined, bearing: 135, miles: 29),
            AreaFixtures.incident("north-33", .minor, bearing: 10, miles: 33),
            AreaFixtures.incident("southwest-38", .major, bearing: 225, miles: 38, delay: 900),
            AreaFixtures.incident("corner-40", .moderate, bearing: 45, miles: 40),
            AreaFixtures.incident("east-45", .minor, bearing: 90, miles: 45),
            AreaFixtures.incident("through-home", .moderate, at: [position(0, 2), position(180, 2)], delay: 120)
        ]
    }

    private func distanceMiles(_ incident: TrafficIncident) -> Double {
        (incident.geometry.map { ActivityValidator.distance(home, $0) }.min() ?? .infinity) / mile
    }

    private func model(
        radius: TrafficRadius,
        traffic: any AreaTrafficFetching,
        cityFinder: any NearbyCityFinding = UnconfiguredCityFinding()
    ) async -> WaitItOutModel {
        var snapshot = StoredSnapshot()
        snapshot.preferences.trafficRadius = radius
        return await makeModel(clock: clock, store: InMemoryScheduleStore(snapshot: snapshot), areaTraffic: traffic, cityFinder: cityFinder)
    }

    private func status(_ model: WaitItOutModel) -> AreaTrafficStatus? { model.areaTrafficState.status }

    /// Incident Details requests one refresh of the applied radius costs around the model's home.
    private func requestsPerRefresh(_ model: WaitItOutModel) -> Int {
        model.trafficRadius.incidentRequestCount(near: model.preferences.home.coordinate)
    }

    private func radius(_ miles: Int) throws -> TrafficRadius {
        try XCTUnwrap(TrafficRadius(miles: miles))
    }

    // MARK: Request counts and what they show

    func testEveryRadiusAsksOneRequestUpToTwentyFiveMilesAndFourAboveAndShowsOnlyWhatIsInsideIt() async throws {
        for miles in stride(from: 5, through: 50, by: 5) {
            let radius = try radius(miles)
            let traffic = BoxedTraffic(world: world())
            let model = await model(radius: radius, traffic: traffic)
            await expectEventually("\(miles) mi") { self.status(model) != nil }
            let expectedRequests = miles <= 25 ? 1 : 4
            XCTAssertEqual(traffic.requestCount, expectedRequests, "\(miles) mi")
            XCTAssertEqual(requestsPerRefresh(model), expectedRequests, "\(miles) mi")
            XCTAssertEqual(traffic.peakInFlight, 1, "\(miles) mi: the boxes go one at a time")

            let summary = try XCTUnwrap(status(model)).summary
            let expected = world().filter { distanceMiles($0) <= Double(miles) }
            XCTAssertEqual(Set(summary.incidents.map(\.id)), Set(expected.map(\.id)), "\(miles) mi")
            XCTAssertEqual(summary.count, expected.count, "\(miles) mi: an incident in two boxes counts once")
            XCTAssertEqual(summary.radius, radius)
        }
    }

    func testLargerRadiiAddIncidentsAndTheLevelFollowsTheSlider() async throws {
        var levels: [TrafficLevel] = []
        var counts: [Int] = []
        for miles in [5, 10, 15, 30, 40] {
            let model = await model(radius: try radius(miles), traffic: BoxedTraffic(world: world()))
            await expectEventually("\(miles) mi") { self.status(model) != nil }
            let summary = try XCTUnwrap(status(model)).summary
            levels.append(summary.level)
            counts.append(summary.count)
        }
        XCTAssertEqual(counts, [2, 3, 4, 7, 9], "Near-north and the road through home at 5 mi, then east-8, south-14, three more by 30, two more by 40")
        XCTAssertEqual(levels, [.moderate, .moderate, .heavy, .heavy, .heavy])
    }

    func testTheBoxesAreSentOneAfterAnotherInPlanOrderWithTheKeyAndTheSameCircle() async throws {
        let traffic = BoxedTraffic(world: world())
        let model = await model(radius: try radius(35), traffic: traffic)
        await expectEventually { self.status(model) != nil }
        let plan = try XCTUnwrap(TrafficAreaPlan(center: home, radiusMeters: try radius(35).meters))
        XCTAssertEqual(traffic.queries, plan.queries)
        XCTAssertEqual(traffic.queries.count, 4)
        XCTAssertTrue(traffic.queries.allSatisfy { $0.center == home && abs($0.radiusMeters - 35 * mile) < 1e-6 })
        XCTAssertEqual(Set(traffic.queries.map(\.boundingBox)).count, 4)
    }

    func testAnIncidentSeenByTwoBoxesIsCountedAndListedOnce() async throws {
        let traffic = BoxedTraffic(world: world())
        let model = await model(radius: try radius(30), traffic: traffic)
        await expectEventually { self.status(model) != nil }
        let seen = traffic.answered.filter { $0.contains("through-home") }.count
        XCTAssertGreaterThanOrEqual(seen, 2, "The road crosses a seam, so at least two boxes return it")
        let summary = try XCTUnwrap(status(model)).summary
        XCTAssertEqual(summary.incidents.filter { $0.id == "through-home" }.count, 1)
        XCTAssertEqual(summary.count, Set(summary.incidents.map(\.id)).count)
    }

    func testTheCornerOfTheSquareOutsideTheCircleIsNotCounted() async throws {
        let model = await model(radius: try radius(30), traffic: BoxedTraffic(world: world()))
        await expectEventually { self.status(model) != nil }
        let ids = try XCTUnwrap(status(model)).summary.incidents.map(\.id)
        XCTAssertFalse(ids.contains("corner-40"), "40 miles out is inside the square but outside a 30 mile circle")
        XCTAssertFalse(ids.contains("north-33"))
        XCTAssertTrue(ids.contains("southeast-29"))
    }

    func testTheFiveHundredCapAppliesToTheMergedListNotToEachBox() async throws {
        // 600 minor incidents within half a mile of home, 150 in each quadrant box.
        let crowd = (0..<600).map { index in
            AreaFixtures.incident("crowd-\(index)", .minor, bearing: 45 + 90 * Double(index % 4), miles: 0.5)
        }
        let traffic = BoxedTraffic(world: crowd)
        let model = await model(radius: try radius(30), traffic: traffic)
        await expectEventually { self.status(model) != nil }
        XCTAssertEqual(traffic.answered.map(\.count), [150, 150, 150, 150])
        XCTAssertEqual(try XCTUnwrap(status(model)).summary.count, TrafficIncident.maximumIncidents)
    }

    // MARK: All or nothing

    func testAFailedBoxFailsTheWholeRefreshAndKeepsTheLastGoodAnswerMarkedOutOfDate() async throws {
        let traffic = BoxedTraffic(world: world())
        let model = await model(radius: try radius(30), traffic: traffic)
        await expectEventually { self.status(model) != nil }
        let good = try XCTUnwrap(status(model))
        XCTAssertFalse(good.isOutOfDate)
        XCTAssertEqual(traffic.requestCount, 4)

        traffic.fail(requestAt: 6, with: .offline)   // the third box of the second refresh
        model.refreshAreaTraffic(force: true)
        await expectEventually { self.status(model)?.issue != nil }
        let after = try XCTUnwrap(status(model))
        XCTAssertEqual(after.summary, good.summary, "Three good boxes never replace a whole answer")
        XCTAssertEqual(after.fetchedAt, good.fetchedAt)
        XCTAssertTrue(after.isOutOfDate)
        XCTAssertEqual(after.issue, .offline)
        XCTAssertFalse(after.isUpdating)
        XCTAssertEqual(traffic.requestCount, 7, "No fourth box is sent after a failure")
    }

    func testAFailedBoxOnTheFirstRefreshShowsNoPartialAnswer() async throws {
        let traffic = BoxedTraffic(world: world())
        traffic.fail(requestAt: 1, with: .serviceUnavailable(status: 503))
        let model = await model(radius: try radius(40), traffic: traffic)
        await expectEventually { model.areaTrafficState == .unavailable(.serviceUnavailable) }
        XCTAssertNil(status(model), "Half the area is never shown as the whole")
        XCTAssertEqual(traffic.requestCount, 2)
    }

    func testARateLimitedBoxStopsTheRestAndTheCooldownHoldsTheNextRefresh() async throws {
        let traffic = BoxedTraffic(world: world())
        traffic.fail(requestAt: 1, with: .rateLimited)
        let model = await model(radius: try radius(50), traffic: traffic)
        await expectEventually { model.areaTrafficState == .unavailable(.rateLimited) }
        XCTAssertEqual(traffic.requestCount, 2)
        model.refreshAreaTraffic(force: true)
        await settle()
        XCTAssertEqual(traffic.requestCount, 2, "Nothing is sent during the cooldown")
    }

    func testRemovingTheKeyStopsTheBoxesStillToBeAsked() async throws {
        let traffic = ControlledTraffic()
        let model = await model(radius: try radius(30), traffic: traffic)
        await expectEventually { traffic.pendingCount == 1 }
        model.removeAPIKey()
        traffic.answer(with: .success([]))
        await settle()
        XCTAssertEqual(traffic.totalRequests, 1, "The remaining three boxes are not sent without a key")
        XCTAssertEqual(model.areaTrafficState, .needsKey)
    }

    // MARK: Radius changes

    func testANewRadiusAsksIncidentsAndNineCitiesOnceAndReturningToAnAnsweredRadiusAsksNothing() async throws {
        let traffic = BoxedTraffic(world: world())
        let finder = ScriptedCities()
        let model = await makeModel(clock: clock, areaTraffic: traffic, cityFinder: finder)
        await expectEventually { traffic.requestCount == 1 && finder.requestCount == 9 }
        XCTAssertEqual(model.trafficRadius, .default)

        model.setTrafficRadius(try radius(30))
        await expectEventually { traffic.requestCount == 5 && finder.requestCount == 18 }
        await settle()
        XCTAssertEqual(traffic.requestCount, 5, "Four boxes for 30 miles, asked once")
        XCTAssertEqual(finder.requestCount, 18, "Nine city requests for 30 miles, asked once")
        XCTAssertNotNil(status(model))

        model.setTrafficRadius(.default)
        await settle()
        model.setTrafficRadius(try radius(30))
        await settle()
        XCTAssertEqual(traffic.requestCount, 5, "Both radii were answered this run")
        XCTAssertEqual(finder.requestCount, 18)

        model.setTrafficRadius(try radius(35))
        await expectEventually { traffic.requestCount == 9 && finder.requestCount == 27 }
        await settle()
        XCTAssertEqual(traffic.requestCount, 9)
        XCTAssertEqual(finder.requestCount, 27)

        model.setTrafficRadius(try radius(5))
        await expectEventually { traffic.requestCount == 10 && finder.requestCount == 36 }
        XCTAssertEqual(requestsPerRefresh(model), 1)
    }

    func testSettingTheAppliedRadiusAgainSendsNothing() async throws {
        let traffic = BoxedTraffic(world: world())
        let finder = ScriptedCities()
        let model = await model(radius: try radius(40), traffic: traffic, cityFinder: finder)
        await expectEventually { traffic.requestCount == 4 && finder.requestCount == 9 }
        model.setTrafficRadius(try radius(40))
        await settle()
        XCTAssertEqual(traffic.requestCount, 4)
        XCTAssertEqual(finder.requestCount, 9)
    }

    func testTheMinuteTickNeverAsksForAnyBox() async throws {
        let traffic = BoxedTraffic(world: world())
        let model = await model(radius: try radius(45), traffic: traffic)
        await expectEventually { self.status(model) != nil }
        clock.advance(by: 3_600)
        for _ in 0..<5 { model.tick() }
        await settle()
        XCTAssertEqual(traffic.requestCount, 4)
    }

    // MARK: Cost line for the UI

    func testTheCostLineAppearsOnlyAboveOneRequestAndNamesTheLimitFromTheAreaRule() async throws {
        let model = await makeModel(clock: clock, areaTraffic: FixedTraffic(.success([])))
        XCTAssertEqual(requestsPerRefresh(model), 1)
        XCTAssertNil(model.trafficCostNote(for: model.trafficRadius))
        for miles in stride(from: 5, through: 25, by: 5) {
            XCTAssertNil(model.trafficCostNote(for: try radius(miles)), "\(miles) mi")
            XCTAssertEqual(try radius(miles).incidentRequestCount(near: model.preferences.home.coordinate), 1)
        }
        for miles in stride(from: 30, through: 50, by: 5) {
            XCTAssertEqual(model.trafficCostNote(for: try radius(miles)), "Above 25 mi this uses 4 TomTom requests per refresh.", "\(miles) mi")
            XCTAssertEqual(try radius(miles).incidentRequestCount(near: model.preferences.home.coordinate), 4)
        }
        model.setTrafficRadius(try radius(30))
        XCTAssertEqual(requestsPerRefresh(model), 4)
        XCTAssertEqual(model.trafficCostNote(for: model.trafficRadius), "Above 25 mi this uses 4 TomTom requests per refresh.")
    }

    func testTheCostFollowsTheCurrentHome() async throws {
        let model = await makeModel(clock: clock, areaTraffic: FixedTraffic(.success([])))
        let arctic = try XCTUnwrap(Place(name: "Station", coordinate: Fixtures.coordinate(89, 10)))
        model.setPlace(arctic, for: .home)
        XCTAssertEqual(requestsPerRefresh(model), 0, "Nothing can be asked this near a pole")
        XCTAssertNil(model.trafficCostNote(for: model.trafficRadius))
    }
}
