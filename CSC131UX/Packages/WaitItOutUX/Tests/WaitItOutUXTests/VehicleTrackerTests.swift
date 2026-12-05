import XCTest
@testable import WaitItOutUX

/// Traffic Radar contract, section 4.1: placing the vehicle on the route. A fix worse than
/// 100 m never moves the vehicle and becomes "low accuracy" after 20 seconds; three good fixes
/// in a row farther than max(75 m, 1.5 x accuracy) from the route are "off route"; no fix yet,
/// or none for 20 seconds, is "no position". The clock is passed in; the fixture time is
/// 2026-10-26 07:30 Pacific, and the route is ten miles due north.
final class VehicleTrackerTests: XCTestCase {
    private let start = TestFixtures.date(2026, 10, 26, 7, 30)

    private func route() throws -> RadarRoute {
        try RadarTestFixtures.straightRoute(miles: 10)
    }

    private func after(_ seconds: TimeInterval) -> Date {
        start.addingTimeInterval(seconds)
    }

    /// A fix at `mile` on the route, `offset` metres east of it, measured `seconds` after the start.
    private func fix(mile: Double, offset: Double = 0, accuracy: Double = 10, speed: Double? = 20, at seconds: TimeInterval) -> VehicleFix {
        VehicleFix(
            coordinate: RadarTestFixtures.east(meters: offset, of: RadarTestFixtures.north(mile)),
            horizontalAccuracyMeters: accuracy,
            speedMetersPerSecond: speed,
            timestamp: after(seconds)
        )
    }

    /// Hands the tracker a fix at the moment it was measured.
    private func feed(_ tracker: inout VehicleTracker, _ fix: VehicleFix) {
        tracker.accept(fix, at: fix.timestamp)
    }

    // MARK: Placing

    func testBeforeAnyFixThereIsNoPosition() throws {
        var tracker = VehicleTracker(route: try route())
        XCTAssertEqual(tracker.problem, .noPosition)
        XCTAssertEqual(tracker.reason, .noPosition)
        XCTAssertNil(tracker.progressMiles)
        XCTAssertNil(tracker.speedMph)
        XCTAssertNil(tracker.remainingMiles)
        tracker.evaluate(at: after(5))
        XCTAssertEqual(tracker.problem, .noPosition)
    }

    func testAGoodFixPlacesTheVehicle() throws {
        var tracker = VehicleTracker(route: try route())
        feed(&tracker, fix(mile: 2, at: 0))
        XCTAssertNil(tracker.problem)
        XCTAssertNil(tracker.reason)
        XCTAssertEqual(try XCTUnwrap(tracker.progressMiles), 2, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(tracker.remainingMiles), 8, accuracy: 1e-3)
        XCTAssertEqual(try XCTUnwrap(tracker.speedMph), 44.74, accuracy: 0.01, "20 metres a second")
    }

    func testProgressFollowsTheFixes() throws {
        var tracker = VehicleTracker(route: try route())
        for (index, mile) in [0.0, 0.5, 1, 1.5, 2, 2.5, 9.5, 10].enumerated() {
            feed(&tracker, fix(mile: mile, offset: 12, at: Double(index) * 5))
            XCTAssertEqual(try XCTUnwrap(tracker.progressMiles), mile, accuracy: 1e-4)
            XCTAssertNil(tracker.problem)
        }
        XCTAssertEqual(try XCTUnwrap(tracker.remainingMiles), 0, accuracy: 1e-4)
    }

    func testSpeedIsMilesPerHourAndAnUnusableSpeedKeepsTheLastOne() throws {
        XCTAssertEqual(VehicleTracker.mphPerMeterPerSecond, 2.2369, accuracy: 1e-4)
        XCTAssertEqual(try XCTUnwrap(fix(mile: 1, speed: 26.8224, at: 0).speedMph), 60, accuracy: 1e-6)
        XCTAssertEqual(fix(mile: 1, speed: 0, at: 0).speedMph, 0)
        XCTAssertNil(fix(mile: 1, speed: nil, at: 0).speedMph)
        XCTAssertNil(fix(mile: 1, speed: -1, at: 0).speedMph, "A location source reports an invalid speed as negative")
        XCTAssertNil(fix(mile: 1, speed: .nan, at: 0).speedMph)

        var tracker = VehicleTracker(route: try route())
        feed(&tracker, fix(mile: 1, speed: nil, at: 0))
        XCTAssertNil(tracker.speedMph, "No speed yet")
        XCTAssertNil(tracker.problem)
        feed(&tracker, fix(mile: 1.1, speed: 26.8224, at: 5))
        XCTAssertEqual(try XCTUnwrap(tracker.speedMph), 60, accuracy: 1e-6)
        feed(&tracker, fix(mile: 1.2, speed: -1, at: 10))
        XCTAssertEqual(try XCTUnwrap(tracker.speedMph), 60, accuracy: 1e-6, "Not read as stopped")
        feed(&tracker, fix(mile: 1.2, speed: 0, at: 15))
        XCTAssertEqual(tracker.speedMph, 0)
    }

