import Observation
import XCTest
@testable import WaitItOutUX

/// Route provider that answers a route with a traffic reading from a closure and records what
/// was asked.
actor ScriptedTrafficRouteProvider: RouteProviding {
    typealias Responder = @Sendable (GeoCoordinate, GeoCoordinate) throws -> RouteAnswer

    private var responder: Responder
    private(set) var requests: [RoutePair] = []

    init(responder: @escaping Responder) {
        self.responder = responder
    }

    func setResponder(_ responder: @escaping Responder) {
        self.responder = responder
    }

    func requestCount() -> Int {
        requests.count
    }

    func route(from origin: GeoCoordinate, to destination: GeoCoordinate) async throws -> RouteGeometry {
        try await routeAnswer(from: origin, to: destination).geometry
    }

    func routeAnswer(from origin: GeoCoordinate, to destination: GeoCoordinate) async throws -> RouteAnswer {
        requests.append(RoutePair(origin: origin, destination: destination))
        return try responder(origin, destination)
    }
}

/// Set from an observation callback, read on the main actor.
private final class ChangeFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var changed = false

    func set() {
        lock.lock()
        changed = true
        lock.unlock()
    }

    var value: Bool {
        lock.lock()
        defer { lock.unlock() }
        return changed
    }
}

/// The traffic reading that comes with the Map's route. It is published apart from the route,
/// so a new reading never republishes identical geometry; it is cleared with the route; and the
/// Map's minute tick asks again once it is older than `TrafficReading.lifetime`.
///
/// Fixture clock: Mon 2026-10-26 07:00 PDT.
@MainActor
final class WaitItOutModelTrafficTests: XCTestCase {
    private let start = TestFixtures.date(2026, 10, 26, 7, 0)

    private func idleBackend() -> ScriptedCommuteEstimator {
        ScriptedCommuteEstimator { _ in .unavailable(message: "No trips in this test.") }
    }

    nonisolated private static func reading(_ level: TrafficLevel, at checkedAt: Date) -> TrafficReading {
        TrafficReading(level: level, liveMinutes: level == .heavy ? 50 : 32, freeFlowMinutes: 30, checkedAt: checkedAt, isFixture: false)
    }

    nonisolated private static func answer(_ level: TrafficLevel?, at checkedAt: Date, geometry: RouteGeometry = TestBackend.route()) -> RouteAnswer {
        RouteAnswer(geometry: geometry, traffic: level.map { reading($0, at: checkedAt) })
    }

    private func liveModel(clock: ManualWallClock, routes: ScriptedTrafficRouteProvider) async -> WaitItOutModel {
        let model = TestBackend.makeLiveModel(clock: clock, liveEstimator: idleBackend(), routeProvider: routes)
        await model.loadPreferences()
        await model.waitForRoute()
        return model
    }

    func testTheReadingArrivesWithTheRouteAndIsPublishedApart() async throws {
        let start = self.start
        let clock = ManualWallClock(start)
        let checked = start
        let routes = ScriptedTrafficRouteProvider { _, _ in Self.answer(.moderate, at: checked) }
        let model = await liveModel(clock: clock, routes: routes)
        XCTAssertEqual(model.routeState, .route(TestBackend.route()))
        XCTAssertEqual(model.routeTraffic, Self.reading(.moderate, at: checked))
        XCTAssertEqual(model.routeTrafficReceivedAt, start, "Received on the device clock")
    }

    func testAChangedReadingDoesNotRepublishIdenticalGeometry() async throws {
        let start = self.start
        let clock = ManualWallClock(start)
        let routes = ScriptedTrafficRouteProvider { _, _ in Self.answer(.light, at: start) }
        let model = await liveModel(clock: clock, routes: routes)
        XCTAssertEqual(model.routeTraffic?.level, .light)

        let later = start.addingTimeInterval(TrafficReading.lifetime)
        await routes.setResponder { _, _ in Self.answer(.heavy, at: later) }
        let routeChanged = ChangeFlag()
        let trafficChanged = ChangeFlag()
        withObservationTracking {
            _ = model.routeState
        } onChange: {
            routeChanged.set()
        }
        withObservationTracking {
            _ = model.routeTraffic
        } onChange: {
            trafficChanged.set()
        }

        clock.set(later)
        model.refreshTrafficIfDue(at: later)
        XCTAssertEqual(model.routeState, .route(TestBackend.route()), "The route stays on screen while it is asked again")
        await model.waitForRoute()
        let count = await routes.requestCount()
        XCTAssertEqual(count, 2)
        XCTAssertEqual(model.routeTraffic?.level, .heavy)
        XCTAssertEqual(model.routeTrafficReceivedAt, later)
        XCTAssertTrue(trafficChanged.value)
        XCTAssertFalse(routeChanged.value, "Identical geometry is not republished, so the camera does not refit")
    }

