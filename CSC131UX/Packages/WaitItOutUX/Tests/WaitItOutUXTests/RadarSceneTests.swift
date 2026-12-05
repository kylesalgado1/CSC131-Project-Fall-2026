import XCTest
@testable import WaitItOutUX

/// Traffic Radar contract, section 4.5: the drawable scene in unit coordinates. A point `d`
/// miles ahead along the route lies at radius `d / range`, a straight route draws straight
/// up, a bend draws to its side and is clamped, the route's colours split exactly at zone
/// edges and the range limit, and zones ahead within range get a marker with their distance.
final class RadarSceneTests: XCTestCase {
    private let traffic = RadarTestFixtures.scenarioTraffic

    /// A straight 30 mile route due north with a point every mile.
    private func straight() throws -> RadarRoute {
        try RadarTestFixtures.straightRoute(miles: 30)
    }

    /// Two miles north, then five miles east (or west for a negative value).
    private func bent(east miles: Double = 5) throws -> RadarRoute {
        let bend = RadarTestFixtures.north(2)
        return try RadarTestFixtures.route(through: [RadarTestFixtures.origin, bend, RadarTestFixtures.east(miles, of: bend)])
    }

    private func makeScene(_ route: RadarRoute?, at progress: Double, range: Double = 25, arcRange: Double? = nil, traffic: RadarTraffic? = nil) -> RadarScene {
        RadarScene.make(route: route, progressMiles: progress, rangeMiles: range, arcRangeMiles: arcRange ?? range, traffic: traffic ?? self.traffic)
    }

    // MARK: Radius

    func testAPointSomeMilesAheadLiesAtThatShareOfTheRange() throws {
        let route = try straight()
        for (progress, range) in [(0.0, 25.0), (3, 25), (3, 5), (7.3, 10), (12, 1), (0, 3), (14, 15)] {
            let scene = makeScene(route, at: progress, range: range)
            XCTAssertGreaterThan(scene.route.count, 2)
            for point in scene.route {
                XCTAssertEqual(point.milesAhead, point.miles - progress, accuracy: 1e-9)
                XCTAssertEqual(point.position.radius, point.milesAhead / range, accuracy: 1e-6, "progress \(progress), range \(range), mile \(point.miles)")
                XCTAssertLessThanOrEqual(point.position.radius, 1 + 1e-9, "Inside the unit circle")
            }
            XCTAssertEqual(scene.route.first?.position, .origin, "The route starts at the vehicle")
            XCTAssertEqual(try XCTUnwrap(scene.route.last).position.radius, 1, accuracy: 1e-9, "And ends at the range limit")
            XCTAssertEqual(try XCTUnwrap(scene.route.last).miles, progress + range, accuracy: 1e-9)
        }
    }

    func testTheRadiusIsDistanceAlongTheRouteNotAStraightLine() throws {
        // On the bent route the point 4 miles along is 2 miles north and 2 miles east: 2.83
        // miles away in a straight line, and still drawn at 4 / 5 of the reach.
        let scene = makeScene(try bent(), at: 0, range: 5, traffic: RadarTestFixtures.known([]))
        let point = try XCTUnwrap(scene.route.min(by: { abs($0.miles - 4) < abs($1.miles - 4) }))
        XCTAssertEqual(point.position.radius, point.milesAhead / 5, accuracy: 1e-6)
        XCTAssertEqual(point.position.radius, 0.8, accuracy: 0.02)
    }

    func testTheRouteStopsAtItsEnd() throws {
        let route = try straight()
        let scene = makeScene(route, at: 20, range: 25)
        XCTAssertEqual(try XCTUnwrap(scene.route.last).miles, route.totalMiles, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(scene.route.last).position.radius, (route.totalMiles - 20) / 25, accuracy: 1e-6, "10 of 25 miles")
    }

    // MARK: Angle

    func testAStraightRouteDrawsStraightUp() throws {
        let scene = makeScene(try straight(), at: 3)
        XCTAssertEqual(try XCTUnwrap(scene.headingDegrees), 0, accuracy: 1e-6)
        for point in scene.route {
            XCTAssertEqual(point.position.x, 0, accuracy: 1e-9)
            XCTAssertGreaterThanOrEqual(point.position.y, 0)
            XCTAssertEqual(point.position.y, point.milesAhead / 25, accuracy: 1e-6)
        }
        for marker in scene.markers {
            XCTAssertEqual(marker.position.x, 0, accuracy: 1e-9)
        }
    }

