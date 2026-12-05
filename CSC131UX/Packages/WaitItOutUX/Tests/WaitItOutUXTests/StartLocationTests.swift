import XCTest
@testable import WaitItOutUX

/// The trip's start at the device's current location (`WaitItOutModel+StartLocation`): the
/// first accurate fix becomes the start and the route is asked from it, small moves leave it
/// alone, a picked place turns it off, "Current Location" turns it on again, and a trip pins
/// its start once from its own first fix.
///
/// No network is used. Fixture clock: Mon 2026-10-26 07:00 PDT.
@MainActor
final class StartLocationTests: XCTestCase {
    private let start = TestFixtures.date(2026, 10, 26, 7, 0)
    /// Where the device is in these tests: well away from the sample home.
    private let here = GeoCoordinate(latitude: 38.5816, longitude: -121.4944)

    private func routes() -> ScriptedTrafficRouteProvider {
        let start = self.start
        return ScriptedTrafficRouteProvider { _, _ in
            RadarModelFixtures.answer(RadarModelFixtures.congestion(checkedAt: start))
        }
    }

    private func makeModel(
        clock: ManualWallClock,
        routes: ScriptedTrafficRouteProvider,
        startLocator: ScriptedVehicleLocator?,
        radarLocator: ScriptedVehicleLocator? = nil,
        store: any PreferencesStoring = InMemoryPreferencesStore(),
        estimator: ScriptedCommuteEstimator? = nil,
        activities: [Activity] = []
    ) async -> WaitItOutModel {
        let model = WaitItOutModel(
            clock: clock,
            preferencesStore: store,
            activityRepository: ScriptedActivityRepository(initial: activities),
            weekCalculator: WeekCalculator(timeZone: TestFixtures.pacific, locale: TestFixtures.enUS),
            sampleCampus: .demoCampus,
            prototypeInfo: PrototypeInfo(appName: "Test", version: "1", build: "1"),
            liveBackend: LiveBackend(
                commuteEstimator: estimator ?? ScriptedCommuteEstimator { _ in .unavailable(message: "No trips in this test.") },
                routeProvider: routes,
                configuration: BackendConfiguration(defaultBaseURL: TestBackend.baseURL),
                vehicleLocator: radarLocator ?? ScriptedVehicleLocator(),
                startLocator: startLocator
            )
        )
        await model.loadPreferences()
        if !activities.isEmpty {
            await model.loadActivities()
            await model.waitForDepartures()
        }
        await model.waitForRoute()
        return model
    }

    /// A class at 9:00 AM the fixture morning, arriving by 8:15.
    private func morningClass() -> Activity {
        TestFixtures.activity(title: "Class", start: TestFixtures.date(2026, 10, 26, 9, 0))
    }

    private func occurrenceID(_ activity: Activity) -> OccurrenceID {
        OccurrenceID(activityID: activity.id, date: LocalDate.of(activity.start, in: TestFixtures.pacific))
    }

    private func fix(_ coordinate: GeoCoordinate, accuracy: Double = 10) -> VehicleFix {
        VehicleFix(coordinate: coordinate, horizontalAccuracyMeters: accuracy, timestamp: start)
    }

    // MARK: Before a position is known

    func testTheStartFollowsTheDeviceByDefaultAndNothingIsAskedFromTheSampleHome() async {
        let routes = routes()
        let model = await makeModel(clock: ManualWallClock(start), routes: routes, startLocator: ScriptedVehicleLocator())

        XCTAssertTrue(model.preferences.startsAtCurrentLocation)
        XCTAssertTrue(model.usesCurrentLocationStart)
        XCTAssertTrue(model.isStartPending)
        XCTAssertEqual(model.startLocationStatus, .locating)
        XCTAssertEqual(model.routeState, .schematic, "No route is asked from the sample home")
        let count = await routes.requestCount()
        XCTAssertEqual(count, 0)
        XCTAssertEqual(MapTripBarText.startName(status: model.startLocationStatus, savedName: model.places.home.name), "Finding your location\u{2026}")
    }

    func testWithoutAStartLocatorTheStartStaysTheSavedPlace() async {
        let model = await makeModel(clock: ManualWallClock(start), routes: routes(), startLocator: nil)
        XCTAssertFalse(model.canLocateStart)
        XCTAssertFalse(model.isStartPending)
        XCTAssertEqual(model.startLocationStatus, .savedPlace)
        XCTAssertEqual(model.places.home, CommutePlaces.sample.home)
    }

    // MARK: Reading the position

