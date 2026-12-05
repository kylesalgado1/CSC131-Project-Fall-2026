import XCTest
@testable import WaitItOutUX

/// Traffic Radar contract, sections 4.4, 4.5 and 4.7: every word and number format, pinned
/// character for character. The same strings are pinned in the React Native suite.
final class RadarTextTests: XCTestCase {
    /// A distance of this many feet, in miles.
    private func feet(_ feet: Double) -> Double {
        feet / 5_280
    }

    // MARK: Distances

    func testUnderATenthOfAMileIsFeetRoundedToFiftyAndAtLeastFifty() {
        XCTAssertEqual(RadarText.distance(miles: feet(250)), "250 feet")
        XCTAssertEqual(RadarText.distance(miles: feet(260)), "250 feet")
        XCTAssertEqual(RadarText.distance(miles: feet(280)), "300 feet")
        XCTAssertEqual(RadarText.distance(miles: 0.03), "150 feet", "158 feet")
        XCTAssertEqual(RadarText.distance(miles: feet(500)), "500 feet")
        XCTAssertEqual(RadarText.distance(miles: feet(74)), "50 feet")
        XCTAssertEqual(RadarText.distance(miles: feet(20)), "50 feet", "Never less than 50")
        XCTAssertEqual(RadarText.distance(miles: 0), "50 feet")
        XCTAssertEqual(RadarText.distance(miles: 0.09), "500 feet", "475 feet")
    }

    func testFromATenthOfAMileItIsMilesToOneDecimal() {
        XCTAssertEqual(RadarText.distance(miles: 0.1), "0.1 miles")
        XCTAssertEqual(RadarText.distance(miles: 0.4), "0.4 miles")
        XCTAssertEqual(RadarText.distance(miles: 0.44), "0.4 miles")
        XCTAssertEqual(RadarText.distance(miles: 0.46), "0.5 miles")
        XCTAssertEqual(RadarText.distance(miles: 8.4), "8.4 miles")
        XCTAssertEqual(RadarText.distance(miles: 18.2), "18.2 miles")
        XCTAssertEqual(RadarText.distance(miles: 5.4), "5.4 miles")
        XCTAssertEqual(RadarText.distance(miles: 15.2), "15.2 miles")
        XCTAssertEqual(RadarText.distance(miles: 7.6), "7.6 miles")
        XCTAssertEqual(RadarText.distance(miles: 2.1999999999999993), "2.2 miles", "10.6 less 8.4 in floating point")
    }

    func testAZeroDecimalIsDroppedAndOneMileIsSingular() {
        XCTAssertEqual(RadarText.distance(miles: 2), "2 miles")
        XCTAssertEqual(RadarText.distance(miles: 5), "5 miles")
        XCTAssertEqual(RadarText.distance(miles: 2.04), "2 miles")
        XCTAssertEqual(RadarText.distance(miles: 1.96), "2 miles")
        XCTAssertEqual(RadarText.distance(miles: 25), "25 miles")
        XCTAssertEqual(RadarText.distance(miles: 1), "1 mile")
        XCTAssertEqual(RadarText.distance(miles: 0.96), "1 mile")
        XCTAssertEqual(RadarText.distance(miles: 1.04), "1 mile")
        XCTAssertEqual(RadarText.distance(miles: 1.1), "1.1 miles")
        XCTAssertEqual(RadarText.distance(miles: 10), "10 miles")
        XCTAssertEqual(RadarText.distance(miles: 11), "11 miles")
    }

    func testUnusableDistancesReadAsZero() {
        XCTAssertEqual(RadarText.distance(miles: -3), "50 feet")
        XCTAssertEqual(RadarText.distance(miles: .nan), "50 feet")
        XCTAssertEqual(RadarText.distance(miles: .infinity), "50 feet")
        XCTAssertEqual(RadarText.shortDistance(miles: .nan), "50 ft")
        XCTAssertEqual(RadarText.distance(miles: 1e300), "1000000 miles", "Capped, so the number is always printable")
    }

    func testTheDistanceLines() {
        XCTAssertEqual(RadarText.ahead(miles: 8.4), "8.4 miles ahead")
        XCTAssertEqual(RadarText.ahead(miles: feet(250)), "250 feet ahead")
        XCTAssertEqual(RadarText.ahead(miles: 1), "1 mile ahead")
        XCTAssertEqual(RadarText.endsIn(miles: 2.2), "Ends in 2.2 miles")
        XCTAssertEqual(RadarText.endsIn(miles: 2), "Ends in 2 miles")
        XCTAssertEqual(RadarText.next(miles: 5), "Next 5 miles")
        XCTAssertEqual(RadarText.next(miles: 0.03), "Next 150 feet")
        XCTAssertEqual(RadarText.next(miles: 0.4), "Next 0.4 miles")
    }

