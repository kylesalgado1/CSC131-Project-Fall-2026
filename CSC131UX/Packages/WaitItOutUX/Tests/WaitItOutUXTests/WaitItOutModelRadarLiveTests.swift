import XCTest
@testable import WaitItOutUX

/// The Traffic Radar on a real drive, through the model, with a scripted route provider and a
/// scripted location source: every reason traffic is unknown, the route snapshot and its
/// expiry, how often the route is asked again, the position's rules, a changed route, the
/// voice alerts, and keeping the display awake. No network, no device location, no speech and
/// no system idle timer are used.
///
/// The test route runs 10 miles due north with a moderate zone from mile 4 to 6 and a heavy
/// zone from mile 8 to 9. Fixture clock: Mon 2026-10-26 07:00 PDT; times below are seconds
/// after it.
@MainActor
final class WaitItOutModelRadarLiveTests: XCTestCase {
    private let start = TestFixtures.date(2026, 10, 26, 7, 0)

    /// A provider that always answers the north route with both zones, checked at `start`.
    private func zoneRoutes() -> ScriptedTrafficRouteProvider {
        let start = self.start
        return ScriptedTrafficRouteProvider { _, _ in
            RadarModelFixtures.answer(RadarModelFixtures.congestion(checkedAt: start))
        }
    }

    /// A model whose launch load and first route request have finished.
    private func loadedModel(
        clock: ManualWallClock,
        routes: (any RouteProviding)?,
        locator: ScriptedVehicleLocator?,
        speaker: RecordingRadarSpeaker? = nil,
        waker: RecordingRadarDisplayWaker? = nil,
        store: any PreferencesStoring = InMemoryPreferencesStore()
    ) async -> WaitItOutModel {
        let model = RadarModelFixtures.makeLiveModel(clock: clock, routes: routes, locator: locator, speaker: speaker, waker: waker, store: store)
        await model.loadPreferences()
        await model.waitForRoute()
        return model
    }

    /// How many requests the provider has seen once any request the model started has
    /// finished. A request started by a tick only reaches the provider after the test
    /// suspends, so counting without waiting would miss it.
    private func requestCount(_ model: WaitItOutModel, _ routes: ScriptedTrafficRouteProvider) async -> Int {
        await model.waitForRoute()
        return await routes.requestCount()
    }

    /// Moves the clock to `seconds` after the start and ticks once.
    private func tick(_ model: WaitItOutModel, _ clock: ManualWallClock, at seconds: TimeInterval) {
        let now = start.addingTimeInterval(seconds)
        clock.set(now)
        model.radarTick(at: now)
    }

    /// Moves the clock to `seconds` after the start, reports a fix measured then, and ticks.
    private func drive(
        _ model: WaitItOutModel,
        _ clock: ManualWallClock,
        _ locator: ScriptedVehicleLocator,
        at seconds: TimeInterval,
        mile: Double,
        eastMiles: Double = 0,
        accuracy: Double = 10,
        mph: Double? = 30
    ) {
        let now = start.addingTimeInterval(seconds)
        clock.set(now)
        locator.send(RadarModelFixtures.fix(mile: mile, eastMiles: eastMiles, accuracy: accuracy, mph: mph, at: now))
        model.radarTick(at: now)
    }

    private func assertUnknown(_ model: WaitItOutModel, _ reason: RadarUnknownReason, file: StaticString = #filePath, line: UInt = #line) {
        guard let presentation = model.radarPresentation else {
            XCTFail("The radar is closed", file: file, line: line)
            return
        }
        XCTAssertEqual(presentation.traffic, .unknown(reason), file: file, line: line)
        XCTAssertNil(presentation.lamp, "No lamp is lit for unknown traffic", file: file, line: line)
        XCTAssertEqual(presentation.reading.heading, "TRAFFIC DATA UNAVAILABLE", file: file, line: line)
        XCTAssertEqual(presentation.reading.title, "Current route", file: file, line: line)
        XCTAssertEqual(presentation.reading.distanceLine, "Unable to verify upcoming conditions", file: file, line: line)
        XCTAssertEqual(presentation.reading.detail, reason.detail, file: file, line: line)
        XCTAssertEqual(presentation.scene.markers, [], "No zone is marked while traffic is unknown", file: file, line: line)
    }

    private func assertKnown(_ model: WaitItOutModel, lamp: RadarLamp, heading: String, title: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let presentation = model.radarPresentation else {
            XCTFail("The radar is closed", file: file, line: line)
            return
        }
        XCTAssertTrue(presentation.traffic.isKnown, file: file, line: line)
        XCTAssertEqual(presentation.lamp, lamp, file: file, line: line)
        XCTAssertEqual(presentation.reading.heading, heading, file: file, line: line)
        XCTAssertEqual(presentation.reading.title, title, file: file, line: line)
    }

    // MARK: Opening

    func testOpeningIsTheOneMomentLocationAccessIsAskedFor() async throws {
        let clock = ManualWallClock(start)
        let routes = zoneRoutes()
        let locator = ScriptedVehicleLocator(authorization: .notDetermined, answerWhenAsked: .authorized)
        let model = await loadedModel(clock: clock, routes: routes, locator: locator)
        XCTAssertEqual(model.radarAvailability, .live)
        XCTAssertNil(model.radarPresentation)
        XCTAssertEqual(locator.startCount, 0, "Launching the app starts nothing")
        XCTAssertEqual(locator.askCount, 0, "Launching the app asks for nothing")

        model.openRadar()
        XCTAssertTrue(model.isRadarOpen)
        XCTAssertEqual(locator.startCount, 1)
        XCTAssertEqual(locator.askCount, 1)
        let presentation = try XCTUnwrap(model.radarPresentation)
        XCTAssertEqual(presentation.mode, .live)
        XCTAssertFalse(presentation.isSimulation)
        XCTAssertNil(presentation.simulationLabel)
        XCTAssertNil(presentation.simulation)
        assertUnknown(model, .noPosition)

        model.openRadar()
        XCTAssertEqual(locator.startCount, 1, "Already open: nothing starts twice")

        model.closeRadar()
        XCTAssertEqual(locator.stopCount, 1)
        XCTAssertFalse(locator.isRunning)
        XCTAssertNil(model.radarPresentation)
        let count = await requestCount(model, routes)
        XCTAssertEqual(count, 1, "The radar used the route answer the Map already had")
    }

    func testTheRadarIsUnavailableWithoutALocationSourceOrARouteProvider() async throws {
        let clock = ManualWallClock(start)
        let withoutLocator = await loadedModel(clock: clock, routes: zoneRoutes(), locator: nil)
        XCTAssertEqual(withoutLocator.radarAvailability, .unavailable(reason: RadarAvailability.withoutPositionReason))
        withoutLocator.openRadar()
        XCTAssertFalse(withoutLocator.isRadarOpen)
        XCTAssertNil(withoutLocator.radarPresentation)

        let locator = ScriptedVehicleLocator()
        let withoutRoutes = await loadedModel(clock: clock, routes: nil, locator: locator)
        XCTAssertEqual(withoutRoutes.radarAvailability, .unavailable(reason: RadarAvailability.withoutRoutesReason))
        withoutRoutes.openRadar()
        XCTAssertNil(withoutRoutes.radarPresentation)
        XCTAssertEqual(locator.startCount, 0, "No location access is asked for a radar that cannot open")
    }

    func testChangingTheDataSourceClosesTheRadar() async throws {
        let clock = ManualWallClock(start)
        let locator = ScriptedVehicleLocator()
        let model = await loadedModel(clock: clock, routes: zoneRoutes(), locator: locator)
        model.openRadar()
        XCTAssertEqual(model.radarPresentation?.mode, .live)

        model.setDataMode(.demo)
        XCTAssertNil(model.radarPresentation, "A real drive never carries on as a simulated one")
        XCTAssertFalse(model.isRadarOpen)
        XCTAssertEqual(locator.stopCount, 1)
        XCTAssertEqual(model.radarAvailability, .simulation)

        model.openRadar()
        XCTAssertEqual(model.radarPresentation?.mode, .simulation)
        XCTAssertEqual(model.radarPresentation?.simulationLabel, "Simulated drive, not live traffic")
        XCTAssertEqual(locator.startCount, 1, "The simulated drive starts no location source")

        model.setDataMode(.live)
        XCTAssertNil(model.radarPresentation, "And a simulated drive never carries on as a real one")
        XCTAssertEqual(model.radarAvailability, .live)
        await model.waitForRoute()
    }

    // MARK: Loading, failed, not reported