    func testTheFirstAccurateFixBecomesTheStartAndTheRouteIsAskedFromIt() async {
        let routes = routes()
        let locator = ScriptedVehicleLocator()
        let model = await makeModel(clock: ManualWallClock(start), routes: routes, startLocator: locator)

        model.refreshStartLocation()
        XCTAssertTrue(locator.isRunning)
        locator.send(fix(here, accuracy: 500))
        XCTAssertTrue(locator.isRunning, "A fix wider than 100 m is not used")
        XCTAssertTrue(model.isStartPending)

        locator.send(fix(here))
        XCTAssertFalse(locator.isRunning, "The read stops after the first accurate fix")
        XCTAssertEqual(model.places.home.name, WaitItOutModel.currentLocationName)
        XCTAssertEqual(model.places.home.coordinate, here)
        XCTAssertEqual(model.startLocationStatus, .located)
        XCTAssertEqual(MapTripBarText.startName(status: model.startLocationStatus, savedName: model.places.home.name), "Current Location")

        await model.waitForRoute()
        let requests = await routes.requests
        XCTAssertEqual(requests.last, RoutePair(origin: here, destination: model.places.campus.coordinate))
        XCTAssertNotNil(model.routeState.geometry)
    }

    func testASmallMoveKeepsTheStartAndAsksNothingNew() async {
        let routes = routes()
        let locator = ScriptedVehicleLocator()
        let model = await makeModel(clock: ManualWallClock(start), routes: routes, startLocator: locator)
        model.refreshStartLocation()
        locator.send(fix(here))
        await model.waitForRoute()
        let before = await routes.requestCount()

        model.refreshStartLocation()
        locator.send(fix(RadarTestFixtures.east(meters: 40, of: here)))
        await model.waitForRoute()
        XCTAssertEqual(model.places.home.coordinate, here, "40 m is under the threshold")
        let afterSmall = await routes.requestCount()
        XCTAssertEqual(afterSmall, before)

        model.refreshStartLocation()
        let moved = RadarTestFixtures.east(meters: 500, of: here)
        locator.send(fix(moved))
        await model.waitForRoute()
        XCTAssertEqual(model.places.home.coordinate, moved, "500 m moves the start")
        let requests = await routes.requests
        XCTAssertEqual(requests.last?.origin, moved)
    }

    func testRefusedAccessSaysSoAndStopsTheRead() async {
        let locator = ScriptedVehicleLocator(authorization: .notDetermined, answerWhenAsked: .denied)
        let model = await makeModel(clock: ManualWallClock(start), routes: routes(), startLocator: locator)

        model.refreshStartLocation()
        XCTAssertEqual(locator.askCount, 1)
        XCTAssertFalse(locator.isRunning)
        XCTAssertEqual(model.startLocationStatus, .denied)
        XCTAssertEqual(MapTripBarText.startName(status: .denied, savedName: "x"), "Location access is off. Choose a start.")
    }

    func testTheStartIsStoredSoTheNextLaunchStartsFromIt() async {
        let store = InMemoryPreferencesStore()
        let locator = ScriptedVehicleLocator()
        let model = await makeModel(clock: ManualWallClock(start), routes: routes(), startLocator: locator, store: store)
        model.refreshStartLocation()
        locator.send(fix(here))
        await model.flushPendingSaves()

        let stored = try? await store.loadPreferences()
        XCTAssertEqual(stored?.places.home.coordinate, here)
        XCTAssertEqual(stored?.startsAtCurrentLocation, true)
    }

    // MARK: Picking a place and going back

    func testPickingAStartTurnsCurrentLocationOffAndCurrentLocationTurnsItOn() async {
        let routes = routes()
        let locator = ScriptedVehicleLocator()
        let model = await makeModel(clock: ManualWallClock(start), routes: routes, startLocator: locator)
        model.refreshStartLocation()
        locator.send(fix(here))

        let picked = PlaceInput(name: "Work", latitude: "38.6", longitude: "-121.3")
        XCTAssertEqual(model.applyPlaceInput(picked, for: .home), [])
        XCTAssertFalse(model.preferences.startsAtCurrentLocation)
        XCTAssertEqual(model.startLocationStatus, .savedPlace)
        XCTAssertEqual(model.places.home.name, "Work")

        model.refreshStartLocation()
        XCTAssertFalse(locator.isRunning, "A saved start is not located")

        model.useCurrentLocationAsStart()
        XCTAssertTrue(model.preferences.startsAtCurrentLocation)
        XCTAssertTrue(locator.isRunning)
        XCTAssertTrue(model.isStartPending, "The saved place is not the device's position")
        locator.send(fix(here))
        XCTAssertEqual(model.places.home.name, WaitItOutModel.currentLocationName)
    }

    func testTheDemoDataModeNeverLocatesTheStart() async {
        let locator = ScriptedVehicleLocator()
        let model = await makeModel(clock: ManualWallClock(start), routes: routes(), startLocator: locator)
        model.setDataMode(.demo)
        XCTAssertFalse(locator.isRunning, "Leaving the team backend stops the read the launch started")
        let started = locator.startCount
        model.refreshStartLocation()
        XCTAssertFalse(locator.isRunning)
        XCTAssertEqual(locator.startCount, started, "The Map asks again, but the Demo mode never reads")
        XCTAssertEqual(model.startLocationStatus, .savedPlace)
    }