    func testInvalidFixesAreIgnored() throws {
        var tracker = VehicleTracker(route: try route())
        let invalid = [
            VehicleFix(coordinate: GeoCoordinate(latitude: .nan, longitude: -121.4), horizontalAccuracyMeters: 10, timestamp: after(1)),
            VehicleFix(coordinate: GeoCoordinate(latitude: 38.5, longitude: .infinity), horizontalAccuracyMeters: 10, timestamp: after(2)),
            VehicleFix(coordinate: GeoCoordinate(latitude: 95, longitude: -121.4), horizontalAccuracyMeters: 10, timestamp: after(3)),
            fix(mile: 3, accuracy: -1, at: 4),
            fix(mile: 3, accuracy: .nan, at: 5),
            fix(mile: 3, accuracy: .infinity, at: 6)
        ]
        for fix in invalid {
            XCTAssertFalse(fix.isValid)
            feed(&tracker, fix)
            XCTAssertEqual(tracker, VehicleTracker(route: try route()), "Nothing is kept from an invalid fix")
        }

        feed(&tracker, fix(mile: 2, at: 10))
        let placed = tracker
        feed(&tracker, fix(mile: 6, accuracy: -1, at: 12))
        XCTAssertEqual(tracker, placed)
        XCTAssertTrue(fix(mile: 2, accuracy: 0, at: 0).isValid, "A perfect accuracy is valid")
    }

    // MARK: Accuracy

    func testAWeakFixNeverMovesTheVehicleAndIsToleratedForTwentySeconds() throws {
        var tracker = VehicleTracker(route: try route())
        feed(&tracker, fix(mile: 2, at: 0))
        // Weak fixes from second 5 on, a mile further up the road.
        for second in [5.0, 10, 15, 20, 24] {
            feed(&tracker, fix(mile: 3, accuracy: 150, at: second))
            XCTAssertNil(tracker.problem, "Second \(second): inside the grace")
            XCTAssertEqual(try XCTUnwrap(tracker.progressMiles), 2, accuracy: 1e-6, "Second \(second): the last good progress stands")
        }
        feed(&tracker, fix(mile: 3, accuracy: 150, at: 25))
        XCTAssertEqual(tracker.problem, .lowAccuracy, "Weak for 20 seconds")
        XCTAssertEqual(tracker.reason, .lowAccuracy)
        XCTAssertEqual(try XCTUnwrap(tracker.progressMiles), 2, accuracy: 1e-6)

        feed(&tracker, fix(mile: 3, accuracy: 40, at: 30))
        XCTAssertNil(tracker.problem, "One good fix clears it")
        XCTAssertEqual(try XCTUnwrap(tracker.progressMiles), 3, accuracy: 1e-6)
    }

    func testTheGraceRunsOutWithoutANewFixToo() throws {
        var tracker = VehicleTracker(route: try route())
        feed(&tracker, fix(mile: 2, at: 0))
        for second in [5.0, 10, 15, 20] {
            feed(&tracker, fix(mile: 2, accuracy: 300, at: second))
        }
        tracker.evaluate(at: after(24.9))
        XCTAssertNil(tracker.problem)
        tracker.evaluate(at: after(25))
        XCTAssertEqual(tracker.problem, .lowAccuracy, "20 seconds after the first weak fix, with a fix 5 seconds ago")
    }

    func testOneGoodFixRestartsTheGrace() throws {
        var tracker = VehicleTracker(route: try route())
        feed(&tracker, fix(mile: 2, at: 0))
        feed(&tracker, fix(mile: 2, accuracy: 150, at: 5))
        feed(&tracker, fix(mile: 2, accuracy: 150, at: 15))
        feed(&tracker, fix(mile: 2.1, accuracy: 30, at: 20))
        feed(&tracker, fix(mile: 2.1, accuracy: 150, at: 26))
        feed(&tracker, fix(mile: 2.1, accuracy: 150, at: 40))
        XCTAssertNil(tracker.problem, "Weak since second 26 only")
        feed(&tracker, fix(mile: 2.1, accuracy: 150, at: 46))
        XCTAssertEqual(tracker.problem, .lowAccuracy)
    }

