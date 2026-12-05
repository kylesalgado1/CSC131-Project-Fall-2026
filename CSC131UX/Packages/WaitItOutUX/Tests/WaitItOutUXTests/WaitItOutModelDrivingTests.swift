import XCTest
@testable import WaitItOutUX

/// The driving map through the model (Traffic Radar contract, section 4.8): a trip is the
/// radar's session, and `drivingPresentation` is built with every radar update from the same
/// reading, plus the directions and the drive time of the same route answer.
///
/// Fixture clock: Mon 2026-10-26 07:00 PDT.
@MainActor
final class WaitItOutModelDrivingTests: XCTestCase {
    private let start = TestFixtures.date(2026, 10, 26, 7, 0)

    private func spans(_ highlights: [DrivingHighlight]) -> [String] {
        highlights.map { String(format: "%@ %.2f-%.2f", "\($0.tone)", $0.startMiles, $0.endMiles) }
    }

    // MARK: The simulated drive

    func testATripStartsTheDrivingMapAndEndingItClearsIt() async throws {
        let clock = ManualWallClock(start)
        let model = RadarModelFixtures.makeDemoModel(clock: clock)
        await model.loadPreferences()
        XCTAssertNil(model.drivingPresentation)

        model.openRadar()
        let driving = try XCTUnwrap(model.drivingPresentation)
        XCTAssertEqual(driving.route, RadarSimulation.mainRoute)
        XCTAssertEqual(driving.dataLabel, "Simulated traffic")
        XCTAssertEqual(driving.light.lamp, .yellow)
        XCTAssertEqual(driving.light.title, "US-50 East")
        XCTAssertEqual(driving.light.status, "Moderate · 8.4 mi ahead")
        XCTAssertEqual(driving.instruction?.text, "Bear left onto Stockton Boulevard")
        XCTAssertEqual(driving.instruction?.distance, "6.2 mi")
        XCTAssertEqual(try XCTUnwrap(driving.arrival?.minutesLeft), 26 + 6 + 18, accuracy: 1e-9)
        XCTAssertTrue(try XCTUnwrap(driving.arrival).isSimulatedOrTest)
        XCTAssertNotNil(driving.vehicle)
        XCTAssertEqual(driving.camera?.distanceMeters, DrivingCamera.distanceMeters)
        XCTAssertEqual(driving.radar, model.radarPresentation, "Built from the same radar presentation")

        model.closeRadar()
        XCTAssertNil(model.drivingPresentation)
        XCTAssertNil(model.radarPresentation)
    }

    func testTheSelectedScanDistanceDecidesWhatIsHighlightedButTheNearestSlowdownLightsTheLamp() async throws {
        let clock = ManualWallClock(start)
        let model = RadarModelFixtures.makeDemoModel(clock: clock)
        await model.loadPreferences()
        model.setRadarRangePreference(.fixed(25))
        model.openRadar()

        let driving = try XCTUnwrap(model.drivingPresentation)
        XCTAssertEqual(driving.scanMiles, 25)
        XCTAssertEqual(spans(driving.highlights), [
            "clear 0.00-8.40", "clear 10.60-18.20", "clear 21.00-25.00",
            "moderate 8.40-10.60", "heavy 18.20-21.00"
        ], "Moderate at 8.4 and heavy at 18.2 are both highlighted")
        XCTAssertEqual(driving.light.lamp, .yellow, "The driver reaches the moderate stretch first")
        XCTAssertEqual(driving.camera?.distanceMeters, DrivingCamera.distanceMeters, "The zoom does not change for a slowdown out of view")

        model.setRadarRangePreference(.fixed(5))
        let short = try XCTUnwrap(model.drivingPresentation)
        XCTAssertEqual(spans(short.highlights), ["clear 0.00-5.00"])
        XCTAssertEqual(short.light.status, "Clear · next 5 mi")
        XCTAssertEqual(short.light.lamp, .green)
    }