    func testAStraightRouteInAnyDirectionDrawsStraightUp() throws {
        // Due east: the heading is 90 degrees and the scene still points up.
        let east = try RadarTestFixtures.route(through: (0...10).map { RadarTestFixtures.east(Double($0)) })
        let scene = makeScene(east, at: 2, range: 5, traffic: RadarTestFixtures.known([]))
        XCTAssertEqual(try XCTUnwrap(scene.headingDegrees), 90, accuracy: 0.1)
        for point in scene.route {
            XCTAssertEqual(point.position.x, 0, accuracy: 1e-3)
            XCTAssertGreaterThanOrEqual(point.position.y, 0)
        }
    }

    func testARightBendDrawsToTheRight() throws {
        let scene = makeScene(try bent(), at: 0, range: 5, traffic: RadarTestFixtures.known([]))
        XCTAssertEqual(try XCTUnwrap(scene.headingDegrees), 0, accuracy: 1e-6)
        for point in scene.route {
            if point.miles <= 2 {
                XCTAssertEqual(point.position.x, 0, accuracy: 1e-9, "Straight up before the bend, mile \(point.miles)")
            } else if point.miles > 2.01 {
                XCTAssertGreaterThan(point.position.x, 0, "To the right after the bend, mile \(point.miles)")
            }
            XCTAssertLessThanOrEqual(point.position.angleDegrees, 45 + 1e-9)
            XCTAssertGreaterThanOrEqual(point.position.angleDegrees, 0 - 1e-9)
        }
        // The far end is 2 miles north and 3 east of the vehicle: a bearing of 56.3 degrees,
        // drawn at 0.65 of that.
        let last = try XCTUnwrap(scene.route.last)
        XCTAssertEqual(last.position.angleDegrees, 56.31 * 0.65, accuracy: 0.1)
    }

    func testABendIsClampedAtFortyFiveDegrees() throws {
        // A tenth of a mile before the bend, the road ahead runs almost at right angles.
        let scene = makeScene(try bent(), at: 1.9, range: 5, traffic: RadarTestFixtures.known([]))
        XCTAssertEqual(try XCTUnwrap(scene.headingDegrees), 0, accuracy: 1e-6, "The heading looks a tenth of a mile ahead, to the bend")
        let last = try XCTUnwrap(scene.route.last)
        XCTAssertEqual(last.position.angleDegrees, 45, accuracy: 1e-6, "88 degrees times 0.65 is past the clamp")
        XCTAssertEqual(last.position.x, last.position.radius * sin(45 * Double.pi / 180), accuracy: 1e-6)
        XCTAssertEqual(last.position.radius, 1, accuracy: 1e-9)
        for point in scene.route {
            XCTAssertLessThanOrEqual(point.position.angleDegrees, 45 + 1e-9)
            XCTAssertLessThanOrEqual(point.position.radius, 1 + 1e-9)
        }
        XCTAssertGreaterThan(scene.route.filter { abs($0.position.angleDegrees - 45) < 1e-6 }.count, 5, "A whole stretch sits on the clamp")
    }

    func testALeftBendDrawsToTheLeft() throws {
        let scene = makeScene(try bent(east: -5), at: 1.9, range: 5, traffic: RadarTestFixtures.known([]))
        let last = try XCTUnwrap(scene.route.last)
        XCTAssertLessThan(last.position.x, 0)
        XCTAssertEqual(last.position.angleDegrees, -45, accuracy: 1e-6)
        for point in scene.route {
            XCTAssertGreaterThanOrEqual(point.position.angleDegrees, -45 - 1e-9)
            XCTAssertLessThanOrEqual(point.position.x, 1e-9)
        }
    }

    func testTheScreenAngleRule() {
        XCTAssertEqual(RadarScene.angleFactor, 0.65)
        XCTAssertEqual(RadarScene.maximumAngleDegrees, 45)
        XCTAssertEqual(RadarScene.screenAngle(relativeBearing: 0), 0)
        XCTAssertEqual(RadarScene.screenAngle(relativeBearing: 20), 13, accuracy: 1e-9)
        XCTAssertEqual(RadarScene.screenAngle(relativeBearing: -20), -13, accuracy: 1e-9)
        XCTAssertEqual(RadarScene.screenAngle(relativeBearing: 90), 45)
        XCTAssertEqual(RadarScene.screenAngle(relativeBearing: -179), -45)
        XCTAssertEqual(RadarScene.screenAngle(relativeBearing: .nan), 0)
    }

