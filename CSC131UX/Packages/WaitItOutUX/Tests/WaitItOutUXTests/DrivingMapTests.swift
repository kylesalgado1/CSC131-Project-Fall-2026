import XCTest
@testable import WaitItOutUX

/// The driving map's pure parts (Traffic Radar contract, section 4.8): the highlights along the
/// route, the small light's two lines, the turn banner, the arrival estimate and the camera.
/// The route is the contract's scenario route (26 miles; US-50 East moderate from 8.4 to 10.6
/// with 6 minutes of delay, I-80 East heavy from 18.2 to 21.0 with 18), laid due north.
final class DrivingMapTests: XCTestCase {
    private let now = TestFixtures.date(2026, 10, 26, 7, 0)

    private let moderate = CongestionZone(id: "us50", startMiles: 8.4, endMiles: 10.6, severity: .moderate, delayMinutes: 6, roadName: "US-50 East", direction: .east, kind: .jam)
    private let heavy = CongestionZone(id: "i80", startMiles: 18.2, endMiles: 21.0, severity: .heavy, delayMinutes: 18, roadName: "I-80 East", direction: .east, kind: .jam)

    private var route: RadarRoute {
        let points = (0...26).map { RadarTestFixtures.north(Double($0)) }
        guard let route = RadarRoute(points: points, totalMiles: 26) else {
            XCTFail("The test route must measure")
            return RadarSimulation.mainRoute
        }
        return route
    }

    private func known(_ zones: [CongestionZone]? = nil, roads: [RoadStretch] = []) -> RadarTraffic {
        .known(RouteCongestion(zones: zones ?? [moderate, heavy], roads: roads, checkedAt: now, origin: .tomTom))
    }

    private func spans(_ highlights: [DrivingHighlight]) -> [String] {
        highlights.map { String(format: "%@ %.2f-%.2f", "\($0.tone)", $0.startMiles, $0.endMiles) }
    }

    // MARK: Highlights

    func testTheUsersExampleHighlightsBothStretchesWithin25Miles() {
        let highlights = DrivingHighlights.make(route: route, traffic: known(), progressMiles: 0, rangeMiles: 25)
        XCTAssertEqual(spans(highlights), [
            "clear 0.00-8.40", "clear 10.60-18.20", "clear 21.00-25.00",
            "moderate 8.40-10.60",
            "heavy 18.20-21.00"
        ])
    }

    func testAZoneBeyondTheScanIsNotHighlightedAndItsRoadIsNotCalledClear() {
        let highlights = DrivingHighlights.make(route: route, traffic: known(), progressMiles: 0, rangeMiles: 10)
        XCTAssertEqual(spans(highlights), ["clear 0.00-8.40", "moderate 8.40-10.60"],
                       "The moderate zone starts within 10 miles and is shown whole; nothing past it is coloured")
    }

    func testInsideAZoneOnlyTheRestOfItAheadIsHighlighted() {
        let highlights = DrivingHighlights.make(route: route, traffic: known(), progressMiles: 9.4, rangeMiles: 5)
        XCTAssertEqual(spans(highlights), ["clear 10.60-14.40", "moderate 9.40-10.60"])
        XCTAssertTrue(highlights.allSatisfy { $0.startMiles >= 9.4 }, "Nothing behind the vehicle is coloured")
    }

    func testAPassedZoneIsDroppedAndTheNextOneIsShown() {
        let highlights = DrivingHighlights.make(route: route, traffic: known(), progressMiles: 10.6, rangeMiles: 25)
        XCTAssertEqual(spans(highlights), ["clear 10.60-18.20", "clear 21.00-26.00", "heavy 18.20-21.00"])
    }

    func testUnknownTrafficHighlightsNothingAndConfirmedClearIsGreen() {
        XCTAssertEqual(DrivingHighlights.make(route: route, traffic: .unknown(.outOfDate), progressMiles: 3, rangeMiles: 25), [])
        let clear = DrivingHighlights.make(route: route, traffic: known([]), progressMiles: 3, rangeMiles: 5)
        XCTAssertEqual(spans(clear), ["clear 3.00-8.00"])
    }

