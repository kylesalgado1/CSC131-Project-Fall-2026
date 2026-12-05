import XCTest
@testable import WaitItOutUX

/// The Map's overview route line coloured by traffic (`RouteLineColoring`). The line never
/// looks better than the traffic row: its worst colour is never better than the whole trip's
/// level. On a light trip, or without the minor-stretch extension, the base colour is the
/// trip's level and the zones can only make a stretch worse. On a moderate or heavy trip with
/// the extension, the zones and minor stretches are marked and the rest takes the backend's
/// level for the delay no stretch carries, with a floor that keeps the line as slow as the row.
/// A neutral row keeps the usual colour. The congestion colours only the route it came with,
/// and only while current.
///
/// Fixture clock: Mon 2026-10-26 07:00 PDT. The route is 10 miles due north, with a moderate
/// zone A from mile 4 to 6 and a heavy zone B from mile 8 to 9 (`RadarModelFixtures`).
@MainActor
final class RouteLineColoringTests: XCTestCase {
    private let start = TestFixtures.date(2026, 10, 26, 7, 0)

    /// A minor stretch from mile 1 to 2 with a 1.5 minute delay on J Street.
    private let minorC = MinorStretch(id: "c", startMiles: 1, endMiles: 2, delayMinutes: 1.5, roadName: "J Street", direction: .north, kind: .jam)
    /// A minor stretch from mile 6.5 to 7.5 that TomTom graded minor with no delay and no name.
    private let minorD = MinorStretch(id: "d", startMiles: 6.5, endMiles: 7.5, delayMinutes: nil, roadName: nil, direction: nil, kind: .other)

    private func spans(_ stretches: [RouteLineStretch]) -> [String] {
        stretches.map { "\($0.tone) \(String(format: "%.1f", $0.startMiles))-\(String(format: "%.1f", $0.endMiles))" }
    }

    private func color(level: TrafficLevel?, zones: [CongestionZone]?, now: Date? = nil) -> [RouteLineStretch] {
        RouteLineColoring.stretches(
            geometry: RadarModelFixtures.northGeometry(),
            level: level,
            congestion: zones.map { RadarModelFixtures.congestion($0, checkedAt: start) },
            receivedAt: start,
            now: now ?? start
        )
    }

    /// Congestion checked at `start` with the minor-stretch extension.
    private func attributed(
        _ zones: [CongestionZone],
        minor: [MinorStretch]? = [],
        unmarked: TrafficLevel?,
        minutes: Double? = 4.8,
        checkedAt: Date? = nil
    ) -> RouteCongestion {
        RouteCongestion(zones: zones, roads: [], checkedAt: checkedAt ?? start, origin: .tomTom,
                        minorStretches: minor, unmarkedLevel: unmarked, unmarkedDelayMinutes: minutes)
    }

    /// The same congestion as an older server would send it: no extension.
    private func stripped(_ congestion: RouteCongestion) -> RouteCongestion {
        RouteCongestion(zones: congestion.zones, roads: congestion.roads, checkedAt: congestion.checkedAt, origin: congestion.origin)
    }

    private func plan(_ level: TrafficLevel?, _ congestion: RouteCongestion?, readingCheckedAt: Date?? = .none, now: Date? = nil) -> RouteLinePlan? {
        RouteLineColoring.plan(
            geometry: RadarModelFixtures.northGeometry(),
            level: level,
            congestion: congestion,
            receivedAt: start,
            now: now ?? start,
            readingCheckedAt: readingCheckedAt ?? start
        )
    }

    private func line(_ level: TrafficLevel?, _ congestion: RouteCongestion?, readingCheckedAt: Date?? = .none) -> [RouteLineStretch] {
        RouteLineColoring.stretches(
            geometry: RadarModelFixtures.northGeometry(),
            level: level,
            congestion: congestion,
            receivedAt: start,
            now: start,
            readingCheckedAt: readingCheckedAt ?? start
        )
    }

    private func legend(_ plan: RouteLinePlan?, delay: Double = 9.3, isTestData: Bool = false) -> String? {
        plan.map { MapRouteText.lineLegend(plan: $0, delayMinutes: delay, isTestData: isTestData) }
    }

    private func spoken(_ plan: RouteLinePlan?) -> String? {
        plan.map(MapRouteText.lineSpokenSummary(plan:))
    }

    // MARK: The zones rule

    func testAModerateTripWithNoMarkedStretchIsYellowNotGreen() {
        // What Kyle saw: "Moderate traffic" in the row, no zone, and a green line.
        XCTAssertEqual(spans(color(level: .moderate, zones: [])), ["moderate 0.0-10.0"])
    }

    func testALightTripIsGreenWithItsZonesInYellowAndRed() {
        XCTAssertEqual(spans(color(level: .light, zones: [RadarModelFixtures.zoneA, RadarModelFixtures.zoneB])), [
            "clear 0.0-4.0", "clear 6.0-8.0", "clear 9.0-10.0",
            "moderate 4.0-6.0", "heavy 8.0-9.0",
        ], "Heavier drawn on top")
        XCTAssertEqual(spans(color(level: .light, zones: [])), ["clear 0.0-10.0"])
    }