    func testTheHeadingLooksAheadByThreeHundredthsOfAMileOrTwoPercentOfTheRange() throws {
        XCTAssertEqual(RadarScene.minimumLookAheadMiles, 0.03)
        XCTAssertEqual(RadarScene.lookAheadRangeShare, 0.02)
        let route = try bent()
        // 0.4 miles before the bend. At 25 miles the heading looks 0.5 miles ahead, across the
        // bend; at 1 mile it looks 0.03 miles ahead, straight up the road.
        XCTAssertEqual(try XCTUnwrap(makeScene(route, at: 1.6, range: 1, traffic: RadarTestFixtures.known([])).headingDegrees), 0, accuracy: 1e-6)
        let wide = try XCTUnwrap(makeScene(route, at: 1.6, range: 25, traffic: RadarTestFixtures.known([])).headingDegrees)
        XCTAssertEqual(wide, atan2(0.1, 0.4) * 180 / Double.pi, accuracy: 0.2, "0.4 miles north and 0.1 east")
    }

    // MARK: Colours

    func testRunsSplitExactlyAtZoneEdges() throws {
        let scene = makeScene(try straight(), at: 3)
        XCTAssertEqual(scene.runs.map(\.tone), [.clear, .moderate, .clear, .heavy, .clear])
        let edges = scene.runs.map { [$0.points.first?.miles, $0.points.last?.miles] }
        XCTAssertEqual(edges, [[3, 8.4], [8.4, 10.6], [10.6, 18.2], [18.2, 21.0], [21.0, 28]], "Exact, not the nearest route point")
        for (run, next) in zip(scene.runs, scene.runs.dropFirst()) {
            XCTAssertEqual(run.points.last, next.points.first, "Neighbouring runs share their point, so the line has no gap")
        }
        XCTAssertEqual(scene.runs.flatMap(\.points).count, scene.route.count + scene.runs.count - 1, "Every route point is in a run")
        for run in scene.runs {
            XCTAssertEqual(run.points.map(\.miles), run.points.map(\.miles).sorted())
        }
        XCTAssertEqual(scene.runs.map(\.tone.tint), [.green, .yellow, .green, .red, .green])
    }

    func testTheRouteUnderTheVehicleCarriesTheCurrentZonesColour() throws {
        let scene = makeScene(try straight(), at: 9)
        XCTAssertEqual(scene.runs.first?.tone, .moderate)
        XCTAssertEqual(scene.runs.first?.points.first?.position, .origin)
        XCTAssertEqual(scene.runs.first?.points.last?.miles, 10.6)
        XCTAssertEqual(scene.markers.map(\.zoneID), ["i-80"], "A current zone has no marker")
        XCTAssertEqual(try XCTUnwrap(scene.markers.first).milesAhead, 9.2, accuracy: 1e-9)
        XCTAssertEqual(scene.markers.first?.label, "9.2 mi")
    }

    func testAZoneStraddlingTheRangeLimitIsCutThere() throws {
        // From mile 3 a 6 mile range ends at mile 9, inside US-50.
        let scene = makeScene(try straight(), at: 3, range: 6, arcRange: 5)
        XCTAssertEqual(scene.runs.map(\.tone), [.clear, .moderate])
        XCTAssertEqual(scene.runs.last?.points.first?.miles, 8.4)
        XCTAssertEqual(scene.runs.last?.points.last?.miles, 9)
        XCTAssertEqual(try XCTUnwrap(scene.route.last).position.radius, 1, accuracy: 1e-9)
        XCTAssertEqual(scene.markers.map(\.zoneID), ["us-50"])
        XCTAssertEqual(try XCTUnwrap(scene.markers.first).position.radius, 5.4 / 6, accuracy: 1e-6)
    }

    func testOverlappingZonesShowTheHeavierColour() throws {
        let moderate = CongestionZone(id: "moderate", startMiles: 4, endMiles: 9, severity: .moderate)
        let heavy = CongestionZone(id: "heavy", startMiles: 5, endMiles: 7, severity: .heavy)
        let scene = makeScene(try straight(), at: 0, range: 10, traffic: RadarTestFixtures.known([moderate, heavy]))
        XCTAssertEqual(scene.runs.map(\.tone), [.clear, .moderate, .heavy, .moderate, .clear])
        XCTAssertEqual(scene.runs.map { $0.points.first?.miles }, [0, 4, 5, 7, 9])
        XCTAssertEqual(scene.markers.map(\.zoneID), ["moderate", "heavy"])
        XCTAssertEqual(scene.markers.map(\.label), ["4 mi", "5 mi"])
    }

