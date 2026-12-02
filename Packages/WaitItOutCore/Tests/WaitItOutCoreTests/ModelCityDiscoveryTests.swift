import Foundation
import Synchronization
import TomTomKit
import XCTest
@testable import WaitItOutCore

struct CityRequest: Sendable {
    let point: GeoCoordinate
    let radiusMeters: Int
    let key: String?
}

/// Answers every city request at once from a script, records every request, and notes how many were in
/// flight at the same time.
final class ScriptedCities: NearbyCityFinding {
    typealias Script = @Sendable (GeoCoordinate) -> Result<Municipality?, TomTomFailure>

    private struct State {
        var requests: [CityRequest] = []
        var inFlight = 0
        var peak = 0
        var script: Script
    }

    private let state: Mutex<State>

    init(_ script: @escaping Script = { _ in .success(nil) }) {
        state = Mutex(State(script: script))
    }

    func set(_ script: @escaping Script) {
        state.withLock { $0.script = script }
    }

    var requests: [CityRequest] { state.withLock { $0.requests } }
    var requestCount: Int { state.withLock { $0.requests.count } }
    var peakInFlight: Int { state.withLock { $0.peak } }

    func municipality(at point: GeoCoordinate, radiusMeters: Int, key: TomTomAPIKey?) async -> Result<Municipality?, TomTomFailure> {
        state.withLock {
            $0.requests.append(CityRequest(point: point, radiusMeters: radiusMeters, key: key?.rawValue))
            $0.inFlight += 1
            $0.peak = max($0.peak, $0.inFlight)
        }
        await Task.yield()
        let script = state.withLock { state -> Script in
            state.inFlight -= 1
            return state.script
        }
        guard key != nil else { return .failure(.missingAPIKey) }
        return script(point)
    }
}

/// Holds every city request until the test answers it.
final class ControlledCities: NearbyCityFinding {
    struct Pending: Sendable {
        let point: GeoCoordinate
        let continuation: CheckedContinuation<Result<Municipality?, TomTomFailure>, Never>
    }

    private let pending = Mutex<[Pending]>([])
    private let received = Mutex<[GeoCoordinate]>([])

    func municipality(at point: GeoCoordinate, radiusMeters: Int, key: TomTomAPIKey?) async -> Result<Municipality?, TomTomFailure> {
        await withCheckedContinuation { continuation in
            pending.withLock { $0.append(Pending(point: point, continuation: continuation)) }
            received.withLock { $0.append(point) }
        }
    }

    var pendingCount: Int { pending.withLock { $0.count } }
    var totalRequests: Int { received.withLock { $0.count } }
    var receivedPoints: [GeoCoordinate] { received.withLock { $0 } }

    /// A request for exactly `point` is waiting.
    func hasPending(at point: GeoCoordinate) -> Bool { pending.withLock { $0.contains { $0.point == point } } }

    @discardableResult
    func answer(where matches: (GeoCoordinate) -> Bool = { _ in true }, with result: Result<Municipality?, TomTomFailure>) -> Bool {
        let request: Pending? = pending.withLock { list in
            guard let index = list.firstIndex(where: { matches($0.point) }) else { return nil }
            return list.remove(at: index)
        }
        request?.continuation.resume(returning: result)
        return request != nil
    }
}

@MainActor
final class ModelCityDiscoveryTests: XCTestCase {
    private let clock = TestClock(Fixtures.monday7AM)
    private let home = Place.sampleHome.coordinate
    private let mile = AreaFixtures.mile

    // MARK: Fixtures

    private func position(_ bearing: Double, _ miles: Double, from origin: GeoCoordinate? = nil) -> GeoCoordinate {
        AreaFixtures.point(from: origin ?? home, bearing: bearing, meters: miles * mile)
    }

    private func city(_ name: String, _ bearing: Double, _ miles: Double) -> Municipality {
        CityFixtures.municipality(name, position: position(bearing, miles))
    }

