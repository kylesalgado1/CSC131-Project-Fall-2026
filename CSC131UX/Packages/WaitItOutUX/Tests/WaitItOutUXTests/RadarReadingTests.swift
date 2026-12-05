import XCTest
@testable import WaitItOutUX

/// Traffic Radar contract, sections 4.2 to 4.4 and the scenario table of section 7: which lamp
/// is lit and the four lines next to it. The table is run row by row with the contract's own
/// values; the React Native suite runs the same rows.
final class RadarReadingTests: XCTestCase {
    private let traffic = RadarTestFixtures.scenarioTraffic
    private let routeMiles = RadarTestFixtures.scenarioMiles

    private func reading(_ traffic: RadarTraffic, at progress: Double, range: Double = 25, routeMiles: Double = RadarTestFixtures.scenarioMiles) -> RadarReading {
        RadarReading.make(traffic: traffic, progressMiles: progress, rangeMiles: range, routeMiles: routeMiles)
    }

    // MARK: The scenario table

    func testTheScenarioTableRowByRow() {
        XCTAssertEqual(RadarTestFixtures.scenarioRows.count, 8)
        for row in RadarTestFixtures.scenarioRows {
            RadarTestFixtures.assert(reading(traffic, at: row.progress, range: row.range), matches: row)
        }
    }

    func testTheScenarioTablesUnknownRowForEveryReasonAndAnyProgress() {
        for reason in RadarUnknownReason.allCases {
            for progress in [0, 3, 8.4, 10.6, 19, 21, 25.97] {
                let unknown = reading(.unknown(reason), at: progress)
                RadarTestFixtures.assert(unknown, matches: RadarTestFixtures.unknownRow(reason, progress: progress))
                XCTAssertNil(unknown.lamp, "\(reason): no lamp")
                XCTAssertNotEqual(unknown.lamp, .green, "\(reason): unknown is never shown as clear")
                XCTAssertEqual(unknown.phase, .unknown(reason))
                XCTAssertNil(unknown.zone)
            }
        }
        XCTAssertEqual(reading(.unknown(.outOfDate), at: 3).detail, "Traffic data is out of date")
        XCTAssertEqual(reading(.unknown(.offRoute), at: 3).detail, "You are off the planned route")
    }

    func testThePhasesCarryTheZoneAndTheMiles() {
        guard case .upcoming(let upcoming, let milesAhead) = reading(traffic, at: 3).phase else {
            return XCTFail("Upcoming at 3")
        }
        XCTAssertEqual(upcoming, RadarTestFixtures.us50)
        XCTAssertEqual(milesAhead, 5.4, accuracy: 1e-9)

        guard case .current(let current, let milesToEnd) = reading(traffic, at: 19).phase else {
            return XCTFail("Current at 19")
        }
        XCTAssertEqual(current, RadarTestFixtures.i80)
        XCTAssertEqual(milesToEnd, 2, accuracy: 1e-9)

        guard case .clear(let miles) = reading(traffic, at: 21).phase else {
            return XCTFail("Clear at 21")
        }
        XCTAssertEqual(miles, 5, accuracy: 1e-9)
        XCTAssertEqual(reading(traffic, at: 3).zone?.id, "us-50")
        XCTAssertNil(reading(traffic, at: 21).zone)
    }

    // MARK: Range

    func testAZoneBeyondTheRangeLightsNoLamp() {
        // US-50 starts 5.4 miles ahead of mile 3.
        XCTAssertEqual(reading(traffic, at: 3, range: 5).lamp, .green)
        XCTAssertEqual(reading(traffic, at: 3, range: 5).heading, "TRAFFIC CLEAR")
        XCTAssertEqual(reading(traffic, at: 3, range: 5.3).lamp, .green)
        XCTAssertEqual(reading(traffic, at: 3, range: 10).lamp, .yellow)
        // The heavy zone 15.2 miles ahead never takes the place of the nearer one.
        XCTAssertEqual(reading(traffic, at: 3, range: 15).title, "US-50 East")
        XCTAssertEqual(reading(traffic, at: 3, range: 25).lamp, .yellow)
        // Past US-50, I-80 is 7.6 miles ahead: out of a 5 mile range, in a 10 mile range.
        XCTAssertEqual(reading(traffic, at: 10.6, range: 5).lamp, .green)
        XCTAssertEqual(reading(traffic, at: 10.6, range: 10).lamp, .red)
    }