    func testTouchingZonesOfOneSeverityAreOneRun() throws {
        let first = CongestionZone(id: "first", startMiles: 2, endMiles: 4, severity: .heavy)
        let second = CongestionZone(id: "second", startMiles: 4, endMiles: 6, severity: .heavy)
        let scene = makeScene(try straight(), at: 0, range: 10, traffic: RadarTestFixtures.known([first, second]))
        XCTAssertEqual(scene.runs.map(\.tone), [.clear, .heavy, .clear])
        XCTAssertEqual(scene.runs[1].points.first?.miles, 2)
        XCTAssertEqual(scene.runs[1].points.last?.miles, 6)
        XCTAssertEqual(scene.runs[1].points.filter { $0.miles == 4 }.count, 1, "The shared edge is not drawn twice")
    }

    func testUnknownTrafficIsOneGrayRunWithNoMarkersForEveryReason() throws {
        let route = try straight()
        for reason in RadarUnknownReason.allCases {
            let scene = makeScene(route, at: 3, traffic: .unknown(reason))
            XCTAssertEqual(scene.runs.map(\.tone), [.unknown], "\(reason)")
            XCTAssertEqual(scene.runs.first?.tone.tint, .neutral)
            XCTAssertTrue(scene.markers.isEmpty, "\(reason)")
            XCTAssertFalse(scene.runs.contains { $0.tone == .clear }, "\(reason): unknown is never drawn as clear")
            XCTAssertEqual(scene.runs.first?.points, scene.route)
        }
    }

    func testConfirmedClearIsOneGreenRun() throws {
        let scene = makeScene(try straight(), at: 3, traffic: RadarTestFixtures.known([]))
        XCTAssertEqual(scene.runs.map(\.tone), [.clear])
        XCTAssertTrue(scene.markers.isEmpty)
    }

    // MARK: Markers

    func testTheMarkerDistancesOfTheScenario() throws {
        let route = try straight()
        let atThree = makeScene(route, at: 3)
        XCTAssertEqual(atThree.markers.map(\.zoneID), ["us-50", "i-80"])
        XCTAssertEqual(atThree.markers[0].milesAhead, 5.4, accuracy: 1e-9)
        XCTAssertEqual(atThree.markers[1].milesAhead, 15.2, accuracy: 1e-9)
        XCTAssertEqual(atThree.markers.map(\.label), ["5.4 mi", "15.2 mi"])
        XCTAssertEqual(atThree.markers.map(\.severity), [.moderate, .heavy])
        XCTAssertEqual(atThree.markers[0].position.radius, 5.4 / 25, accuracy: 1e-6)
        XCTAssertEqual(atThree.markers[1].position.radius, 15.2 / 25, accuracy: 1e-6)
        XCTAssertGreaterThan(atThree.markers[0].position.radius, 5.0 / 25, "Between the 5 and 10 mile arcs")
        XCTAssertLessThan(atThree.markers[0].position.radius, 10.0 / 25)

        let atStart = makeScene(route, at: 0)
        XCTAssertEqual(atStart.markers[0].milesAhead, 8.4, accuracy: 1e-9)
        XCTAssertEqual(atStart.markers[1].milesAhead, 18.2, accuracy: 1e-9)
        XCTAssertEqual(atStart.markers.map(\.label), ["8.4 mi", "18.2 mi"])
        XCTAssertEqual(atStart.markers.map(\.id), ["us-50", "i-80"])
    }

    func testZonesBeyondTheRangeAreNeitherColouredNorMarked() throws {
        let scene = makeScene(try straight(), at: 3, range: 5)
        XCTAssertTrue(scene.markers.isEmpty, "US-50 starts 5.4 miles ahead")
        XCTAssertEqual(scene.runs.map(\.tone), [.clear])
        XCTAssertEqual(scene.runs.first?.points.last?.miles, 8)

        let wider = makeScene(try straight(), at: 3, range: 10)
        XCTAssertEqual(wider.markers.map(\.zoneID), ["us-50"], "I-80 is 15.2 miles ahead")
        XCTAssertEqual(wider.runs.map(\.tone), [.clear, .moderate, .clear])
    }