    /// What the stub TomTom knows around the sample home: Sacramento at home, and four towns whose probes
    /// find them (north, northwest, east, southeast). Every other probe finds nothing.
    private func sacramentoArea(home: GeoCoordinate) -> ScriptedCities.Script {
        let sacramento = CityFixtures.municipality("Sacramento", position: home)
        let woodland = city("Woodland", 350, 13)
        let davis = city("Davis", 300, 12)
        let elkGrove = city("Elk Grove", 100, 8)
        let galt = city("Galt", 130, 14)
        return { point in
            if ActivityValidator.distance(home, point) < 1_000 { return .success(sacramento) }
            switch CompassSector(bearing: AreaTrafficSummarizer.bearing(from: home, to: point)) {
            case .north: return .success(woodland)
            case .northWest: return .success(davis)
            case .east: return .success(elkGrove)
            case .southEast: return .success(galt)
            default: return .success(nil)
            }
        }
    }

    /// A moderate jam near Davis, a closure near Elk Grove, a major jam near Woodland, a minor one near home.
    private func incidents() -> [TrafficIncident] {
        [
            AreaFixtures.incident("davis-jam", .moderate, at: [position(300, 11)], delay: 480, roads: ["I-80"]),
            AreaFixtures.incident("elk-closure", .undefined, at: [position(100, 9)], roads: ["SR-99"]),
            AreaFixtures.incident("woodland-jam", .major, at: [position(350, 12.5)], delay: 900, roads: ["I-5"]),
            AreaFixtures.incident("near-home", .minor, at: [position(200, 1)])
        ]
    }

    private func newHome() throws -> Place {
        try XCTUnwrap(Place(name: "Apartment", coordinate: Fixtures.coordinate(38.58, -121.49)))
    }

    private func status(_ model: WaitItOutModel) -> AreaTrafficStatus? { model.areaTrafficState.status }

    private func cities(_ model: WaitItOutModel, destination: GeoCoordinate? = nil) -> NearbyCityTraffic? {
        model.nearbyCityTraffic(destination: destination)
    }

    private func waitForRows(_ model: WaitItOutModel, file: StaticString = #filePath, line: UInt = #line) async {
        await expectEventually(file: file, line: line) { self.cities(model).map { $0.discovery != .discovering } ?? false }
    }

    private func standardModel(
        traffic: any AreaTrafficFetching? = nil,
        finder: ScriptedCities? = nil
    ) async -> (WaitItOutModel, FixedTraffic, ScriptedCities) {
        let fixedTraffic = FixedTraffic(.success(incidents()))
        let cityFinder = finder ?? ScriptedCities(sacramentoArea(home: home))
        let model = await makeModel(clock: clock, areaTraffic: traffic ?? fixedTraffic, cityFinder: cityFinder)
        return (model, fixedTraffic, cityFinder)
    }

    // MARK: Success

    func testDiscoveryAsksNineRequestsOneAtATimeAndShowsTheThreeNearestCities() async throws {
        let (model, traffic, finder) = await standardModel()
        await waitForRows(model)
        XCTAssertEqual(finder.requestCount, 9)
        XCTAssertEqual(finder.peakInFlight, 1, "Sequential, so the gate never has to refuse")
        XCTAssertEqual(traffic.requestCount, 1)

        // Home first, then the ring north first, clockwise, each with the 4 km search radius and the key.
        let expected = [home] + CityProbeRing.probes(around: home, radius: .default).map(\.point)
        XCTAssertEqual(finder.requests.map(\.point), expected)
        XCTAssertTrue(finder.requests.allSatisfy { $0.radiusMeters == 4_000 && $0.key == testAPIKey })

        let value = try XCTUnwrap(cities(model))
        XCTAssertEqual(value.discovery, .ready)
        XCTAssertEqual(value.rows.map(\.label), ["Elk Grove, CA", "Davis, CA", "Woodland, CA"], "Nearest first; Galt is fourth; home's own Sacramento is dropped")
        XCTAssertEqual(value.rows.map(\.detail), ["E · 8.0 mi from home", "NW · 12 mi from home", "N · 13 mi from home"])
        XCTAssertEqual(value.rows.map(\.level), [.moderate, .moderate, .heavy])
        XCTAssertEqual(value.rows.map(\.hasClosure), [true, false, false])
        XCTAssertEqual(value.rows.map(\.incidentText), ["SR-99 · Closure reported", "I-80 · 8 min delay", "I-5 · 15 min delay"])
        XCTAssertNil(value.note)
        XCTAssertEqual(value.rows.map(\.kind), [.city, .city, .city])
    }