    func testTheLightCountsDownEntersAndPassesAsTheDriveMoves() async throws {
        let clock = ManualWallClock(start)
        let model = RadarModelFixtures.makeDemoModel(clock: clock)
        await model.loadPreferences()
        model.setRadarRangePreference(.fixed(25))
        model.openRadar()

        model.scrubRadarSimulation(toMiles: 3)
        XCTAssertEqual(model.drivingPresentation?.light.status, "Moderate · 5.4 mi ahead")
        model.scrubRadarSimulation(toMiles: 9.4)
        XCTAssertEqual(model.drivingPresentation?.light.status, "Moderate · 1.2 mi remaining")
        XCTAssertEqual(spans(model.drivingPresentation?.highlights.filter { $0.zoneID != nil } ?? []), ["moderate 9.40-10.60", "heavy 18.20-21.00"])
        model.scrubRadarSimulation(toMiles: 10.6)
        XCTAssertEqual(model.drivingPresentation?.light, DrivingLight(lamp: .red, title: "I-80 East", status: "Heavy · 7.6 mi ahead", reason: nil))
        model.scrubRadarSimulation(toMiles: 21.0)
        XCTAssertEqual(model.drivingPresentation?.light.lamp, .green)
        XCTAssertEqual(model.drivingPresentation?.light.title, "I-80 East", "The road from the directions names a clear reading")

        // Driving moves it too: the clock advances the drive and the banner counts down.
        model.scrubRadarSimulation(toMiles: 7.0)
        XCTAssertEqual(model.drivingPresentation?.instruction?.text, "Turn right onto US-50 East")
        XCTAssertEqual(model.drivingPresentation?.instruction?.distance, "0.5 mi")
        model.startRadarSimulation()
        clock.advance(by: 0.5)
        model.radarTick(at: clock.now())
        let distance = try XCTUnwrap(model.drivingPresentation?.instruction?.distance)
        XCTAssertNotEqual(distance, "0.5 mi", "Half a second at 60 mph and 30 times real time is a quarter mile")
    }

    func testTheUsualColourAndTheHighlightsCoverTheRouteAheadOnceWithoutOverlap() async throws {
        let clock = ManualWallClock(start)
        let model = RadarModelFixtures.makeDemoModel(clock: clock)
        await model.loadPreferences()
        model.setRadarRangePreference(.fixed(5))
        model.openRadar()
        // Just before the moderate stretch: it must be drawn yellow, with nothing drawn over it.
        model.scrubRadarSimulation(toMiles: 8.2)
        let driving = try XCTUnwrap(model.drivingPresentation)
        let route = try XCTUnwrap(driving.route)
        XCTAssertEqual(spans(driving.highlights), ["clear 8.20-8.40", "clear 10.60-13.20", "moderate 8.40-10.60"])
        let usual = driving.usualRouteAhead.map { line -> (Double, Double) in
            let first = route.snap(line[0])?.miles ?? .nan
            let last = route.snap(line[line.count - 1])?.miles ?? .nan
            return (first, last)
        }
        XCTAssertEqual(usual.count, 1)
        XCTAssertEqual(usual[0].0, 13.2, accuracy: 0.01, "The usual colour starts where the scan ends")
        XCTAssertEqual(usual[0].1, route.totalMiles, accuracy: 0.01)
        let pieces = (driving.highlights.map { ($0.startMiles, $0.endMiles) } + usual).sorted { $0.0 < $1.0 }
        XCTAssertEqual(pieces.first?.0 ?? .nan, 8.2, accuracy: 0.01)
        for (left, right) in zip(pieces, pieces.dropFirst()) {
            XCTAssertEqual(left.1, right.0, accuracy: 0.01, "Each piece starts where the last ends: no gap and no overlap")
        }

        model.setRadarSimulationTrafficAvailable(false)
        let unknown = try XCTUnwrap(model.drivingPresentation)
        XCTAssertEqual(unknown.highlights, [])
        XCTAssertEqual(unknown.usualRouteAhead.count, 1, "Unknown traffic keeps the whole route ahead in its usual colour")
    }