    func testAMarkerSitsOnTheRouteWhereItsZoneStarts() throws {
        let scene = makeScene(try bent(), at: 0, range: 5, traffic: RadarTestFixtures.known([CongestionZone(id: "z", startMiles: 3.5, endMiles: 4, severity: .heavy)]))
        let marker = try XCTUnwrap(scene.markers.first)
        let onRoute = try XCTUnwrap(scene.route.first { $0.miles == 3.5 })
        XCTAssertEqual(marker.position, onRoute.position)
        XCTAssertGreaterThan(marker.position.x, 0)
    }

    // MARK: Arcs and label

    func testTheArcsOfEveryPreset() {
        for preset in RadarRange.presets {
            let scene = makeScene(nil, at: 0, range: preset)
            XCTAssertEqual(scene.arcs.map(\.miles), RadarRange.arcs(forRange: preset))
            XCTAssertEqual(try XCTUnwrap(scene.arcs.last).radius, 1, accuracy: 1e-9)
            for arc in scene.arcs {
                XCTAssertEqual(arc.radius, arc.miles / preset, accuracy: 1e-9)
            }
        }
        XCTAssertEqual(makeScene(nil, at: 0, range: 25).arcs.map(\.label), ["5 mi", "10 mi", "15 mi", "20 mi", "25 mi"])
        XCTAssertEqual(makeScene(nil, at: 0, range: 25).arcs.map(\.radius), [0.2, 0.4, 0.6, 0.8, 1])
        XCTAssertEqual(makeScene(nil, at: 0, range: 1).arcs.map(\.label), ["0.25 mi", "0.5 mi", "0.75 mi", "1 mi"])
        XCTAssertEqual(makeScene(nil, at: 0, range: 25).rangeLabel, "25 MI TRAFFIC SCAN")
        XCTAssertEqual(makeScene(nil, at: 0, range: 1).rangeLabel, "1 MI TRAFFIC SCAN")
    }

    func testArcsBeyondAnInBetweenRangeAreLeftOut() {
        // Animating from 5 to 10 miles, with the 10 mile arcs: only those reached so far.
        let growing = makeScene(nil, at: 0, range: 7.5, arcRange: 10)
        XCTAssertEqual(growing.arcs.map(\.miles), [2, 4, 6])
        XCTAssertEqual(growing.arcs.map(\.radius), [2 / 7.5, 4 / 7.5, 6 / 7.5])
        XCTAssertEqual(growing.rangeLabel, "10 MI TRAFFIC SCAN", "The label is the preset's, not the passing value")
        XCTAssertEqual(growing.rangeMiles, 7.5)
        XCTAssertEqual(growing.arcRangeMiles, 10)

        // Animating from 10 down to 5 with the 5 mile arcs: all of them, inside the reach.
        let shrinking = makeScene(nil, at: 0, range: 8, arcRange: 5)
        XCTAssertEqual(shrinking.arcs.map(\.miles), [1, 2, 3, 4, 5])
        XCTAssertEqual(try XCTUnwrap(shrinking.arcs.last).radius, 5.0 / 8, accuracy: 1e-9)

        XCTAssertEqual(makeScene(nil, at: 0, range: 10, arcRange: 10).arcs.count, 5, "At the preset itself the outermost arc is kept")
        XCTAssertEqual(makeScene(nil, at: 0, range: 0.9, arcRange: 1).arcs.map(\.miles), [0.25, 0.5, 0.75])
    }

    func testAnUnusableRangeFallsBackToTheArcPreset() throws {
        for range in [0, -4, Double.nan, .infinity] {
            let scene = makeScene(try straight(), at: 3, range: range, arcRange: 10)
            XCTAssertEqual(scene.rangeMiles, 10)
            XCTAssertEqual(scene.arcs.count, 5)
            XCTAssertEqual(try XCTUnwrap(scene.route.last).miles, 13, accuracy: 1e-9)
        }
        XCTAssertEqual(makeScene(nil, at: 0, range: 5, arcRange: 7).arcRangeMiles, 5, "The arc range is kept to a preset")
    }

    // MARK: Edges

    func testWithoutARouteThereAreOnlyArcsAndTheLabel() {
        let scene = makeScene(nil, at: 3, traffic: .unknown(.noRoute))
        XCTAssertTrue(scene.route.isEmpty)
        XCTAssertTrue(scene.runs.isEmpty)
        XCTAssertTrue(scene.markers.isEmpty)
        XCTAssertNil(scene.headingDegrees)
        XCTAssertEqual(scene.arcs.count, 5)
        XCTAssertEqual(scene.rangeLabel, "25 MI TRAFFIC SCAN")
    }

