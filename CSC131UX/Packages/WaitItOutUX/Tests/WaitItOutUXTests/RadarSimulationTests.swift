import XCTest
@testable import WaitItOutUX

/// Traffic Radar contract, section 7.1: the simulated drive. The two routes come from the
/// contract's formula, the drive feeds the same engine as a real one, and every control does
/// what the contract lists. Time is passed in as real seconds; nothing here reads a clock.
final class RadarSimulationTests: XCTestCase {
    private func reading(_ simulation: RadarSimulation, range: Double = 25) -> RadarReading {
        RadarReading.make(
            traffic: simulation.traffic,
            progressMiles: simulation.progressMiles,
            rangeMiles: range,
            routeMiles: simulation.route.totalMiles
        )
    }

    /// A drive at real-time speed, where 60 mph is exactly one mile a minute.
    private func realTimeDrive() -> RadarSimulation {
        var simulation = RadarSimulation()
        simulation.setTimeScale(1)
        simulation.start()
        return simulation
    }

    // MARK: The fixed scenario

    func testTheMainRouteIsTheContractsFormula() {
        let route = RadarSimulation.mainRoute
        XCTAssertEqual(route.points.count, 61, "i from 0 through 60")
        XCTAssertEqual(route.totalMiles, 26)
        XCTAssertEqual(route.points[0].latitude, 38.5550, accuracy: 1e-12)
        XCTAssertEqual(route.points[0].longitude, -121.4500, accuracy: 1e-12)
        // t = 0.25: sin of half pi is 1, sin of pi is 0.
        XCTAssertEqual(route.points[15].latitude, 38.5550 + 0.0350 + 0.0200, accuracy: 1e-12)
        XCTAssertEqual(route.points[15].longitude, -121.4500 + 0.0900, accuracy: 1e-12)
        // t = 0.5: both sines are 0.
        XCTAssertEqual(route.points[30].latitude, 38.6250, accuracy: 1e-12)
        XCTAssertEqual(route.points[30].longitude, -121.2700, accuracy: 1e-12)
        XCTAssertEqual(route.points[60].latitude, 38.6950, accuracy: 1e-12)
        XCTAssertEqual(route.points[60].longitude, -121.0900, accuracy: 1e-12)
        for index in 0...60 {
            let t = Double(index) / 60
            XCTAssertEqual(route.points[index].latitude, 38.5550 + 0.1400 * t + 0.0200 * sin(2 * Double.pi * t), accuracy: 1e-12)
            XCTAssertEqual(route.points[index].longitude, -121.4500 + 0.3600 * t + 0.0300 * sin(4 * Double.pi * t), accuracy: 1e-12)
        }
        XCTAssertEqual(route.mileposts.first, 0)
        XCTAssertEqual(route.mileposts.last, 26)
        XCTAssertGreaterThan(route.measuredMeters, 30_000, "A real measured length, not the stand-in line")
    }

    func testTheRecalculatedRouteIsTheContractsFormula() {
        let route = RadarSimulation.recalculatedRoute
        XCTAssertEqual(route.points.count, 61)
        XCTAssertEqual(route.totalMiles, 24)
        XCTAssertEqual(route.points[0].latitude, 38.5550, accuracy: 1e-12)
        XCTAssertEqual(route.points[0].longitude, -121.4500, accuracy: 1e-12)
        // t = 0.5: sin of half pi is 1, sin of one and a half pi is -1.
        XCTAssertEqual(route.points[30].latitude, 38.5550 + 0.0700 - 0.0250, accuracy: 1e-12)
        XCTAssertEqual(route.points[30].longitude, -121.4500 + 0.1800 - 0.0200, accuracy: 1e-12)
        XCTAssertEqual(route.points[60].latitude, 38.6950, accuracy: 1e-12)
        XCTAssertEqual(route.points[60].longitude, -121.0900, accuracy: 1e-12)
        for index in 0...60 {
            let t = Double(index) / 60
            XCTAssertEqual(route.points[index].latitude, 38.5550 + 0.1400 * t - 0.0250 * sin(Double.pi * t), accuracy: 1e-12)
            XCTAssertEqual(route.points[index].longitude, -121.4500 + 0.3600 * t + 0.0200 * sin(3 * Double.pi * t), accuracy: 1e-12)
        }
        XCTAssertNotEqual(route, RadarSimulation.mainRoute)
    }