    func testZonesOnlyMakeAStretchWorse() {
        // Moderate trip: the moderate zone is the base colour, the heavy one red.
        XCTAssertEqual(spans(color(level: .moderate, zones: [RadarModelFixtures.zoneA, RadarModelFixtures.zoneB])), [
            "moderate 0.0-4.0", "moderate 6.0-8.0", "moderate 9.0-10.0", "moderate 4.0-6.0",
            "heavy 8.0-9.0",
        ])
        // Heavy trip: a moderate zone never shows a yellow patch on red.
        XCTAssertTrue(color(level: .heavy, zones: [RadarModelFixtures.zoneA]).allSatisfy { $0.tone == .heavy })
    }

    func testANeutralRowKeepsTheUsualColour() {
        XCTAssertEqual(color(level: nil, zones: [RadarModelFixtures.zoneA]), [])
        XCTAssertEqual(color(level: nil, zones: nil), [])
        XCTAssertNil(plan(nil, attributed([RadarModelFixtures.zoneA], minor: [minorC], unmarked: .light)))
        XCTAssertEqual(line(nil, attributed([RadarModelFixtures.zoneA], minor: [minorC], unmarked: .light)), [])
    }

    func testALevelWithoutCurrentZonesColoursTheWholeLineByTheLevel() {
        XCTAssertEqual(spans(color(level: .moderate, zones: nil)), ["moderate 0.0-10.0"], "No congestion in the answer")
        let expired = start.addingTimeInterval(RouteCongestion.lifetime)
        XCTAssertEqual(
            spans(color(level: .light, zones: [RadarModelFixtures.zoneB], now: expired)),
            ["clear 0.0-10.0"],
            "Old zones are not drawn; the level the caller passes is the row's own"
        )
        let old = plan(.heavy, attributed([RadarModelFixtures.zoneB], minor: [minorC], unmarked: .light), now: expired)
        XCTAssertEqual(old?.basis, .levelOnly, "An expired extension is not used either")
        XCTAssertEqual(old?.marks, [])
    }

    func testAnAnswerReceivedAfterTheLastMinuteTickIsCurrent() {
        // The Map's tick is from before the answer arrived; its zones are still drawn.
        let tick = start.addingTimeInterval(-50)
        XCTAssertTrue(color(level: .light, zones: [RadarModelFixtures.zoneB], now: tick).contains { $0.tone == .heavy })
    }

    func testTheSameStretchOnAnotherRouteIsANewLine() {
        let congestion = RadarModelFixtures.congestion([], checkedAt: start)
        let north = RouteLineColoring.stretches(geometry: RadarModelFixtures.northGeometry(), level: .light, congestion: congestion, receivedAt: start, now: start)
        let east = RouteLineColoring.stretches(geometry: RadarModelFixtures.eastGeometry(miles: 10), level: .light, congestion: congestion, receivedAt: start, now: start)
        XCTAssertEqual(north.first?.startMiles, east.first?.startMiles)
        XCTAssertNotEqual(north.first?.id, east.first?.id, "Keyed on the points, so MapKit draws the new route")
    }

    // MARK: The extension falls back to the zones rule

    func testALightTripNeverDrawsMinorStretches() {
        let zones = [RadarModelFixtures.zoneA, RadarModelFixtures.zoneB]
        let congestion = attributed(zones, minor: [minorC, minorD], unmarked: .light)
        XCTAssertEqual(spans(line(.light, congestion)), [
            "clear 0.0-4.0", "clear 6.0-8.0", "clear 9.0-10.0",
            "moderate 4.0-6.0", "heavy 8.0-9.0",
        ])
        XCTAssertEqual(line(.light, congestion), line(.light, stripped(congestion)), "Exactly the line without the extension")
        XCTAssertEqual(plan(.light, congestion)?.basis, .zones)
    }

    func testWithoutAUsableExtensionTheLineIsExactlyTodays() {
        let zones = [RadarModelFixtures.zoneA, RadarModelFixtures.zoneB]
        for level in [TrafficLevel.moderate, .heavy] {
            let today = line(level, stripped(attributed(zones, unmarked: nil)))
            let cases: [(String, RouteCongestion, Date?)] = [
                ("No extension (an older server)", stripped(attributed(zones, minor: [minorC], unmarked: .light)), start),
                ("No unmarked level", attributed(zones, minor: [minorC], unmarked: nil, minutes: nil), start),
                ("The unmarked level is worse than the trip's", attributed(zones, minor: [minorC], unmarked: level == .moderate ? .heavy : nil), start),
                ("The congestion was checked at another moment than the reading", attributed(zones, minor: [minorC], unmarked: .light), start.addingTimeInterval(60)),
                ("No reading stamp", attributed(zones, minor: [minorC], unmarked: .light), nil),
            ]
            for (name, congestion, stamp) in cases {
                XCTAssertEqual(line(level, congestion, readingCheckedAt: .some(stamp)), today, "\(level): \(name)")
                XCTAssertEqual(plan(level, congestion, readingCheckedAt: .some(stamp))?.basis, .zones, "\(level): \(name)")
            }
        }
    }

    // MARK: Moderate and heavy trips with the extension (section 4, cases a to d)

    func testAModerateTripWithALightRestIsGreenWithItsMarksInYellowAndRed() {
        let a = attributed([RadarModelFixtures.zoneA], minor: [minorC], unmarked: .light)
        XCTAssertEqual(spans(line(.moderate, a)), [
            "clear 0.0-1.0", "clear 2.0-4.0", "clear 6.0-10.0",
            "moderate 1.0-2.0", "moderate 4.0-6.0",
        ])
        XCTAssertEqual(plan(.moderate, a)?.floorApplied, false)
        let b = attributed([RadarModelFixtures.zoneB], minor: [minorC], unmarked: .light)
        XCTAssertEqual(spans(line(.moderate, b)), [
            "clear 0.0-1.0", "clear 2.0-8.0", "clear 9.0-10.0",
            "moderate 1.0-2.0", "heavy 8.0-9.0",
        ])
    }