    func testAtTheEndOfTheRouteOnlyTheVehicleIsLeft() throws {
        let route = try straight()
        let scene = makeScene(route, at: route.totalMiles)
        XCTAssertEqual(scene.route.count, 1)
        XCTAssertEqual(scene.route.first?.position, .origin)
        XCTAssertTrue(scene.runs.isEmpty)
        XCTAssertTrue(scene.markers.isEmpty)
        XCTAssertEqual(try XCTUnwrap(scene.headingDegrees), 0, accuracy: 1e-6, "The last stretch still gives a heading")
        XCTAssertEqual(makeScene(route, at: 99), scene, "Progress is kept on the route")
    }

    func testTheNumberOfPointsIsCapped() throws {
        // 400 points over 26 miles, as the backend sends at most.
        let dense = try RadarTestFixtures.straightRoute(miles: 26, spacing: 26.0 / 399)
        XCTAssertEqual(dense.points.count, 400)
        let wide = makeScene(dense, at: 0)
        XCTAssertLessThanOrEqual(wide.route.count, RadarScene.maximumRoutePoints + 4, "160 samples and the four zone edges")
        XCTAssertGreaterThanOrEqual(wide.route.count, RadarScene.maximumRoutePoints)
        XCTAssertEqual(wide.runs.map(\.tone), [.clear, .moderate, .clear, .heavy, .clear])
        XCTAssertEqual(wide.runs.map { $0.points.first?.miles }, [0, 8.4, 10.6, 18.2, 21.0], "The zone edges survive the cap exactly")
        XCTAssertEqual(wide.route.map(\.miles), wide.route.map(\.miles).sorted())

        // A close range on the same route keeps its own points and stays small.
        let close = makeScene(dense, at: 0, range: 1)
        XCTAssertLessThanOrEqual(close.route.count, RadarScene.maximumRoutePoints)
    }

    func testARouteWithFewPointsIsStillSampledEvenly() throws {
        let sparse = try RadarTestFixtures.route(through: [RadarTestFixtures.origin, RadarTestFixtures.north(30)])
        let scene = makeScene(sparse, at: 0, traffic: RadarTestFixtures.known([]))
        XCTAssertGreaterThanOrEqual(scene.route.count, RadarScene.evenSteps)
        XCTAssertLessThanOrEqual(scene.route.count, RadarScene.maximumRoutePoints)
        let gaps = zip(scene.route, scene.route.dropFirst()).map { $1.milesAhead - $0.milesAhead }
        XCTAssertLessThanOrEqual(try XCTUnwrap(gaps.max()), 25.0 / Double(RadarScene.evenSteps) + 1e-9)
    }

    func testTheSceneIsAPureFunctionOfItsInputs() throws {
        let route = try bent()
        XCTAssertEqual(makeScene(route, at: 1.2, range: 5), makeScene(route, at: 1.2, range: 5))
        XCTAssertNotEqual(makeScene(route, at: 1.2, range: 5), makeScene(route, at: 1.3, range: 5))
        XCTAssertNotEqual(makeScene(route, at: 1.2, range: 5), makeScene(route, at: 1.2, range: 5, traffic: .unknown(.loading)))
    }

    func testTheSimulatedRoutesStayInsideTheRadarAtEveryRange() {
        for route in [RadarSimulation.mainRoute, RadarSimulation.recalculatedRoute] {
            for range in RadarRange.presets {
                for progress in stride(from: 0.0, through: route.totalMiles, by: 1.3) {
                    let scene = makeScene(route, at: progress, range: range, traffic: RadarTestFixtures.known(RadarSimulation.mainZones))
                    XCTAssertNotNil(scene.headingDegrees)
                    for point in scene.route {
                        XCTAssertLessThanOrEqual(point.position.radius, 1 + 1e-9)
                        XCTAssertLessThanOrEqual(abs(point.position.angleDegrees), 45 + 1e-9)
                        XCTAssertEqual(point.position.radius, point.milesAhead / range, accuracy: 1e-6)
                        XCTAssertGreaterThanOrEqual(point.position.y, 0, "Nothing is drawn behind the vehicle")
                    }
                }
            }
        }
    }
}