    func testAHighlightFollowsTheRoadAroundACorner() throws {
        // North for 2 miles, then east for 2: the zone from 1.5 to 2.5 turns the corner.
        let corner = RadarTestFixtures.north(2)
        let points = [RadarTestFixtures.origin, RadarTestFixtures.north(1), corner, RadarTestFixtures.east(1, of: corner), RadarTestFixtures.east(2, of: corner)]
        let bent = try XCTUnwrap(RadarRoute(points: points, totalMiles: 4))
        let zone = CongestionZone(id: "z", startMiles: 1.5, endMiles: 2.5, severity: .heavy)
        let traffic = RadarTraffic.known(RouteCongestion(zones: [zone], checkedAt: now, origin: .tomTom))
        let highlight = try XCTUnwrap(DrivingHighlights.make(route: bent, traffic: traffic, progressMiles: 0, rangeMiles: 3).first { $0.zoneID == "z" })
        XCTAssertTrue(highlight.coordinates.contains(corner), "The highlight is drawn on the route's own points, corner included")
        XCTAssertEqual(highlight.coordinates.count, 3)
    }

    func testClearGapsAroundOverlappingAndTouchingZones() {
        let gaps = DrivingHighlights.clearGaps(from: 0, to: 10, around: [(2, 4), (3, 5), (5, 6), (9, 12)])
        XCTAssertEqual(gaps.map { [$0.start, $0.end] }, [[0, 2], [6, 9]])
    }

    // MARK: The light's lines

    private func light(progress: Double, range: Double = 25, traffic: RadarTraffic? = nil) -> DrivingLight {
        let reading = RadarReading.make(traffic: traffic ?? known(), progressMiles: progress, rangeMiles: range, routeMiles: 26)
        return DrivingLight.make(reading: reading, roadName: "Capitol Mall")
    }

    func testTheLightCountsDownEntersAndPassesTheSlowdowns() {
        XCTAssertEqual(light(progress: 0), DrivingLight(lamp: .yellow, title: "US-50 East", status: "Moderate · 8.4 mi ahead", reason: nil),
                       "Both stretches are in range and the nearer, moderate one lights the lamp")
        XCTAssertEqual(light(progress: 3).status, "Moderate · 5.4 mi ahead")
        XCTAssertEqual(light(progress: 8.35).status, "Moderate · 250 ft ahead")
        XCTAssertEqual(light(progress: 9.4), DrivingLight(lamp: .yellow, title: "US-50 East", status: "Moderate · 1.2 mi remaining", reason: nil))
        XCTAssertEqual(light(progress: 10.6), DrivingLight(lamp: .red, title: "I-80 East", status: "Heavy · 7.6 mi ahead", reason: nil))
        XCTAssertEqual(light(progress: 19), DrivingLight(lamp: .red, title: "I-80 East", status: "Heavy · 2 mi remaining", reason: nil))
        XCTAssertEqual(light(progress: 21), DrivingLight(lamp: .green, title: "Capitol Mall", status: "Clear · next 5 mi", reason: nil))
        XCTAssertEqual(light(progress: 3, range: 5), DrivingLight(lamp: .green, title: "Capitol Mall", status: "Clear · next 5 mi", reason: nil),
                       "Green only for the scanned stretch the service confirmed")
    }

    func testUnknownTrafficDimsEveryLampAndSaysWhy() {
        let unknown = light(progress: 3, traffic: .unknown(.noPosition))
        XCTAssertNil(unknown.lamp)
        XCTAssertEqual(unknown.status, "Traffic unavailable")
        XCTAssertEqual(unknown.reason, "Waiting for your position")
        XCTAssertEqual(unknown.accessibilityLabel, "Traffic light: no lamp lit. Capitol Mall. Traffic unavailable. Waiting for your position.")
        XCTAssertEqual(light(progress: 0).accessibilityLabel, "Traffic light: yellow. US-50 East. Moderate · 8.4 mi ahead.")
    }