    func testATrafficReaskWithDifferentGeometryUpdatesOnlyTheReading() async throws {
        let start = self.start
        let clock = ManualWallClock(start)
        let routes = ScriptedTrafficRouteProvider { _, _ in Self.answer(.light, at: start) }
        let model = await liveModel(clock: clock, routes: routes)
        let shown = RouteState.route(TestBackend.route())
        XCTAssertEqual(model.routeState, shown)

        // TomTom picked another path: different points and distance.
        let later = start.addingTimeInterval(TrafficReading.lifetime)
        let otherPath = TestBackend.route(miles: 13.1, bend: 38.62)
        XCTAssertNotEqual(otherPath, TestBackend.route())
        await routes.setResponder { _, _ in Self.answer(.heavy, at: later, geometry: otherPath) }
        let routeChanged = ChangeFlag()
        withObservationTracking {
            _ = model.routeState
        } onChange: {
            routeChanged.set()
        }

        clock.set(later)
        model.refreshTrafficIfDue(at: later)
        await model.waitForRoute()
        let count = await routes.requestCount()
        XCTAssertEqual(count, 2)
        XCTAssertEqual(model.routeState, shown, "The route on screen is kept, so the camera does not refit")
        XCTAssertFalse(routeChanged.value, "routeState is not written at all")
        XCTAssertEqual(model.routeTraffic, Self.reading(.heavy, at: later))
        XCTAssertEqual(model.routeTrafficReceivedAt, later)
    }

    func testAFallbackAnswerToATrafficReaskKeepsTheRouteAndTurnsNeutral() async throws {
        let start = self.start
        let clock = ManualWallClock(start)
        let routes = ScriptedTrafficRouteProvider { _, _ in Self.answer(.moderate, at: start) }
        let model = await liveModel(clock: clock, routes: routes)
        let shown = RouteState.route(TestBackend.route())

        let fallback = RouteGeometry(
            points: [CommutePlaces.sample.home.coordinate, CommutePlaces.sample.campus.coordinate],
            distanceMiles: 11.8,
            sourceLabel: "OSRM",
            isFallback: true,
            isFixture: false
        )
        await routes.setResponder { _, _ in RouteAnswer(geometry: fallback, traffic: nil) }
        let later = start.addingTimeInterval(TrafficReading.lifetime)
        clock.set(later)
        model.refreshTrafficIfDue(at: later)
        await model.waitForRoute()
        XCTAssertEqual(model.routeState, shown, "A fallback answer never replaces the route on screen")
        XCTAssertNil(model.routeTraffic)
        XCTAssertEqual(model.routeTrafficReceivedAt, later)
        let status = TrafficStatus.make(reading: model.routeTraffic, receivedAt: model.routeTrafficReceivedAt, now: later, usesLiveBackend: true, routeState: model.routeState, timeText: { _ in "" })
        XCTAssertNil(status.level)
        XCTAssertEqual(status.neutralReason, .notReported)
    }

    func testAnAnswerWithNoDrivingRouteIsAFailedReaskWhileARouteIsOnHand() async throws {
        let start = self.start
        let clock = ManualWallClock(start)
        let routes = ScriptedTrafficRouteProvider { _, _ in Self.answer(.light, at: start) }
        let model = await liveModel(clock: clock, routes: routes)
        XCTAssertNotNil(model.radarTracking.snapshot?.route)

        // Zero miles: no driving route. It is not taken as the route the radar shows.
        let noRoute = RouteGeometry(
            points: [CommutePlaces.sample.home.coordinate, CommutePlaces.sample.campus.coordinate],
            distanceMiles: 0,
            sourceLabel: "OSRM",
            isFallback: false,
            isFixture: false
        )
        await routes.setResponder { _, _ in Self.answer(.moderate, at: start, geometry: noRoute) }
        let later = start.addingTimeInterval(TrafficReading.lifetime)
        clock.set(later)
        model.refreshTrafficIfDue(at: later)
        await model.waitForRoute()

        XCTAssertNotNil(model.radarTracking.snapshot?.route, "The route on hand stays on the radar")
        XCTAssertEqual(model.routeState, .route(TestBackend.route()))
        XCTAssertEqual(model.routeTraffic?.level, .light, "The traffic on hand is not replaced by the unusable answer")
    }