    func testARecalculatedRouteReplacesTheOldHighlights() async throws {
        let clock = ManualWallClock(start)
        let model = RadarModelFixtures.makeDemoModel(clock: clock)
        await model.loadPreferences()
        model.setRadarRangePreference(.fixed(25))
        model.openRadar()
        XCTAssertEqual(Set(model.drivingPresentation?.highlights.compactMap(\.zoneID) ?? []), ["simulation.us-50-east", "simulation.i-80-east"])

        model.recalculateRadarSimulation()
        let driving = try XCTUnwrap(model.drivingPresentation)
        XCTAssertEqual(driving.route, RadarSimulation.recalculatedRoute)
        XCTAssertEqual(driving.highlights.compactMap(\.zoneID), ["simulation.business-80-east"])
        XCTAssertTrue(driving.highlights.allSatisfy { highlight in
            highlight.coordinates.allSatisfy { coordinate in
                (RadarSimulation.recalculatedRoute.snap(coordinate)?.distanceMeters ?? .infinity) < 1
            }
        }, "Every highlight lies on the new route")
        XCTAssertEqual(driving.instruction?.text, "Keep left onto Capital City Freeway")
    }

    func testUnavailableTrafficKeepsTheUsualRouteColourAndDimsTheLamps() async throws {
        let clock = ManualWallClock(start)
        let model = RadarModelFixtures.makeDemoModel(clock: clock)
        await model.loadPreferences()
        model.openRadar()
        model.setRadarSimulationTrafficAvailable(false)
        let driving = try XCTUnwrap(model.drivingPresentation)
        XCTAssertEqual(driving.highlights, [])
        XCTAssertNil(driving.light.lamp)
        XCTAssertEqual(driving.light.status, "Traffic unavailable")
        XCTAssertEqual(driving.light.reason, "Traffic could not be loaded")
        XCTAssertNotNil(driving.instruction, "Directions do not depend on traffic")
    }

    func testUnknownSimulatedTrafficLeavesOnlyTheMilesUntilItIsKnownAgain() async throws {
        let clock = ManualWallClock(start)
        let model = RadarModelFixtures.makeDemoModel(clock: clock)
        await model.loadPreferences()
        model.openRadar()
        model.setRadarSimulationTrafficAvailable(false)
        let unknown = try XCTUnwrap(model.drivingPresentation?.arrival)
        XCTAssertNil(unknown.minutesLeft, "The delays ahead are not known, so no time is shown as if the road were clear")
        XCTAssertNil(unknown.arrival)
        XCTAssertEqual(unknown.milesLeft, RadarSimulation.mainRoute.totalMiles, accuracy: 0.01)
        XCTAssertTrue(unknown.isSimulatedOrTest)

        model.setRadarSimulationTrafficAvailable(true)
        XCTAssertEqual(try XCTUnwrap(model.drivingPresentation?.arrival?.minutesLeft), 26 + 6 + 18, accuracy: 1e-9)
    }

    func testTheSimulatedDriveShowsNoTimeOnceItHasArrived() async throws {
        let clock = ManualWallClock(start)
        let model = RadarModelFixtures.makeDemoModel(clock: clock)
        await model.loadPreferences()
        model.openRadar()
        model.scrubRadarSimulation(toMiles: RadarSimulation.mainRoute.totalMiles)
        let driving = try XCTUnwrap(model.drivingPresentation)
        XCTAssertEqual(driving.instruction?.kind, .arrived)
        XCTAssertNil(driving.arrival?.minutesLeft, "No minute is left to show under You have arrived")
        XCTAssertNil(driving.arrival?.arrival)
        XCTAssertEqual(driving.arrival?.milesLeft ?? .nan, 0, accuracy: 0.01)
    }

    // MARK: A real drive

    private func liveModel(clock: ManualWallClock, locator: ScriptedVehicleLocator, answer: @escaping @Sendable () -> RouteAnswer) async -> WaitItOutModel {
        await liveModel(clock: clock, locator: locator, routes: ScriptedTrafficRouteProvider { _, _ in answer() })
    }

    private func liveModel(clock: ManualWallClock, locator: ScriptedVehicleLocator, routes: ScriptedTrafficRouteProvider) async -> WaitItOutModel {
        let model = RadarModelFixtures.makeLiveModel(clock: clock, routes: routes, locator: locator)
        await model.loadPreferences()
        await model.waitForRoute()
        return model
    }