    func testTrafficIsLoadingUntilTheFirstAnswerAndNotReportedWithoutCongestion() async throws {
        let clock = ManualWallClock(start)
        let routes = GatedRouteAnswerProvider()
        let locator = ScriptedVehicleLocator()
        let model = RadarModelFixtures.makeLiveModel(clock: clock, routes: routes, locator: locator)
        await model.loadPreferences()
        let asked = await waitUntil { await routes.requestCount() == 1 }
        XCTAssertTrue(asked)

        let running = model.routeTracking.token
        model.openRadar()
        assertUnknown(model, .loading)
        XCTAssertEqual(model.radarPresentation?.reading.detail, "Checking traffic on your route")
        XCTAssertNil(model.radarPresentation?.source)
        XCTAssertEqual(model.radarPresentation?.sourceNote { _ in "7:00 AM" }, "No traffic data received", "A note is always shown")
        XCTAssertNil(model.radarPresentation?.route)

        // However long it takes, one request is enough: nothing is asked beside it.
        tick(model, clock, at: 200)
        XCTAssertEqual(model.routeTracking.token, running, "The running request was not replaced")
        var count = await routes.requestCount()
        XCTAssertEqual(count, 1)
        assertUnknown(model, .loading)

        await routes.answer(0, with: RadarModelFixtures.answer(nil))
        await model.waitForRoute()
        assertUnknown(model, .notReported)
        XCTAssertEqual(model.radarPresentation?.reading.detail, "The team backend sent no traffic for this route")
        XCTAssertNil(model.radarPresentation?.source, "Nothing was checked, so there is nothing to attribute")
        XCTAssertEqual(model.radarPresentation?.sourceNote { _ in "7:00 AM" }, "No traffic data received")

        // A position does not make unreported traffic known.
        drive(model, clock, locator, at: 205, mile: 1)
        assertUnknown(model, .notReported)
        XCTAssertNotNil(model.radarPresentation?.route, "The route is drawn, in gray, once the vehicle is on it")
        await model.waitForRoute()
        count = await routes.requestCount()
        XCTAssertEqual(count, 1)
    }

    func testAFallbackRouteIsNotReportedEvenWhenZonesCameWithIt() async throws {
        let start = self.start
        let clock = ManualWallClock(start)
        let routes = ScriptedTrafficRouteProvider { _, _ in
            RadarModelFixtures.answer(RadarModelFixtures.congestion(checkedAt: start), geometry: RadarModelFixtures.northGeometry(isFallback: true))
        }
        let locator = ScriptedVehicleLocator()
        let model = await loadedModel(clock: clock, routes: routes, locator: locator)
        model.openRadar()
        drive(model, clock, locator, at: 5, mile: 1)
        assertUnknown(model, .notReported)
        XCTAssertNil(model.radarPresentation?.traffic.congestion)
        XCTAssertNil(model.radarPresentation?.source, "A fallback route's traffic was not considered")
    }

    func testAFailedRouteReadsFailedAndIsAskedAgainWithTheBackoff() async throws {
        let start = self.start
        let clock = ManualWallClock(start)
        let routes = ScriptedTrafficRouteProvider { _, _ in throw CommuteProviderFailure(.offline) }
        let locator = ScriptedVehicleLocator()
        let model = await loadedModel(clock: clock, routes: routes, locator: locator)
        XCTAssertEqual(model.routeState, .unavailable)

        clock.set(start.addingTimeInterval(10))
        model.openRadar()
        assertUnknown(model, .failed)
        XCTAssertEqual(model.radarPresentation?.reading.detail, "Traffic could not be loaded")
        var count = await requestCount(model, routes)
        XCTAssertEqual(count, 1, "Opening inside the backoff asks nothing")

        tick(model, clock, at: 59)
        count = await requestCount(model, routes)
        XCTAssertEqual(count, 1)

        // One minute after the first failure it is asked again, and loading shows meanwhile.
        tick(model, clock, at: 60)
        assertUnknown(model, .loading)
        await model.waitForRoute()
        count = await requestCount(model, routes)
        XCTAssertEqual(count, 2)
        assertUnknown(model, .failed)

        // Two minutes after the second failure. The Map's own retry asks nothing beside it.
        tick(model, clock, at: 179)
        model.retryRouteIfDue(at: clock.now())
        count = await requestCount(model, routes)
        XCTAssertEqual(count, 2)
        tick(model, clock, at: 180)
        model.retryRouteIfDue(at: clock.now())
        await model.waitForRoute()
        count = await requestCount(model, routes)
        XCTAssertEqual(count, 3)

        // Five minutes after the third, and this time the server answers.
        await routes.setResponder { _, _ in RadarModelFixtures.answer(RadarModelFixtures.congestion(checkedAt: start)) }
        tick(model, clock, at: 479)
        count = await requestCount(model, routes)
        XCTAssertEqual(count, 3)
        tick(model, clock, at: 480)
        await model.waitForRoute()
        count = await requestCount(model, routes)
        XCTAssertEqual(count, 4)
        assertUnknown(model, .noPosition)
        XCTAssertEqual(model.radarPresentation?.source, .tomTom(checkedAt: start))
    }

    /// The re-asks never stop: a failure that cannot clear on its own is asked again after
    /// the five minutes, not sooner and not never.
    func testAFailureThatCannotClearIsAskedAgainEveryFiveMinutes() async throws {
        let start = self.start
        let clock = ManualWallClock(start)
        let routes = ScriptedTrafficRouteProvider { _, _ in throw CommuteProviderFailure(.invalidResponse) }
        let locator = ScriptedVehicleLocator()
        let model = await loadedModel(clock: clock, routes: routes, locator: locator)
        model.openRadar()
        assertUnknown(model, .failed)
        for seconds in [60, 120, 299] as [TimeInterval] {
            tick(model, clock, at: seconds)
        }
        var count = await requestCount(model, routes)
        XCTAssertEqual(count, 1, "The backoff is only for a failure that can clear on its own")

        tick(model, clock, at: 300)
        count = await requestCount(model, routes)
        XCTAssertEqual(count, 2, "Five minutes after the last request, whatever it came to")
        assertUnknown(model, .failed)
        for seconds in [301, 420, 599] as [TimeInterval] {
            tick(model, clock, at: seconds)
        }
        count = await requestCount(model, routes)
        XCTAssertEqual(count, 2, "And never more often")

        // The reply can be read again: the radar recovers without a touch.
        let later = start.addingTimeInterval(600)
        await routes.setResponder { _, _ in RadarModelFixtures.answer(RadarModelFixtures.congestion(checkedAt: later)) }
        tick(model, clock, at: 600)
        count = await requestCount(model, routes)
        XCTAssertEqual(count, 3)
        assertUnknown(model, .noPosition)
        XCTAssertEqual(model.radarPresentation?.source, .tomTom(checkedAt: later))
        XCTAssertEqual(model.routeState, .route(RadarModelFixtures.northGeometry()), "The Map has its route as well")
        drive(model, clock, locator, at: 605, mile: 1)
        XCTAssertEqual(model.radarPresentation?.traffic.isKnown, true)
    }

    /// Opening the radar follows the same rule as a tick: after a failure that cannot clear
    /// on its own, never more than one request in five minutes.
    func testOpeningTheRadarAfterAFailureThatCannotClearWaitsTheFiveMinutes() async throws {
        let clock = ManualWallClock(start)
        let routes = ScriptedTrafficRouteProvider { _, _ in throw CommuteProviderFailure(.invalidResponse) }
        let model = await loadedModel(clock: clock, routes: routes, locator: ScriptedVehicleLocator())
        for seconds in [60, 120, 299] as [TimeInterval] {
            clock.set(start.addingTimeInterval(seconds))
            model.openRadar()
            assertUnknown(model, .failed)
            model.closeRadar()
        }
        var count = await requestCount(model, routes)
        XCTAssertEqual(count, 1, "No backoff for a failure that cannot clear on its own")

        clock.set(start.addingTimeInterval(300))
        model.openRadar()
        count = await requestCount(model, routes)
        XCTAssertEqual(count, 2, "Five minutes after the last request")
        model.closeRadar()

        clock.set(start.addingTimeInterval(301))
        model.openRadar()
        count = await requestCount(model, routes)
        XCTAssertEqual(count, 2)
        assertUnknown(model, .failed)
    }

    /// A server without the route service could not give the route: "Traffic could not be
    /// loaded", never "No driving route". The open radar asks it again every five minutes;
    /// the Map on its own never does.
    func testAServerWithoutRoutesReadsFailedAndIsAskedAgainEveryFiveMinutes() async throws {
        let start = self.start
        let clock = ManualWallClock(start)
        let routes = ScriptedTrafficRouteProvider { _, _ in throw RouteProviderFailure.notSupported }
        let locator = ScriptedVehicleLocator()
        let model = await loadedModel(clock: clock, routes: routes, locator: locator)
        model.openRadar()
        assertUnknown(model, .failed)
        XCTAssertEqual(model.radarPresentation?.reading.detail, "Traffic could not be loaded")
        XCTAssertEqual(model.radarPresentation?.sourceNote { _ in "7:00 AM" }, "No traffic data received")

        tick(model, clock, at: 299)
        model.refreshTrafficIfDue(at: clock.now())
        model.retryRouteIfDue(at: clock.now())
        model.refreshRoute(force: true)
        var count = await requestCount(model, routes)
        XCTAssertEqual(count, 1, "Nothing asks sooner, and the Map's own triggers never ask such a server")

        tick(model, clock, at: 300)
        count = await requestCount(model, routes)
        XCTAssertEqual(count, 2, "The open radar asks again after five minutes")
        assertUnknown(model, .failed)
        model.refreshRoute(force: true)
        model.retryRouteIfDue(at: clock.now())
        count = await requestCount(model, routes)
        XCTAssertEqual(count, 2)

        // The server gained the route service during the drive.
        let later = start.addingTimeInterval(600)
        await routes.setResponder { _, _ in RadarModelFixtures.answer(RadarModelFixtures.congestion(checkedAt: later)) }
        tick(model, clock, at: 599)
        count = await requestCount(model, routes)
        XCTAssertEqual(count, 2)
        tick(model, clock, at: 600)
        count = await requestCount(model, routes)
        XCTAssertEqual(count, 3)
        XCTAssertEqual(model.routeState, .route(RadarModelFixtures.northGeometry()))
        XCTAssertFalse(model.routeTracking.isUnsupported, "A server that answers has the route service")
        drive(model, clock, locator, at: 605, mile: 1)
        XCTAssertEqual(model.radarPresentation?.traffic.isKnown, true)
        XCTAssertEqual(model.radarPresentation?.source, .tomTom(checkedAt: later))
    }