    /// Minor stretches are for the overview line only: on the driving map a route with
    /// nothing but minor stretches is clear, green over the scan, and lights the green lamp.
    func testMinorStretchesNeverColourTheDrivingMapOrLightALamp() {
        let minor = [
            MinorStretch(id: "m1", startMiles: 2, endMiles: 3, delayMinutes: 2, roadName: "J Street"),
            MinorStretch(id: "m2", startMiles: 5, endMiles: 6, delayMinutes: nil),
        ]
        let onlyMinor = RadarTraffic.known(RouteCongestion(zones: [], checkedAt: now, origin: .tomTom,
                                                           minorStretches: minor, unmarkedLevel: .moderate, unmarkedDelayMinutes: 6))
        XCTAssertEqual(spans(DrivingHighlights.make(route: route, traffic: onlyMinor, progressMiles: 0, rangeMiles: 10)), ["clear 0.00-10.00"])
        XCTAssertEqual(light(progress: 0, range: 10, traffic: onlyMinor), DrivingLight(lamp: .green, title: "Capitol Mall", status: "Clear · next 10 mi", reason: nil))
        let withZones = RadarTraffic.known(RouteCongestion(zones: [moderate, heavy], checkedAt: now, origin: .tomTom,
                                                           minorStretches: minor, unmarkedLevel: .light, unmarkedDelayMinutes: 1))
        XCTAssertEqual(DrivingHighlights.make(route: route, traffic: withZones, progressMiles: 0, rangeMiles: 25),
                       DrivingHighlights.make(route: route, traffic: known(), progressMiles: 0, rangeMiles: 25),
                       "Zones alone decide the driving map")
    }

    // MARK: The turn banner

    private let guidance = RouteGuidance(steps: RadarSimulation.mainSteps, origin: .simulation)

    private func instruction(_ progress: Double, guidance: RouteGuidance? = nil, road: String? = nil) -> DrivingInstruction {
        DrivingInstruction.make(guidance: guidance ?? self.guidance, progressMiles: progress, routeMiles: 26, roadName: road, destinationName: "Sacramento State")
    }

    func testTheBannerShowsTheNextStepAndCountsDownToIt() {
        let first = instruction(0)
        XCTAssertEqual(first.text, "Bear left onto Stockton Boulevard")
        XCTAssertEqual(first.distance, "6.2 mi")
        XCTAssertEqual(first.symbol, "arrow.up.left")

        let turn = instruction(7.0)
        XCTAssertEqual(turn.text, "Turn right onto US-50 East")
        XCTAssertEqual(turn.distance, "0.5 mi")
        XCTAssertEqual(turn.symbol, "arrow.turn.up.right")
        XCTAssertEqual(turn.accessibilityLabel, "In 0.5 mi, turn right onto US-50 East.")
        XCTAssertEqual(instruction(7.495).text, "Turn right onto US-50 East")
        XCTAssertEqual(instruction(7.5).text, "Turn right onto US-50 East", "At the step itself")
        XCTAssertEqual(instruction(7.505).text, "Turn right onto US-50 East", "A step is held until the vehicle is just past it")
        XCTAssertEqual(instruction(7.505).kind, .step(RadarSimulation.mainSteps[2], milesAway: 0), "Behind the vehicle it is never a negative distance")
        XCTAssertEqual(instruction(7.52).text, "Turn left onto I-80 East", "More than 0.01 mile past it, the next step")

        XCTAssertEqual(instruction(7.6).text, "Turn left onto I-80 East")
        XCTAssertEqual(instruction(25).text, "Arrive at Sacramento State")
        XCTAssertEqual(instruction(25.99).kind, .arrived)
        XCTAssertEqual(instruction(25.99).text, "You have arrived")
    }

    func testWithoutDirectionsTheBannerNeverInventsATurn() {
        let banner = DrivingInstruction.make(guidance: nil, progressMiles: 6, routeMiles: 26, roadName: "US-50 East", destinationName: "Sacramento State")
        XCTAssertEqual(banner.kind, .followRoute(milesLeft: 20))
        XCTAssertEqual(banner.text, "Follow the route")
        XCTAssertEqual(banner.symbol, "arrow.up")
        XCTAssertEqual(banner.distance, "20 mi")
        XCTAssertEqual(banner.detail, "On US-50 East to Sacramento State")
        XCTAssertEqual(DrivingInstruction.make(guidance: RouteGuidance(steps: [], origin: .service), progressMiles: 6, routeMiles: 26, roadName: nil, destinationName: nil).detail,
                       "To your destination")
    }