    /// Moves the clock to `seconds` after the start, reports `fix` measured then, ticks, and
    /// waits for any route request the tick started.
    private func drive(_ model: WaitItOutModel, _ clock: ManualWallClock, _ locator: ScriptedVehicleLocator, at seconds: TimeInterval, fix: (Date) -> VehicleFix) async {
        let now = start.addingTimeInterval(seconds)
        clock.set(now)
        locator.send(fix(now))
        model.radarTick(at: now)
        await model.waitForRoute()
    }

    /// The test route north with both zones, 30 minutes of drive time and its own directions.
    nonisolated private static func northAnswer(checkedAt: Date) -> RouteAnswer {
        RouteAnswer(
            geometry: RadarModelFixtures.northGeometry(),
            traffic: TrafficReading(level: .moderate, liveMinutes: 30, freeFlowMinutes: 20, checkedAt: checkedAt, isFixture: false),
            congestion: RadarModelFixtures.congestion(checkedAt: checkedAt),
            guidance: RouteGuidance(steps: [
                RouteStep(atMiles: 0, maneuver: .depart, road: "Capitol Mall"),
                RouteStep(atMiles: 3, maneuver: .turnRight, road: "J Street"),
                RouteStep(atMiles: 10, maneuver: .arrive)
            ], origin: .service)
        )
    }

    /// Another path from the same start, due east for 8 miles, that differs from the north
    /// answer in everything: its zone, its drive time (16 minutes) and its directions.
    nonisolated private static let eastZone = CongestionZone(id: "east", startMiles: 2, endMiles: 3, severity: .heavy, delayMinutes: 9, roadName: "Business 80 East", direction: .east, kind: .jam)

    nonisolated private static func eastAnswer(checkedAt: Date) -> RouteAnswer {
        RouteAnswer(
            geometry: RadarModelFixtures.eastGeometry(),
            traffic: TrafficReading(level: .heavy, liveMinutes: 16, freeFlowMinutes: 10, checkedAt: checkedAt, isFixture: false),
            congestion: RadarModelFixtures.congestion([eastZone], checkedAt: checkedAt),
            guidance: RouteGuidance(steps: [
                RouteStep(atMiles: 0, maneuver: .depart, road: "Folsom Boulevard"),
                RouteStep(atMiles: 5, maneuver: .keepLeft, road: "Capital City Freeway"),
                RouteStep(atMiles: 8, maneuver: .arrive)
            ], origin: .service)
        )
    }

    private func assertOnRoute(_ highlights: [DrivingHighlight], _ route: RadarRoute, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(highlights.isEmpty, message, file: file, line: line)
        XCTAssertTrue(highlights.allSatisfy { highlight in
            highlight.coordinates.allSatisfy { (route.snap($0)?.distanceMeters ?? .infinity) < 1 }
        }, message, file: file, line: line)
    }

    func testARealDriveUsesTheDirectionsAndDriveTimeOfItsOwnAnswer() async throws {
        let clock = ManualWallClock(start)
        let locator = ScriptedVehicleLocator()
        let start = self.start
        let model = await liveModel(clock: clock, locator: locator) {
            RouteAnswer(
                geometry: RadarModelFixtures.northGeometry(),
                traffic: TrafficReading(level: .moderate, liveMinutes: 30, freeFlowMinutes: 20, checkedAt: start, isFixture: false),
                congestion: RadarModelFixtures.congestion(checkedAt: start),
                guidance: RouteGuidance(steps: [
                    RouteStep(atMiles: 0, maneuver: .depart, road: "Capitol Mall"),
                    RouteStep(atMiles: 3, maneuver: .turnRight, road: "J Street"),
                    RouteStep(atMiles: 10, maneuver: .arrive)
                ], origin: .service)
            )
        }
        model.openRadar()
        let waiting = try XCTUnwrap(model.drivingPresentation)
        XCTAssertNil(waiting.route, "Nothing suggests where the vehicle is before it is placed")
        XCTAssertNil(waiting.vehicle)
        XCTAssertNil(waiting.instruction)
        XCTAssertEqual(waiting.waitingText, "Waiting for your position")
        XCTAssertEqual(waiting.light.status, "Traffic unavailable")

        let now = start.addingTimeInterval(5)
        clock.set(now)
        locator.send(RadarModelFixtures.fix(mile: 1, at: now))
        let driving = try XCTUnwrap(model.drivingPresentation)
        XCTAssertNotNil(driving.vehicle)
        XCTAssertNil(driving.dataLabel, "Live traffic carries no label")
        XCTAssertEqual(driving.instruction?.text, "Turn right onto J Street")
        XCTAssertEqual(driving.radar.progressMiles, 1, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(driving.arrival?.minutesLeft), 27, accuracy: 0.1, "30 minutes for 10 miles, 9 left")
        XCTAssertEqual(driving.light.status, "Moderate · 3 mi ahead")
        XCTAssertEqual(driving.light.title, "US-50 East")
    }