    func testRowsAndTheHeadlineAgree() async throws {
        let (model, _, _) = await standardModel()
        await waitForRows(model)
        let summary = try XCTUnwrap(status(model)).summary
        let rows = try XCTUnwrap(cities(model)).rows
        XCTAssertEqual(summary.level, .heavy)
        XCTAssertEqual(summary.count, 4)
        XCTAssertEqual(summary.basisText, "Based on the worst of 4 reported incidents within 15 mi")
        XCTAssertTrue(rows.allSatisfy { $0.level <= summary.level })
        XCTAssertEqual(rows.map(\.level).max(), summary.level)
        let counted = Set(summary.incidents.map(\.id))
        XCTAssertTrue(rows.compactMap(\.headline).allSatisfy { counted.contains($0.id) })
        XCTAssertEqual(summary.hasClosure, rows.contains { $0.hasClosure })
    }

    func testTheRouteMarkFollowsTheDestination() async throws {
        let (model, _, _) = await standardModel()
        await waitForRows(model)
        let nearDavis = position(300, 12)
        let rows = try XCTUnwrap(cities(model, destination: AreaFixtures.point(from: nearDavis, bearing: 0, meters: 2 * mile))).rows
        XCTAssertEqual(rows.filter(\.isOnYourRoute).map(\.label), ["Davis, CA"])
        XCTAssertTrue(try XCTUnwrap(cities(model)).rows.allSatisfy { !$0.isOnYourRoute })
    }

    func testFewerThanThreeCitiesAreFilledWithDirectionsAndANote() async throws {
        let elkGrove = city("Elk Grove", 100, 8)
        let finder = ScriptedCities { point in
            CompassSector(bearing: AreaTrafficSummarizer.bearing(from: Place.sampleHome.coordinate, to: point)) == .east ? .success(elkGrove) : .success(nil)
        }
        let (model, _, _) = await standardModel(finder: finder)
        await waitForRows(model)
        let value = try XCTUnwrap(cities(model))
        XCTAssertEqual(value.discovery, .ready)
        XCTAssertEqual(value.rows.map(\.kind), [.city, .direction, .direction])
        XCTAssertEqual(value.rows.first?.label, "Elk Grove, CA")
        XCTAssertEqual(value.rows.dropFirst().map(\.label), ["North of home", "West of home"], "Spread away from the one city, in compass order")
        XCTAssertEqual(value.note, "2 more directions had no named city.")
        XCTAssertEqual(NearbyCityTraffic.missingNote(count: 1), "1 more direction had no named city.")
        XCTAssertEqual(finder.requestCount, 9)
    }

    func testNoCityAtAllShowsDirectionRowsAndIsNotAskedAgain() async throws {
        let finder = ScriptedCities { _ in .success(nil) }
        let (model, traffic, _) = await standardModel(finder: finder)
        await waitForRows(model)
        let value = try XCTUnwrap(cities(model))
        XCTAssertEqual(value.discovery, .ready, "Found nothing is an answer, not a failure")
        XCTAssertEqual(value.rows.map(\.label), ["North of home", "East of home", "South of home"])
        XCTAssertEqual(value.rows.map(\.kind), [.direction, .direction, .direction])
        XCTAssertEqual(value.note, NearbyCityTraffic.noCitiesNote)
        XCTAssertEqual(finder.requestCount, 9)

        clock.advance(by: 11 * 60)
        model.refreshAreaTraffic()
        await expectEventually { traffic.requestCount == 2 }
        await settle()
        model.refreshAreaTraffic(force: true)
        await expectEventually { traffic.requestCount == 3 }
        model.appDidBecomeActive()
        await settle()
        XCTAssertEqual(finder.requestCount, 9, "A finished discovery is never repeated, even on the refresh button")
    }

    func testHomesOwnMunicipalityIsNeverARow() async throws {
        let sacramento = CityFixtures.municipality("Sacramento", position: position(0, 2))
        let finder = ScriptedCities { _ in .success(sacramento) }
        let (model, _, _) = await standardModel(finder: finder)
        await waitForRows(model)
        let value = try XCTUnwrap(cities(model))
        XCTAssertTrue(value.rows.allSatisfy { $0.kind == .direction }, "Every probe and home found the same municipality")
        XCTAssertEqual(value.note, NearbyCityTraffic.noCitiesNote)
    }