    func testAModerateTripWithAModerateRestKeepsItsColourAndShowsHeavyZones() {
        let congestion = attributed([RadarModelFixtures.zoneA, RadarModelFixtures.zoneB], minor: [minorC], unmarked: .moderate)
        XCTAssertEqual(spans(line(.moderate, congestion)), [
            "moderate 0.0-1.0", "moderate 2.0-4.0", "moderate 6.0-8.0", "moderate 9.0-10.0",
            "moderate 1.0-2.0", "moderate 4.0-6.0", "heavy 8.0-9.0",
        ])
        XCTAssertEqual(plan(.moderate, congestion)?.baseTone, .moderate)
    }

    func testNothingMarkedLeavesTheWholeLineInTheTripsColour() {
        for level in [TrafficLevel.moderate, .heavy] {
            for unmarked in [TrafficLevel.light, .moderate] {
                let congestion = attributed([], minor: [], unmarked: unmarked)
                let tone = RouteLineColoring.baseTone(for: level)
                XCTAssertEqual(spans(line(level, congestion)), ["\(tone) 0.0-10.0"], "\(level), rest \(unmarked)")
                XCTAssertEqual(line(level, congestion), line(level, stripped(congestion)), "Today's line")
                XCTAssertEqual(plan(level, congestion)?.basis, .attributed)
                XCTAssertEqual(plan(level, congestion)?.baseTone, tone)
            }
        }
    }

    func testAMarkTooShortToDrawCountsAsNoMark() {
        let tiny = MinorStretch(id: "t", startMiles: 5, endMiles: 5.0005, delayMinutes: 0.6)
        let congestion = attributed([], minor: [tiny], unmarked: .light)
        XCTAssertEqual(spans(line(.moderate, congestion)), ["moderate 0.0-10.0"], "Never a green line with nothing yellow on it")
        XCTAssertEqual(plan(.moderate, congestion)?.marks, [])
        XCTAssertEqual(plan(.moderate, congestion)?.basis, .zones, "Nothing drawable: the zones rule")
    }

    func testAZoneTooShortToDrawIsStillNamedByTheZonesRule() {
        // About 1.3 m: the backend keeps it, the line cannot draw it.
        let tinyZone = CongestionZone(id: "j", startMiles: 5, endMiles: 5.0008, severity: .heavy, delayMinutes: 3, roadName: "J St")
        let congestion = attributed([tinyZone], minor: [], unmarked: .light)
        let made = plan(.heavy, congestion)
        XCTAssertEqual(made?.basis, .zones)
        XCTAssertEqual(made?.baseTone, .heavy)
        XCTAssertEqual(made?.marks.map(\.kind), [.heavy])
        XCTAssertTrue(line(.heavy, congestion).allSatisfy { $0.tone == .heavy }, "Never green with nothing red on it")
        XCTAssertEqual(line(.heavy, congestion), line(.heavy, stripped(congestion)), "Today's line")
        XCTAssertEqual(
            legend(made),
            "Red line: traffic is heavy for the whole trip, about 9 min slower than without traffic. Slowest stretch: J St (heavy, about 3 min).",
            "The backend tied 3 minutes to J St: the legend says so"
        )

        let withDrawable = attributed([tinyZone], minor: [minorC], unmarked: .light)
        XCTAssertEqual(plan(.heavy, withDrawable)?.basis, .attributed, "One drawable mark is enough for the extension")
        XCTAssertEqual(plan(.heavy, withDrawable)?.marks.map(\.kind), [.minor])
    }

    func testAHeavyTripWithALightRestIsGreenWithRedMarks() {
        let withHeavy = attributed([RadarModelFixtures.zoneB], minor: [minorC], unmarked: .light)
        XCTAssertEqual(spans(line(.heavy, withHeavy)), [
            "clear 0.0-1.0", "clear 2.0-8.0", "clear 9.0-10.0",
            "moderate 1.0-2.0", "heavy 8.0-9.0",
        ], "A heavy zone reaches the trip's colour: no floor")
        XCTAssertEqual(plan(.heavy, withHeavy)?.floorApplied, false)
    }

    func testTheFloorRaisesTheMarksWhenNothingReachesTheTripsColour() {
        let light = attributed([RadarModelFixtures.zoneA], minor: [minorC], unmarked: .light)
        XCTAssertEqual(spans(line(.heavy, light)), [
            "clear 0.0-1.0", "clear 2.0-4.0", "clear 6.0-10.0",
            "heavy 1.0-2.0", "heavy 4.0-6.0",
        ])
        XCTAssertEqual(plan(.heavy, light)?.floorApplied, true)
        XCTAssertEqual(plan(.heavy, light)?.marks.map(\.kind), [.moderate, .minor], "Each keeps its own kind for the legend")

        let moderate = attributed([RadarModelFixtures.zoneA], minor: [minorC], unmarked: .moderate)
        XCTAssertEqual(spans(line(.heavy, moderate)), [
            "moderate 0.0-1.0", "moderate 2.0-4.0", "moderate 6.0-10.0",
            "heavy 1.0-2.0", "heavy 4.0-6.0",
        ])
        XCTAssertEqual(plan(.heavy, moderate)?.floorApplied, true)
    }