    func testTheZonesAreTheContracts() {
        let main = RadarSimulation.mainZones
        XCTAssertEqual(main.map(\.roadName), ["US-50 East", "I-80 East"])
        XCTAssertEqual(main.map(\.severity), [.moderate, .heavy])
        XCTAssertEqual(main.map(\.startMiles), [8.4, 18.2])
        XCTAssertEqual(main.map(\.endMiles), [10.6, 21.0])
        XCTAssertEqual(main.map(\.delayMinutes), [6, 18])

        let recalculated = RadarSimulation.recalculatedZones
        XCTAssertEqual(recalculated.map(\.roadName), ["Business 80 East"])
        XCTAssertEqual(recalculated.map(\.severity), [.heavy])
        XCTAssertEqual(recalculated.map(\.startMiles), [4.0])
        XCTAssertEqual(recalculated.map(\.endMiles), [5.5])
        XCTAssertEqual(recalculated.map(\.delayMinutes), [9])
        XCTAssertEqual(Set((main + recalculated).map(\.id)).count, 3, "Every zone has its own id")
    }

    func testADriveStartsPausedAtTheStartOfTheMainRouteWithTheDefaults() throws {
        let simulation = RadarSimulation()
        XCTAssertEqual(simulation.course, .main)
        XCTAssertEqual(simulation.route, RadarSimulation.mainRoute)
        XCTAssertEqual(simulation.progressMiles, 0)
        XCTAssertFalse(simulation.isRunning)
        XCTAssertEqual(simulation.speedMph, 60)
        XCTAssertEqual(simulation.timeScale, 30)
        XCTAssertEqual(simulation.rangePreference, .automatic)
        XCTAssertTrue(simulation.isTrafficAvailable)
        XCTAssertTrue(simulation.isCongestionOn)
        XCTAssertEqual(simulation.remainingMiles, 26)
        XCTAssertEqual(RadarSimulation.timeScales, [1, 10, 30])
        XCTAssertEqual(RadarSimulation.maximumSpeedMph, 75)

        let congestion = try XCTUnwrap(simulation.traffic.congestion)
        XCTAssertEqual(congestion.zones, RadarSimulation.mainZones)
        XCTAssertEqual(congestion.origin, .simulation, "Never a live origin")
        XCTAssertTrue(congestion.roads.isEmpty)
        XCTAssertEqual(RadarText.sourceNote(origin: congestion.origin, checkedTime: "7:20 AM"), "Simulated drive, not live traffic")
    }

    // MARK: Driving

    func testTheScenarioTableThroughTheSimulatedDrive() {
        for row in RadarTestFixtures.scenarioRows {
            var simulation = realTimeDrive()
            // At 60 mph a mile takes a minute. Where that is a whole number of seconds the
            // progress is the table's own value, exactly on a zone's edge.
            let seconds = row.progress * 60
            simulation.advance(bySeconds: abs(seconds - seconds.rounded()) < 1e-6 ? seconds.rounded() : seconds)
            XCTAssertEqual(simulation.progressMiles, row.progress, accuracy: 1e-9, "progress \(row.progress)")
            RadarTestFixtures.assert(reading(simulation, range: row.range), matches: row)
        }
        // The table's last row: with traffic unavailable, any progress reads unknown.
        for seconds in [0.0, 180, 504, 1_140, 1_558.2] {
            var simulation = realTimeDrive()
            simulation.advance(bySeconds: seconds)
            simulation.setTrafficAvailable(false)
            let row = RadarTestFixtures.unknownRow(.failed, progress: simulation.progressMiles)
            RadarTestFixtures.assert(reading(simulation), matches: row)
            XCTAssertEqual(reading(simulation).detail, "Traffic could not be loaded")
        }
    }

    func testAWholeSecondsDriveLandsExactlyOnTheZoneEdges() {
        var simulation = realTimeDrive()
        simulation.advance(bySeconds: 504)
        XCTAssertEqual(simulation.progressMiles, 8.4, "Exactly the edge, with no tolerance in the engine")
        XCTAssertEqual(reading(simulation).heading, "CURRENT CONGESTION AT")
        var later = realTimeDrive()
        later.advance(bySeconds: 636)
        XCTAssertEqual(later.progressMiles, 10.6)
        XCTAssertEqual(reading(later).title, "I-80 East")
    }