    func testTrafficReasksDoNotPostponeTheRoutesOwnLifetime() async throws {
        let start = self.start
        let clock = ManualWallClock(start)
        let routes = ScriptedTrafficRouteProvider { _, _ in Self.answer(.light, at: start) }
        let model = await liveModel(clock: clock, routes: routes)
        let newer = TestBackend.route(miles: 13.1, bend: 38.62)
        await routes.setResponder { _, _ in Self.answer(.moderate, at: start, geometry: newer) }

        for minutes in [10.0, 20.0] {
            clock.set(start.addingTimeInterval(minutes * 60))
            model.refreshTrafficIfDue(at: clock.now())
            await model.waitForRoute()
        }
        var count = await routes.requestCount()
        XCTAssertEqual(count, 3)
        XCTAssertEqual(model.routeState, .route(TestBackend.route()))

        // The route arrived 30 minutes ago; the traffic re-asks did not make it younger.
        clock.set(start.addingTimeInterval(WaitItOutModel.routeLifetime))
        model.refreshRouteOnForeground()
        await model.waitForRoute()
        count = await routes.requestCount()
        XCTAssertEqual(count, 4)
        XCTAssertEqual(model.routeState, .route(newer), "The foreground refresh still replaces the route")
    }

    func testAStrayNotFoundOnARouteOnScreenIsNotRepeatedOnEveryReturn() async throws {
        let start = self.start
        let clock = ManualWallClock(start)
        let routes = ScriptedTrafficRouteProvider { _, _ in Self.answer(.light, at: start) }
        let model = await liveModel(clock: clock, routes: routes)
        XCTAssertEqual(model.routeState, .route(TestBackend.route()))
        await routes.setResponder { _, _ in throw RouteProviderFailure.notSupported }

        // The route's lifetime passes; the return to the app asks, and the server says "not found".
        clock.set(start.addingTimeInterval(WaitItOutModel.routeLifetime))
        model.refreshRouteOnForeground()
        await model.waitForRoute()
        var count = await routes.requestCount()
        XCTAssertEqual(count, 2)
        XCTAssertEqual(model.routeState, .route(TestBackend.route()), "The route on screen is kept")

        // Returning again at once, or a minute later, does not ask again.
        model.refreshRouteOnForeground()
        clock.advance(by: 60)
        model.refreshRouteOnForeground()
        await model.waitForRoute()
        count = await routes.requestCount()
        XCTAssertEqual(count, 2, "A stray not-found waits one route lifetime before the next foreground ask")

        // After a full lifetime from the not-found, the foreground asks again.
        clock.advance(by: WaitItOutModel.routeLifetime)
        model.refreshRouteOnForeground()
        await model.waitForRoute()
        count = await routes.requestCount()
        XCTAssertEqual(count, 3)
    }

    func testAForegroundRefreshReplacesARunningTrafficReask() async throws {
        let start = self.start
        let clock = ManualWallClock(start)
        let routes = ScriptedTrafficRouteProvider { _, _ in Self.answer(.light, at: start) }
        let model = await liveModel(clock: clock, routes: routes)
        let newer = TestBackend.route(miles: 13.1, bend: 38.62)
        await routes.setResponder { _, _ in Self.answer(.heavy, at: start, geometry: newer) }

        // The app returns after the route's lifetime on the same minute the traffic tick fires.
        clock.set(start.addingTimeInterval(WaitItOutModel.routeLifetime))
        model.refreshTrafficIfDue(at: clock.now())
        model.refreshRouteOnForeground()
        await model.waitForRoute()
        XCTAssertEqual(model.routeState, .route(newer), "The foreground's route request is not dropped behind the traffic re-ask")
        XCTAssertEqual(model.routeTraffic?.level, .heavy)

        // A traffic re-ask never replaces a running route request.
        await routes.setResponder { _, _ in Self.answer(.moderate, at: start) }
        clock.advance(by: WaitItOutModel.routeLifetime)
        model.refreshRouteOnForeground()
        model.refreshTrafficIfDue(at: clock.now())
        await model.waitForRoute()
        XCTAssertEqual(model.routeState, .route(TestBackend.route()))
    }