    func testAZoneThatStartsExactlyAtTheRangeLimitIsShown() {
        let zone = CongestionZone(id: "edge", startMiles: 8, endMiles: 9, severity: .heavy)
        let known = RadarTestFixtures.known([zone])
        XCTAssertEqual(reading(known, at: 3, range: 5).lamp, .red, "5 miles ahead, 5 mile range")
        XCTAssertEqual(reading(known, at: 3, range: 5).distanceLine, "5 miles ahead")
        XCTAssertEqual(reading(known, at: 2.9, range: 5).lamp, .green)
    }

    func testAZoneStraddlingTheRangeLimitIsShownFromItsStart() {
        // US-50 runs from 8.4 to 10.6; a 3 mile range from mile 6 ends at mile 9, inside it.
        let straddling = reading(traffic, at: 6, range: 3)
        XCTAssertEqual(straddling.lamp, .yellow)
        XCTAssertEqual(straddling.heading, "UPCOMING CONGESTION AT")
        XCTAssertEqual(straddling.distanceLine, "2.4 miles ahead")
        // A current zone is shown however far ahead it ends.
        let long = RadarTestFixtures.known([CongestionZone(id: "long", startMiles: 1, endMiles: 20, severity: .heavy, delayMinutes: 30)])
        let inside = reading(long, at: 2, range: 1)
        XCTAssertEqual(inside.lamp, .red)
        XCTAssertEqual(inside.distanceLine, "Ends in 18 miles")
    }

    // MARK: Zones

    func testPassedZonesAreDropped() {
        XCTAssertEqual(reading(traffic, at: 10.6).title, "I-80 East", "At its end the vehicle has left US-50")
        XCTAssertEqual(reading(traffic, at: 10.59).heading, "CURRENT CONGESTION AT")
        XCTAssertEqual(reading(traffic, at: 21).lamp, .green)
        XCTAssertEqual(reading(traffic, at: 26).lamp, .green)
    }

    func testTheCurrentZoneWinsOverAnUpcomingOne() {
        let near = CongestionZone(id: "near", startMiles: 9, endMiles: 9.5, severity: .heavy, roadName: "Ramp")
        let known = RadarTestFixtures.known([RadarTestFixtures.us50, near])
        let inside = reading(known, at: 8.5)
        XCTAssertEqual(inside.heading, "CURRENT CONGESTION AT")
        XCTAssertEqual(inside.title, "US-50 East")
        XCTAssertEqual(inside.lamp, .yellow, "The lamp is the primary zone's, not the heavier one ahead")
    }

    func testOfOverlappingCurrentZonesTheHeavierThenTheEarlierWins() {
        let moderate = CongestionZone(id: "moderate", startMiles: 4, endMiles: 9, severity: .moderate, delayMinutes: 5, roadName: "Outer")
        let heavy = CongestionZone(id: "heavy", startMiles: 5, endMiles: 7, severity: .heavy, delayMinutes: 12, roadName: "Inner")
        let known = RadarTestFixtures.known([moderate, heavy])

        XCTAssertEqual(reading(known, at: 4.5).title, "Outer")
        let both = reading(known, at: 6)
        XCTAssertEqual(both.title, "Inner", "The heavier of the two")
        XCTAssertEqual(both.lamp, .red)
        XCTAssertEqual(both.distanceLine, "Ends in 1 mile")
        XCTAssertEqual(both.detail, "Heavy congestion \u{00B7} +12 min delay")
        let after = reading(known, at: 7)
        XCTAssertEqual(after.title, "Outer", "Past the heavy zone the moderate one is still current")
        XCTAssertEqual(after.lamp, .yellow)
        XCTAssertEqual(after.distanceLine, "Ends in 2 miles")

        // Same severity: the one that starts earlier.
        let early = CongestionZone(id: "early", startMiles: 4, endMiles: 9, severity: .heavy, roadName: "Early")
        let late = CongestionZone(id: "late", startMiles: 5, endMiles: 12, severity: .heavy, roadName: "Late")
        XCTAssertEqual(reading(RadarTestFixtures.known([late, early]), at: 6).title, "Early")
    }

    func testOfOverlappingUpcomingZonesTheNearestStartWins() {
        let far = CongestionZone(id: "far", startMiles: 6, endMiles: 12, severity: .heavy, roadName: "Far")
        let near = CongestionZone(id: "near", startMiles: 5, endMiles: 14, severity: .moderate, roadName: "Near")
        let known = RadarTestFixtures.known([far, near])
        let ahead = reading(known, at: 2)
        XCTAssertEqual(ahead.title, "Near", "The smallest start ahead, whatever its severity")
        XCTAssertEqual(ahead.lamp, .yellow)
        XCTAssertEqual(ahead.distanceLine, "3 miles ahead")
        XCTAssertEqual(reading(known, at: 5.5).title, "Near", "Now current, and the only current zone")
        XCTAssertEqual(reading(known, at: 6).title, "Far", "Both current: the heavier")
    }