    func testARealDriveWithoutDirectionsNeverShowsATurn() async throws {
        let clock = ManualWallClock(start)
        let locator = ScriptedVehicleLocator()
        let start = self.start
        let model = await liveModel(clock: clock, locator: locator) {
            RadarModelFixtures.answer(RadarModelFixtures.congestion(checkedAt: start))
        }
        model.openRadar()
        let now = start.addingTimeInterval(5)
        clock.set(now)
        locator.send(RadarModelFixtures.fix(mile: 2, at: now))
        let instruction = try XCTUnwrap(model.drivingPresentation?.instruction)
        XCTAssertEqual(instruction.text, "Follow the route")
        XCTAssertEqual(instruction.symbol, "arrow.up")
        XCTAssertNil(model.drivingPresentation?.arrival?.minutesLeft, "No drive time came with the answer")
        XCTAssertEqual(model.drivingPresentation?.arrival?.milesLeft ?? 0, 8, accuracy: 0.01)
    }

    func testTestTrafficFromTheBackendIsLabeledAndNeverCalledLive() async throws {
        let clock = ManualWallClock(start)
        let locator = ScriptedVehicleLocator()
        let start = self.start
        let model = await liveModel(clock: clock, locator: locator) {
            RouteAnswer(
                geometry: RadarModelFixtures.northGeometry(),
                traffic: TrafficReading(level: .moderate, liveMinutes: 30, freeFlowMinutes: 20, checkedAt: start, isFixture: true),
                congestion: RadarModelFixtures.congestion(checkedAt: start, origin: .fixture)
            )
        }
        model.openRadar()
        await drive(model, clock, locator, at: 5) { RadarModelFixtures.fix(mile: 1, at: $0) }
        let driving = try XCTUnwrap(model.drivingPresentation)
        XCTAssertEqual(driving.radar.source, .fixture(checkedAt: start))
        XCTAssertEqual(driving.dataLabel, "Test traffic data")
        let arrival = try XCTUnwrap(driving.arrival)
        XCTAssertTrue(arrival.isSimulatedOrTest)
        XCTAssertEqual(try XCTUnwrap(arrival.minutesLeft), 27, accuracy: 0.1, "Still scaled from the answer's own drive time")
    }