    func testANonTransientReaskFailureIsNotRetriedByTheTick() async throws {
        let start = self.start
        let clock = ManualWallClock(start)
        let routes = ScriptedTrafficRouteProvider { _, _ in Self.answer(.heavy, at: start) }
        let model = await liveModel(clock: clock, routes: routes)
        await routes.setResponder { _, _ in throw CommuteProviderFailure(.invalidResponse) }

        let due = start.addingTimeInterval(TrafficReading.lifetime)
        clock.set(due)
        model.refreshTrafficIfDue(at: due)
        await model.waitForRoute()
        var count = await routes.requestCount()
        XCTAssertEqual(count, 2)
        XCTAssertEqual(model.routeState, .route(TestBackend.route()))

        for later in [60.0, TrafficReading.lifetime, 3_600] {
            clock.set(due.addingTimeInterval(later))
            model.refreshTrafficIfDue(at: clock.now())
            await model.waitForRoute()
        }
        count = await routes.requestCount()
        XCTAssertEqual(count, 2, "A failure that cannot clear on its own waits for a trigger")
    }

    func testTheTickAsksAgainOnlyOnceTheReadingIsOlderThanItsLifetime() async throws {
        let start = self.start
        let clock = ManualWallClock(start)
        let routes = ScriptedTrafficRouteProvider { _, _ in Self.answer(.moderate, at: start) }
        let model = await liveModel(clock: clock, routes: routes)
        var count = await routes.requestCount()
        XCTAssertEqual(count, 1)

        for minute in 1...9 {
            clock.set(start.addingTimeInterval(TimeInterval(minute) * 60))
            model.refreshTrafficIfDue(at: clock.now())
            await model.waitForRoute()
        }
        clock.set(start.addingTimeInterval(TrafficReading.lifetime - 1))
        model.refreshTrafficIfDue(at: clock.now())
        await model.waitForRoute()
        count = await routes.requestCount()
        XCTAssertEqual(count, 1, "Still current")

        clock.set(start.addingTimeInterval(TrafficReading.lifetime))
        model.refreshTrafficIfDue(at: clock.now())
        // A request is running: a second tick asks nothing more.
        model.refreshTrafficIfDue(at: clock.now())
        await model.waitForRoute()
        count = await routes.requestCount()
        XCTAssertEqual(count, 2, "Asked once at the lifetime")

        // The new reading starts its own lifetime.
        clock.advance(by: 60)
        model.refreshTrafficIfDue(at: clock.now())
        await model.waitForRoute()
        count = await routes.requestCount()
        XCTAssertEqual(count, 2)
    }

    func testANullReadingIsAskedAgainOnTheSameCadence() async throws {
        let start = self.start
        let clock = ManualWallClock(start)
        let routes = ScriptedTrafficRouteProvider { _, _ in Self.answer(nil, at: start) }
        let model = await liveModel(clock: clock, routes: routes)
        XCTAssertNil(model.routeTraffic)
        XCTAssertEqual(model.routeTrafficReceivedAt, start)
        clock.advance(by: 60)
        model.refreshTrafficIfDue(at: clock.now())
        await model.waitForRoute()
        var count = await routes.requestCount()
        XCTAssertEqual(count, 1, "Not every tick")
        clock.set(start.addingTimeInterval(TrafficReading.lifetime))
        model.refreshTrafficIfDue(at: clock.now())
        await model.waitForRoute()
        count = await routes.requestCount()
        XCTAssertEqual(count, 2)
    }

    func testAFailedReaskKeepsTheRouteAndWaitsForTheBackoff() async throws {
        let start = self.start
        let clock = ManualWallClock(start)
        let routes = ScriptedTrafficRouteProvider { _, _ in Self.answer(.heavy, at: start) }
        let model = await liveModel(clock: clock, routes: routes)
        await routes.setResponder { _, _ in throw CommuteProviderFailure(.offline) }

        let due = start.addingTimeInterval(TrafficReading.lifetime)
        clock.set(due)
        model.refreshTrafficIfDue(at: due)
        await model.waitForRoute()
        var count = await routes.requestCount()
        XCTAssertEqual(count, 2)
        XCTAssertEqual(model.routeState, .route(TestBackend.route()), "The route already shown stays")
        XCTAssertEqual(model.routeTrafficReceivedAt, start, "The old reading is kept and has expired")
        let status = TrafficStatus.make(reading: model.routeTraffic, receivedAt: model.routeTrafficReceivedAt, now: due, usesLiveBackend: true, routeState: model.routeState, timeText: { _ in "" })
        XCTAssertNil(status.level, "An expired reading is neutral")

        clock.set(due.addingTimeInterval(59))
        model.refreshTrafficIfDue(at: clock.now())
        await model.waitForRoute()
        count = await routes.requestCount()
        XCTAssertEqual(count, 2, "Not every tick after a failure")
        clock.set(due.addingTimeInterval(60))
        model.refreshTrafficIfDue(at: clock.now())
        await model.waitForRoute()
        count = await routes.requestCount()
        XCTAssertEqual(count, 3)
    }