    func testAccuracyOfExactlyOneHundredMetresIsGoodEnough() throws {
        XCTAssertEqual(VehicleTracker.weakAccuracyMeters, 100)
        XCTAssertEqual(VehicleTracker.gracePeriod, 20)
        var tracker = VehicleTracker(route: try route())
        feed(&tracker, fix(mile: 2, accuracy: 100, at: 0))
        XCTAssertNil(tracker.problem)
        XCTAssertEqual(try XCTUnwrap(tracker.progressMiles), 2, accuracy: 1e-6)
        feed(&tracker, fix(mile: 4, accuracy: 100.1, at: 5))
        XCTAssertEqual(try XCTUnwrap(tracker.progressMiles), 2, accuracy: 1e-6, "Worse than 100 metres does not move the vehicle")
    }

    func testOnlyWeakFixesFromTheStartWaitForAPositionAndThenReportTheSignal() throws {
        var tracker = VehicleTracker(route: try route())
        feed(&tracker, fix(mile: 2, accuracy: 500, at: 0))
        XCTAssertEqual(tracker.problem, .noPosition, "Nothing has placed the vehicle yet")
        XCTAssertNil(tracker.progressMiles)
        feed(&tracker, fix(mile: 2, accuracy: 500, at: 10))
        XCTAssertEqual(tracker.problem, .noPosition)
        feed(&tracker, fix(mile: 2, accuracy: 500, at: 20))
        XCTAssertEqual(tracker.problem, .lowAccuracy)
        XCTAssertNil(tracker.progressMiles)
        XCTAssertNil(tracker.speedMph, "A weak fix's speed is not trusted either")
    }

    // MARK: Off route

    func testThreeFixesInARowAwayFromTheRouteAreOffRoute() throws {
        var tracker = VehicleTracker(route: try route())
        feed(&tracker, fix(mile: 2, at: 0))
        feed(&tracker, fix(mile: 2.1, offset: 200, at: 5))
        XCTAssertNil(tracker.problem, "One")
        XCTAssertEqual(try XCTUnwrap(tracker.progressMiles), 2, accuracy: 1e-6, "A fix away from the route does not move the vehicle")
        feed(&tracker, fix(mile: 2.2, offset: 200, at: 10))
        XCTAssertNil(tracker.problem, "Two")
        feed(&tracker, fix(mile: 2.3, offset: 200, at: 15))
        XCTAssertEqual(tracker.problem, .offRoute, "Three")
        XCTAssertEqual(tracker.reason, .offRoute)
        XCTAssertEqual(try XCTUnwrap(tracker.progressMiles), 2, accuracy: 1e-6)
        feed(&tracker, fix(mile: 2.4, offset: 200, at: 20))
        XCTAssertEqual(tracker.problem, .offRoute)

        // Back on the route: one fix is enough.
        feed(&tracker, fix(mile: 2.5, offset: 10, at: 25))
        XCTAssertNil(tracker.problem)
        XCTAssertEqual(try XCTUnwrap(tracker.progressMiles), 2.5, accuracy: 1e-4)
        feed(&tracker, fix(mile: 2.6, offset: 200, at: 30))
        XCTAssertNil(tracker.problem, "The count starts again")
    }

    func testAFixOnTheRouteBreaksTheRun() throws {
        var tracker = VehicleTracker(route: try route())
        feed(&tracker, fix(mile: 2, at: 0))
        feed(&tracker, fix(mile: 2, offset: 200, at: 5))
        feed(&tracker, fix(mile: 2, offset: 200, at: 10))
        feed(&tracker, fix(mile: 2.1, at: 15))
        feed(&tracker, fix(mile: 2.1, offset: 200, at: 20))
        feed(&tracker, fix(mile: 2.1, offset: 200, at: 25))
        XCTAssertNil(tracker.problem, "Two, one on the route, two: never three in a row")
        feed(&tracker, fix(mile: 2.1, offset: 200, at: 30))
        XCTAssertEqual(tracker.problem, .offRoute)
    }

    func testTheLimitIsSeventyFiveMetresOrOneAndAHalfTimesTheAccuracy() throws {
        XCTAssertEqual(VehicleTracker.offRouteFloorMeters, 75)
        XCTAssertEqual(VehicleTracker.offRouteAccuracyFactor, 1.5)
        XCTAssertEqual(VehicleTracker.offRouteFixCount, 3)

        // 100 metres off with 10 metre accuracy: past the 75 metre floor.
        var precise = VehicleTracker(route: try route())
        feed(&precise, fix(mile: 2, at: 0))
        for second in [5.0, 10, 15] {
            feed(&precise, fix(mile: 2, offset: 100, accuracy: 10, at: second))
        }
        XCTAssertEqual(precise.problem, .offRoute)

        // 100 metres off with 80 metre accuracy: inside 1.5 times 80.
        var vague = VehicleTracker(route: try route())
        feed(&vague, fix(mile: 2, at: 0))
        for second in [5.0, 10, 15, 20] {
            feed(&vague, fix(mile: 2.2, offset: 100, accuracy: 80, at: second))
        }
        XCTAssertNil(vague.problem)
        XCTAssertEqual(try XCTUnwrap(vague.progressMiles), 2.2, accuracy: 1e-3, "And it places the vehicle")

        // 70 metres off with 10 metre accuracy: inside the floor.
        var near = VehicleTracker(route: try route())
        for second in [0.0, 5, 10, 15] {
            feed(&near, fix(mile: 2, offset: 70, accuracy: 10, at: second))
        }
        XCTAssertNil(near.problem)
        // 130 metres off with 80 metre accuracy: past 120.
        var far = VehicleTracker(route: try route())
        feed(&far, fix(mile: 2, at: 0))
        for second in [5.0, 10, 15] {
            feed(&far, fix(mile: 2, offset: 130, accuracy: 80, at: second))
        }
        XCTAssertEqual(far.problem, .offRoute)
    }