    // MARK: Request counts

    func testAPlainTrafficRefreshNeverSpendsCityRequests() async throws {
        let (model, traffic, finder) = await standardModel()
        await waitForRows(model)
        XCTAssertEqual(finder.requestCount, 9)
        XCTAssertEqual(traffic.requestCount, 1)

        for pass in 2...4 {
            clock.advance(by: 11 * 60)
            model.refreshAreaTraffic()
            await expectEventually { traffic.requestCount == pass }
            await settle()
        }
        model.refreshAreaTraffic(force: true)
        await expectEventually { traffic.requestCount == 5 }
        model.appDidBecomeActive()
        await settle()
        XCTAssertEqual(traffic.requestCount, 5)
        XCTAssertEqual(finder.requestCount, 9, "Incident refreshes ask for incidents only")
    }

    func testTheMinuteTickNeverAsksForCities() async throws {
        let finder = ScriptedCities(sacramentoArea(home: home))
        let model = await makeModel(clock: clock, key: nil, areaTraffic: FixedTraffic(.success(incidents())), cityFinder: finder)
        XCTAssertNil(cities(model), "No key, no traffic, no rows")
        XCTAssertTrue(model.saveAPIKey(testAPIKey))
        for _ in 0..<30 {
            clock.advance(by: 60)
            model.tick()
        }
        await settle()
        XCTAssertEqual(finder.requestCount, 0, "Saving a key and ticking asks nothing: the Trip tab asks when shown")
        model.refreshAreaTraffic()
        await expectEventually { finder.requestCount == 9 }
    }

    func testWithoutAKeyNothingIsAsked() async throws {
        let finder = ScriptedCities(sacramentoArea(home: home))
        let model = await makeModel(clock: clock, key: nil, areaTraffic: FixedTraffic(.success(incidents())), cityFinder: finder)
        model.refreshAreaTraffic()
        model.refreshAreaTraffic(force: true)
        model.appDidBecomeActive()
        await settle()
        XCTAssertEqual(finder.requestCount, 0)
        XCTAssertNil(cities(model))
    }

    func testNothingIsAskedBeforeTheSavedSettingsHaveLoaded() async throws {
        let finder = ScriptedCities()
        let clock = self.clock
        let model = WaitItOutModel(dependencies: .init(
            now: { clock.now }, store: InMemoryScheduleStore(), routes: FixedRoutes(.success(Fixtures.estimate(minutes: 25))),
            places: StubPlaces(), keyStore: InMemoryAPIKeyStore(key: testAPIKey),
            areaTraffic: FixedTraffic(.success([])), cityFinder: finder
        ))
        model.refreshAreaTraffic()
        model.refreshAreaTraffic(force: true)
        await settle()
        XCTAssertEqual(finder.requestCount, 0, "Home is not known yet")
    }

    func testOnlyOneDiscoveryRunsAtATime() async throws {
        let cityFinder = ControlledCities()
        let model = await makeModel(clock: clock, areaTraffic: FixedTraffic(.success([])), cityFinder: cityFinder)
        await expectEventually { cityFinder.pendingCount == 1 }
        model.refreshAreaTraffic()
        model.refreshAreaTraffic(force: true)
        model.appDidBecomeActive()
        await settle()
        XCTAssertEqual(cityFinder.totalRequests, 1, "The first request of the one discovery is still out")
        XCTAssertEqual(cities(model)?.discovery, .discovering)
    }

    // MARK: Home, radius, and stale answers

    func testRowsAreEmptyWhileDiscoveringAndTheHeadlineIsUnaffected() async throws {
        let cityFinder = ControlledCities()
        let model = await makeModel(clock: clock, areaTraffic: FixedTraffic(.success(incidents())), cityFinder: cityFinder)
        await expectEventually { self.status(model) != nil }
        let value = try XCTUnwrap(cities(model))
        XCTAssertEqual(value.discovery, .discovering)
        XCTAssertTrue(value.rows.isEmpty)
        XCTAssertNil(value.note)
        XCTAssertEqual(status(model)?.summary.level, .heavy)
    }