    func testMarkerLabelsUseTheSameNumbersWithAShortUnit() {
        XCTAssertEqual(RadarText.shortDistance(miles: 8.4), "8.4 mi")
        XCTAssertEqual(RadarText.shortDistance(miles: 18.2), "18.2 mi")
        XCTAssertEqual(RadarText.shortDistance(miles: 5.4), "5.4 mi")
        XCTAssertEqual(RadarText.shortDistance(miles: 15.2), "15.2 mi")
        XCTAssertEqual(RadarText.shortDistance(miles: 2), "2 mi")
        XCTAssertEqual(RadarText.shortDistance(miles: 1), "1 mi")
        XCTAssertEqual(RadarText.shortDistance(miles: 0.4), "0.4 mi")
        XCTAssertEqual(RadarText.shortDistance(miles: feet(250)), "250 ft")
        XCTAssertEqual(RadarText.shortDistance(miles: 0), "50 ft")
    }

    // MARK: Severity and delay

    func testTheDelayIsWholeMinutesRoundedAndAtLeastOne() {
        XCTAssertEqual(RadarText.delay(minutes: 6), "+6 min delay")
        XCTAssertEqual(RadarText.delay(minutes: 18), "+18 min delay")
        XCTAssertEqual(RadarText.delay(minutes: 5.5), "+6 min delay")
        XCTAssertEqual(RadarText.delay(minutes: 5.4), "+5 min delay")
        XCTAssertEqual(RadarText.delay(minutes: 0.2), "+1 min delay", "At least 1")
        XCTAssertEqual(RadarText.delay(minutes: 0), "+1 min delay")
        XCTAssertEqual(RadarText.delay(minutes: -4), "+1 min delay")
        XCTAssertEqual(RadarText.wholeMinutes(17.6), 18)
        XCTAssertEqual(RadarText.wholeMinutes(.nan), 1)
    }

    func testTheDetailLineIsTheSeverityThenTheDelayWhenOneIsKnown() {
        XCTAssertEqual(RadarText.severity(.moderate), "Moderate congestion")
        XCTAssertEqual(RadarText.severity(.heavy), "Heavy congestion")
        XCTAssertEqual(RadarText.detail(severity: .moderate, delayMinutes: 6), "Moderate congestion \u{00B7} +6 min delay")
        XCTAssertEqual(RadarText.detail(severity: .heavy, delayMinutes: 18), "Heavy congestion \u{00B7} +18 min delay")
        XCTAssertEqual(RadarText.detail(severity: .heavy, delayMinutes: nil), "Heavy congestion")
        XCTAssertEqual(RadarText.detail(severity: .moderate, delayMinutes: .nan), "Moderate congestion")
        XCTAssertEqual(RadarText.detail(severity: .moderate, delayMinutes: 0), "Moderate congestion", "A delay of zero is no delay")
        XCTAssertEqual(RadarText.detail(severity: .heavy, delayMinutes: -3), "Heavy congestion", "A negative delay is no delay")
        XCTAssertEqual(RadarText.detail(severity: .heavy, delayMinutes: .infinity), "Heavy congestion")
        XCTAssertEqual(RadarText.detail(severity: .heavy, delayMinutes: 0.2), "Heavy congestion \u{00B7} +1 min delay", "Any delay above zero reads at least 1")
        XCTAssertEqual(RadarText.detail(severity: .moderate, delayMinutes: 6), "Moderate congestion · +6 min delay", "The separator is a middle dot between two spaces")
    }

    func testTheFixedLines() {
        XCTAssertEqual(RadarText.upcomingHeading, "UPCOMING CONGESTION AT")
        XCTAssertEqual(RadarText.currentHeading, "CURRENT CONGESTION AT")
        XCTAssertEqual(RadarText.clearHeading, "TRAFFIC CLEAR")
        XCTAssertEqual(RadarText.unknownHeading, "TRAFFIC DATA UNAVAILABLE")
        XCTAssertEqual(RadarText.currentRoute, "Current route")
        XCTAssertEqual(RadarText.clearDetail, "Normal traffic flow")
        XCTAssertEqual(RadarText.unknownDistanceLine, "Unable to verify upcoming conditions")
    }