    func testTheWholeDriveTakesUnderAMinuteAndShowsEveryPhaseInOrder() {
        var simulation = RadarSimulation()
        simulation.start()
        var lamps: [RadarLamp?] = []
        var headings: [String] = []
        var seconds = 0.0
        while simulation.isRunning, seconds < 120 {
            let shown = reading(simulation)
            if lamps.last != shown.lamp || headings.last != shown.heading {
                lamps.append(shown.lamp)
                headings.append(shown.heading)
            }
            simulation.advance(bySeconds: 0.2)
            seconds += 0.2
        }
        XCTAssertEqual(seconds, 52, accuracy: 0.3, "26 miles at 60 mph, 30 times faster than real time")
        XCTAssertLessThan(seconds, 60)
        XCTAssertEqual(simulation.progressMiles, 26)
        XCTAssertEqual(lamps, [.yellow, .yellow, .red, .red, .green])
        XCTAssertEqual(headings, ["UPCOMING CONGESTION AT", "CURRENT CONGESTION AT", "UPCOMING CONGESTION AT", "CURRENT CONGESTION AT", "TRAFFIC CLEAR"])
    }

    func testTimeMovesTheVehicleBySpeedAndTimeScale() {
        var simulation = RadarSimulation()
        simulation.advance(bySeconds: 10)
        XCTAssertEqual(simulation.progressMiles, 0, "Paused: time does nothing")

        simulation.start()
        XCTAssertTrue(simulation.isRunning)
        simulation.advance(bySeconds: 2)
        XCTAssertEqual(simulation.progressMiles, 1, accuracy: 1e-9, "60 mph for 2 seconds at 30 times: one mile")

        simulation.setTimeScale(10)
        simulation.advance(bySeconds: 6)
        XCTAssertEqual(simulation.progressMiles, 2, accuracy: 1e-9)

        simulation.setSpeed(mph: 30)
        simulation.advance(bySeconds: 12)
        XCTAssertEqual(simulation.progressMiles, 3, accuracy: 1e-9)

        simulation.pause()
        XCTAssertFalse(simulation.isRunning)
        simulation.advance(bySeconds: 100)
        XCTAssertEqual(simulation.progressMiles, 3, accuracy: 1e-9)

        simulation.start()
        simulation.advance(bySeconds: -5)
        simulation.advance(bySeconds: .nan)
        simulation.advance(bySeconds: .infinity)
        simulation.advance(bySeconds: 0)
        XCTAssertEqual(simulation.progressMiles, 3, accuracy: 1e-9, "Unusable times are ignored")
    }

    func testTheDriveStopsAtTheEndOfTheRoute() {
        var simulation = RadarSimulation()
        simulation.start()
        simulation.advance(bySeconds: 51)
        XCTAssertTrue(simulation.isRunning)
        XCTAssertEqual(simulation.progressMiles, 25.5, accuracy: 1e-9)
        simulation.advance(bySeconds: 5)
        XCTAssertEqual(simulation.progressMiles, 26, "Never past the end")
        XCTAssertFalse(simulation.isRunning, "Stopped")
        XCTAssertTrue(simulation.isAtEnd)
        XCTAssertEqual(simulation.remainingMiles, 0)
        simulation.advance(bySeconds: 5)
        XCTAssertEqual(simulation.progressMiles, 26)
        XCTAssertEqual(reading(simulation).distanceLine, "Next 50 feet")

        simulation.start()
        XCTAssertTrue(simulation.isRunning)
        XCTAssertEqual(simulation.progressMiles, 0, "Starting at the end starts the drive again")
    }

    // MARK: Controls

    func testSteppingForwardMovesHalfAMile() {
        var simulation = RadarSimulation()
        simulation.stepForward()
        XCTAssertEqual(simulation.progressMiles, 0.5)
        XCTAssertFalse(simulation.isRunning, "Stepping does not start the drive")
        simulation.stepForward()
        XCTAssertEqual(simulation.progressMiles, 1)

        simulation.scrub(toMiles: 25.8)
        simulation.start()
        simulation.stepForward()
        XCTAssertEqual(simulation.progressMiles, 26)
        XCTAssertFalse(simulation.isRunning, "A step onto the end stops the drive")
    }