    /// A re-ask that returns another path mid-drive. While it is held back (contract section
    /// 4.1) the route, its highlights, its directions and its drive time all stay those of the
    /// answer on hand; once a fix lands on the new path, all of them are the new answer's.
    func testARerouteKeepsEachAnswersDirectionsAndDriveTimeWithItsOwnRoute() async throws {
        let start = self.start
        let clock = ManualWallClock(start)
        let locator = ScriptedVehicleLocator()
        let routes = ScriptedTrafficRouteProvider { _, _ in Self.northAnswer(checkedAt: start) }
        let model = await liveModel(clock: clock, locator: locator, routes: routes)
        model.setRadarRangePreference(.fixed(25))
        model.openRadar()
        await drive(model, clock, locator, at: 5) { RadarModelFixtures.fix(mile: 1, at: $0) }
        let north = try XCTUnwrap(RadarRoute(geometry: RadarModelFixtures.northGeometry()))
        let east = try XCTUnwrap(RadarRoute(geometry: RadarModelFixtures.eastGeometry()))
        XCTAssertEqual(model.drivingPresentation?.instruction?.text, "Turn right onto J Street")

        let later = start.addingTimeInterval(300)
        await routes.setResponder { _, _ in Self.eastAnswer(checkedAt: later) }
        await drive(model, clock, locator, at: 300) { RadarModelFixtures.fix(mile: 1.2, at: $0) }
        let asked = await routes.requestCount()
        XCTAssertEqual(asked, 2, "The re-ask went out and its answer came back")

        // Held back: everything is still the north answer's.
        let held = try XCTUnwrap(model.drivingPresentation)
        XCTAssertEqual(held.route, north)
        XCTAssertEqual(held.radar.source, .tomTom(checkedAt: start))
        XCTAssertEqual(Set(held.highlights.compactMap(\.zoneID)), ["a", "b"])
        assertOnRoute(held.highlights, north, "Every held-back highlight lies on the north route")
        XCTAssertEqual(held.instruction?.text, "Turn right onto J Street", "The north answer's directions stay with the north route")
        XCTAssertEqual(try XCTUnwrap(held.arrival?.minutesLeft), 30 * 8.8 / 10, accuracy: 0.1, "The north answer's drive time")
        XCTAssertEqual(held.light.title, "US-50 East")

        // A fix on the east path takes the new answer, whole.
        await drive(model, clock, locator, at: 310) { RadarModelFixtures.eastFix(mile: 0.2, at: $0) }
        let rerouted = try XCTUnwrap(model.drivingPresentation)
        XCTAssertEqual(rerouted.route, east)
        XCTAssertEqual(rerouted.radar.source, .tomTom(checkedAt: later))
        XCTAssertEqual(rerouted.radar.progressMiles, 0.2, accuracy: 0.01)
        XCTAssertEqual(rerouted.highlights.compactMap(\.zoneID), ["east"], "Only the new answer's zone")
        assertOnRoute(rerouted.highlights, east, "Every highlight lies on the east route")
        XCTAssertEqual(rerouted.instruction?.text, "Keep left onto Capital City Freeway", "The banner uses the new answer's steps")
        XCTAssertEqual(rerouted.instruction?.distance, "4.8 mi")
        XCTAssertEqual(try XCTUnwrap(rerouted.arrival?.minutesLeft), 16 * 7.8 / 8, accuracy: 0.1, "The new answer's drive time")
        XCTAssertEqual(rerouted.light.title, "Business 80 East")
    }

    /// A held-back answer whose path the vehicle never reaches: once the answer on hand is out
    /// of date, nothing of it is left on the driving map, neither its directions nor its time.
    func testAHeldBackRerouteNeverReachedLeavesNothingOfTheOldRouteOnceItIsOutOfDate() async throws {
        let start = self.start
        let clock = ManualWallClock(start)
        let locator = ScriptedVehicleLocator()
        let routes = ScriptedTrafficRouteProvider { _, _ in Self.northAnswer(checkedAt: start) }
        let model = await liveModel(clock: clock, locator: locator, routes: routes)
        model.openRadar()
        await drive(model, clock, locator, at: 5) { RadarModelFixtures.fix(mile: 1, at: $0) }
        let later = start.addingTimeInterval(300)
        await routes.setResponder { _, _ in Self.eastAnswer(checkedAt: later) }
        await drive(model, clock, locator, at: 300) { RadarModelFixtures.fix(mile: 1.2, at: $0) }
        XCTAssertEqual(model.drivingPresentation?.instruction?.text, "Turn right onto J Street")

        await drive(model, clock, locator, at: 600) { RadarModelFixtures.fix(mile: 3.6, at: $0) }
        let expired = try XCTUnwrap(model.drivingPresentation)
        XCTAssertNil(expired.route, "The vehicle is not on the new path")
        XCTAssertEqual(expired.highlights, [])
        XCTAssertNil(expired.instruction, "The old route's directions are not kept")
        XCTAssertNil(expired.arrival, "Nor its drive time")
        XCTAssertNotNil(expired.waitingText)
    }
}