    func testRowsNeedTheTrafficAnswerAndAppearWhenItArrivesAfterTheNames() async throws {
        let traffic = ControlledTraffic()
        let finder = ScriptedCities(sacramentoArea(home: home))
        let model = await makeModel(clock: clock, areaTraffic: traffic, cityFinder: finder)
        await expectEventually { finder.requestCount == 9 }
        await settle()
        XCTAssertNil(cities(model), "Nothing to color the rows with yet")
        traffic.answer(with: .success(incidents()))
        await expectEventually { self.cities(model)?.rows.count == 3 }
        XCTAssertEqual(cities(model)?.rows.first?.label, "Elk Grove, CA")
    }

    func testChangingHomeDiscoversAgainAndAnOldDiscoveryNeverLandsOnTheNewHome() async throws {
        let cityFinder = ControlledCities()
        let model = await makeModel(clock: clock, areaTraffic: FixedTraffic(.success(incidents())), cityFinder: cityFinder)
        await expectEventually { cityFinder.pendingCount == 1 }
        let oldHome = home
        let apartment = try newHome()

        model.setPlace(apartment, for: .home)
        await expectEventually { cityFinder.pendingCount == 2 }
        await expectEventually { self.status(model) != nil }
        XCTAssertEqual(cityFinder.receivedPoints.last, apartment.coordinate, "The new home starts its own discovery with home itself")

        // Finish the old home's nine requests with a city: it must not appear for the new home.
        let oldPoints = [oldHome] + CityProbeRing.probes(around: oldHome, radius: .default).map(\.point)
        let late = city("Oldtown", 90, 5)
        for point in oldPoints {
            await expectEventually { cityFinder.hasPending(at: point) }
            cityFinder.answer(where: { $0 == point }, with: .success(late))
        }
        await settle()
        XCTAssertEqual(cities(model)?.discovery, .discovering, "The new home is still being discovered")
        XCTAssertTrue(cities(model)?.rows.isEmpty ?? false)
        XCTAssertEqual(model.areaTrafficKey.home, apartment.coordinate)

        // Back to the old home: its finished discovery is still there, nothing is asked.
        let before = cityFinder.totalRequests
        model.setPlace(.sampleHome, for: .home)
        await settle()
        XCTAssertEqual(cityFinder.totalRequests, before)
        XCTAssertEqual(cities(model)?.discovery, .ready)
    }

    func testChangingTheRadiusDiscoversAgainWithASmallerRingAndComingBackAsksNothing() async throws {
        let (model, _, finder) = await standardModel()
        await waitForRows(model)
        XCTAssertEqual(finder.requestCount, 9)

        model.setTrafficRadius(.ten)
        await expectEventually { finder.requestCount == 18 }
        await expectEventually { self.cities(model)?.discovery == .ready }
        let ring = finder.requests.suffix(9).dropFirst().map(\.point)
        XCTAssertEqual(Array(ring), CityProbeRing.probes(around: home, radius: .ten).map(\.point))
        for point in ring {
            XCTAssertEqual(ActivityValidator.distance(home, point), 6 * mile, accuracy: 1, "Six miles for a 10 mile radius")
        }
        // Davis, Woodland, and Galt sit beyond 10 miles, so each is placed at its probe point, 6 miles out: they
        // now outrank Elk Grove (8 miles), and ties go by name.
        let rows = try XCTUnwrap(cities(model)).rows
        XCTAssertEqual(rows.map(\.label), ["Davis, CA", "Galt, CA", "Woodland, CA"])
        XCTAssertTrue(rows.allSatisfy { $0.distanceMeters <= TrafficRadius.ten.meters })

        model.setTrafficRadius(.default)
        await settle()
        XCTAssertEqual(finder.requestCount, 18, "Each (home, radius) is discovered once per run")
        XCTAssertEqual(cities(model)?.rows.map(\.label), ["Elk Grove, CA", "Davis, CA", "Woodland, CA"])
    }

    func testAStrayAnswerWithAnOldTokenChangesNothing() async throws {
        let (model, _, _) = await standardModel()
        await waitForRows(model)
        let before = cities(model)
        let intruder = CityFixtures.result(found: [(.south, CityFixtures.municipality("Intruder", bearing: 180, miles: 2))])
        model.finishCityDiscovery(model.areaTrafficKey, token: UUID(), result: .success(intruder))
        model.finishCityDiscovery(model.areaTrafficKey, token: UUID(), result: .failure(.offline))
        XCTAssertEqual(cities(model), before)
    }