    func testScrubbingKeepsTheVehicleOnTheRoute() {
        var simulation = RadarSimulation()
        simulation.scrub(toMiles: 12)
        XCTAssertEqual(simulation.progressMiles, 12)
        simulation.scrub(toMiles: -3)
        XCTAssertEqual(simulation.progressMiles, 0)
        simulation.scrub(toMiles: 99)
        XCTAssertEqual(simulation.progressMiles, 26)
        simulation.scrub(toMiles: 7.25)
        simulation.scrub(toMiles: .nan)
        XCTAssertEqual(simulation.progressMiles, 7.25, "Not a number: ignored")
        XCTAssertEqual(reading(simulation).distanceLine, "1.2 miles ahead", "8.4 less 7.25 is 1.15")
    }

    func testRecalculatingSwitchesRouteAndResetsProgress() throws {
        var simulation = RadarSimulation()
        simulation.start()
        simulation.scrub(toMiles: 12)
        simulation.recalculate()
        XCTAssertEqual(simulation.course, .recalculated)
        XCTAssertEqual(simulation.route, RadarSimulation.recalculatedRoute)
        XCTAssertEqual(simulation.route.totalMiles, 24)
        XCTAssertEqual(simulation.progressMiles, 0, "A recalculated route starts at the vehicle")
        XCTAssertTrue(simulation.isRunning, "The drive carries on")
        XCTAssertEqual(try XCTUnwrap(simulation.traffic.congestion).zones, RadarSimulation.recalculatedZones)

        let ahead = reading(simulation, range: 5)
        XCTAssertEqual(ahead.lamp, .red)
        XCTAssertEqual(ahead.heading, "UPCOMING CONGESTION AT")
        XCTAssertEqual(ahead.title, "Business 80 East")
        XCTAssertEqual(ahead.distanceLine, "4 miles ahead")
        XCTAssertEqual(ahead.detail, "Heavy congestion \u{00B7} +9 min delay")

        simulation.scrub(toMiles: 6)
        simulation.recalculate()
        XCTAssertEqual(simulation.course, .main)
        XCTAssertEqual(simulation.progressMiles, 0)
        XCTAssertEqual(reading(simulation).title, "US-50 East")
    }

    func testUnavailableTrafficIsUnknownAndNeverClear() {
        var simulation = RadarSimulation()
        simulation.scrub(toMiles: 21)
        XCTAssertEqual(reading(simulation).lamp, .green)
        simulation.setTrafficAvailable(false)
        XCTAssertEqual(simulation.traffic, .unknown(.failed))
        let unknown = reading(simulation)
        XCTAssertNil(unknown.lamp)
        XCTAssertEqual(unknown.heading, "TRAFFIC DATA UNAVAILABLE")
        XCTAssertEqual(unknown.detail, "Traffic could not be loaded")
        simulation.setCongestion(on: false)
        XCTAssertNil(reading(simulation).lamp, "Still unknown, whatever the congestion switch says")
        simulation.setTrafficAvailable(true)
        XCTAssertEqual(reading(simulation).lamp, .green)
    }

    func testSwitchingAllCongestionOffIsConfirmedClear() throws {
        var simulation = RadarSimulation()
        simulation.setCongestion(on: false)
        let congestion = try XCTUnwrap(simulation.traffic.congestion, "Known, not unknown")
        XCTAssertTrue(congestion.zones.isEmpty)
        XCTAssertEqual(congestion.origin, .simulation)
        XCTAssertEqual(reading(simulation).lamp, .green)
        XCTAssertEqual(reading(simulation).heading, "TRAFFIC CLEAR")
        XCTAssertEqual(reading(simulation).distanceLine, "Next 25 miles")
        simulation.setCongestion(on: true)
        XCTAssertEqual(reading(simulation).lamp, .yellow)
    }