    func testAZoneWithoutANameOrDelay() {
        let bare = RadarTestFixtures.known([CongestionZone(id: "bare", startMiles: 2, endMiles: 3, severity: .heavy)])
        let ahead = reading(bare, at: 0)
        XCTAssertEqual(ahead.title, "Current route")
        XCTAssertEqual(ahead.detail, "Heavy congestion")
        XCTAssertEqual(ahead.distanceLine, "2 miles ahead")
        XCTAssertEqual(reading(bare, at: 1.96).distanceLine, "200 feet ahead", "0.04 miles is 211 feet")
        XCTAssertEqual(reading(bare, at: 1).distanceLine, "1 mile ahead")
    }

    func testAZoneWithADelayOfZeroOrLessShowsNoDelay() {
        for delay in [0.0, -2, .nan] {
            let zone = CongestionZone(id: "zero", startMiles: 2, endMiles: 3, severity: .moderate, delayMinutes: delay, roadName: "J Street")
            let traffic = RadarTestFixtures.known([zone])
            XCTAssertEqual(reading(traffic, at: 0).detail, "Moderate congestion", "ahead, delay \(delay)")
            XCTAssertEqual(reading(traffic, at: 2.5).detail, "Moderate congestion", "inside, delay \(delay)")
        }
    }

    func testAZoneWithABlankNameReadsCurrentRoute() {
        let blank = RadarTestFixtures.known([CongestionZone(id: "blank", startMiles: 2, endMiles: 3, severity: .moderate, roadName: "  ")])
        XCTAssertEqual(reading(blank, at: 0).title, "Current route", "Upcoming")
        XCTAssertEqual(reading(blank, at: 2.5).title, "Current route", "Current")
    }

    // MARK: Clear

    func testConfirmedClearIsGreenAndNamesTheRoadWhenItIsKnown() {
        let roads = [
            RoadStretch(startMiles: 0, endMiles: 6, name: "J Street"),
            RoadStretch(startMiles: 6, endMiles: 26, name: "US-50 East")
        ]
        let clear = RadarTestFixtures.known([], roads: roads)
        let start = reading(clear, at: 2, range: 5)
        XCTAssertEqual(start.lamp, .green)
        XCTAssertEqual(start.heading, "TRAFFIC CLEAR")
        XCTAssertEqual(start.title, "J Street")
        XCTAssertEqual(start.distanceLine, "Next 5 miles")
        XCTAssertEqual(start.detail, "Normal traffic flow")
        XCTAssertEqual(reading(clear, at: 6, range: 5).title, "US-50 East")
        XCTAssertEqual(reading(clear, at: 26, range: 5).title, "US-50 East")
        XCTAssertEqual(reading(RadarTestFixtures.known([]), at: 2).title, "Current route")
    }

    /// A route with nothing but minor stretches is clear: they are lighter than any zone, and
    /// the device never grades a severity, so no yellow or red lamp is lit for them.
    func testOnlyMinorStretchesReadClear() {
        let minor = [
            MinorStretch(id: "m1", startMiles: 1, endMiles: 2, delayMinutes: 1.5, roadName: "J Street"),
            MinorStretch(id: "m2", startMiles: 4, endMiles: 4.5),
        ]
        let onlyMinor = RadarTraffic.known(RouteCongestion(zones: [], checkedAt: RadarTestFixtures.checked, origin: .tomTom,
                                                           minorStretches: minor, unmarkedLevel: .moderate, unmarkedDelayMinutes: 5))
        for progress in [0, 1, 1.5, 4.2, 10] {
            let clear = reading(onlyMinor, at: progress, range: 5)
            XCTAssertEqual(clear.lamp, .green, "progress \(progress)")
            XCTAssertEqual(clear.phase, reading(RadarTestFixtures.known([]), at: progress, range: 5).phase, "progress \(progress)")
            XCTAssertNil(clear.zone, "progress \(progress)")
            XCTAssertEqual(clear.heading, "TRAFFIC CLEAR")
        }
        let withZones = RadarTraffic.known(RouteCongestion(zones: [RadarTestFixtures.us50, RadarTestFixtures.i80], checkedAt: RadarTestFixtures.checked, origin: .tomTom,
                                                           minorStretches: minor, unmarkedLevel: .light, unmarkedDelayMinutes: 1))
        for row in RadarTestFixtures.scenarioRows {
            RadarTestFixtures.assert(reading(withZones, at: row.progress, range: row.range), matches: row)
        }
    }