    /// One "not found" from something between the app and a server that already gave this
    /// route is an ordinary failure: the route and the traffic on hand stay, and it is asked
    /// again after five minutes.
    func testAStrayNotFoundWhileARouteIsOnHandDoesNotEndTheReasks() async throws {
        let start = self.start
        let clock = ManualWallClock(start)
        let routes = zoneRoutes()
        let locator = ScriptedVehicleLocator()
        let model = await loadedModel(clock: clock, routes: routes, locator: locator)
        model.setRadarRangePreference(.fixed(25))
        model.openRadar()
        drive(model, clock, locator, at: 10, mile: 1)

        await routes.setResponder { _, _ in throw RouteProviderFailure.notSupported }
        drive(model, clock, locator, at: 300, mile: 1.5)
        var count = await requestCount(model, routes)
        XCTAssertEqual(count, 2)
        XCTAssertFalse(model.routeTracking.isUnsupported, "The server gave this very route before")
        assertKnown(model, lamp: .yellow, heading: "UPCOMING CONGESTION AT", title: "US-50 East")
        XCTAssertEqual(model.routeState, .route(RadarModelFixtures.northGeometry()))

        let later = start.addingTimeInterval(600)
        await routes.setResponder { _, _ in RadarModelFixtures.answer(RadarModelFixtures.congestion(checkedAt: later)) }
        drive(model, clock, locator, at: 599, mile: 2)
        count = await requestCount(model, routes)
        XCTAssertEqual(count, 2)
        drive(model, clock, locator, at: 600, mile: 2)
        count = await requestCount(model, routes)
        XCTAssertEqual(count, 3)
        assertKnown(model, lamp: .yellow, heading: "UPCOMING CONGESTION AT", title: "US-50 East")
        XCTAssertEqual(model.radarPresentation?.source, .tomTom(checkedAt: later))
    }

    /// A route whose driving distance is zero cannot be measured: there is no driving route.
    func testARouteOfNoLengthIsNoRouteToScan() async throws {
        let start = self.start
        let clock = ManualWallClock(start)
        let points = RadarModelFixtures.northGeometry().points
        let routes = ScriptedTrafficRouteProvider { _, _ in
            RadarModelFixtures.answer(
                RadarModelFixtures.congestion(checkedAt: start),
                geometry: RouteGeometry(points: points, distanceMiles: 0, sourceLabel: "TomTom", isFallback: false, isFixture: false)
            )
        }
        let locator = ScriptedVehicleLocator()
        let model = await loadedModel(clock: clock, routes: routes, locator: locator)
        model.openRadar()
        drive(model, clock, locator, at: 5, mile: 1)
        assertUnknown(model, .noRoute)
        XCTAssertEqual(model.radarPresentation?.reading.detail, "No driving route to scan")
        XCTAssertNil(model.radarPresentation?.route)
    }

    // MARK: How often the route is asked

    func testTheRouteIsAskedAgainEveryFiveMinutesAndNoMoreOften() async throws {
        let clock = ManualWallClock(start)
        let routes = zoneRoutes()
        let locator = ScriptedVehicleLocator()
        let model = await loadedModel(clock: clock, routes: routes, locator: locator)
        clock.set(start.addingTimeInterval(60))
        model.openRadar()
        var count = await requestCount(model, routes)
        XCTAssertEqual(count, 1, "The Map's answer is one minute old: nothing to ask")

        // The radar's ticks and the Map's minute ticks together, one second apart.
        for seconds in stride(from: 61, through: 299, by: 1) as StrideThrough<TimeInterval> {
            tick(model, clock, at: seconds)
            model.refreshTrafficIfDue(at: clock.now())
            model.retryRouteIfDue(at: clock.now())
        }
        count = await requestCount(model, routes)
        XCTAssertEqual(count, 1)

        tick(model, clock, at: 300)
        model.refreshTrafficIfDue(at: clock.now())
        await model.waitForRoute()
        count = await requestCount(model, routes)
        XCTAssertEqual(count, 2, "Five minutes after the last request")
        XCTAssertEqual(model.routeTrafficReceivedAt, start.addingTimeInterval(300), "The Map's reading was renewed by the same request")

        for seconds in stride(from: 301, through: 599, by: 1) as StrideThrough<TimeInterval> {
            tick(model, clock, at: seconds)
            model.refreshTrafficIfDue(at: clock.now())
        }
        count = await requestCount(model, routes)
        XCTAssertEqual(count, 2)

        tick(model, clock, at: 600)
        model.refreshTrafficIfDue(at: clock.now())
        await model.waitForRoute()
        model.refreshTrafficIfDue(at: clock.now())
        await model.waitForRoute()
        count = await requestCount(model, routes)
        XCTAssertEqual(count, 3, "One request each five minutes, the Map's own included")

        let requests = await routes.requests
        let pair = RoutePair(origin: model.places.home.coordinate, destination: model.places.campus.coordinate)
        XCTAssertEqual(requests, [pair, pair, pair], "Always home to campus")
    }

    func testOpeningAndClosingAgainAndAgainCostsNoRequest() async throws {
        let clock = ManualWallClock(start)
        let routes = zoneRoutes()
        let locator = ScriptedVehicleLocator()
        let model = await loadedModel(clock: clock, routes: routes, locator: locator)
        for seconds in stride(from: 10, through: 290, by: 40) as StrideThrough<TimeInterval> {
            clock.set(start.addingTimeInterval(seconds))
            model.openRadar()
            model.radarTick(at: clock.now())
            model.closeRadar()
        }
        clock.set(start.addingTimeInterval(299))
        model.openRadar()
        var count = await requestCount(model, routes)
        XCTAssertEqual(count, 1)
        XCTAssertEqual(locator.startCount, 9)
        XCTAssertEqual(locator.stopCount, 8)
        XCTAssertEqual(model.radarPresentation?.source, .tomTom(checkedAt: start), "The answer the app already had is shown at once")
        model.closeRadar()

        // Opened when the answer is five minutes old, the radar asks.
        clock.set(start.addingTimeInterval(300))
        model.openRadar()
        await model.waitForRoute()
        count = await requestCount(model, routes)
        XCTAssertEqual(count, 2)
    }

    func testAClosedRadarAsksNothing() async throws {
        let clock = ManualWallClock(start)
        let routes = zoneRoutes()
        let model = await loadedModel(clock: clock, routes: routes, locator: ScriptedVehicleLocator())
        for seconds in [300, 301, 600, 3_600] as [TimeInterval] {
            tick(model, clock, at: seconds)
        }
        await model.waitForRoute()
        let count = await requestCount(model, routes)
        XCTAssertEqual(count, 1)
        XCTAssertNil(model.radarPresentation)
    }

    // MARK: Out of date

    func testTrafficStaysUntilItIsOutOfDateWhileAskingAgainFails() async throws {
        let start = self.start
        let clock = ManualWallClock(start)
        let routes = zoneRoutes()
        let locator = ScriptedVehicleLocator()
        let model = await loadedModel(clock: clock, routes: routes, locator: locator)
        model.setRadarRangePreference(.fixed(25))
        model.openRadar()
        drive(model, clock, locator, at: 10, mile: 1)
        assertKnown(model, lamp: .yellow, heading: "UPCOMING CONGESTION AT", title: "US-50 East")

        await routes.setResponder { _, _ in throw CommuteProviderFailure(.offline) }
        drive(model, clock, locator, at: 300, mile: 1.5)
        await model.waitForRoute()
        var count = await requestCount(model, routes)
        XCTAssertEqual(count, 2)
        assertKnown(model, lamp: .yellow, heading: "UPCOMING CONGESTION AT", title: "US-50 East")
        XCTAssertEqual(model.routeState, .route(RadarModelFixtures.northGeometry()), "The Map keeps its route too")

        // A passing failure is asked again after one minute, then two minutes, then the usual five,
        // whether or not traffic is on hand: the asks at 360 and 480 fail too.
        for (seconds, mile) in [(360, 1.6), (480, 1.7), (599, 2)] as [(TimeInterval, Double)] {
            drive(model, clock, locator, at: seconds, mile: mile)
            await model.waitForRoute()
        }
        count = await requestCount(model, routes)
        XCTAssertEqual(count, 4, "One minute, then two, after passing failures in a row, with traffic on hand too")
        assertKnown(model, lamp: .yellow, heading: "UPCOMING CONGESTION AT", title: "US-50 East")

        // Ten minutes after the device received it, the answer is too old to show. The next ask
        // waits five minutes after the third failure in a row, so none is due yet.
        drive(model, clock, locator, at: 600, mile: 2)
        count = await requestCount(model, routes)
        XCTAssertEqual(count, 4)
        assertUnknown(model, .outOfDate)
        XCTAssertEqual(model.radarPresentation?.reading.detail, "Traffic data is out of date")
        XCTAssertEqual(model.radarPresentation?.source, .tomTom(checkedAt: start), "The note still says what was checked and when")
        XCTAssertNotNil(model.radarPresentation?.route)

        // The service answers again five minutes after the third failure, at 780.
        let later = start.addingTimeInterval(720)
        await routes.setResponder { _, _ in RadarModelFixtures.answer(RadarModelFixtures.congestion(checkedAt: later)) }
        drive(model, clock, locator, at: 719, mile: 2.1)
        count = await requestCount(model, routes)
        XCTAssertEqual(count, 4, "Not yet due at 719 seconds")
        assertUnknown(model, .outOfDate)
        drive(model, clock, locator, at: 780, mile: 2.1)
        await model.waitForRoute()
        count = await requestCount(model, routes)
        XCTAssertEqual(count, 5)
        assertKnown(model, lamp: .yellow, heading: "UPCOMING CONGESTION AT", title: "US-50 East")
        XCTAssertEqual(model.radarPresentation?.source, .tomTom(checkedAt: later))
    }