    func testWeakFixesNeitherCountNorBreakTheRun() throws {
        var tracker = VehicleTracker(route: try route())
        feed(&tracker, fix(mile: 2, at: 0))
        feed(&tracker, fix(mile: 2, offset: 200, at: 3))
        feed(&tracker, fix(mile: 2, offset: 200, at: 6))
        feed(&tracker, fix(mile: 2, offset: 900, accuracy: 400, at: 9))
        XCTAssertNil(tracker.problem, "The weak fix is not the third")
        feed(&tracker, fix(mile: 2, offset: 200, at: 12))
        XCTAssertEqual(tracker.problem, .offRoute, "And it did not break the run")
    }

    func testAVehicleThatStartsAwayFromTheRouteIsOffRouteAfterThreeFixes() throws {
        var tracker = VehicleTracker(route: try route())
        feed(&tracker, fix(mile: 2, offset: 500, at: 0))
        XCTAssertEqual(tracker.problem, .noPosition, "Not placed yet")
        feed(&tracker, fix(mile: 2, offset: 500, at: 5))
        XCTAssertEqual(tracker.problem, .noPosition)
        feed(&tracker, fix(mile: 2, offset: 500, at: 10))
        XCTAssertEqual(tracker.problem, .offRoute)
        XCTAssertNil(tracker.progressMiles)
    }

    // MARK: Silence

    func testTwentySecondsWithoutAFixIsNoPosition() throws {
        var tracker = VehicleTracker(route: try route())
        feed(&tracker, fix(mile: 2, at: 0))
        tracker.evaluate(at: after(19.9))
        XCTAssertNil(tracker.problem)
        XCTAssertNotNil(tracker.speedMph)
        tracker.evaluate(at: after(20))
        XCTAssertEqual(tracker.problem, .noPosition)
        XCTAssertNil(tracker.speedMph, "The speed is unknown again")
        XCTAssertEqual(try XCTUnwrap(tracker.progressMiles), 2, accuracy: 1e-6, "The last progress is kept for the picture")

        feed(&tracker, fix(mile: 2.4, at: 60))
        XCTAssertNil(tracker.problem, "The next fix places the vehicle again")
        XCTAssertEqual(try XCTUnwrap(tracker.progressMiles), 2.4, accuracy: 1e-6)
        XCTAssertNotNil(tracker.speedMph)
    }

    func testSilenceIsReportedBeforeAWeakSignalOrOffRoute() throws {
        var weak = VehicleTracker(route: try route())
        feed(&weak, fix(mile: 2, accuracy: 300, at: 0))
        weak.evaluate(at: after(20))
        XCTAssertEqual(weak.problem, .noPosition, "One weak fix and then nothing is silence, not a weak signal")

        var off = VehicleTracker(route: try route())
        for second in [0.0, 5, 10] {
            feed(&off, fix(mile: 2, offset: 500, at: second))
        }
        XCTAssertEqual(off.problem, .offRoute)
        off.evaluate(at: after(30))
        XCTAssertEqual(off.problem, .noPosition)
    }

    func testAnOldFixHandedOverLateIsSilence() throws {
        var tracker = VehicleTracker(route: try route())
        // A cached position from a minute ago, delivered now.
        tracker.accept(fix(mile: 2, at: 0), at: after(60))
        XCTAssertEqual(tracker.problem, .noPosition)
        tracker.accept(fix(mile: 2.1, at: 61), at: after(61))
        XCTAssertNil(tracker.problem)
    }

    func testAFixOlderThanTheNewestOneIsIgnored() throws {
        var tracker = VehicleTracker(route: try route())
        feed(&tracker, fix(mile: 3, at: 10))
        tracker.accept(fix(mile: 5, at: 4), at: after(11))
        XCTAssertEqual(try XCTUnwrap(tracker.progressMiles), 3, accuracy: 1e-6)
        XCTAssertNil(tracker.problem)
        // A fix stamped in the future counts as measured now.
        tracker.accept(fix(mile: 3.2, at: 500), at: after(12))
        XCTAssertEqual(try XCTUnwrap(tracker.progressMiles), 3.2, accuracy: 1e-6)
        tracker.evaluate(at: after(31.9))
        XCTAssertNil(tracker.problem)
        tracker.evaluate(at: after(32))
        XCTAssertEqual(tracker.problem, .noPosition, "20 seconds after second 12, not after second 500")
    }