    // MARK: Failures

    func testAFailedDiscoveryKeepsTheTrafficHeadlineAndShowsDirectionsWithANote() async throws {
        let finder = ScriptedCities { _ in .failure(.offline) }
        let (model, traffic, _) = await standardModel(finder: finder)
        await waitForRows(model)
        XCTAssertEqual(finder.requestCount, 1, "The first failure ends the nine")

        let value = try XCTUnwrap(cities(model))
        XCTAssertEqual(value.discovery, .unavailable(.offline))
        XCTAssertEqual(value.rows.map(\.kind), [.direction, .direction, .direction])
        XCTAssertEqual(value.note, "City names unavailable (you are offline). Showing directions instead.")
        let ready = try XCTUnwrap(status(model))
        XCTAssertEqual(ready.summary.level, .heavy, "Incidents are ready while names are missing")
        XCTAssertNil(ready.issue)
        XCTAssertFalse(ready.isOutOfDate)
        XCTAssertEqual(traffic.requestCount, 1)
        XCTAssertEqual(model.areaTrafficState.status?.summary.count, 4)
        // The compass rows still color from the same incidents: the major jam near Woodland is about 4 miles
        // from the probe 9 miles north of home.
        XCTAssertEqual(value.rows.first?.label, "North of home")
        XCTAssertEqual(value.rows.first?.level, .heavy)
    }

    func testEachFailureBecomesAnExplicitIssue() async throws {
        let cases: [(TomTomFailure, CityDiscoveryIssue)] = [
            (.invalidAPIKey, .invalidKey),
            (.notPermitted, .invalidKey),
            (.rateLimited, .rateLimited),
            (.offline, .offline),
            (.timedOut, .timedOut),
            (.serviceUnavailable(status: 503), .serviceUnavailable),
            (.unexpectedResponse, .unreadableAnswer),
            (.invalidRequest(code: "BadRequest"), .rejected)
        ]
        for (failure, issue) in cases {
            let finder = ScriptedCities { _ in .failure(failure) }
            let (model, _, _) = await standardModel(finder: finder)
            await expectEventually("\(failure)") { self.cities(model)?.discovery == .unavailable(issue) }
            XCTAssertEqual(cities(model)?.rows.count, 3)
        }
    }

    func testTheDefaultFinderAnswersUnavailableWithoutBreakingTraffic() async throws {
        let model = await makeModel(clock: clock, areaTraffic: FixedTraffic(.success(incidents())))
        await expectEventually { self.cities(model)?.discovery == .unavailable(.serviceUnavailable) }
        XCTAssertEqual(status(model)?.summary.level, .heavy)
        XCTAssertEqual(cities(model)?.rows.count, 3)
    }

    func testAFailureIsRetriedOnlyByTheRefreshButton() async throws {
        let finder = ScriptedCities { _ in .failure(.timedOut) }
        let (model, traffic, _) = await standardModel(finder: finder)
        await waitForRows(model)
        XCTAssertEqual(finder.requestCount, 1)

        // Time passes, the tab appears again, the app returns to the foreground, ticks run: no new city request.
        for _ in 0..<3 {
            clock.advance(by: 11 * 60)
            model.tick()
            model.refreshAreaTraffic()
            model.appDidBecomeActive()
            await settle()
        }
        XCTAssertEqual(finder.requestCount, 1)
        XCTAssertGreaterThan(traffic.requestCount, 1, "Incidents were refreshed meanwhile")
        XCTAssertEqual(cities(model)?.discovery, .unavailable(.timedOut))

        finder.set(sacramentoArea(home: home))
        model.refreshAreaTraffic(force: true)
        await expectEventually { self.cities(model)?.discovery == .ready }
        XCTAssertEqual(finder.requestCount, 1 + 9)
        XCTAssertEqual(cities(model)?.rows.map(\.kind), [.city, .city, .city])
        XCTAssertNil(cities(model)?.note)
    }