    func testEveryManeuverHasWordsWithAndWithoutARoad() {
        for maneuver in RouteManeuver.allCases {
            let bare = DrivingInstruction.text(for: RouteStep(atMiles: 1, maneuver: maneuver), destinationName: nil)
            let named = DrivingInstruction.text(for: RouteStep(atMiles: 1, maneuver: maneuver, road: "J Street"), destinationName: nil)
            XCTAssertFalse(bare.isEmpty)
            XCTAssertFalse(bare.contains("  "))
            if maneuver != .arrive {
                XCTAssertTrue(named.contains("J Street"), "\(maneuver): \(named)")
            }
            XCTAssertFalse(DrivingInstruction.symbol(for: maneuver).isEmpty)
        }
        XCTAssertEqual(DrivingInstruction.text(for: RouteStep(atMiles: 1, maneuver: .turnLeft, road: "  "), destinationName: nil), "Turn left")
    }

    // MARK: Arrival

    private func reading(liveMinutes: Double, isFixture: Bool = false) -> TrafficReading {
        TrafficReading(level: .moderate, liveMinutes: liveMinutes, freeFlowMinutes: 30, checkedAt: now, isFixture: isFixture)
    }

    func testALiveArrivalScalesTheBackendsDriveTimeByTheRouteLeft() throws {
        let arrival = DrivingArrival.make(basis: .liveTraffic(reading(liveMinutes: 40)), receivedAt: now, progressMiles: 13, routeMiles: 26, zones: [], now: now.addingTimeInterval(60))
        XCTAssertEqual(try XCTUnwrap(arrival.minutesLeft), 20, accuracy: 1e-9)
        XCTAssertEqual(arrival.arrival, now.addingTimeInterval(60 + 20 * 60))
        XCTAssertEqual(arrival.milesText, "13 mi")
        XCTAssertEqual(arrival.minutesText, "20 min")
        XCTAssertFalse(arrival.isSimulatedOrTest)
    }

    func testAnOldOrMissingDriveTimeLeavesOnlyTheMiles() {
        let late = DrivingArrival.make(basis: .liveTraffic(reading(liveMinutes: 40)), receivedAt: now, progressMiles: 13, routeMiles: 26, zones: [], now: now.addingTimeInterval(TrafficReading.lifetime))
        XCTAssertNil(late.minutesLeft)
        XCTAssertNil(late.arrival)
        XCTAssertEqual(late.milesLeft, 13)
        let earlierClock = DrivingArrival.make(basis: .liveTraffic(reading(liveMinutes: 40)), receivedAt: now, progressMiles: 13, routeMiles: 26, zones: [], now: now.addingTimeInterval(-5))
        XCTAssertNil(earlierClock.minutesLeft)
        XCTAssertNil(DrivingArrival.make(basis: nil, receivedAt: now, progressMiles: 13, routeMiles: 26, zones: [], now: now).minutesLeft)
        XCTAssertTrue(DrivingArrival.make(basis: .liveTraffic(reading(liveMinutes: 40, isFixture: true)), receivedAt: now, progressMiles: 0, routeMiles: 26, zones: [], now: now).isSimulatedOrTest)
    }

    func testASimulatedArrivalAddsTheDelaysStillAhead() throws {
        let start = DrivingArrival.make(basis: .simulation(speedMph: 60), receivedAt: nil, progressMiles: 0, routeMiles: 26, zones: [moderate, heavy], now: now)
        XCTAssertEqual(try XCTUnwrap(start.minutesLeft), 26 + 6 + 18, accuracy: 1e-9)
        let inside = DrivingArrival.make(basis: .simulation(speedMph: 60), receivedAt: nil, progressMiles: 9.5, routeMiles: 26, zones: [moderate, heavy], now: now)
        XCTAssertEqual(try XCTUnwrap(inside.minutesLeft), 16.5 + 3 + 18, accuracy: 1e-9, "Half of the moderate zone is left")
        XCTAssertTrue(inside.isSimulatedOrTest)
        XCTAssertNil(DrivingArrival.make(basis: .simulation(speedMph: 0), receivedAt: nil, progressMiles: 0, routeMiles: 26, zones: [], now: now).minutesLeft)
    }