    func testNothingIsAskedWithoutARouteOrInTheDemo() async throws {
        let start = self.start
        let clock = ManualWallClock(start)
        let routes = ScriptedTrafficRouteProvider { _, _ in throw CommuteProviderFailure(.invalidResponse) }
        let model = await liveModel(clock: clock, routes: routes)
        XCTAssertEqual(model.routeState, .unavailable)
        clock.advance(by: 3_600)
        model.refreshTrafficIfDue(at: clock.now())
        await model.waitForRoute()
        var count = await routes.requestCount()
        XCTAssertEqual(count, 1, "No route on screen: the traffic tick asks nothing")

        let demoRoutes = ScriptedTrafficRouteProvider { _, _ in Self.answer(.light, at: start) }
        let store = InMemoryPreferencesStore(initial: UserPreferences(dataMode: .demo))
        let demo = TestBackend.makeLiveModel(clock: clock, liveEstimator: idleBackend(), routeProvider: demoRoutes, store: store)
        await demo.loadPreferences()
        clock.advance(by: 3_600)
        demo.refreshTrafficIfDue(at: clock.now())
        await demo.waitForRoute()
        count = await demoRoutes.requestCount()
        XCTAssertEqual(count, 0, "The demo never asks the backend")
        XCTAssertNil(demo.routeTraffic)
        let status = TrafficStatus.make(reading: demo.routeTraffic, receivedAt: demo.routeTrafficReceivedAt, now: clock.now(), usesLiveBackend: demo.usesLiveBackend, routeState: demo.routeState, timeText: { _ in "" })
        XCTAssertEqual(status.neutralReason, .demo)
    }

    func testTheReadingIsClearedWhenTheDataModeOrServerChanges() async throws {
        let start = self.start
        let clock = ManualWallClock(start)
        let routes = ScriptedTrafficRouteProvider { _, _ in Self.answer(.moderate, at: start) }
        let model = await liveModel(clock: clock, routes: routes)
        XCTAssertNotNil(model.routeTraffic)

        model.setDataMode(.demo)
        XCTAssertNil(model.routeTraffic)
        XCTAssertNil(model.routeTrafficReceivedAt)

        model.setDataMode(.live)
        XCTAssertNil(model.routeTraffic, "Nothing until the new answer arrives")
        await model.waitForRoute()
        XCTAssertNotNil(model.routeTraffic)

        XCTAssertNil(model.applyBackendAddress("https://newer.example"))
        XCTAssertNil(model.routeTraffic, "Another server's reading is never shown")
        XCTAssertNil(model.routeTrafficReceivedAt)
        await model.waitForRoute()
        XCTAssertEqual(model.routeTraffic?.level, .moderate)
    }

    func testTheReadingIsClearedWhenThePlacesChange() async throws {
        let start = self.start
        let clock = ManualWallClock(start)
        let routes = ScriptedTrafficRouteProvider { origin, destination in
            Self.answer(.heavy, at: start, geometry: RouteGeometry(points: [origin, destination], distanceMiles: 10, sourceLabel: "TomTom", isFallback: false, isFixture: false))
        }
        let model = await liveModel(clock: clock, routes: routes)
        XCTAssertEqual(model.routeTraffic?.level, .heavy)

        let newHome = try CommutePlace(name: "New home", coordinate: GeoCoordinate(latitude: 38.45, longitude: -121.39))
        model.setPlace(newHome, for: .home)
        XCTAssertEqual(model.routeState, .loading)
        XCTAssertNil(model.routeTraffic, "A reading for the old places is never shown between the new pins")
        XCTAssertNil(model.routeTrafficReceivedAt)
        await model.waitForRoute()
        XCTAssertEqual(model.routeTraffic?.level, .heavy)
    }
}