    // MARK: After a silence

    func testAfterASilenceAWeakFixDoesNotBringTheOldPositionBack() throws {
        // Placed at mile 2, then nothing for five minutes; the tick says so.
        var ticked = VehicleTracker(route: try route())
        feed(&ticked, fix(mile: 2, at: 0))
        XCTAssertTrue(ticked.isPlaced)
        ticked.evaluate(at: after(300))
        XCTAssertEqual(ticked.problem, .noPosition)
        XCTAssertFalse(ticked.isPlaced, "Not placed from the silence on")
        // The first fix back is too weak to place the vehicle, which is truly at mile 8.
        for second in stride(from: 301.0, through: 320, by: 1) {
            feed(&ticked, fix(mile: 8, accuracy: 400, at: second))
            XCTAssertEqual(ticked.problem, .noPosition, "Second \(second): the position from before the silence is not live again")
            XCTAssertFalse(ticked.isPlaced)
        }
        feed(&ticked, fix(mile: 8, accuracy: 400, at: 321))
        XCTAssertEqual(ticked.problem, .lowAccuracy, "Weak for 20 seconds outranks not placed")
        XCTAssertFalse(ticked.isPlaced)
        feed(&ticked, fix(mile: 8, at: 322))
        XCTAssertNil(ticked.problem, "A fix on the route places the vehicle again")
        XCTAssertTrue(ticked.isPlaced)
        XCTAssertEqual(try XCTUnwrap(ticked.progressMiles), 8, accuracy: 1e-6)

        // The same when the fix arrives before any tick noticed the silence.
        var unticked = VehicleTracker(route: try route())
        feed(&unticked, fix(mile: 2, at: 0))
        feed(&unticked, fix(mile: 8, accuracy: 400, at: 301))
        XCTAssertEqual(unticked.problem, .noPosition)
        XCTAssertFalse(unticked.isPlaced)
        XCTAssertNil(unticked.speedMph, "The speed from before the silence is not live either")
    }

    func testAfterASilenceAFixAwayFromTheRouteDoesNotBringTheOldPositionBack() throws {
        var tracker = VehicleTracker(route: try route())
        feed(&tracker, fix(mile: 2, at: 0))
        tracker.evaluate(at: after(300))
        feed(&tracker, fix(mile: 8, offset: 400, at: 301))
        XCTAssertEqual(tracker.problem, .noPosition, "One fix away: not placed, and not yet off the route")
        feed(&tracker, fix(mile: 8, offset: 400, at: 302))
        XCTAssertEqual(tracker.problem, .noPosition)
        feed(&tracker, fix(mile: 8, offset: 400, at: 303))
        XCTAssertEqual(tracker.problem, .offRoute, "Three away outrank not placed")
        XCTAssertFalse(tracker.isPlaced)
        feed(&tracker, fix(mile: 8, offset: 10, at: 304))
        XCTAssertNil(tracker.problem)
        XCTAssertTrue(tracker.isPlaced)
    }

    func testTheFirstFixAfterASilenceSetsThePlaceEvenInsideTheNoise() throws {
        var tracker = VehicleTracker(route: try route())
        feed(&tracker, fix(mile: 2, at: 0))
        tracker.evaluate(at: after(60))
        XCTAssertFalse(tracker.isPlaced)
        let back = 2 - 20 / RadarRoute.metersPerMile
        feed(&tracker, fix(mile: back, at: 61))
        XCTAssertNil(tracker.problem)
        XCTAssertTrue(tracker.isPlaced, "On the route again, 20 metres back")
        XCTAssertEqual(try XCTUnwrap(tracker.progressMiles), back, accuracy: 1e-9, "The first fix after a silence sets the place, whichever way it lies from the old progress")
    }