    func testASimulatedArrivalWithUnknownTrafficLeavesOnlyTheMiles() throws {
        let unknown = DrivingArrival.make(basis: .simulation(speedMph: 60), receivedAt: nil, progressMiles: 6, routeMiles: 26, zones: nil, now: now)
        XCTAssertNil(unknown.minutesLeft, "The delays ahead are not known, so the free-flow time is not shown as if clear")
        XCTAssertNil(unknown.arrival)
        XCTAssertNil(unknown.minutesText)
        XCTAssertEqual(unknown.milesLeft, 20)
        XCTAssertTrue(unknown.isSimulatedOrTest)
        let clear = DrivingArrival.make(basis: .simulation(speedMph: 60), receivedAt: nil, progressMiles: 6, routeMiles: 26, zones: [], now: now)
        XCTAssertEqual(try XCTUnwrap(clear.minutesLeft), 20, accuracy: 1e-9, "Traffic confirmed clear is the free-flow time")
        XCTAssertEqual(clear.arrival, now.addingTimeInterval(20 * 60))
        let live = DrivingArrival.make(basis: .liveTraffic(reading(liveMinutes: 40)), receivedAt: now, progressMiles: 13, routeMiles: 26, zones: nil, now: now)
        XCTAssertEqual(try XCTUnwrap(live.minutesLeft), 20, accuracy: 1e-9, "The live drive time already counts the traffic")
    }

    func testAtTheEndOfTheRouteThereIsNoTimeLeftToShow() throws {
        for progress in [26.0, 25.99] {
            let real = DrivingArrival.make(basis: .liveTraffic(reading(liveMinutes: 40)), receivedAt: now, progressMiles: progress, routeMiles: 26, zones: nil, now: now)
            XCTAssertNil(real.minutesLeft, "At \(progress): the banner says You have arrived")
            XCTAssertNil(real.arrival)
            XCTAssertFalse(real.isSimulatedOrTest)
            XCTAssertEqual(real.milesLeft, 26 - progress, accuracy: 1e-9)
            let fixture = DrivingArrival.make(basis: .liveTraffic(reading(liveMinutes: 40, isFixture: true)), receivedAt: now, progressMiles: progress, routeMiles: 26, zones: nil, now: now)
            XCTAssertNil(fixture.minutesLeft)
            XCTAssertTrue(fixture.isSimulatedOrTest, "Test data stays labeled at the end")
            let simulated = DrivingArrival.make(basis: .simulation(speedMph: 60), receivedAt: nil, progressMiles: progress, routeMiles: 26, zones: [moderate, heavy], now: now)
            XCTAssertNil(simulated.minutesLeft, "At \(progress)")
            XCTAssertNil(simulated.arrival)
            XCTAssertTrue(simulated.isSimulatedOrTest)
            XCTAssertEqual(instruction(progress).kind, .arrived, "The bar and the banner agree")
        }
        let near = DrivingArrival.make(basis: .liveTraffic(reading(liveMinutes: 40)), receivedAt: now, progressMiles: 25.9, routeMiles: 26, zones: nil, now: now)
        XCTAssertEqual(try XCTUnwrap(near.minutesLeft), 40 * 0.1 / 26, accuracy: 1e-9, "A tenth of a mile out the time is still shown")
        XCTAssertNotEqual(instruction(25.9).kind, .arrived)
        XCTAssertNotNil(DrivingArrival.make(basis: .simulation(speedMph: 60), receivedAt: nil, progressMiles: 25.9, routeMiles: 26, zones: [], now: now).minutesLeft)
    }

    func testDurations() {
        XCTAssertEqual(DrivingArrival.durationText(18), "18 min")
        XCTAssertEqual(DrivingArrival.durationText(0.2), "1 min")
        XCTAssertEqual(DrivingArrival.durationText(65), "1 h 5 min")
        XCTAssertEqual(DrivingArrival.durationText(120), "2 h")
    }

    // MARK: Camera

    func testTheCameraLooksAheadAlongTheHeadingAtTheDrivingZoom() {
        let vehicle = RadarTestFixtures.north(3)
        let camera = DrivingCamera.make(vehicle: vehicle, heading: 0)
        XCTAssertEqual(camera.heading, 0)
        XCTAssertEqual(camera.distanceMeters, DrivingCamera.distanceMeters)
        XCTAssertEqual(camera.pitch, DrivingCamera.pitch)
        let expected = (DrivingCamera.leadMeters * DrivingCamera.leadMeters + DrivingCamera.lateralMeters * DrivingCamera.lateralMeters).squareRoot()
        XCTAssertEqual(vehicle.distance(to: camera.center), expected, accuracy: 0.5)
        XCTAssertGreaterThan(camera.center.latitude, vehicle.latitude, "Heading north, it looks north of the vehicle")
        XCTAssertGreaterThan(camera.center.longitude, vehicle.longitude, "and a little east, so the route runs left of the middle, clear of the light")
        let east = DrivingCamera.make(vehicle: vehicle, heading: 90)
        XCTAssertGreaterThan(east.center.longitude, vehicle.longitude)
        XCTAssertLessThan(east.center.latitude, vehicle.latitude, "Heading east, the right is south")
    }