    func testTheClearDistanceIsTheRangeOrTheMilesLeft() {
        let clear = RadarTestFixtures.known([])
        XCTAssertEqual(reading(clear, at: 0, range: 25).distanceLine, "Next 25 miles")
        XCTAssertEqual(reading(clear, at: 0, range: 10).distanceLine, "Next 10 miles")
        XCTAssertEqual(reading(clear, at: 20, range: 10).distanceLine, "Next 6 miles")
        XCTAssertEqual(reading(clear, at: 25.6, range: 10).distanceLine, "Next 0.4 miles")
        XCTAssertEqual(reading(clear, at: 25, range: 10).distanceLine, "Next 1 mile")
        XCTAssertEqual(reading(clear, at: 26, range: 10).distanceLine, "Next 50 feet", "At the end the format's floor applies")
        XCTAssertEqual(reading(clear, at: 99, range: 10).distanceLine, "Next 50 feet", "Progress is kept on the route")
    }

    func testUnusableNumbersAreKeptOnTheRoute() {
        XCTAssertEqual(reading(traffic, at: -4).distanceLine, "8.4 miles ahead", "Before the start reads the start")
        XCTAssertEqual(reading(traffic, at: .nan).distanceLine, "8.4 miles ahead")
        XCTAssertEqual(reading(traffic, at: 3, range: .nan).lamp, .green, "No range, nothing ahead in it")
        XCTAssertEqual(reading(traffic, at: 3, range: -1).lamp, .green)
        XCTAssertEqual(reading(traffic, at: 9, range: 0).lamp, .yellow, "A current zone needs no range")
    }

    // MARK: Spoken

    func testTheSpokenLabelStatesTheLampAndTheFourLines() {
        XCTAssertEqual(
            reading(traffic, at: 0).accessibilityLabel,
            "Traffic light: yellow. UPCOMING CONGESTION AT US-50 East. 8.4 miles ahead. Moderate congestion \u{00B7} +6 min delay."
        )
        XCTAssertEqual(
            reading(traffic, at: 19).accessibilityLabel,
            "Traffic light: red. CURRENT CONGESTION AT I-80 East. Ends in 2 miles. Heavy congestion \u{00B7} +18 min delay."
        )
        XCTAssertEqual(
            reading(traffic, at: 21).accessibilityLabel,
            "Traffic light: green. TRAFFIC CLEAR. Current route. Next 5 miles. Normal traffic flow."
        )
        XCTAssertEqual(
            reading(.unknown(.noPosition), at: 0).accessibilityLabel,
            "Traffic light: no lamp lit. TRAFFIC DATA UNAVAILABLE. Current route. Unable to verify upcoming conditions. Waiting for your position."
        )
    }

    func testTheSpokenDescriptionEndsWithTheSourceNote() {
        let spoken = RadarText.spokenDescription(reading: reading(traffic, at: 21), sourceNote: RadarText.liveSourceNote(checkedTime: "7:20 AM"))
        XCTAssertEqual(spoken, "Traffic light: green. TRAFFIC CLEAR. Current route. Next 5 miles. Normal traffic flow. TomTom, checked 7:20 AM.")
        let simulated = RadarText.spokenDescription(reading: reading(.unknown(.failed), at: 0), sourceNote: RadarText.simulationSourceNote)
        XCTAssertTrue(simulated.hasSuffix("Traffic could not be loaded. Simulated drive, not live traffic."))
    }

    func testEveryKnownReadingLightsExactlyOneLampAndEveryColourHasWords() {
        for tenth in 0...260 {
            let progress = Double(tenth) / 10
            for range in RadarRange.presets {
                let known = reading(traffic, at: progress, range: range)
                XCTAssertNotNil(known.lamp, "progress \(progress), range \(range)")
                for line in [known.heading, known.title, known.distanceLine, known.detail] {
                    XCTAssertFalse(line.isEmpty, "progress \(progress), range \(range)")
                }
                switch known.phase {
                case .upcoming(let zone, _), .current(let zone, _):
                    XCTAssertEqual(known.lamp, RadarLamp.lamp(for: zone.severity))
                case .clear:
                    XCTAssertEqual(known.lamp, .green)
                case .unknown:
                    XCTFail("Known traffic never reads unknown")
                }
            }
        }
    }
}