    func testAHeavyTripWithAModerateRestShowsOnlyItsHeavyZonesInRed() {
        let congestion = attributed([RadarModelFixtures.zoneB], minor: [minorC], unmarked: .moderate)
        XCTAssertEqual(spans(line(.heavy, congestion)), [
            "moderate 0.0-1.0", "moderate 2.0-8.0", "moderate 9.0-10.0",
            "moderate 1.0-2.0", "heavy 8.0-9.0",
        ])
        XCTAssertEqual(plan(.heavy, congestion)?.floorApplied, false)
    }

    func testAHeavyTripWithAHeavyRestIsRedThroughout() {
        let congestion = attributed([RadarModelFixtures.zoneA], minor: [minorC], unmarked: .heavy)
        XCTAssertTrue(line(.heavy, congestion).allSatisfy { $0.tone == .heavy })
        XCTAssertEqual(plan(.heavy, congestion)?.visibleMarks, [])
    }

    func testHeavierStretchesAreDrawnLast() {
        let congestion = attributed([RadarModelFixtures.zoneB, RadarModelFixtures.zoneA], minor: [minorD, minorC], unmarked: .light)
        XCTAssertEqual(spans(line(.moderate, congestion)), [
            "clear 0.0-1.0", "clear 2.0-4.0", "clear 6.0-6.5", "clear 7.5-8.0", "clear 9.0-10.0",
            "moderate 1.0-2.0", "moderate 4.0-6.0", "moderate 6.5-7.5",
            "heavy 8.0-9.0",
        ], "Green, then yellow, then red; each by where it starts")
    }

    // MARK: Invariants, over every combination