    /// Ten minutes run from the receipt, and fifteen from the traffic service's own check time
    /// when that is not later than the receipt. A check time later than the receipt is another
    /// clock and does not count.
    func testTheTenMinutesRunFromTheReceiptAndTheFifteenFromTheCheckTime() {
        let start = self.start
        func reasons(checkedAt: Date, at seconds: TimeInterval) -> [RadarUnknownReason] {
            WaitItOutModel.radarReasons(
                snapshot: RadarSnapshot(answer: RadarModelFixtures.answer(RadarModelFixtures.congestion(checkedAt: checkedAt)), receivedAt: start),
                routeLoad: .loading,
                authorization: .authorized,
                trackerReason: nil,
                now: start.addingTimeInterval(seconds)
            )
        }
        // The server had kept the answer for four minutes when the device received it: ten
        // minutes from the receipt is the earlier limit.
        let kept = start.addingTimeInterval(-240)
        XCTAssertEqual(reasons(checkedAt: kept, at: 599), [])
        XCTAssertEqual(reasons(checkedAt: kept, at: 600), [.outOfDate], "Ten minutes after the receipt")
        // Kept for nine minutes: fifteen minutes from the read is six minutes after the receipt.
        let older = start.addingTimeInterval(-540)
        XCTAssertEqual(reasons(checkedAt: older, at: 359), [])
        XCTAssertEqual(reasons(checkedAt: older, at: 360), [.outOfDate], "Fifteen minutes after the read")
        XCTAssertEqual(reasons(checkedAt: start, at: 599), [])
        XCTAssertEqual(reasons(checkedAt: start, at: 600), [.outOfDate])
        // A server clock ahead of the device's does not make the answer last longer.
        let ahead = start.addingTimeInterval(120)
        XCTAssertEqual(reasons(checkedAt: ahead, at: 599), [])
        XCTAssertEqual(reasons(checkedAt: ahead, at: 600), [.outOfDate])
        // A device clock that reads earlier than the receipt: the age cannot be told.
        XCTAssertEqual(reasons(checkedAt: start, at: -1), [.outOfDate])
        XCTAssertEqual(reasons(checkedAt: start, at: 0), [])
    }

    /// A device clock that was set back: what is on show is out of date, the vehicle is not
    /// placed until a fix places it again, and the route is asked for at once, one time.
    func testADeviceClockSetBackIsOutOfDateAndAsksAgainAtOnce() async throws {
        let clock = ManualWallClock(start)
        let routes = zoneRoutes()
        let locator = ScriptedVehicleLocator()
        let model = await loadedModel(clock: clock, routes: routes, locator: locator)
        model.setRadarRangePreference(.fixed(25))
        model.openRadar()
        drive(model, clock, locator, at: 100, mile: 1)
        assertKnown(model, lamp: .yellow, heading: "UPCOMING CONGESTION AT", title: "US-50 East")

        // The clock now reads an hour earlier. Nothing lit stays lit on a guess.
        let back = start.addingTimeInterval(-3_600)
        clock.set(back)
        model.radarTick(at: back)
        assertUnknown(model, .outOfDate)
        var count = await requestCount(model, routes)
        XCTAssertEqual(count, 2, "Asked again at once, although the last request was 100 seconds ago")

        // The new answer is current, but the old position is not brought back.
        assertUnknown(model, .noPosition)
        XCTAssertNil(model.radarPresentation?.route)
        for seconds in [1, 2, 60] as [TimeInterval] {
            let now = back.addingTimeInterval(seconds)
            clock.set(now)
            model.radarTick(at: now)
        }
        count = await requestCount(model, routes)
        XCTAssertEqual(count, 2, "Once, not on every tick")

        let now = back.addingTimeInterval(61)
        clock.set(now)
        locator.send(RadarModelFixtures.fix(mile: 1.1, at: now))
        model.radarTick(at: now)
        assertKnown(model, lamp: .yellow, heading: "UPCOMING CONGESTION AT", title: "US-50 East")
    }

    // MARK: The position

    func testLocationAccessThatIsOffIsSaidInWords() async throws {
        let clock = ManualWallClock(start)
        for refused in [VehicleLocationAuthorization.denied, .restricted] {
            let locator = ScriptedVehicleLocator(authorization: refused)
            let model = await loadedModel(clock: clock, routes: zoneRoutes(), locator: locator)
            model.openRadar()
            assertUnknown(model, .locationDenied)
            XCTAssertEqual(model.radarPresentation?.reading.detail, "Location access is off for this app")
            XCTAssertEqual(locator.askCount, 0, "A refusal is not asked about again")

            // The driver allows it in Settings while the radar is open.
            locator.setAuthorization(.authorized)
            assertUnknown(model, .noPosition)
            model.closeRadar()
        }

        // Asked and not answered yet is not a refusal.
        let undecided = ScriptedVehicleLocator(authorization: .notDetermined)
        let model = await loadedModel(clock: clock, routes: zoneRoutes(), locator: undecided)
        model.openRadar()
        XCTAssertEqual(undecided.askCount, 1)
        assertUnknown(model, .noPosition)
        undecided.setAuthorization(.denied)
        assertUnknown(model, .locationDenied)
    }

    /// Approximate location cannot place a vehicle on a road. The reason is named, instead of
    /// a wait for a position that will not come.
    func testApproximateLocationIsSaidInWords() async throws {
        let clock = ManualWallClock(start)
        let locator = ScriptedVehicleLocator(authorization: .approximate)
        let model = await loadedModel(clock: clock, routes: zoneRoutes(), locator: locator)
        model.setRadarRangePreference(.fixed(25))
        model.openRadar()
        assertUnknown(model, .approximateLocation)
        XCTAssertEqual(model.radarPresentation?.reading.detail, "Precise Location is off for this app")
        XCTAssertEqual(locator.startCount, 1, "The source runs, so a change of the setting is heard")

        // Whatever is reported meanwhile lights no lamp.
        drive(model, clock, locator, at: 5, mile: 1, accuracy: 2_000)
        assertUnknown(model, .approximateLocation)
        drive(model, clock, locator, at: 6, mile: 1)
        assertUnknown(model, .approximateLocation)

        locator.setAuthorization(.authorized)
        assertKnown(model, lamp: .yellow, heading: "UPCOMING CONGESTION AT", title: "US-50 East")
        locator.setAuthorization(.approximate)
        assertUnknown(model, .approximateLocation)
        locator.setAuthorization(.denied)
        assertUnknown(model, .locationDenied)
    }

    func testAnAccessGivenOnceThatRanOutIsAskedForAgainWhenTheAppIsActiveAgain() async throws {
        let clock = ManualWallClock(start)
        let locator = ScriptedVehicleLocator(authorization: .notDetermined, answerWhenAsked: .authorized)
        let model = await loadedModel(clock: clock, routes: zoneRoutes(), locator: locator)
        model.setRadarRangePreference(.fixed(25))
        model.openRadar()
        XCTAssertEqual(locator.askCount, 1, "Opening the radar asks once")
        drive(model, clock, locator, at: 5, mile: 1)
        assertKnown(model, lamp: .yellow, heading: "UPCOMING CONGESTION AT", title: "US-50 East")

        // While access stands, the app's activity asks nothing and starts nothing again.
        model.radarAppActivityDidChange(isActive: false)
        model.radarAppActivityDidChange(isActive: true)
        XCTAssertEqual(locator.startCount, 1)
        XCTAssertEqual(locator.askCount, 1)

        // The driver switches to another app. The access was given for one use, so it runs
        // out and the device reports the driver as not asked again.
        model.radarAppActivityDidChange(isActive: false)
        locator.setAuthorization(.notDetermined)
        XCTAssertEqual(locator.askCount, 1, "Nothing asks while the app is not active")
        tick(model, clock, at: 60)
        assertUnknown(model, .noPosition)

        // Back in the app with the radar still open: the driver is asked again, and the
        // radar works again without being closed and opened.
        model.radarAppActivityDidChange(isActive: true)
        XCTAssertEqual(locator.startCount, 2, "The location source is started again, which is what asks")
        XCTAssertEqual(locator.askCount, 2)
        XCTAssertTrue(model.isRadarOpen)
        drive(model, clock, locator, at: 65, mile: 2)
        assertKnown(model, lamp: .yellow, heading: "UPCOMING CONGESTION AT", title: "US-50 East")

        // A refusal is the driver's answer and is not asked about again.
        locator.setAuthorization(.denied)
        model.radarAppActivityDidChange(isActive: false)
        model.radarAppActivityDidChange(isActive: true)
        XCTAssertEqual(locator.startCount, 2)
        XCTAssertEqual(locator.askCount, 2)
        assertUnknown(model, .locationDenied)

        // Closed, the app's activity asks nothing either.
        model.closeRadar()
        locator.setAuthorization(.notDetermined)
        model.radarAppActivityDidChange(isActive: true)
        XCTAssertEqual(locator.startCount, 2)
        XCTAssertEqual(locator.askCount, 2)
    }