    func testAClockSetBackCountsAsSilenceUntilAFixPlacesTheVehicleAgain() throws {
        var tracker = VehicleTracker(route: try route())
        feed(&tracker, fix(mile: 3, at: 600))
        XCTAssertNil(tracker.problem)
        XCTAssertNotNil(tracker.speedMph)

        // The device clock now reads ten minutes earlier. A tick alone says the position is gone.
        var ticked = tracker
        ticked.evaluate(at: after(1))
        XCTAssertEqual(ticked.problem, .noPosition)
        XCTAssertFalse(ticked.isPlaced)
        XCTAssertNil(ticked.speedMph)
        ticked.evaluate(at: after(15))
        XCTAssertEqual(ticked.problem, .noPosition, "And it stays gone without a fix")

        // A weak fix on the new clock does not bring the old position back either.
        var weak = tracker
        feed(&weak, fix(mile: 4, accuracy: 300, at: 2))
        XCTAssertEqual(weak.problem, .noPosition)
        XCTAssertFalse(weak.isPlaced)

        // Fixes stamped on the new clock are taken, not dropped as older than the last one.
        feed(&tracker, fix(mile: 3.5, at: 2))
        XCTAssertNil(tracker.problem)
        XCTAssertTrue(tracker.isPlaced)
        XCTAssertEqual(try XCTUnwrap(tracker.progressMiles), 3.5, accuracy: 1e-6)
        feed(&tracker, fix(mile: 3.6, at: 3))
        XCTAssertEqual(try XCTUnwrap(tracker.progressMiles), 3.6, accuracy: 1e-6, "The vehicle is followed again")
    }

    // MARK: Driving back along the route

    func testThreeFixesInARowEachBehindTheLastAreOffRoute() throws {
        XCTAssertEqual(VehicleTracker.backwardFixCount, 3)
        XCTAssertEqual(VehicleTracker.backwardMeters, 200)
        let fortyMetres = 40 / RadarRoute.metersPerMile
        var tracker = VehicleTracker(route: try route())
        feed(&tracker, fix(mile: 5, at: 0))
        feed(&tracker, fix(mile: 5 - fortyMetres, at: 2))
        XCTAssertNil(tracker.problem, "One")
        feed(&tracker, fix(mile: 5 - 2 * fortyMetres, at: 4))
        XCTAssertNil(tracker.problem, "Two")
        feed(&tracker, fix(mile: 5 - 3 * fortyMetres, at: 6))
        XCTAssertEqual(tracker.problem, .offRoute, "Three, 120 metres back in all")
        XCTAssertEqual(tracker.reason, .offRoute)
        XCTAssertTrue(tracker.isPlaced, "The position is known; it is the direction that is wrong")
        XCTAssertEqual(try XCTUnwrap(tracker.progressMiles), 5 - 3 * fortyMetres, accuracy: 1e-6)
        feed(&tracker, fix(mile: 5 - 4 * fortyMetres, at: 8))
        XCTAssertEqual(tracker.problem, .offRoute)

        // Any step forward starts the count again.
        feed(&tracker, fix(mile: 5 - 4 * fortyMetres + 0.001, at: 10))
        XCTAssertNil(tracker.problem)
        feed(&tracker, fix(mile: 5 - 5 * fortyMetres, at: 12))
        feed(&tracker, fix(mile: 5 - 6 * fortyMetres, at: 14))
        XCTAssertNil(tracker.problem, "Two again, not five")
    }

    func testTwoHundredMetresBackInAllIsOffRoute() throws {
        let hundredTen = 110 / RadarRoute.metersPerMile
        var steps = VehicleTracker(route: try route())
        feed(&steps, fix(mile: 5, at: 0))
        feed(&steps, fix(mile: 5 - hundredTen, at: 5))
        XCTAssertNil(steps.problem, "110 metres back in one fix")
        feed(&steps, fix(mile: 5 - 2 * hundredTen, at: 10))
        XCTAssertEqual(steps.problem, .offRoute, "220 metres back in two")

        var jump = VehicleTracker(route: try route())
        feed(&jump, fix(mile: 5, at: 0))
        feed(&jump, fix(mile: 5 - 199 / RadarRoute.metersPerMile, at: 5))
        XCTAssertNil(jump.problem, "199 metres")
        feed(&jump, fix(mile: 5 + 0.01, at: 6))
        feed(&jump, fix(mile: 5 + 0.01 - 201 / RadarRoute.metersPerMile, at: 10))
        XCTAssertEqual(jump.problem, .offRoute, "201 metres in one fix")
        feed(&jump, fix(mile: 5, at: 11))
        XCTAssertNil(jump.problem, "Forward again")
    }

    func testFixesThatDoNotMoveTheProgressNeitherCountNorStartAgain() throws {
        let fortyMetres = 40 / RadarRoute.metersPerMile
        var tracker = VehicleTracker(route: try route())
        feed(&tracker, fix(mile: 5, at: 0))
        feed(&tracker, fix(mile: 5 - fortyMetres, at: 2))
        feed(&tracker, fix(mile: 5 - 2 * fortyMetres, at: 4))
        // Held by the jitter rule, weak, and away from the route: none is the third, and
        // none is a step forward.
        feed(&tracker, fix(mile: 5 - 2 * fortyMetres - 10 / RadarRoute.metersPerMile, at: 6))
        feed(&tracker, fix(mile: 5 - 2 * fortyMetres, at: 7))
        feed(&tracker, fix(mile: 6, accuracy: 300, at: 8))
        feed(&tracker, fix(mile: 6, offset: 300, at: 9))
        XCTAssertNil(tracker.problem)
        feed(&tracker, fix(mile: 5 - 3 * fortyMetres, at: 10))
        XCTAssertEqual(tracker.problem, .offRoute, "The third fix behind the last")
    }