    func testARateLimitStopsTheSequencePausesEverythingAndRecoversAfterTheCooldown() async throws {
        let calls = Mutex(0)
        let finder = ScriptedCities { _ in
            let count = calls.withLock { value -> Int in
                value += 1
                return value
            }
            return count == 4 ? .failure(.rateLimited) : .success(nil)
        }
        let (model, traffic, _) = await standardModel(finder: finder)
        await waitForRows(model)
        XCTAssertEqual(finder.requestCount, 4, "Nothing more is sent after a 429")
        XCTAssertEqual(cities(model)?.discovery, .unavailable(.rateLimited))
        XCTAssertEqual(cities(model)?.note, CityDiscoveryIssue.rateLimited.note)

        clock.advance(by: 20)
        model.refreshAreaTraffic(force: true)
        await settle()
        XCTAssertEqual(finder.requestCount, 4, "No request during the cooldown, forced or not")
        let incidentRequests = traffic.requestCount

        clock.advance(by: 61)
        model.refreshAreaTraffic(force: true)
        await expectEventually { self.cities(model)?.discovery == .ready }
        XCTAssertEqual(finder.requestCount, 4 + 9)
        XCTAssertGreaterThan(traffic.requestCount, incidentRequests)
    }

    func testACancelledDiscoveryLeavesNoIssueAndCanStartAgain() async throws {
        let finder = ScriptedCities { _ in .failure(.cancelled) }
        let (model, _, _) = await standardModel(finder: finder)
        await expectEventually { finder.requestCount == 1 }
        await settle()
        XCTAssertEqual(cities(model)?.discovery, .discovering)
        finder.set(sacramentoArea(home: home))
        model.refreshAreaTraffic()
        await expectEventually { self.cities(model)?.discovery == .ready }
        XCTAssertEqual(finder.requestCount, 1 + 9, "A cancelled try is not a failure, so a plain refresh asks again")
    }

    // MARK: Key changes

    func testANewKeyForgetsAKeyProblemAndTheNextRefreshAsksAgain() async throws {
        let finder = ScriptedCities { _ in .failure(.invalidAPIKey) }
        let (model, _, _) = await standardModel(finder: finder)
        await waitForRows(model)
        XCTAssertEqual(cities(model)?.discovery, .unavailable(.invalidKey))
        finder.set(sacramentoArea(home: home))
        XCTAssertTrue(model.saveAPIKey("AnotherKey0000000000000000000wxyz"))
        XCTAssertEqual(cities(model)?.discovery, .discovering)
        model.refreshAreaTraffic()
        await expectEventually { self.cities(model)?.discovery == .ready }
        XCTAssertEqual(finder.requests.last?.key, "AnotherKey0000000000000000000wxyz")
    }

    func testRemovingTheKeyForgetsEverythingAndIgnoresALateDiscovery() async throws {
        let cityFinder = ControlledCities()
        let model = await makeModel(clock: clock, areaTraffic: FixedTraffic(.success(incidents())), cityFinder: cityFinder)
        await expectEventually { cityFinder.pendingCount == 1 }
        model.removeAPIKey()
        XCTAssertNil(cities(model))
        XCTAssertTrue(model.cityDiscoveryEntries.isEmpty)
        cityFinder.answer(with: .success(nil))
        await settle()
        XCTAssertTrue(model.cityDiscoveryEntries.isEmpty, "An answer to a discovery begun before the key was removed never lands")
        XCTAssertEqual(cityFinder.totalRequests, 1, "The dropped discovery sends none of its remaining requests")
    }

    // MARK: Memory only

    func testCityNamesAreNeverWrittenToTheStore() async throws {
        let store = InMemoryScheduleStore()
        let finder = ScriptedCities(sacramentoArea(home: home))
        let model = await makeModel(clock: clock, store: store, areaTraffic: FixedTraffic(.success(incidents())), cityFinder: finder)
        await waitForRows(model)
        await model.flushPendingWrites()
        XCTAssertEqual(store.preferenceWriteCount, 0)
        XCTAssertEqual(store.activityWriteCount, 0)
        model.setTrafficRadius(.ten)
        await model.flushPendingWrites()
        let encoded = String(decoding: try JSONEncoder().encode(store.storedPreferences), as: UTF8.self)
        XCTAssertFalse(encoded.contains("Davis"))
        XCTAssertFalse(encoded.contains("Woodland"))
    }
}