    func testAccessTakenAwayOnTheDriveTurnsTheLampOff() async throws {
        let clock = ManualWallClock(start)
        let locator = ScriptedVehicleLocator()
        let model = await loadedModel(clock: clock, routes: zoneRoutes(), locator: locator)
        model.openRadar()
        drive(model, clock, locator, at: 5, mile: 4.5)
        assertKnown(model, lamp: .yellow, heading: "CURRENT CONGESTION AT", title: "US-50 East")
        locator.setAuthorization(.denied)
        assertUnknown(model, .locationDenied)
    }

    func testThereIsNoPositionUntilAFixAndAgainAfterTwentySecondsOfSilence() async throws {
        let clock = ManualWallClock(start)
        let locator = ScriptedVehicleLocator()
        let model = await loadedModel(clock: clock, routes: zoneRoutes(), locator: locator)
        model.setRadarRangePreference(.fixed(25))
        model.openRadar()
        assertUnknown(model, .noPosition)
        XCTAssertEqual(model.radarPresentation?.reading.detail, "Waiting for your position")
        XCTAssertNil(model.radarPresentation?.route, "Nothing suggests where the vehicle is")

        drive(model, clock, locator, at: 5, mile: 1)
        let placed = try XCTUnwrap(model.radarPresentation)
        XCTAssertEqual(placed.progressMiles, 1, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(placed.speedMph), 30, accuracy: 0.01)
        XCTAssertEqual(placed.route, RadarRoute(geometry: RadarModelFixtures.northGeometry()))
        let reported = RadarModelFixtures.congestion(checkedAt: start)
        XCTAssertEqual(placed.traffic, .known(reported))
        XCTAssertEqual(placed.reading, RadarReading.make(traffic: .known(reported), progressMiles: placed.progressMiles, rangeMiles: 25, routeMiles: 10))
        assertKnown(model, lamp: .yellow, heading: "UPCOMING CONGESTION AT", title: "US-50 East")
        XCTAssertEqual(placed.reading.detail, "Moderate congestion \u{00B7} +6 min delay")
        XCTAssertEqual(placed.scene.markers.map(\.zoneID), ["a", "b"])

        tick(model, clock, at: 24)
        XCTAssertEqual(model.radarPresentation?.traffic.isKnown, true)
        tick(model, clock, at: 25)
        assertUnknown(model, .noPosition)
        XCTAssertNil(model.radarPresentation?.speedMph)
        XCTAssertNil(model.radarPresentation?.route, "No route is drawn while the vehicle is not placed")
        XCTAssertFalse(model.canChangeRadarRange, "The vehicle was moving when its speed was lost")
        XCTAssertEqual(model.radarPresentation?.canChangeRange, false)
        XCTAssertEqual(model.radarPresentation?.rangeLockNote, "Range can be changed only while stopped")
        model.setRadarRangePreference(.fixed(10))
        XCTAssertEqual(model.radarRangePreference, .fixed(25), "Not while the lock holds")

        // A weak fix, or one away from the route, ends the silence but places nothing: the
        // position from before the silence is not brought back.
        drive(model, clock, locator, at: 26, mile: 1.1, accuracy: 150)
        assertUnknown(model, .noPosition)
        XCTAssertNil(model.radarPresentation?.route)
        drive(model, clock, locator, at: 27, mile: 1.1, eastMiles: 0.5)
        assertUnknown(model, .noPosition)
        XCTAssertNil(model.radarPresentation?.route)

        drive(model, clock, locator, at: 30, mile: 1.2)
        assertKnown(model, lamp: .yellow, heading: "UPCOMING CONGESTION AT", title: "US-50 East")
        XCTAssertNotNil(model.radarPresentation?.route)
        XCTAssertFalse(model.canChangeRadarRange)

        // A fix under 3 mph ends the lock.
        drive(model, clock, locator, at: 31, mile: 1.21, mph: 2)
        XCTAssertTrue(model.canChangeRadarRange)
        XCTAssertEqual(model.radarPresentation?.canChangeRange, true)
    }

    /// A vehicle that was never placed because it is away from the route says so, instead of
    /// waiting for a position it already has.
    func testAVehicleNeverPlacedBecauseItIsOffTheRouteSaysSo() async throws {
        let clock = ManualWallClock(start)
        let locator = ScriptedVehicleLocator()
        let model = await loadedModel(clock: clock, routes: zoneRoutes(), locator: locator)
        model.openRadar()
        drive(model, clock, locator, at: 5, mile: 1, eastMiles: 0.5)
        drive(model, clock, locator, at: 6, mile: 1.1, eastMiles: 0.5)
        assertUnknown(model, .noPosition)
        drive(model, clock, locator, at: 7, mile: 1.2, eastMiles: 0.5)
        assertUnknown(model, .offRoute)
        XCTAssertEqual(model.radarPresentation?.reading.detail, "You are off the planned route")
        XCTAssertNil(model.radarPresentation?.route, "Still nothing is drawn of a route the vehicle was never placed on")
    }

    /// The return trip along the same road: every fix is on the route, each behind the last.
    /// Zones behind the vehicle must not read as ahead of it.
    func testDrivingTheRouteTheOtherWayReadsOffTheRoute() async throws {
        let clock = ManualWallClock(start)
        let locator = ScriptedVehicleLocator()
        let model = await loadedModel(clock: clock, routes: zoneRoutes(), locator: locator)
        model.setRadarRangePreference(.fixed(25))
        model.openRadar()
        drive(model, clock, locator, at: 5, mile: 7)
        assertKnown(model, lamp: .red, heading: "UPCOMING CONGESTION AT", title: "I-80 East")

        // 160 metres back, then 320 metres back in all: more than the 200 metres.
        drive(model, clock, locator, at: 15, mile: 6.9)
        XCTAssertEqual(model.radarPresentation?.traffic.isKnown, true, "One step back can be noise")
        drive(model, clock, locator, at: 25, mile: 6.8)
        assertUnknown(model, .offRoute)
        XCTAssertEqual(model.radarPresentation?.reading.detail, "You are off the planned route")
        drive(model, clock, locator, at: 35, mile: 6.5)
        assertUnknown(model, .offRoute)

        // Turned round: the first fix ahead of the last places the vehicle again.
        drive(model, clock, locator, at: 45, mile: 6.6)
        assertKnown(model, lamp: .red, heading: "UPCOMING CONGESTION AT", title: "I-80 East")
        XCTAssertEqual(try XCTUnwrap(model.radarPresentation).progressMiles, 6.6, accuracy: 0.01)
    }

    func testAWeakSignalForTwentySecondsIsSaidInWords() async throws {
        let clock = ManualWallClock(start)
        let locator = ScriptedVehicleLocator()
        let model = await loadedModel(clock: clock, routes: zoneRoutes(), locator: locator)
        model.openRadar()
        drive(model, clock, locator, at: 5, mile: 1)
        drive(model, clock, locator, at: 10, mile: 1.1, accuracy: 150)
        drive(model, clock, locator, at: 20, mile: 1.2, accuracy: 150)
        drive(model, clock, locator, at: 29, mile: 1.3, accuracy: 150)
        XCTAssertEqual(model.radarPresentation?.traffic.isKnown, true, "Inside the grace period the last good position stands")
        XCTAssertEqual(try XCTUnwrap(model.radarPresentation).progressMiles, 1, accuracy: 0.01)

        drive(model, clock, locator, at: 30, mile: 1.4, accuracy: 150)
        assertUnknown(model, .lowAccuracy)
        XCTAssertEqual(model.radarPresentation?.reading.detail, "GPS signal is too weak to place you on the route")

        drive(model, clock, locator, at: 35, mile: 1.5)
        XCTAssertEqual(model.radarPresentation?.traffic.isKnown, true)
        XCTAssertEqual(try XCTUnwrap(model.radarPresentation).progressMiles, 1.5, accuracy: 0.01)
    }

    func testAVehicleOffTheRouteIsSaidInWordsAndNothingIsRerouted() async throws {
        let clock = ManualWallClock(start)
        let routes = zoneRoutes()
        let locator = ScriptedVehicleLocator()
        let model = await loadedModel(clock: clock, routes: routes, locator: locator)
        model.openRadar()
        drive(model, clock, locator, at: 5, mile: 1)
        drive(model, clock, locator, at: 10, mile: 2, eastMiles: 0.5)
        drive(model, clock, locator, at: 15, mile: 3, eastMiles: 0.5)
        XCTAssertEqual(model.radarPresentation?.traffic.isKnown, true, "Two fixes away are not yet off the route")

        drive(model, clock, locator, at: 20, mile: 4, eastMiles: 0.5)
        assertUnknown(model, .offRoute)
        XCTAssertEqual(model.radarPresentation?.reading.detail, "You are off the planned route")
        var count = await requestCount(model, routes)
        XCTAssertEqual(count, 1, "No route is asked for because the vehicle left it")

        // The next request is the one due anyway, and it is for home and campus as ever.
        for seconds in stride(from: 30, through: 290, by: 10) as StrideThrough<TimeInterval> {
            drive(model, clock, locator, at: seconds, mile: 4, eastMiles: 0.5)
        }
        count = await requestCount(model, routes)
        XCTAssertEqual(count, 1)
        drive(model, clock, locator, at: 300, mile: 4, eastMiles: 0.5)
        await model.waitForRoute()
        let requests = await routes.requests
        let pair = RoutePair(origin: model.places.home.coordinate, destination: model.places.campus.coordinate)
        XCTAssertEqual(requests, [pair, pair], "The vehicle's position is never a route's origin")
        assertUnknown(model, .offRoute)

        drive(model, clock, locator, at: 305, mile: 4.5)
        assertKnown(model, lamp: .yellow, heading: "CURRENT CONGESTION AT", title: "US-50 East")
    }