    /// The return trip on the same road: one fix a second at 60 mph against the route. Every
    /// other step is under the 30 metre jitter, so the sixth fix is the third that moves back.
    func testDrivingTheRouteTheOtherWayIsOffRouteWithinSeconds() throws {
        let perSecond = 26.8224 / RadarRoute.metersPerMile
        var tracker = VehicleTracker(route: try route())
        feed(&tracker, fix(mile: 8, speed: 26.8224, at: 0))
        var problems: [VehicleTracker.Problem?] = []
        for second in 1...8 {
            feed(&tracker, fix(mile: 8 - Double(second) * perSecond, offset: 20, speed: 26.8224, at: Double(second)))
            problems.append(tracker.problem)
        }
        XCTAssertEqual(problems, [nil, nil, nil, nil, nil, .offRoute, .offRoute, .offRoute])
        XCTAssertEqual(tracker.reason?.detail, "You are off the planned route")
    }

    // MARK: Jitter

    func testProgressDoesNotMoveBackForLessThanThirtyMetres() throws {
        XCTAssertEqual(VehicleTracker.jitterMeters, 30)
        let twentyMetres = 20 / RadarRoute.metersPerMile
        let fortyMetres = 40 / RadarRoute.metersPerMile
        var tracker = VehicleTracker(route: try route())
        feed(&tracker, fix(mile: 2, at: 0))
        let placed = try XCTUnwrap(tracker.progressMiles)
        XCTAssertEqual(placed, 2, accuracy: 1e-6)
        feed(&tracker, fix(mile: 2 - twentyMetres, at: 2))
        XCTAssertEqual(tracker.progressMiles, placed, "20 metres back is noise")
        XCTAssertNil(tracker.problem)
        feed(&tracker, fix(mile: 2 + twentyMetres / 4, at: 4))
        XCTAssertEqual(try XCTUnwrap(tracker.progressMiles), 2 + twentyMetres / 4, accuracy: 1e-6, "Any step forward counts")
        feed(&tracker, fix(mile: 2 - fortyMetres, at: 6))
        XCTAssertEqual(try XCTUnwrap(tracker.progressMiles), 2 - fortyMetres, accuracy: 1e-6, "More than 30 metres back is a real move")
    }

    func testAParkedVehicleDoesNotCreep() throws {
        var tracker = VehicleTracker(route: try route())
        feed(&tracker, fix(mile: 5, speed: 0, at: 0))
        var highest = 5.0
        for (index, wobble) in [-12.0, 8, -20, 15, -5, 22, -7, 3].enumerated() {
            feed(&tracker, fix(mile: 5 + wobble / RadarRoute.metersPerMile, offset: wobble, speed: 0, at: Double(index + 1) * 2))
            let progress = try XCTUnwrap(tracker.progressMiles)
            XCTAssertGreaterThanOrEqual(progress, highest - 1e-9, "Never backwards within the noise")
            highest = max(highest, progress)
        }
        XCTAssertEqual(highest, 5 + 22 / RadarRoute.metersPerMile, accuracy: 1e-5)
    }

    // MARK: Routes

    func testARouteThatDoublesBackKeepsTheVehicleOnTheWayOut() throws {
        let top = RadarTestFixtures.north(3)
        let doubled = try RadarTestFixtures.route(through: [
            RadarTestFixtures.origin, top,
            RadarTestFixtures.east(meters: 30, of: top), RadarTestFixtures.east(meters: 30, of: RadarTestFixtures.origin)
        ])
        var tracker = VehicleTracker(route: doubled)
        feed(&tracker, fix(mile: 0.2, at: 0))
        // Driving out, with a signal that leans 25 metres toward the way back, which is then
        // nearer than the way out. The way back is not within two miles ahead yet.
        for (index, mile) in [0.5, 0.9, 1.3, 1.7, 2.1].enumerated() {
            feed(&tracker, fix(mile: mile, offset: 25, at: Double(index + 1) * 15))
            XCTAssertEqual(try XCTUnwrap(tracker.progressMiles), mile, accuracy: 1e-2, "Still on the way out at mile \(mile)")
            XCTAssertNil(tracker.problem)
        }
        // Without the previous mile the same position would be put on the way back.
        let alone = try XCTUnwrap(doubled.snap(RadarTestFixtures.east(meters: 25, of: RadarTestFixtures.north(2.1))))
        XCTAssertGreaterThan(alone.miles, 3)
    }