    // MARK: A trip

    func testATripPinsItsStartOnceFromItsFirstFix() async {
        let routes = routes()
        let startLocator = ScriptedVehicleLocator()
        let radarLocator = ScriptedVehicleLocator()
        let model = await makeModel(clock: ManualWallClock(start), routes: routes, startLocator: startLocator, radarLocator: radarLocator)
        model.refreshStartLocation()
        startLocator.send(fix(here))
        await model.waitForRoute()

        model.refreshStartLocation()
        model.openRadar()
        XCTAssertFalse(startLocator.isRunning, "The trip's own fixes take over")
        let tripStart = RadarTestFixtures.east(meters: 800, of: here)
        radarLocator.send(fix(tripStart))
        XCTAssertEqual(model.places.home.coordinate, tripStart, "The trip starts where its first fix is")
        await model.waitForRoute()
        let requests = await routes.requests
        XCTAssertEqual(requests.last?.origin, tripStart)

        radarLocator.send(fix(RadarTestFixtures.east(meters: 3_000, of: here)))
        XCTAssertEqual(model.places.home.coordinate, tripStart, "The start is not moved again during the trip")

        model.closeRadar()
        model.openRadar()
        radarLocator.send(fix(RadarTestFixtures.east(meters: 3_000, of: here)))
        XCTAssertEqual(model.places.home.coordinate, RadarTestFixtures.east(meters: 3_000, of: here), "A new trip pins its own start")
    }

    func testATripFromASavedStartNeverMovesIt() async {
        let startLocator = ScriptedVehicleLocator()
        let radarLocator = ScriptedVehicleLocator()
        let model = await makeModel(clock: ManualWallClock(start), routes: routes(), startLocator: startLocator, radarLocator: radarLocator)
        XCTAssertEqual(model.applyPlaceInput(PlaceInput(name: "Work", latitude: "38.6", longitude: "-121.3"), for: .home), [])
        model.openRadar()
        radarLocator.send(fix(here))
        XCTAssertEqual(model.places.home.name, "Work")
    }

    // MARK: What waits for the start

    func testWhileTheStartIsPendingNoLeaveHomeTimeIsAskedOrMonitoredAndTheTripSaysWhy() async {
        let estimator = ScriptedCommuteEstimator(minutes: 30)
        let locator = ScriptedVehicleLocator()
        let activity = morningClass()
        let model = await makeModel(clock: ManualWallClock(start), routes: routes(), startLocator: locator, estimator: estimator, activities: [activity])

        let asked = await estimator.requestCount()
        XCTAssertEqual(asked, 0, "Nothing is planned from the sample home")
        let message = "Waiting for your current location, the trip's start. Open the Map to find it."
        XCTAssertEqual(model.departures[occurrenceID(activity)]?.state, .unavailable(.noEstimate(message: message)))
        XCTAssertEqual(model.wantedMonitoredTrips(at: start), [])

        model.refreshStartLocation()
        locator.send(fix(here))
        await model.waitForDepartures()
        let requests = await estimator.requests
        XCTAssertEqual(requests.last?.origin.coordinate, here, "The leave-home time is planned from the device's position")
        XCTAssertFalse(model.wantedMonitoredTrips(at: start).isEmpty)
    }

    func testTurningAccessOffAfterALocatedStartMakesItPendingAgain() async {
        let locator = ScriptedVehicleLocator()
        let model = await makeModel(clock: ManualWallClock(start), routes: routes(), startLocator: locator)
        model.refreshStartLocation()
        locator.send(fix(here))
        await model.waitForRoute()
        XCTAssertNotNil(model.routeState.geometry)

        model.refreshStartLocation()
        locator.setAuthorization(.denied)
        XCTAssertFalse(locator.isRunning)
        XCTAssertTrue(model.isStartPending, "A stored position is not current once access is off")
        XCTAssertEqual(model.startLocationStatus, .denied)
        XCTAssertNil(model.routeState.geometry, "No route is kept from the old position")
        XCTAssertEqual(model.pendingStartMessage, "Location access is off, so this trip has no start. Turn it on in Settings, or choose a start on the Map.")
    }

    func testTheDemoDataModeShowsTheSampleHomeInsteadOfTheDevicePosition() async {
        let locator = ScriptedVehicleLocator()
        let model = await makeModel(clock: ManualWallClock(start), routes: routes(), startLocator: locator)
        model.refreshStartLocation()
        locator.send(fix(here))
        XCTAssertEqual(model.places.home.name, WaitItOutModel.currentLocationName)

        model.setDataMode(.demo)
        XCTAssertEqual(model.places.home, CommutePlaces.sample.home)
        XCTAssertTrue(model.preferences.startsAtCurrentLocation, "Back on the team backend the position is read again")

        model.setDataMode(.live)
        XCTAssertTrue(locator.isRunning)
        XCTAssertTrue(model.isStartPending)
    }