    func testTheTitleIsTheRoadsNameOrCurrentRoute() {
        XCTAssertEqual(RadarText.title(roadName: "US-50 East"), "US-50 East")
        XCTAssertEqual(RadarText.title(roadName: nil), "Current route")
        XCTAssertEqual(RadarText.title(roadName: ""), "Current route")
        XCTAssertEqual(RadarText.title(roadName: " \n"), "Current route", "A blank name is no name")
    }

    // MARK: The radar scene

    func testTheRangeLabelForEveryPreset() {
        let labels = RadarRange.presets.map(RadarText.rangeLabel)
        XCTAssertEqual(labels, ["1 MI TRAFFIC SCAN", "3 MI TRAFFIC SCAN", "5 MI TRAFFIC SCAN", "10 MI TRAFFIC SCAN", "15 MI TRAFFIC SCAN", "25 MI TRAFFIC SCAN"])
    }

    func testTheArcLabels() {
        XCTAssertEqual(RadarText.arcLabel(miles: 5), "5 mi")
        XCTAssertEqual(RadarText.arcLabel(miles: 0.5), "0.5 mi")
        XCTAssertEqual(RadarText.arcLabel(miles: 1), "1 mi")
        XCTAssertEqual(RadarText.arcLabel(miles: 25), "25 mi")
        XCTAssertEqual(RadarText.arcLabel(miles: 12), "12 mi")
        // The quarter-mile arcs keep their second decimal: "0.3 mi" would name a distance the
        // arc is not at.
        XCTAssertEqual(RadarText.arcLabel(miles: 0.25), "0.25 mi")
        XCTAssertEqual(RadarText.arcLabel(miles: 0.75), "0.75 mi")
    }

    func testNumbersAreNeverLocalised() {
        XCTAssertEqual(RadarText.decimal(8.4, places: 1), "8.4")
        XCTAssertEqual(RadarText.decimal(8.04, places: 1), "8")
        XCTAssertEqual(RadarText.decimal(8.05, places: 2), "8.05")
        XCTAssertEqual(RadarText.decimal(0.5, places: 2), "0.5")
        XCTAssertEqual(RadarText.decimal(1_234.5, places: 1), "1234.5", "No grouping separator")
        XCTAssertEqual(RadarText.decimal(7.5, places: 0), "8", "Halves round away from zero")
        XCTAssertEqual(RadarText.decimal(0.25, places: 1), "0.3")
    }

    // MARK: Source notes

    func testTheSourceNotes() {
        XCTAssertEqual(RadarText.liveSourceNote(checkedTime: "7:20 AM"), "TomTom, checked 7:20 AM")
        XCTAssertEqual(RadarText.fixtureSourceNote(checkedTime: "7:20 AM"), "Test fixture, not live traffic, checked 7:20 AM")
        XCTAssertEqual(RadarText.simulationSourceNote, "Simulated drive, not live traffic")
        XCTAssertEqual(RadarText.noSourceNote, "No traffic data received", "With nothing on hand the note says so and names no source")
        XCTAssertEqual(RadarText.sourceNote(origin: .tomTom, checkedTime: "7:20 AM"), "TomTom, checked 7:20 AM")
        XCTAssertEqual(RadarText.sourceNote(origin: .fixture, checkedTime: "7:20 AM"), "Test fixture, not live traffic, checked 7:20 AM")
        XCTAssertEqual(RadarText.sourceNote(origin: .simulation, checkedTime: "7:20 AM"), "Simulated drive, not live traffic", "Nothing was checked, so no time")
        for origin in RouteCongestion.Origin.allCases where origin != .tomTom {
            XCTAssertTrue(RadarText.sourceNote(origin: origin, checkedTime: "7:20 AM").contains("not live traffic"), "\(origin)")
        }
    }

    // MARK: Spoken

    func testTheLampIsStatedInWords() {
        XCTAssertEqual(RadarText.lampSentence(.red), "Traffic light: red.")
        XCTAssertEqual(RadarText.lampSentence(.yellow), "Traffic light: yellow.")
        XCTAssertEqual(RadarText.lampSentence(.green), "Traffic light: green.")
        XCTAssertEqual(RadarText.lampSentence(nil), "Traffic light: no lamp lit.")
    }

    func testSpokenDistances() {
        XCTAssertEqual(RadarText.spokenDistance(miles: 8.4), "8 miles")
        XCTAssertEqual(RadarText.spokenDistance(miles: 18.2), "18 miles")
        XCTAssertEqual(RadarText.spokenDistance(miles: 8.6), "9 miles")
        XCTAssertEqual(RadarText.spokenDistance(miles: 1.5), "2 miles", "At 1.5 miles or more, whole miles")
        XCTAssertEqual(RadarText.spokenDistance(miles: 1.49), "1 mile")
        XCTAssertEqual(RadarText.spokenDistance(miles: 1), "1 mile")
        XCTAssertEqual(RadarText.spokenDistance(miles: 0.95), "1 mile", "From 0.95 up to 1.5")
        XCTAssertEqual(RadarText.spokenDistance(miles: 0.94), "0.9 miles", "Below that, the display format")
        XCTAssertEqual(RadarText.spokenDistance(miles: 0.4), "0.4 miles")
        XCTAssertEqual(RadarText.spokenDistance(miles: feet(250)), "250 feet")
    }