    func testCyclingAZoneGoesModerateHeavyClearedAndRoundAgain() throws {
        var simulation = RadarSimulation()
        let us50 = try XCTUnwrap(RadarSimulation.mainZones.first).id
        let i80 = try XCTUnwrap(RadarSimulation.mainZones.last).id
        XCTAssertEqual(simulation.setting(ofZone: us50), .moderate)
        XCTAssertEqual(simulation.setting(ofZone: i80), .heavy)

        simulation.cycleSeverity(ofZone: us50)
        XCTAssertEqual(simulation.setting(ofZone: us50), .heavy)
        XCTAssertEqual(reading(simulation).lamp, .red)
        XCTAssertEqual(reading(simulation).detail, "Heavy congestion \u{00B7} +6 min delay")

        simulation.cycleSeverity(ofZone: us50)
        XCTAssertEqual(simulation.setting(ofZone: us50), .cleared)
        XCTAssertEqual(try XCTUnwrap(simulation.traffic.congestion).zones.map(\.id), [i80])
        XCTAssertEqual(reading(simulation).title, "I-80 East")
        XCTAssertEqual(reading(simulation).distanceLine, "18.2 miles ahead")
        XCTAssertEqual(reading(simulation, range: 15).lamp, .green, "The next zone is out of a 15 mile range")

        simulation.cycleSeverity(ofZone: us50)
        XCTAssertEqual(simulation.setting(ofZone: us50), .moderate)
        XCTAssertEqual(try XCTUnwrap(simulation.traffic.congestion).zones, RadarSimulation.mainZones)

        simulation.cycleSeverity(ofZone: i80)
        XCTAssertEqual(simulation.setting(ofZone: i80), .cleared, "A heavy zone's next setting is cleared")
        simulation.cycleSeverity(ofZone: i80)
        XCTAssertEqual(simulation.setting(ofZone: i80), .moderate)

        let before = simulation
        simulation.cycleSeverity(ofZone: "no-such-zone")
        simulation.cycleSeverity(ofZone: try XCTUnwrap(RadarSimulation.recalculatedZones.first).id)
        XCTAssertEqual(simulation, before, "A zone that is not on this route is ignored")
        XCTAssertNil(simulation.setting(ofZone: "no-such-zone"))
    }

    func testSpeedAndTimeScaleStayInTheirLimits() {
        var simulation = RadarSimulation()
        simulation.setSpeed(mph: 100)
        XCTAssertEqual(simulation.speedMph, 75)
        simulation.setSpeed(mph: -5)
        XCTAssertEqual(simulation.speedMph, 0)
        simulation.setSpeed(mph: 42.5)
        XCTAssertEqual(simulation.speedMph, 42.5)
        simulation.setSpeed(mph: .nan)
        XCTAssertEqual(simulation.speedMph, 42.5)

        for scale in [7, 0, -1, 60, Double.nan] {
            simulation.setTimeScale(scale)
            XCTAssertEqual(simulation.timeScale, 30, "\(scale) is not offered")
        }
        simulation.setTimeScale(10)
        XCTAssertEqual(simulation.timeScale, 10)
        simulation.setTimeScale(1)
        XCTAssertEqual(simulation.timeScale, 1)

        // At a standstill the drive runs and does not move.
        simulation.setSpeed(mph: 0)
        simulation.start()
        simulation.advance(bySeconds: 100)
        XCTAssertEqual(simulation.progressMiles, 0)
        XCTAssertTrue(simulation.isRunning)
    }