    func testTheLineIsNeverBetterThanTheRowAndGreenOnASlowTripOnlyWhereTheBackendSaysSo() {
        let zoneSets: [[CongestionZone]] = [[], [RadarModelFixtures.zoneA], [RadarModelFixtures.zoneB], [RadarModelFixtures.zoneA, RadarModelFixtures.zoneB]]
        let tiny = MinorStretch(id: "t", startMiles: 3, endMiles: 3.0001)
        let minorSets: [[MinorStretch]?] = [nil, [], [minorC], [minorC, minorD], [tiny]]
        let unmarkedLevels: [TrafficLevel?] = [nil, .light, .moderate, .heavy]
        var combinations = 0
        for level in TrafficLevel.allCases {
            let tripRank = RouteLineColoring.rank(RouteLineColoring.baseTone(for: level))
            for zones in zoneSets {
                for minor in minorSets {
                    for unmarked in unmarkedLevels {
                        for stamp in [start, start.addingTimeInterval(1)] {
                            combinations += 1
                            let congestion = attributed(zones, minor: minor, unmarked: unmarked)
                            let label = "\(level), zones \(zones.map(\.id)), minor \(minor.map { $0.map(\.id) } ?? ["nil"]), rest \(String(describing: unmarked)), stamp \(stamp == start)"
                            guard let made = plan(level, congestion, readingCheckedAt: .some(stamp)) else {
                                XCTFail(label)
                                continue
                            }
                            let stretches = line(level, congestion, readingCheckedAt: .some(stamp))
                            let ranks = stretches.map { RouteLineColoring.rank($0.tone) }
                            XCTAssertGreaterThanOrEqual(ranks.max() ?? 0, tripRank, "Never better than the row: \(label)")
                            XCTAssertEqual(ranks, ranks.sorted(), "Heavier drawn last: \(label)")
                            XCTAssertTrue(stretches.allSatisfy { $0.tone != .unknown && $0.coordinates.count >= 2 }, label)
                            if level != .light, stretches.contains(where: { $0.tone == .clear }) {
                                XCTAssertEqual(made.basis, .attributed, label)
                                XCTAssertEqual(made.unmarkedLevel, .light, label)
                                XCTAssertFalse(made.marks.isEmpty, label)
                            }
                            if level == .light || made.basis == .zones {
                                XCTAssertEqual(stretches, line(level, stripped(congestion), readingCheckedAt: .some(stamp)), "Today's line: \(label)")
                            }
                            if made.floorApplied {
                                XCTAssertEqual(level, .heavy, label)
                                XCTAssertTrue(made.marks.allSatisfy { $0.tone == .heavy }, label)
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(combinations, 3 * 4 * 5 * 4 * 2)
    }

    // MARK: Words (section 5)

    func testTheLegendOfALightTrip() {
        XCTAssertEqual(
            legend(plan(.light, nil), delay: 0.4),
            "Green line: traffic is light along the route."
        )
        XCTAssertEqual(legend(plan(.light, attributed([], minor: [minorC], unmarked: .light)), delay: 0.4), "Green line: traffic is light along the route.",
                       "Minor stretches are not named on a light trip")
        let i80 = CongestionZone(id: "i80", startMiles: 2.8, endMiles: 6.2, severity: .moderate, delayMinutes: 4.4, roadName: "I-80 Bus East")
        XCTAssertEqual(
            legend(plan(.light, RadarModelFixtures.congestion([i80], checkedAt: start)), delay: 2, isTestData: true),
            "Green line: traffic is light overall. Yellow marks a moderate stretch, red a heavy one: I-80 Bus East (moderate, about 4 min). Test data, not live traffic."
        )
        XCTAssertEqual(
            legend(plan(.light, RadarModelFixtures.congestion([RadarModelFixtures.zoneA, RadarModelFixtures.zoneB], checkedAt: start))),
            "Green line: traffic is light overall. Yellow marks a moderate stretch, red a heavy one: I-80 East (heavy, about 12 min) and US-50 East (moderate, about 6 min)."
        )
    }

    func testTheLegendWhenWhereIsNotKnown() {
        XCTAssertEqual(
            legend(plan(.moderate, nil)),
            "Yellow line: traffic is moderate for the whole trip, about 9 min slower than without traffic. Where along the route is not known right now."
        )
        let expired = start.addingTimeInterval(RouteCongestion.lifetime)
        XCTAssertEqual(
            legend(plan(.heavy, attributed([RadarModelFixtures.zoneB], minor: [minorC], unmarked: .light), now: expired)),
            "Red line: traffic is heavy for the whole trip, about 9 min slower than without traffic. Where along the route is not known right now."
        )
        XCTAssertEqual(
            legend(plan(.moderate, nil), delay: 0.4),
            "Yellow line: traffic is moderate for the whole trip. Where along the route is not known right now.",
            "Under a minute of delay is not said"
        )
    }

    func testTheLegendWithoutAUsableExtension() {
        XCTAssertEqual(
            legend(plan(.moderate, RadarModelFixtures.congestion([], checkedAt: start)), delay: 7.6),
            "Yellow line: traffic is moderate for the whole trip, about 8 min slower than without traffic. The traffic service marked no single stretch as moderate or heavy."
        )
        let i80 = CongestionZone(id: "i80", startMiles: 2.8, endMiles: 6.2, severity: .moderate, delayMinutes: 4.4, roadName: "I-80 Bus East")
        let jst = CongestionZone(id: "j", startMiles: 8, endMiles: 9, severity: .heavy, roadName: "J St")
        XCTAssertEqual(
            legend(plan(.moderate, RadarModelFixtures.congestion([i80, jst], checkedAt: start))),
            "Yellow line: traffic is moderate for the whole trip, about 9 min slower than without traffic. Slowest stretches: J St (heavy) and I-80 Bus East (moderate, about 4 min)."
        )
        XCTAssertEqual(
            legend(plan(.heavy, attributed([jst], minor: [minorC], unmarked: .light), readingCheckedAt: .some(start.addingTimeInterval(60)))),
            "Red line: traffic is heavy for the whole trip, about 9 min slower than without traffic. Slowest stretch: J St (heavy).",
            "A reading checked at another moment: the zones rule, minor stretches unnamed"
        )
    }

    func testTheLegendWhenTheRestIsGreen() {
        XCTAssertEqual(
            legend(plan(.moderate, attributed([RadarModelFixtures.zoneA], minor: [minorC], unmarked: .light))),
            "Traffic is moderate for the whole trip, about 9 min slower than without traffic. Yellow marks where the delay is: US-50 East (moderate, about 6 min) and J Street (minor, about 2 min). The rest of the route is green: close to normal."
        )
        XCTAssertEqual(
            legend(plan(.moderate, attributed([RadarModelFixtures.zoneB], minor: [minorC], unmarked: .light))),
            "Traffic is moderate for the whole trip, about 9 min slower than without traffic. Red marks a heavy stretch, yellow a minor or moderate one: I-80 East (heavy, about 12 min) and J Street (minor, about 2 min). The rest of the route is green: close to normal."
        )
        XCTAssertEqual(
            legend(plan(.heavy, attributed([RadarModelFixtures.zoneB], minor: [], unmarked: .light))),
            "Traffic is heavy for the whole trip, about 9 min slower than without traffic. Red marks where the delay is: I-80 East (heavy, about 12 min). The rest of the route is green: close to normal."
        )
        XCTAssertEqual(
            legend(plan(.heavy, attributed([RadarModelFixtures.zoneA], minor: [minorC], unmarked: .light)), isTestData: true),
            "Traffic is heavy for the whole trip, about 9 min slower than without traffic. Red marks where the delay is: US-50 East (moderate, about 6 min) and J Street (minor, about 2 min). None of these is heavy on its own; together they make the trip heavy. The rest of the route is green: close to normal. Test data, not live traffic."
        )
    }

    func testTheLegendOfAHeavyTripWithAYellowRest() {
        XCTAssertEqual(
            legend(plan(.heavy, attributed([RadarModelFixtures.zoneB], minor: [minorC], unmarked: .moderate))),
            "Traffic is heavy for the whole trip, about 9 min slower than without traffic. Red marks where it is worst: I-80 East (heavy, about 12 min). Also slow, in yellow: J Street (minor, about 2 min). The rest of the route is yellow: about 5 min of the delay is spread along it."
        )
        XCTAssertEqual(
            legend(plan(.heavy, attributed([RadarModelFixtures.zoneA, RadarModelFixtures.zoneB], minor: [minorC], unmarked: .moderate))),
            "Traffic is heavy for the whole trip, about 9 min slower than without traffic. Red marks where it is worst: I-80 East (heavy, about 12 min). Also slow, in yellow: US-50 East (moderate, about 6 min) and J Street (minor, about 2 min). The rest of the route is yellow: about 5 min of the delay is spread along it.",
            "Every mark is named, so the minutes said for the rest are only the delay no stretch carries"
        )
        XCTAssertEqual(
            legend(plan(.heavy, attributed([RadarModelFixtures.zoneB], minor: [], unmarked: .moderate))),
            "Traffic is heavy for the whole trip, about 9 min slower than without traffic. Red marks where it is worst: I-80 East (heavy, about 12 min). The rest of the route is yellow: about 5 min of the delay is spread along it.",
            "With only red marks there is nothing else to name"
        )
        XCTAssertEqual(
            legend(plan(.heavy, attributed([RadarModelFixtures.zoneA], minor: [minorC], unmarked: .moderate, minutes: nil))),
            "Traffic is heavy for the whole trip, about 9 min slower than without traffic. Red marks where it is worst: US-50 East (moderate, about 6 min) and J Street (minor, about 2 min). None of these is heavy on its own; together they make the trip heavy. The rest of the route is yellow: moderate traffic spread along it."
        )
    }

    func testTheFloorSentenceForASingleMarkIsSingular() {
        XCTAssertEqual(
            legend(plan(.heavy, attributed([RadarModelFixtures.zoneA], minor: [], unmarked: .light))),
            "Traffic is heavy for the whole trip, about 9 min slower than without traffic. Red marks where the delay is: US-50 East (moderate, about 6 min). It is not heavy on its own, but with the rest of the delay it makes the trip heavy. The rest of the route is green: close to normal."
        )
        XCTAssertEqual(
            legend(plan(.heavy, attributed([RadarModelFixtures.zoneA], minor: [], unmarked: .moderate))),
            "Traffic is heavy for the whole trip, about 9 min slower than without traffic. Red marks where it is worst: US-50 East (moderate, about 6 min). It is not heavy on its own, but with the rest of the delay it makes the trip heavy. The rest of the route is yellow: about 5 min of the delay is spread along it."
        )
        XCTAssertEqual(plan(.heavy, attributed([RadarModelFixtures.zoneA], minor: [], unmarked: .moderate))?.floorApplied, true)
    }

    func testTheLegendWhenTheRestKeepsTheTripsColour() {
        XCTAssertEqual(
            legend(plan(.moderate, attributed([RadarModelFixtures.zoneA, RadarModelFixtures.zoneB], minor: [minorC], unmarked: .moderate))),
            "Yellow line: traffic is moderate for the whole trip, about 9 min slower than without traffic. About 5 min of it is not tied to any one stretch. Slowest spots: I-80 East (heavy, about 12 min), US-50 East (moderate, about 6 min) and J Street (minor, about 2 min). Red marks a heavy stretch."
        )
        XCTAssertEqual(
            legend(plan(.heavy, attributed([], minor: [minorD], unmarked: .heavy, minutes: nil))),
            "Red line: traffic is heavy for the whole trip, about 9 min slower than without traffic. Slowest spot: an unnamed road (minor).",
            "Without the unmarked minutes their sentence is left out"
        )
        XCTAssertEqual(
            legend(plan(.moderate, attributed([RadarModelFixtures.zoneA], minor: [], unmarked: .moderate, minutes: 0.4))),
            "Yellow line: traffic is moderate for the whole trip, about 9 min slower than without traffic. Slowest spot: US-50 East (moderate, about 6 min).",
            "Under a minute of unmarked delay is not said"
        )
    }

    func testTheLegendWhenNothingIsTiedToAStretch() {
        XCTAssertEqual(
            legend(plan(.moderate, attributed([], minor: [], unmarked: .light))),
            "Yellow line: traffic is moderate for the whole trip, about 9 min slower than without traffic. The traffic service did not tie the delay to any one stretch of the route."
        )
        XCTAssertEqual(
            legend(plan(.heavy, attributed([], minor: [], unmarked: .moderate))),
            "Red line: traffic is heavy for the whole trip, about 9 min slower than without traffic. The traffic service did not tie the delay to any one stretch of the route."
        )
    }

    func testTheListNamesAtMostThreeWorstFirst() {
        let short = MinorStretch(id: "s", startMiles: 0.2, endMiles: 0.5, delayMinutes: 0.4, roadName: "K St")
        let congestion = attributed([RadarModelFixtures.zoneA, RadarModelFixtures.zoneB], minor: [minorD, minorC, short], unmarked: .moderate)
        XCTAssertEqual(
            MapRouteText.stretchList(plan(.moderate, congestion)?.marks ?? []),
            "I-80 East (heavy, about 12 min), US-50 East (moderate, about 6 min), K St (minor) and 2 more",
            "Minor stretches by where they start; under a minute is not said"
        )
        XCTAssertEqual(MapRouteText.stretchList([]), "")
    }

    func testTheSpokenSummaryCountsOnlyTheMarksThatStandOut() {
        XCTAssertEqual(spoken(plan(.light, nil)), "colored by traffic, light for the whole trip, no stretch marked")
        XCTAssertEqual(spoken(plan(.moderate, nil)), "colored by traffic, moderate for the whole trip, no stretch marked, location not known")
        XCTAssertEqual(
            spoken(plan(.light, RadarModelFixtures.congestion([RadarModelFixtures.zoneA, RadarModelFixtures.zoneB], checkedAt: start))),
            "colored by traffic, light for the whole trip, 2 stretches marked"
        )
        XCTAssertEqual(
            spoken(plan(.moderate, RadarModelFixtures.congestion([RadarModelFixtures.zoneA, RadarModelFixtures.zoneB], checkedAt: start))),
            "colored by traffic, moderate for the whole trip, 1 stretch marked",
            "A moderate zone on a yellow line does not stand out"
        )
        XCTAssertEqual(
            spoken(plan(.moderate, attributed([RadarModelFixtures.zoneA], minor: [minorC], unmarked: .light))),
            "colored by traffic, moderate for the whole trip, 2 stretches marked, the rest close to normal"
        )
        XCTAssertEqual(
            spoken(plan(.heavy, attributed([RadarModelFixtures.zoneB], minor: [minorC], unmarked: .moderate))),
            "colored by traffic, heavy for the whole trip, 1 stretch marked"
        )
        XCTAssertEqual(
            spoken(plan(.heavy, attributed([RadarModelFixtures.zoneA], minor: [minorC], unmarked: .heavy))),
            "colored by traffic, heavy for the whole trip, no stretch marked"
        )
        XCTAssertEqual(
            spoken(plan(.moderate, attributed([], minor: [], unmarked: .light))),
            "colored by traffic, moderate for the whole trip, no stretch marked"
        )
        XCTAssertEqual(
            MapRouteText.mapLineDescription(for: .route(RadarModelFixtures.northGeometry()), coloring: spoken(plan(.heavy, nil))),
            "joined by the driving route from the team backend via TomTom, colored by traffic, heavy for the whole trip, no stretch marked, location not known"
        )
        XCTAssertEqual(
            MapRouteText.mapLineDescription(for: .route(RadarModelFixtures.northGeometry())),
            "joined by the driving route from the team backend via TomTom",
            "Without colouring the description is unchanged"
        )
    }

    // MARK: The extension as one unit

    func testTheExtensionIsKeptWholeOrNotAtAll() {
        let checked = start
        let whole = RouteCongestion(zones: [RadarModelFixtures.zoneA], checkedAt: checked, origin: .tomTom,
                                    minorStretches: [minorD, minorC], unmarkedLevel: .light, unmarkedDelayMinutes: 4.8)
        XCTAssertEqual(whole.minorStretches?.map(\.id), ["c", "d"], "Ordered by where they start")
        XCTAssertEqual(whole.unmarkedLevel, .light)
        XCTAssertEqual(whole.unmarkedDelayMinutes, 4.8)

        let reversed = MinorStretch(id: "r", startMiles: 3, endMiles: 2)
        let unreadable: [(String, RouteCongestion)] = [
            ("no list", RouteCongestion(zones: [RadarModelFixtures.zoneA], checkedAt: checked, origin: .tomTom, minorStretches: nil, unmarkedLevel: .light, unmarkedDelayMinutes: 4.8)),
            ("a reversed stretch", RouteCongestion(zones: [RadarModelFixtures.zoneA], checkedAt: checked, origin: .tomTom, minorStretches: [minorC, reversed], unmarkedLevel: .light, unmarkedDelayMinutes: 4.8)),
            ("a negative delay", RouteCongestion(zones: [RadarModelFixtures.zoneA], checkedAt: checked, origin: .tomTom, minorStretches: [minorC], unmarkedLevel: .light, unmarkedDelayMinutes: -1)),
            ("a delay that is no number", RouteCongestion(zones: [RadarModelFixtures.zoneA], checkedAt: checked, origin: .tomTom, minorStretches: [minorC], unmarkedLevel: .light, unmarkedDelayMinutes: .nan)),
        ]
        for (name, congestion) in unreadable {
            XCTAssertNil(congestion.minorStretches, name)
            XCTAssertNil(congestion.unmarkedLevel, name)
            XCTAssertNil(congestion.unmarkedDelayMinutes, name)
            XCTAssertEqual(congestion.zones, [RadarModelFixtures.zoneA], "\(name): the zones are untouched")
        }
        let empty = RouteCongestion(zones: [], checkedAt: checked, origin: .tomTom, minorStretches: [], unmarkedLevel: nil, unmarkedDelayMinutes: nil)
        XCTAssertEqual(empty.minorStretches, [], "Empty is a statement, not missing")
    }

    // MARK: The model

    private func liveModel(clock: ManualWallClock, routes: ScriptedTrafficRouteProvider) async -> WaitItOutModel {
        let model = TestBackend.makeLiveModel(
            clock: clock,
            liveEstimator: ScriptedCommuteEstimator { _ in .unavailable(message: "No trips in this test.") },
            routeProvider: routes
        )
        await model.loadPreferences()
        await model.waitForRoute()
        return model
    }

    nonisolated private static func reading(_ level: TrafficLevel, at checkedAt: Date) -> TrafficReading {
        TrafficReading(level: level, liveMinutes: 33.4, freeFlowMinutes: 24.1, checkedAt: checkedAt, isFixture: false)
    }

    func testTheModelColoursTheRouteFromTheRowsLevelAndItsZones() async {
        let start = self.start
        let geometry = TestBackend.route()
        let routes = ScriptedTrafficRouteProvider { _, _ in
            RouteAnswer(geometry: geometry, traffic: Self.reading(.moderate, at: start), congestion: RouteCongestion(zones: [], checkedAt: start, origin: .tomTom))
        }
        let model = await liveModel(clock: ManualWallClock(start), routes: routes)
        XCTAssertEqual(model.routeCongestion?.zones, [])
        XCTAssertEqual(model.routeLineStretches(at: start).map(\.tone), [.moderate])
        XCTAssertEqual(
            model.routeLineLegend(at: start),
            "Yellow line: traffic is moderate for the whole trip, about 9 min slower than without traffic. The traffic service marked no single stretch as moderate or heavy."
        )
        XCTAssertEqual(model.routeLineSpokenSummary(at: start), "colored by traffic, moderate for the whole trip, no stretch marked")
        let later = start.addingTimeInterval(TrafficReading.lifetime)
        XCTAssertEqual(model.routeLineStretches(at: later), [], "An out-of-date row leaves the usual colour")
        XCTAssertNil(model.routeLineLegend(at: later))
        XCTAssertNil(model.routeLineSpokenSummary(at: later))
    }

    func testTheModelUsesTheExtensionOnlyWithTheReadingItCameWith() async {
        let start = self.start
        let geometry = TestBackend.route()
        let minor = MinorStretch(id: "m", startMiles: 1, endMiles: 2, delayMinutes: 3, roadName: "Folsom Blvd")
        let routes = ScriptedTrafficRouteProvider { _, _ in
            RouteAnswer(
                geometry: geometry,
                traffic: Self.reading(.moderate, at: start),
                congestion: RouteCongestion(zones: [], checkedAt: start, origin: .tomTom, minorStretches: [minor], unmarkedLevel: .light, unmarkedDelayMinutes: 4.8)
            )
        }
        let model = await liveModel(clock: ManualWallClock(start), routes: routes)
        XCTAssertEqual(model.routeLineStretches(at: start).map(\.tone), [.clear, .clear, .moderate])
        XCTAssertEqual(
            model.routeLineLegend(at: start),
            "Traffic is moderate for the whole trip, about 9 min slower than without traffic. Yellow marks where the delay is: Folsom Blvd (minor, about 3 min). The rest of the route is green: close to normal."
        )
        XCTAssertEqual(model.routeLineSpokenSummary(at: start), "colored by traffic, moderate for the whole trip, 1 stretch marked, the rest close to normal")

        // The same congestion with a reading checked at another moment: the zones rule.
        let other = start.addingTimeInterval(-60)
        await routes.setResponder { _, _ in
            RouteAnswer(
                geometry: geometry,
                traffic: Self.reading(.moderate, at: start),
                congestion: RouteCongestion(zones: [], checkedAt: other, origin: .tomTom, minorStretches: [minor], unmarkedLevel: .light, unmarkedDelayMinutes: 4.8)
            )
        }
        let second = await liveModel(clock: ManualWallClock(start), routes: routes)
        XCTAssertEqual(second.routeLineStretches(at: start).map(\.tone), [.moderate])
        XCTAssertEqual(
            second.routeLineLegend(at: start),
            "Yellow line: traffic is moderate for the whole trip, about 9 min slower than without traffic. The traffic service marked no single stretch as moderate or heavy."
        )
    }

    func testATrafficReaskWithAnotherRouteDropsItsZonesButKeepsTheLevel() async {
        let start = self.start
        let clock = ManualWallClock(start)
        let shown = TestBackend.route()
        let routes = ScriptedTrafficRouteProvider { _, _ in
            RouteAnswer(geometry: shown, traffic: Self.reading(.light, at: start), congestion: RouteCongestion(zones: [], checkedAt: start, origin: .tomTom))
        }
        let model = await liveModel(clock: clock, routes: routes)

        let later = start.addingTimeInterval(TrafficReading.lifetime)
        let otherPath = TestBackend.route(miles: 13.1, bend: 38.62)
        let jam = CongestionZone(id: "j", startMiles: 1, endMiles: 2, severity: .heavy)
        let minor = MinorStretch(id: "m", startMiles: 3, endMiles: 4, delayMinutes: 2)
        await routes.setResponder { _, _ in
            RouteAnswer(
                geometry: otherPath,
                traffic: Self.reading(.moderate, at: later),
                congestion: RouteCongestion(zones: [jam], checkedAt: later, origin: .tomTom, minorStretches: [minor], unmarkedLevel: .light, unmarkedDelayMinutes: 2)
            )
        }
        clock.set(later)
        model.refreshTrafficIfDue(at: later)
        await model.waitForRoute()
        XCTAssertEqual(model.routeState, .route(shown), "The route on screen is kept")
        XCTAssertNil(model.routeCongestion, "Miles of another route are never painted on this one")
        XCTAssertEqual(model.routeLineStretches(at: later).map(\.tone), [.moderate], "The trip's level still colours it")
        XCTAssertEqual(
            model.routeLineLegend(at: later),
            "Yellow line: traffic is moderate for the whole trip, about 9 min slower than without traffic. Where along the route is not known right now."
        )

        await routes.setResponder { _, _ in
            RouteAnswer(geometry: shown, traffic: Self.reading(.moderate, at: later), congestion: RouteCongestion(zones: [jam], checkedAt: later, origin: .tomTom))
        }
        let again = later.addingTimeInterval(TrafficReading.lifetime)
        clock.set(again)
        model.refreshTrafficIfDue(at: again)
        await model.waitForRoute()
        XCTAssertEqual(model.routeCongestion?.zones.map(\.id), ["j"], "The same route takes its new zones")
        XCTAssertTrue(model.routeLineStretches(at: again).contains { $0.tone == .heavy })
    }

    func testAFallbackRouteKeepsTheUsualColour() async {
        let start = self.start
        let shape = TestBackend.route()
        // The traffic row is neutral for a fallback route ("traffic not considered").
        let fallback = RouteGeometry(points: shape.points, distanceMiles: shape.distanceMiles, sourceLabel: "OSRM", isFallback: true, isFixture: false)
        let routes = ScriptedTrafficRouteProvider { _, _ in RouteAnswer(geometry: fallback, traffic: Self.reading(.heavy, at: start), congestion: nil) }
        let model = await liveModel(clock: ManualWallClock(start), routes: routes)
        XCTAssertNotNil(model.routeState.geometry)
        XCTAssertEqual(model.routeLineStretches(at: start), [])
        XCTAssertNil(model.routeLineLegend(at: start))
    }
}