    func testAReportForAnEarlierSessionIsDropped() async throws {
        let clock = ManualWallClock(start)
        let locator = ScriptedVehicleLocator()
        let model = await loadedModel(clock: clock, routes: zoneRoutes(), locator: locator)
        model.openRadar()
        drive(model, clock, locator, at: 5, mile: 1)
        XCTAssertEqual(model.radarPresentation?.traffic.isKnown, true)
        model.closeRadar()

        // A fix that was on its way when the radar closed.
        locator.sendLate(.fix(RadarModelFixtures.fix(mile: 2, at: clock.now())), toHandler: 0)
        XCTAssertNil(model.radarPresentation)
        XCTAssertFalse(model.isRadarOpen)

        clock.set(start.addingTimeInterval(10))
        model.openRadar()
        assertUnknown(model, .noPosition)
        locator.sendLate(.fix(RadarModelFixtures.fix(mile: 2, at: clock.now())), toHandler: 0)
        locator.sendLate(.authorization(.denied), toHandler: 0)
        assertUnknown(model, .noPosition)

        locator.send(RadarModelFixtures.fix(mile: 2, at: clock.now()))
        XCTAssertEqual(model.radarPresentation?.traffic.isKnown, true)
    }

    // MARK: A changed route

    /// A heavy zone from mile 2 to 3 of the east route.
    private func eastZone(id: String) -> CongestionZone {
        CongestionZone(id: id, startMiles: 2, endMiles: 3, severity: .heavy, delayMinutes: 9, roadName: "Business 80 East", direction: .east, kind: .jam)
    }

    /// From now on the provider answers the east route with one zone, checked at `checkedAt`.
    private func answerEast(_ routes: ScriptedTrafficRouteProvider, zone: CongestionZone, checkedAt: Date) async {
        let east = RadarModelFixtures.eastGeometry()
        await routes.setResponder { _, _ in
            RadarModelFixtures.answer(RadarModelFixtures.congestion([zone], checkedAt: checkedAt), geometry: east)
        }
    }

    /// A re-ask that returns another path while the vehicle drives the path on hand: the
    /// snapshot on hand stays whole, so the driver is not told to be off a route they never
    /// left, and nothing of the two answers is mixed.
    func testADifferentPathIsHeldBackWhileTheVehicleDrivesThePathOnHand() async throws {
        let start = self.start
        let clock = ManualWallClock(start)
        let routes = zoneRoutes()
        let locator = ScriptedVehicleLocator()
        let model = await loadedModel(clock: clock, routes: routes, locator: locator)
        model.setRadarRangePreference(.fixed(25))
        model.openRadar()
        drive(model, clock, locator, at: 5, mile: 1)

        let later = start.addingTimeInterval(300)
        await answerEast(routes, zone: eastZone(id: "east"), checkedAt: later)
        drive(model, clock, locator, at: 300, mile: 1.2)
        var count = await requestCount(model, routes)
        XCTAssertEqual(count, 2)

        let north = RadarRoute(geometry: RadarModelFixtures.northGeometry())
        let held = try XCTUnwrap(model.radarPresentation)
        XCTAssertEqual(held.route, north, "The geometry on hand")
        XCTAssertEqual(held.traffic, .known(RadarModelFixtures.congestion(checkedAt: start)), "With the zones of the same answer")
        XCTAssertEqual(held.source, .tomTom(checkedAt: start), "And its own check time")
        XCTAssertEqual(held.progressMiles, 1.2, accuracy: 0.01)
        assertKnown(model, lamp: .yellow, heading: "UPCOMING CONGESTION AT", title: "US-50 East")
        XCTAssertEqual(model.routeState, .route(RadarModelFixtures.northGeometry()), "The Map keeps its line for a traffic update, as before")

        // It stays so for as long as the answer on hand is current.
        drive(model, clock, locator, at: 450, mile: 2.5)
        drive(model, clock, locator, at: 599, mile: 3.5)
        XCTAssertEqual(model.radarPresentation?.route, north)
        XCTAssertEqual(model.radarPresentation?.source, .tomTom(checkedAt: start))
        assertKnown(model, lamp: .yellow, heading: "UPCOMING CONGESTION AT", title: "US-50 East")
        count = await requestCount(model, routes)
        XCTAssertEqual(count, 2)

        // Out of date: old traffic is never kept in front of a newer answer. The vehicle is
        // not on the new path, and after three fixes that is what the radar says.
        drive(model, clock, locator, at: 600, mile: 3.6)
        count = await requestCount(model, routes)
        XCTAssertEqual(count, 3)
        assertUnknown(model, .noPosition)
        XCTAssertNil(model.radarPresentation?.route, "Nothing of the old route is left on show")
        XCTAssertEqual(model.radarPresentation?.source, .tomTom(checkedAt: later))
        drive(model, clock, locator, at: 601, mile: 3.7)
        assertUnknown(model, .offRoute)
        XCTAssertEqual(model.radarPresentation?.reading.detail, "You are off the planned route")
        XCTAssertNil(model.radarPresentation?.route)
    }

    /// The held-back answer is taken the moment a fix lands on its path, whole: its geometry
    /// with its own zones. A zone that is new is announced.
    func testAFixOnTheNewPathTakesTheHeldBackAnswerWhole() async throws {
        let start = self.start
        let clock = ManualWallClock(start)
        let routes = zoneRoutes()
        let locator = ScriptedVehicleLocator()
        let speaker = RecordingRadarSpeaker()
        let model = await loadedModel(clock: clock, routes: routes, locator: locator, speaker: speaker)
        model.setRadarRangePreference(.fixed(25))
        model.setRadarVoiceAlerts(true)
        model.openRadar()
        drive(model, clock, locator, at: 5, mile: 1)
        XCTAssertEqual(speaker.spoken, ["Upcoming congestion on US-50 East, 3 miles ahead. Estimated delay of 6 minutes."])

        let later = start.addingTimeInterval(300)
        let zone = eastZone(id: "east")
        await answerEast(routes, zone: zone, checkedAt: later)
        drive(model, clock, locator, at: 300, mile: 1.2)
        let count = await requestCount(model, routes)
        XCTAssertEqual(count, 2)
        XCTAssertEqual(model.radarPresentation?.source, .tomTom(checkedAt: start), "Held back")
        XCTAssertEqual(speaker.spoken.count, 1)

        let now = start.addingTimeInterval(310)
        clock.set(now)
        locator.send(RadarModelFixtures.eastFix(mile: 0.2, at: now))
        model.radarTick(at: now)
        let presentation = try XCTUnwrap(model.radarPresentation)
        let east = RadarModelFixtures.eastGeometry()
        XCTAssertEqual(presentation.route, RadarRoute(geometry: east), "The geometry of the new answer")
        XCTAssertEqual(presentation.traffic.congestion?.zones, [zone], "With the zones of the same answer")
        XCTAssertEqual(presentation.source, .tomTom(checkedAt: later))
        XCTAssertEqual(presentation.progressMiles, 0.2, accuracy: 0.01)
        assertKnown(model, lamp: .red, heading: "UPCOMING CONGESTION AT", title: "Business 80 East")
        XCTAssertEqual(
            speaker.spoken,
            [
                "Upcoming congestion on US-50 East, 3 miles ahead. Estimated delay of 6 minutes.",
                "Upcoming congestion on Business 80 East, 2 miles ahead. Estimated delay of 9 minutes."
            ],
            "A jam that was not announced before is announced on the new path"
        )
        XCTAssertEqual(model.routeState, .route(RadarModelFixtures.northGeometry()), "The Map keeps its line")
    }

    /// A vehicle that is not placed has no path of its own: the newest answer is shown at once.
    func testWithoutAPlacedVehicleADifferentPathIsTakenAtOnce() async throws {
        let start = self.start
        let clock = ManualWallClock(start)
        let routes = zoneRoutes()
        let locator = ScriptedVehicleLocator()
        let model = await loadedModel(clock: clock, routes: routes, locator: locator)
        model.openRadar()
        XCTAssertEqual(model.radarPresentation?.source, .tomTom(checkedAt: start))

        let later = start.addingTimeInterval(300)
        await answerEast(routes, zone: eastZone(id: "east"), checkedAt: later)
        tick(model, clock, at: 300)
        let count = await requestCount(model, routes)
        XCTAssertEqual(count, 2)
        assertUnknown(model, .noPosition)
        XCTAssertEqual(model.radarPresentation?.source, .tomTom(checkedAt: later))

        let now = start.addingTimeInterval(305)
        clock.set(now)
        locator.send(RadarModelFixtures.eastFix(mile: 0.2, at: now))
        XCTAssertEqual(model.radarPresentation?.route, RadarRoute(geometry: RadarModelFixtures.eastGeometry()))
        XCTAssertEqual(model.radarPresentation?.traffic.isKnown, true)
    }