    func testClosingATripReadsTheStartAgain() async {
        let startLocator = ScriptedVehicleLocator()
        let model = await makeModel(clock: ManualWallClock(start), routes: routes(), startLocator: startLocator, radarLocator: ScriptedVehicleLocator())
        model.refreshStartLocation()
        startLocator.send(fix(here))
        model.openRadar()
        XCTAssertFalse(startLocator.isRunning)
        let before = startLocator.startCount
        model.closeRadar()
        XCTAssertEqual(startLocator.startCount, before + 1)
        XCTAssertTrue(startLocator.isRunning)
    }

    func testTheStartIsNotReadBeforeStoredPreferencesLoad() async {
        let locator = ScriptedVehicleLocator()
        let model = WaitItOutModel(
            clock: ManualWallClock(start),
            preferencesStore: InMemoryPreferencesStore(),
            activityRepository: ScriptedActivityRepository(initial: []),
            weekCalculator: WeekCalculator(timeZone: TestFixtures.pacific, locale: TestFixtures.enUS),
            sampleCampus: .demoCampus,
            prototypeInfo: PrototypeInfo(appName: "Test", version: "1", build: "1"),
            liveBackend: LiveBackend(
                commuteEstimator: ScriptedCommuteEstimator(minutes: 30),
                routeProvider: routes(),
                configuration: BackendConfiguration(defaultBaseURL: TestBackend.baseURL),
                vehicleLocator: ScriptedVehicleLocator(),
                startLocator: locator
            )
        )
        model.refreshStartLocation()
        XCTAssertEqual(locator.startCount, 0)
        await model.loadPreferences()
        XCTAssertEqual(locator.startCount, 1, "The load reads it once it knows the start follows the device")
    }

    func testPickingTheStoredPlaceAsTheStartStillAsksTheRoute() async throws {
        let routes = routes()
        let store = InMemoryPreferencesStore()
        var stored = UserPreferences()
        stored.places.home = try CommutePlace(name: "Work", coordinate: GeoCoordinate(latitude: 38.6, longitude: -121.3))
        try await store.savePreferences(stored)
        let model = await makeModel(clock: ManualWallClock(start), routes: routes, startLocator: ScriptedVehicleLocator(), store: store)
        XCTAssertTrue(model.isStartPending)
        let before = await routes.requestCount()

        XCTAssertEqual(model.applyPlaceInput(PlaceInput(name: "Work", latitude: "38.6", longitude: "-121.3"), for: .home), [])
        XCTAssertFalse(model.isStartPending)
        await model.waitForRoute()
        let after = await routes.requestCount()
        XCTAssertEqual(after, before + 1, "The same place is asked again, since the start was pending until now")
    }

    // MARK: Words

    func testTheDirectionsWords() {
        XCTAssertEqual(DirectionsCardText.summary(start: "Current Location", destination: "Sacramento State"), "From Current Location to Sacramento State")
        XCTAssertEqual(DirectionsCardText.summary(start: nil, destination: "Sacramento State"), "To Sacramento State")
        XCTAssertEqual(MapRouteText.status(showsBothPlaces: true, usesLiveBackend: true, route: .schematic, startPending: true), "The destination is in view. The start is your current location, which is not available yet; once it is, leave-home times and the driving route come from the team backend over the network. Map tiles need a network connection too.")
        XCTAssertEqual(DirectionsCardText.detail(distance: "12.3 mi", liveMinutes: 24.6), "12.3 mi, about 25 min with traffic")
        XCTAssertEqual(DirectionsCardText.detail(distance: "12.3 mi", liveMinutes: nil), "12.3 mi")
        XCTAssertEqual(DirectionsCardText.detail(distance: "12.3 mi", liveMinutes: .nan), "12.3 mi")
    }

    func testTheCurrentLocationFlagIsWrittenOnlyWhenOffAndReadsOnWhenMissing() throws {
        let on = try JSONEncoder().encode(UserPreferences())
        XCTAssertFalse(String(decoding: on, as: UTF8.self).contains("startsAtCurrentLocation"))
        XCTAssertTrue(try JSONDecoder().decode(UserPreferences.self, from: on).startsAtCurrentLocation)

        var preferences = UserPreferences()
        preferences.startsAtCurrentLocation = false
        let off = try JSONEncoder().encode(preferences)
        XCTAssertFalse(try JSONDecoder().decode(UserPreferences.self, from: off).startsAtCurrentLocation)
    }
}