    func testTheRangeFollowsThePreferenceAndTheRangeControlFollowsTheSpeed() {
        var simulation = RadarSimulation()
        XCTAssertEqual(simulation.vehicleSpeedMph, 0, "Paused")
        XCTAssertTrue(RadarRange.canChange(speedMph: simulation.vehicleSpeedMph))
        XCTAssertEqual(simulation.rangeMiles(current: nil), 10, "5 at a standstill, widened to reach the zone 8.4 miles ahead")
        XCTAssertEqual(simulation.automaticRange(current: nil), RadarAutoRange(rangeMiles: 10, band: 0), "The band is the standstill's, the range the zone's")

        simulation.start()
        XCTAssertEqual(simulation.vehicleSpeedMph, 60)
        XCTAssertFalse(RadarRange.canChange(speedMph: simulation.vehicleSpeedMph), "Moving: the control is disabled")
        XCTAssertEqual(simulation.rangeMiles(current: nil), 15, "60 mph")
        XCTAssertEqual(simulation.automaticRange(current: nil), RadarAutoRange(rangeMiles: 15, band: 4))
        let fromSlowerBand = RadarAutoRange(rangeMiles: 10, band: 3)
        XCTAssertEqual(simulation.rangeMiles(current: fromSlowerBand), 10, "Within 5 mph of the 45 to 60 band, which is kept")
        XCTAssertEqual(simulation.automaticRange(current: fromSlowerBand), fromSlowerBand)
        XCTAssertEqual(
            simulation.rangeMiles(current: RadarAutoRange(rangeMiles: 10, band: 0)),
            15,
            "The same 10 miles picked at a standstill is not held at 60 mph: the band decides, not the range"
        )

        let topBand = RadarAutoRange(rangeMiles: 15, band: 4)
        simulation.setRangePreference(.fixed(25))
        XCTAssertEqual(simulation.rangePreference, .fixed(25))
        XCTAssertEqual(simulation.rangeMiles(current: topBand), 25)
        simulation.setRangePreference(.fixed(1))
        XCTAssertEqual(simulation.rangeMiles(current: RadarAutoRange(rangeMiles: 25, band: 4)), 1)
        XCTAssertEqual(simulation.automaticRange(current: topBand).rangeMiles, 15, "The automatic pick is the same whatever the setting")

        simulation.setRangePreference(.automatic)
        simulation.scrub(toMiles: 25.5)
        XCTAssertEqual(simulation.rangeMiles(current: topBand), 1, "Half a mile left")
        XCTAssertEqual(simulation.automaticRange(current: topBand).band, 4, "The band is kept under the cap")
        simulation.setTrafficAvailable(false)
        simulation.scrub(toMiles: 0)
        XCTAssertEqual(simulation.rangeMiles(current: nil), 15, "Unknown traffic: no zone to reach for")
    }

    func testResetReturnsToTheScenarioAndKeepsTheViewersSettings() {
        var simulation = RadarSimulation()
        simulation.setSpeed(mph: 45)
        simulation.setTimeScale(10)
        simulation.setRangePreference(.fixed(10))
        simulation.start()
        simulation.advance(bySeconds: 30)
        simulation.recalculate()
        simulation.scrub(toMiles: 3)
        simulation.cycleSeverity(ofZone: RadarSimulation.recalculatedZones[0].id)
        simulation.setCongestion(on: false)
        simulation.setTrafficAvailable(false)

        simulation.reset()
        XCTAssertEqual(simulation.course, .main)
        XCTAssertEqual(simulation.progressMiles, 0)
        XCTAssertFalse(simulation.isRunning)
        XCTAssertTrue(simulation.isTrafficAvailable)
        XCTAssertTrue(simulation.isCongestionOn)
        XCTAssertTrue(simulation.zoneSettings.isEmpty)
        XCTAssertEqual(simulation.traffic.congestion?.zones, RadarSimulation.mainZones)
        XCTAssertEqual(simulation.speedMph, 45, "The speed is the viewer's setting")
        XCTAssertEqual(simulation.timeScale, 10)
        XCTAssertEqual(simulation.rangePreference, .fixed(10))
    }

    func testTheSimulatedRouteCanBeTrackedLikeARealOne() throws {
        // The engine does not know the drive is simulated: fixes taken from the simulated
        // route place the vehicle at the simulated progress.
        let simulation = RadarSimulation()
        var tracker = VehicleTracker(route: simulation.route)
        let start = TestFixtures.date(2026, 10, 26, 7, 30)
        for (index, mile) in stride(from: 0.0, through: 26, by: 0.5).enumerated() {
            let now = start.addingTimeInterval(Double(index) * 5)
            tracker.accept(VehicleFix(coordinate: simulation.route.coordinate(atMile: mile), horizontalAccuracyMeters: 8, speedMetersPerSecond: 26.8, timestamp: now), at: now)
            XCTAssertNil(tracker.problem, "mile \(mile)")
            XCTAssertEqual(try XCTUnwrap(tracker.progressMiles), mile, accuracy: 1e-3, "mile \(mile)")
        }
    }
}