    /// Closing the radar while an answer is held back keeps the newest answer for the next
    /// opening, which costs no request.
    func testClosingWithAHeldBackAnswerKeepsTheNewestOne() async throws {
        let start = self.start
        let clock = ManualWallClock(start)
        let routes = zoneRoutes()
        let locator = ScriptedVehicleLocator()
        let model = await loadedModel(clock: clock, routes: routes, locator: locator)
        model.openRadar()
        drive(model, clock, locator, at: 5, mile: 1)
        let later = start.addingTimeInterval(300)
        await answerEast(routes, zone: eastZone(id: "east"), checkedAt: later)
        drive(model, clock, locator, at: 300, mile: 1.2)
        var count = await requestCount(model, routes)
        XCTAssertEqual(count, 2)
        XCTAssertEqual(model.radarPresentation?.source, .tomTom(checkedAt: start), "Held back")

        model.closeRadar()
        clock.set(start.addingTimeInterval(310))
        model.openRadar()
        count = await requestCount(model, routes)
        XCTAssertEqual(count, 2)
        XCTAssertEqual(model.radarPresentation?.source, .tomTom(checkedAt: later))
        assertUnknown(model, .noPosition)
    }

    /// A new path for the same trip keeps what the voice alerts announced: the same jam on
    /// the new path, under the id it had, is not announced a second time.
    func testANewPathDoesNotRepeatAnAlertThatWasGiven() async throws {
        let start = self.start
        let clock = ManualWallClock(start)
        let routes = zoneRoutes()
        let locator = ScriptedVehicleLocator()
        let speaker = RecordingRadarSpeaker()
        let model = await loadedModel(clock: clock, routes: routes, locator: locator, speaker: speaker)
        model.setRadarRangePreference(.fixed(25))
        model.setRadarVoiceAlerts(true)
        model.openRadar()
        drive(model, clock, locator, at: 5, mile: 1)
        XCTAssertEqual(speaker.spoken.count, 1)

        // The new path's one zone has the id that was announced as upcoming.
        await answerEast(routes, zone: eastZone(id: "a"), checkedAt: start.addingTimeInterval(300))
        drive(model, clock, locator, at: 300, mile: 1.2)
        let count = await requestCount(model, routes)
        XCTAssertEqual(count, 2)
        var now = start.addingTimeInterval(310)
        clock.set(now)
        locator.send(RadarModelFixtures.eastFix(mile: 0.2, at: now))
        model.radarTick(at: now)
        assertKnown(model, lamp: .red, heading: "UPCOMING CONGESTION AT", title: "Business 80 East")
        XCTAssertEqual(speaker.spoken.count, 1, "The tracker started again; the alerts did not")

        // Entering it is the zone's other alert and was not given yet.
        now = start.addingTimeInterval(400)
        clock.set(now)
        locator.send(RadarModelFixtures.eastFix(mile: 2.1, at: now))
        model.radarTick(at: now)
        XCTAssertEqual(speaker.spoken.last, "Entering heavy congestion on Business 80 East. Estimated delay of 9 minutes.")
        XCTAssertEqual(speaker.spoken.count, 2)
    }

    /// A new path that arrives inside the 30 seconds after an alert speaks nothing: the gap
    /// belongs to the trip, not to the path.
    func testANewPathKeepsTheThirtySecondsBetweenAlerts() async throws {
        let start = self.start
        let clock = ManualWallClock(start)
        let routes = zoneRoutes()
        let locator = ScriptedVehicleLocator()
        let speaker = RecordingRadarSpeaker()
        let model = await loadedModel(clock: clock, routes: routes, locator: locator, speaker: speaker)
        model.setRadarRangePreference(.fixed(25))
        model.setRadarVoiceAlerts(true)
        model.openRadar()
        drive(model, clock, locator, at: 5, mile: 1)
        drive(model, clock, locator, at: 290, mile: 4.1)
        XCTAssertEqual(speaker.spoken.count, 2)
        XCTAssertEqual(speaker.spoken.last, "Entering moderate congestion on US-50 East. Estimated delay of 6 minutes.")

        // Ten seconds later another path arrives, and the newest fix is on it.
        await answerEast(routes, zone: eastZone(id: "east"), checkedAt: start.addingTimeInterval(300))
        var now = start.addingTimeInterval(300)
        clock.set(now)
        locator.send(RadarModelFixtures.eastFix(mile: 0.2, at: now))
        model.radarTick(at: now)
        let count = await requestCount(model, routes)
        XCTAssertEqual(count, 2)
        assertKnown(model, lamp: .red, heading: "UPCOMING CONGESTION AT", title: "Business 80 East")
        XCTAssertEqual(speaker.spoken.count, 2, "Ten seconds after the last alert: dropped, not spoken")

        now = start.addingTimeInterval(340)
        clock.set(now)
        locator.send(RadarModelFixtures.eastFix(mile: 0.6, at: now))
        model.radarTick(at: now)
        XCTAssertEqual(speaker.spoken.count, 2, "And not queued for later")
    }

    /// The automatic range's speed band is held for the whole session: a new path and a
    /// change of the range setting do not start it again.
    func testTheSpeedBandOutlastsANewPathAndAChangeOfTheSetting() async throws {
        let start = self.start
        let clock = ManualWallClock(start)
        let routes = ScriptedTrafficRouteProvider { _, _ in
            RadarModelFixtures.answer(RadarModelFixtures.congestion([], checkedAt: start))
        }
        let locator = ScriptedVehicleLocator()
        let model = await loadedModel(clock: clock, routes: routes, locator: locator)
        model.openRadar()
        drive(model, clock, locator, at: 5, mile: 1, mph: 10)
        XCTAssertEqual(model.radarPresentation?.autoRange?.band, 1)
        XCTAssertEqual(model.radarPresentation?.rangeMiles, 3, "10 mph looks 3 miles ahead")
        // Slower, but not 5 mph past the band's edge: the band is held.
        drive(model, clock, locator, at: 10, mile: 1.01, mph: 2.9)
        XCTAssertEqual(model.radarPresentation?.rangeMiles, 3)
        XCTAssertTrue(model.canChangeRadarRange)

        // A preset and back to Automatic: the band is the one the vehicle was in.
        model.setRadarRangePreference(.fixed(10))
        XCTAssertEqual(model.radarPresentation?.rangeMiles, 10)
        drive(model, clock, locator, at: 15, mile: 1.02, mph: 2.9)
        model.setRadarRangePreference(.automatic)
        XCTAssertEqual(model.radarPresentation?.autoRange?.band, 1)
        XCTAssertEqual(model.radarPresentation?.rangeMiles, 3, "Not the 5 miles of a first pick at this speed")

        // The same road comes back measured a little longer: another route, and the tracker
        // starts again on it.
        let longer = RadarModelFixtures.northGeometry(miles: 10.2)
        await routes.setResponder { _, _ in
            RadarModelFixtures.answer(RadarModelFixtures.congestion([], checkedAt: start.addingTimeInterval(300)), geometry: longer)
        }
        drive(model, clock, locator, at: 300, mile: 1.03, mph: 2.9)
        let count = await requestCount(model, routes)
        XCTAssertEqual(count, 2)
        XCTAssertEqual(model.radarPresentation?.route, RadarRoute(geometry: longer))
        XCTAssertEqual(model.radarPresentation?.autoRange?.band, 1)
        XCTAssertEqual(model.radarPresentation?.rangeMiles, 3)
    }

    // MARK: Keeping the display awake

    func testTheDisplayIsKeptAwakeFromOpeningToClosing() async throws {
        let clock = ManualWallClock(start)
        let waker = RecordingRadarDisplayWaker()
        let model = await loadedModel(clock: clock, routes: zoneRoutes(), locator: ScriptedVehicleLocator(), waker: waker)
        XCTAssertEqual(waker.calls, [], "Launching the app changes nothing")
        model.radarAppActivityDidChange(isActive: true)
        XCTAssertEqual(waker.calls, [], "Nor does the app's activity while the radar is closed")

        model.openRadar()
        XCTAssertEqual(waker.calls, [true])
        model.openRadar()
        XCTAssertEqual(waker.calls, [true], "Already open")
        tick(model, clock, at: 30)
        XCTAssertEqual(waker.calls, [true], "A tick switches nothing")

        // The app leaves the foreground and comes back.
        model.radarAppActivityDidChange(isActive: false)
        XCTAssertEqual(waker.calls, [true, false])
        XCTAssertFalse(waker.isKeptAwake)
        model.radarAppActivityDidChange(isActive: true)
        XCTAssertEqual(waker.calls, [true, false, true])

        model.closeRadar()
        XCTAssertEqual(waker.calls, [true, false, true, false])
        XCTAssertFalse(waker.isKeptAwake)
        model.closeRadar()
        model.radarAppActivityDidChange(isActive: true)
        XCTAssertEqual(waker.calls, [true, false, true, false], "Closed: nothing more")
    }

    func testChangingTheDataSourceLetsTheDisplaySleepAgain() async throws {
        let clock = ManualWallClock(start)
        let waker = RecordingRadarDisplayWaker()
        let model = await loadedModel(clock: clock, routes: zoneRoutes(), locator: ScriptedVehicleLocator(), waker: waker)
        model.openRadar()
        XCTAssertTrue(waker.isKeptAwake)
        model.setDataMode(.demo)
        XCTAssertFalse(model.isRadarOpen)
        XCTAssertEqual(waker.calls, [true, false])

        // The simulated drive keeps the display awake as well, with the same waker.
        model.openRadar()
        XCTAssertEqual(model.radarPresentation?.mode, .simulation)
        XCTAssertEqual(waker.calls, [true, false, true])
        model.setDataMode(.live)
        XCTAssertEqual(waker.calls, [true, false, true, false])
        await model.waitForRoute()
    }