    func testTheUpcomingAlert() {
        XCTAssertEqual(
            RadarText.upcomingAnnouncement(roadName: "US-50 East", milesAhead: 8.4, delayMinutes: 6),
            "Upcoming congestion on US-50 East, 8 miles ahead. Estimated delay of 6 minutes."
        )
        XCTAssertEqual(
            RadarText.upcomingAnnouncement(roadName: nil, milesAhead: 8.4, delayMinutes: 6),
            "Upcoming congestion on your route, 8 miles ahead. Estimated delay of 6 minutes."
        )
        XCTAssertEqual(
            RadarText.upcomingAnnouncement(roadName: "I-80 East", milesAhead: 0.4, delayMinutes: nil),
            "Upcoming congestion on I-80 East, 0.4 miles ahead.",
            "Without a delay the second sentence is left out"
        )
        XCTAssertEqual(
            RadarText.upcomingAnnouncement(roadName: "  ", milesAhead: feet(250), delayMinutes: 0.4),
            "Upcoming congestion on your route, 250 feet ahead. Estimated delay of 1 minute."
        )
        XCTAssertEqual(
            RadarText.upcomingAnnouncement(roadName: "J Street", milesAhead: 1.2, delayMinutes: 18),
            "Upcoming congestion on J Street, 1 mile ahead. Estimated delay of 18 minutes."
        )
    }

    func testADelayOfZeroOrLessIsNoDelay() {
        XCTAssertEqual(RadarText.knownDelay(6), 6)
        XCTAssertEqual(RadarText.knownDelay(0.01), 0.01)
        XCTAssertNil(RadarText.knownDelay(nil))
        XCTAssertNil(RadarText.knownDelay(0))
        XCTAssertNil(RadarText.knownDelay(-1))
        XCTAssertNil(RadarText.knownDelay(.nan))
        XCTAssertNil(RadarText.knownDelay(.infinity))
        for delay in [0.0, -4, .nan] {
            XCTAssertEqual(
                RadarText.upcomingAnnouncement(roadName: "US-50 East", milesAhead: 8.4, delayMinutes: delay),
                "Upcoming congestion on US-50 East, 8 miles ahead.",
                "delay \(delay)"
            )
            XCTAssertEqual(
                RadarText.enteringAnnouncement(severity: .heavy, roadName: "US-50 East", delayMinutes: delay),
                "Entering heavy congestion on US-50 East.",
                "delay \(delay)"
            )
        }
    }

    func testTheEnteringAlert() {
        XCTAssertEqual(
            RadarText.enteringAnnouncement(severity: .moderate, roadName: "US-50 East", delayMinutes: 6),
            "Entering moderate congestion on US-50 East. Estimated delay of 6 minutes."
        )
        XCTAssertEqual(
            RadarText.enteringAnnouncement(severity: .heavy, roadName: "I-80 East", delayMinutes: 18),
            "Entering heavy congestion on I-80 East. Estimated delay of 18 minutes."
        )
        XCTAssertEqual(
            RadarText.enteringAnnouncement(severity: .heavy, roadName: nil, delayMinutes: nil),
            "Entering heavy congestion on your route."
        )
    }

    func testNoWordingClaimsToDetectVehiclesOrObstacles() {
        let sentences = [
            RadarText.upcomingHeading, RadarText.currentHeading, RadarText.clearHeading, RadarText.unknownHeading,
            RadarText.clearDetail, RadarText.unknownDistanceLine, RadarText.simulationSourceNote,
            RadarText.upcomingAnnouncement(roadName: nil, milesAhead: 3, delayMinutes: 5),
            RadarText.enteringAnnouncement(severity: .heavy, roadName: nil, delayMinutes: 5),
            RadarText.rangeLabel(miles: 5)
        ] + RadarUnknownReason.allCases.map(\.detail)
        for sentence in sentences {
            let lowered = sentence.lowercased()
            for word in ["obstacle", "vehicle", "collision", "detect", "object"] {
                XCTAssertFalse(lowered.contains(word), sentence)
            }
        }
    }
}