    // MARK: The whole presentation

    func testThePresentationNamesTheRoadFromTheCongestionThenTheDirections() {
        let roads = [RoadStretch(startMiles: 0, endMiles: 5, name: "J Street")]
        XCTAssertEqual(DrivingPresentation.currentRoad(at: 2, traffic: known(roads: roads), guidance: guidance), "J Street")
        XCTAssertEqual(DrivingPresentation.currentRoad(at: 7, traffic: known(roads: roads), guidance: guidance), "Stockton Boulevard")
        XCTAssertEqual(DrivingPresentation.currentRoad(at: 7, traffic: .unknown(.failed), guidance: nil), nil)
    }

    func testAStepWithoutARoadIsAnUnknownRoadNotThePreviousOne() {
        let steps = RouteGuidance(steps: [
            RouteStep(atMiles: 0, maneuver: .depart, road: "J Street"),
            RouteStep(atMiles: 0.3, maneuver: .turnRight),
            RouteStep(atMiles: 1.0, maneuver: .merge, road: "US-50 East"),
            RouteStep(atMiles: 2.0, maneuver: .arrive)
        ], origin: .service)
        XCTAssertEqual(DrivingPresentation.currentRoad(at: 0.1, traffic: .unknown(.failed), guidance: steps), "J Street")
        XCTAssertNil(DrivingPresentation.currentRoad(at: 0.6, traffic: .unknown(.failed), guidance: steps),
                     "After the turn onto an unnamed road, J Street is no longer the road")
        XCTAssertEqual(DrivingPresentation.currentRoad(at: 1.2, traffic: .unknown(.failed), guidance: steps), "US-50 East")
        XCTAssertEqual(DrivingPresentation.currentRoad(at: 2.0, traffic: .unknown(.failed), guidance: steps), "US-50 East",
                       "The arrival step names no road and is not the road driven")
        XCTAssertEqual(DrivingPresentation.currentRoad(at: 0.6, traffic: known(roads: [RoadStretch(startMiles: 0, endMiles: 1, name: "Alhambra Boulevard")]), guidance: steps),
                       "Alhambra Boulevard", "The congestion's road names come first")
        let reading = RadarReading.make(traffic: .unknown(.failed), progressMiles: 0.6, rangeMiles: 5, routeMiles: 2)
        XCTAssertEqual(DrivingLight.make(reading: reading, roadName: DrivingPresentation.currentRoad(at: 0.6, traffic: .unknown(.failed), guidance: steps)).title,
                       "Current route", "The light falls back to its default title")
    }

    func testOnlyTrafficThatIsNotLiveCarriesALabel() throws {
        func label(_ congestion: RouteCongestion?) -> String? {
            let presentation = RadarPresentation.live(
                route: route, progressMiles: 1, speedMph: nil, reasons: [], congestion: congestion,
                rangePreference: .fixed(25), autoRange: nil, voiceAlertsEnabled: false, canSpeakAlerts: false
            )
            return DrivingPresentation.dataLabel(for: presentation)
        }
        XCTAssertNil(label(RouteCongestion(zones: [moderate], checkedAt: now, origin: .tomTom)), "Live traffic")
        XCTAssertEqual(label(RouteCongestion(zones: [moderate], checkedAt: now, origin: .fixture)), "Test traffic data")
        XCTAssertEqual(label(RouteCongestion(zones: [moderate], checkedAt: now, origin: .simulation)), "Simulated traffic")
        XCTAssertNil(label(nil), "No traffic, no label")
        XCTAssertEqual(DrivingPresentation.fixtureLabel, "Test traffic data")
        XCTAssertEqual(DrivingPresentation.simulatedLabel, "Simulated traffic")
    }
}