    func testARadarThatCannotOpenKeepsNothingAwake() async throws {
        let clock = ManualWallClock(start)
        let waker = RecordingRadarDisplayWaker()
        let model = await loadedModel(clock: clock, routes: zoneRoutes(), locator: nil, waker: waker)
        model.openRadar()
        XCTAssertFalse(model.isRadarOpen)
        XCTAssertEqual(waker.calls, [])
    }

    func testAnAnswerForTheSameRouteKeepsThePositionAndRepeatsNoAlert() async throws {
        let start = self.start
        let clock = ManualWallClock(start)
        let routes = zoneRoutes()
        let locator = ScriptedVehicleLocator()
        let speaker = RecordingRadarSpeaker()
        let model = await loadedModel(clock: clock, routes: routes, locator: locator, speaker: speaker)
        model.setRadarRangePreference(.fixed(25))
        model.setRadarVoiceAlerts(true)
        model.openRadar()
        drive(model, clock, locator, at: 5, mile: 1)
        XCTAssertEqual(speaker.spoken.count, 1)

        // Five minutes on, the same route comes back with the traffic read again.
        let later = start.addingTimeInterval(300)
        await routes.setResponder { _, _ in RadarModelFixtures.answer(RadarModelFixtures.congestion(checkedAt: later)) }
        drive(model, clock, locator, at: 300, mile: 1.4)
        let count = await requestCount(model, routes)
        XCTAssertEqual(count, 2)
        XCTAssertEqual(model.radarPresentation?.source, .tomTom(checkedAt: later), "The new answer is on show")
        XCTAssertEqual(model.radarPresentation?.traffic.isKnown, true, "The vehicle stays placed: the route is the same")
        XCTAssertEqual(try XCTUnwrap(model.radarPresentation).progressMiles, 1.4, accuracy: 0.01)

        drive(model, clock, locator, at: 305, mile: 1.5)
        assertKnown(model, lamp: .yellow, heading: "UPCOMING CONGESTION AT", title: "US-50 East")
        XCTAssertEqual(speaker.spoken.count, 1, "The zone was announced already; a traffic update does not repeat it")
    }

    func testChangingAPlaceDropsTheOldRouteAtOnce() async throws {
        let clock = ManualWallClock(start)
        let routes = zoneRoutes()
        let locator = ScriptedVehicleLocator()
        let model = await loadedModel(clock: clock, routes: routes, locator: locator)
        model.openRadar()
        drive(model, clock, locator, at: 5, mile: 1)
        XCTAssertEqual(model.radarPresentation?.traffic.isKnown, true)

        let newHome = try CommutePlace(name: "New home", coordinate: GeoCoordinate(latitude: 38.45, longitude: -121.39))
        model.setPlace(newHome, for: .home)
        assertUnknown(model, .loading)
        XCTAssertNil(model.radarPresentation?.route, "The old route is gone before the new one arrives")
        XCTAssertNil(model.radarPresentation?.source)

        await model.waitForRoute()
        let requests = await routes.requests
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(requests.last, RoutePair(origin: newHome.coordinate, destination: model.places.campus.coordinate))
        XCTAssertEqual(model.radarPresentation?.traffic.isKnown, true, "The vehicle is where it was, and is placed on the new answer")
        XCTAssertEqual(try XCTUnwrap(model.radarPresentation).progressMiles, 1, accuracy: 0.01)
    }

    // MARK: Range

    func testTheRangeIsAutomaticByDefaultAndChangesOnlyWhileStopped() async throws {
        let clock = ManualWallClock(start)
        let locator = ScriptedVehicleLocator()
        let model = await loadedModel(clock: clock, routes: zoneRoutes(), locator: locator)
        model.openRadar()
        drive(model, clock, locator, at: 5, mile: 1)
        let moving = try XCTUnwrap(model.radarPresentation)
        XCTAssertEqual(moving.rangePreference, .automatic)
        XCTAssertEqual(moving.rangeMiles, 5, "30 mph looks 5 miles ahead")
        XCTAssertEqual(moving.autoRange?.band, 2)
        XCTAssertEqual(moving.rangeLabel, RadarText.rangeLabel(miles: 5))
        XCTAssertFalse(model.canChangeRadarRange)
        XCTAssertEqual(moving.rangeLockNote, "Range can be changed only while stopped")

        model.setRadarRangePreference(.fixed(10))
        XCTAssertEqual(model.radarRangePreference, .automatic, "Not while driving")
        XCTAssertEqual(model.radarPresentation?.rangeMiles, 5)

        drive(model, clock, locator, at: 10, mile: 1.02, mph: 0)
        XCTAssertTrue(model.canChangeRadarRange)
        model.setRadarRangePreference(.fixed(10))
        XCTAssertEqual(model.radarRangePreference, .fixed(10))
        XCTAssertEqual(model.radarPresentation?.rangeMiles, 10)
        XCTAssertNil(model.radarPresentation?.autoRange)
        XCTAssertEqual(model.radarPresentation?.rangeLabel, RadarText.rangeLabel(miles: 10))
    }

    // MARK: Voice alerts

    func testVoiceAlertsAreOffByDefaultAndTurningThemOnRepeatsNothing() async throws {
        let clock = ManualWallClock(start)
        let locator = ScriptedVehicleLocator()
        let speaker = RecordingRadarSpeaker()
        let model = await loadedModel(clock: clock, routes: zoneRoutes(), locator: locator, speaker: speaker)
        model.setRadarRangePreference(.fixed(25))
        model.openRadar()
        XCTAssertFalse(model.radarVoiceAlerts)
        XCTAssertEqual(model.radarPresentation?.voiceAlertsEnabled, false)
        XCTAssertEqual(model.radarPresentation?.canSpeakAlerts, true)

        drive(model, clock, locator, at: 5, mile: 1)
        drive(model, clock, locator, at: 45, mile: 4.5)
        assertKnown(model, lamp: .yellow, heading: "CURRENT CONGESTION AT", title: "US-50 East")
        XCTAssertEqual(speaker.spoken, [], "Nothing is spoken unless the driver turned voice on")

        model.setRadarVoiceAlerts(true)
        XCTAssertEqual(model.radarPresentation?.voiceAlertsEnabled, true)
        drive(model, clock, locator, at: 50, mile: 4.6)
        XCTAssertEqual(speaker.spoken, [], "The zone was already reported on screen")

        // The next zone is new, so it is spoken.
        drive(model, clock, locator, at: 90, mile: 6.2)
        XCTAssertEqual(speaker.spoken, ["Upcoming congestion on I-80 East, 2 miles ahead. Estimated delay of 12 minutes."])
    }

    func testEachZoneAndPhaseIsSpokenOnceAndNeverInsideTheGap() async throws {
        let clock = ManualWallClock(start)
        let locator = ScriptedVehicleLocator()
        let speaker = RecordingRadarSpeaker()
        let store = InMemoryPreferencesStore(initial: UserPreferences(radarRangePreference: .fixed(25), radarVoiceAlerts: true))
        let model = await loadedModel(clock: clock, routes: zoneRoutes(), locator: locator, speaker: speaker, store: store)
        XCTAssertTrue(model.radarVoiceAlerts, "The stored setting was loaded")
        model.openRadar()
        XCTAssertEqual(speaker.spoken, [], "Nothing is said before the vehicle is placed")

        let upcoming = "Upcoming congestion on US-50 East, 3 miles ahead. Estimated delay of 6 minutes."
        drive(model, clock, locator, at: 5, mile: 1)
        XCTAssertEqual(speaker.spoken, [upcoming])
        for seconds in stride(from: 6, through: 40, by: 2) as StrideThrough<TimeInterval> {
            drive(model, clock, locator, at: seconds, mile: 1 + seconds / 100)
        }
        XCTAssertEqual(speaker.spoken, [upcoming], "Once for the zone coming up")

        let entering = "Entering moderate congestion on US-50 East. Estimated delay of 6 minutes."
        drive(model, clock, locator, at: 45, mile: 4.5)
        XCTAssertEqual(speaker.spoken, [upcoming, entering])
        drive(model, clock, locator, at: 50, mile: 5)
        drive(model, clock, locator, at: 55, mile: 5.5)
        XCTAssertEqual(speaker.spoken, [upcoming, entering], "Once for entering it")

        // The heavy zone comes up 15 seconds after the last alert: dropped, and not said later.
        drive(model, clock, locator, at: 60, mile: 6.2)
        assertKnown(model, lamp: .red, heading: "UPCOMING CONGESTION AT", title: "I-80 East")
        drive(model, clock, locator, at: 70, mile: 6.4)
        drive(model, clock, locator, at: 85, mile: 6.6)
        XCTAssertEqual(speaker.spoken, [upcoming, entering], "Dropped inside the 30 second gap, not queued")

        drive(model, clock, locator, at: 100, mile: 8.5)
        XCTAssertEqual(speaker.spoken.count, 3)
        XCTAssertEqual(speaker.spoken.last, "Entering heavy congestion on I-80 East. Estimated delay of 12 minutes.")
        drive(model, clock, locator, at: 140, mile: 9.5)
        drive(model, clock, locator, at: 180, mile: 9.9)
        XCTAssertEqual(speaker.spoken.count, 3, "Clear traffic is never announced")
        XCTAssertEqual(model.radarPresentation?.lamp, .green)

        model.closeRadar()
        XCTAssertEqual(speaker.stopCount, 1)
    }
}