    /// Two passes 110 metres apart. The vehicle was last placed on the way out and is now on
    /// the way back, more than two miles on along the route. The stretch around the last
    /// progress has a point 110 metres from the fix: nearer than the 150 metre preference,
    /// farther than the 75 metre limit. The whole route puts the fix exactly on the way back.
    func testAFixAwayFromTheStretchNearTheLastProgressIsTriedOnTheWholeRoute() throws {
        let top = RadarTestFixtures.north(3)
        let outAndBack = try RadarTestFixtures.route(through: [
            RadarTestFixtures.origin, top,
            RadarTestFixtures.east(meters: 110, of: top), RadarTestFixtures.east(meters: 110, of: RadarTestFixtures.origin)
        ])
        let onTheWayBack = RadarTestFixtures.east(meters: 110, of: RadarTestFixtures.north(1))
        let preferred = try XCTUnwrap(outAndBack.snap(onTheWayBack, near: 0.5))
        XCTAssertEqual(preferred.miles, 1, accuracy: 1e-2, "The stretch near mile 0.5 offers the way out")
        XCTAssertEqual(preferred.distanceMeters, 110, accuracy: 1)

        var tracker = VehicleTracker(route: outAndBack)
        feed(&tracker, fix(mile: 0.5, at: 0))
        for second in [300.0, 301, 302, 303] {
            tracker.accept(VehicleFix(coordinate: onTheWayBack, horizontalAccuracyMeters: 10, speedMetersPerSecond: 20, timestamp: after(second)), at: after(second))
            XCTAssertNil(tracker.problem, "Second \(second): on the planned route, not off it")
        }
        XCTAssertEqual(try XCTUnwrap(tracker.progressMiles), 3 + 110 / RadarRoute.metersPerMile + 2, accuracy: 1e-2)
    }

    func testWhetherAFixAlonePlacesAVehicleOnARoute() throws {
        let route = try route()
        XCTAssertEqual(VehicleTracker.offRouteLimitMeters(accuracyMeters: 10), 75)
        XCTAssertEqual(VehicleTracker.offRouteLimitMeters(accuracyMeters: 80), 120)
        XCTAssertTrue(VehicleTracker.places(fix(mile: 4, offset: 70, at: 0), on: route))
        XCTAssertFalse(VehicleTracker.places(fix(mile: 4, offset: 100, at: 0), on: route))
        XCTAssertTrue(VehicleTracker.places(fix(mile: 4, offset: 100, accuracy: 80, at: 0), on: route))
        XCTAssertFalse(VehicleTracker.places(fix(mile: 4, accuracy: 150, at: 0), on: route), "Too weak to place anything")
        XCTAssertFalse(VehicleTracker.places(fix(mile: 4, accuracy: -1, at: 0), on: route), "Invalid")
    }

    func testResettingOntoANewRouteKeepsNothing() throws {
        var tracker = VehicleTracker(route: try route())
        feed(&tracker, fix(mile: 2, at: 0))
        feed(&tracker, fix(mile: 2, offset: 300, at: 5))
        feed(&tracker, fix(mile: 2, offset: 300, at: 10))
        let other = try RadarTestFixtures.route(through: [RadarTestFixtures.origin, RadarTestFixtures.east(6)])
        tracker.reset(onto: other)
        XCTAssertEqual(tracker, VehicleTracker(route: other))
        XCTAssertEqual(tracker.route, other)
        XCTAssertNil(tracker.progressMiles)
        XCTAssertNil(tracker.speedMph)
        XCTAssertEqual(tracker.problem, .noPosition)

        // The two fixes away from the old route do not count toward the new one.
        feed(&tracker, fix(mile: 2, offset: 0, at: 15))
        XCTAssertEqual(tracker.problem, .noPosition, "Two miles north of a route that runs east: one fix away, not three")
        tracker.accept(
            VehicleFix(coordinate: RadarTestFixtures.east(4), horizontalAccuracyMeters: 10, speedMetersPerSecond: 12, timestamp: after(20)),
            at: after(20)
        )
        XCTAssertNil(tracker.problem)
        XCTAssertEqual(try XCTUnwrap(tracker.progressMiles), 4, accuracy: 1e-3)
    }

    func testEveryProblemHasItsReason() {
        XCTAssertEqual(VehicleTracker.Problem.allCases, [.noPosition, .lowAccuracy, .offRoute])
        XCTAssertEqual(VehicleTracker.Problem.noPosition.reason.detail, "Waiting for your position")
        XCTAssertEqual(VehicleTracker.Problem.lowAccuracy.reason.detail, "GPS signal is too weak to place you on the route")
        XCTAssertEqual(VehicleTracker.Problem.offRoute.reason.detail, "You are off the planned route")
    }
}
