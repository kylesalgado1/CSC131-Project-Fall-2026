import XCTest
@testable import WaitItOutUX

/// Traffic Radar contract, section 3: the route measure. Route miles run from 0 at the first
/// point to the driving distance at the last, a position is a fraction of the measured length,
/// and snapping finds the route mile nearest a position without jumping to the other pass of
/// a route that doubles back.
final class RadarRouteTests: XCTestCase {
    private let origin = RadarTestFixtures.origin

    private func north(_ miles: Double) -> GeoCoordinate {
        RadarTestFixtures.north(miles)
    }

    // MARK: Construction

    func testARouteNeedsTwoValidPointsALengthAndAPositiveDistance() {
        XCTAssertNotNil(RadarRoute(points: [origin, north(1)], totalMiles: 1))
        XCTAssertNil(RadarRoute(points: [], totalMiles: 1))
        XCTAssertNil(RadarRoute(points: [origin], totalMiles: 1))
        XCTAssertNil(RadarRoute(points: [origin, origin, origin], totalMiles: 1), "No measured length")
        XCTAssertNil(RadarRoute(points: [origin, GeoCoordinate(latitude: .nan, longitude: 0)], totalMiles: 1), "One valid point left")
        XCTAssertNil(RadarRoute(points: [origin, north(1)], totalMiles: 0))
        XCTAssertNil(RadarRoute(points: [origin, north(1)], totalMiles: -3))
        XCTAssertNil(RadarRoute(points: [origin, north(1)], totalMiles: .nan))
        XCTAssertNil(RadarRoute(points: [origin, north(1)], totalMiles: .infinity))
    }

    func testInvalidPointsAreLeftOut() throws {
        let clean = try XCTUnwrap(RadarRoute(points: [origin, north(1), north(3)], totalMiles: 3))
        let mixed = try XCTUnwrap(RadarRoute(
            points: [origin, GeoCoordinate(latitude: 95, longitude: 0), north(1), GeoCoordinate(latitude: 0, longitude: .infinity), north(3)],
            totalMiles: 3
        ))
        XCTAssertEqual(mixed, clean)
        XCTAssertEqual(mixed.points.count, 3)
    }

    func testARouteIsBuiltFromAProvidersGeometry() throws {
        let geometry = RouteGeometry(points: [origin, north(2), north(5)], distanceMiles: 6.5, sourceLabel: "TomTom", isFallback: false, isFixture: false)
        let route = try XCTUnwrap(RadarRoute(geometry: geometry))
        XCTAssertEqual(route.totalMiles, 6.5)
        XCTAssertEqual(route.points, geometry.points)
        let broken = RouteGeometry(points: [origin], distanceMiles: 6.5, sourceLabel: "TomTom", isFallback: false, isFixture: false)
        XCTAssertNil(RadarRoute(geometry: broken))
    }

    func testRouteMilesAreAFractionOfTheMeasuredLengthAppliedToTheDrivingDistance() throws {
        let points = [origin, north(4), north(10)]
        let real = try XCTUnwrap(RadarRoute(points: points, totalMiles: 10))
        XCTAssertEqual(real.measuredMeters, 10 * RadarRoute.metersPerMile, accuracy: 0.01)
        XCTAssertEqual(real.mileposts.count, 3)
        XCTAssertEqual(real.mileposts[0], 0)
        XCTAssertEqual(real.mileposts[1], 4, accuracy: 1e-9)
        XCTAssertEqual(real.mileposts[2], 10, "The last point is exactly the driving distance")

        // The routing service reports 20 driving miles for the same points: every mile doubles.
        let longer = try XCTUnwrap(RadarRoute(points: points, totalMiles: 20))
        XCTAssertEqual(longer.mileposts[1], 8, accuracy: 1e-9)
        XCTAssertEqual(longer.mileposts[2], 20)
        XCTAssertEqual(longer.coordinate(atMile: 8).latitude, north(4).latitude, accuracy: 1e-9)
    }

    // MARK: Positions

    func testACoordinateIsInterpolatedAlongItsSegment() throws {
        let route = try RadarTestFixtures.route(through: [origin, north(4), north(10)])
        XCTAssertEqual(route.coordinate(atMile: 0), origin)
        XCTAssertEqual(route.coordinate(atMile: 4).latitude, north(4).latitude, accuracy: 1e-9)
        XCTAssertEqual(route.coordinate(atMile: 2).latitude, north(2).latitude, accuracy: 1e-9)
        XCTAssertEqual(route.coordinate(atMile: 7.5).latitude, north(7.5).latitude, accuracy: 1e-9)
        XCTAssertEqual(route.coordinate(atMile: 7.5).longitude, origin.longitude, accuracy: 1e-12)
        XCTAssertEqual(route.coordinate(atMile: 10), north(10))
    }

    func testMilesOffTheRouteReadItsNearerEnd() throws {
        let route = try RadarTestFixtures.straightRoute(miles: 10)
        XCTAssertEqual(route.coordinate(atMile: -5), origin)
        XCTAssertEqual(route.coordinate(atMile: 99), route.points.last)
        XCTAssertEqual(route.coordinate(atMile: .nan), origin)
        XCTAssertEqual(route.coordinate(atMile: .infinity), route.points.last)
        XCTAssertEqual(route.clamped(-1), 0)
        XCTAssertEqual(route.clamped(4.5), 4.5)
        XCTAssertEqual(route.clamped(11), route.totalMiles)
        XCTAssertEqual(route.clamped(.nan), 0)
    }

    func testInterpolationTakesTheShortWayAcrossTheDateline() throws {
        let west = GeoCoordinate(latitude: 10, longitude: 179.9)
        let east = GeoCoordinate(latitude: 10, longitude: -179.9)
        let route = try XCTUnwrap(RadarRoute(points: [west, east], totalMiles: 10))
        let middle = route.coordinate(atMile: 5)
        XCTAssertEqual(abs(middle.longitude), 180, accuracy: 1e-6, "Near the 180th meridian, not near 0")
        XCTAssertTrue(middle.isValid)
        XCTAssertLessThan(route.measuredMeters, 25_000, "0.2 degrees of longitude, the short way")
    }

    func testTheBearingFollowsTheRoute() throws {
        // Two miles north, then east.
        let bend = north(2)
        let route = try RadarTestFixtures.route(through: [origin, bend, RadarTestFixtures.east(5, of: bend)])
        XCTAssertEqual(try XCTUnwrap(route.bearing(atMile: 0, lookAheadMiles: 0.1)), 0, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(route.bearing(atMile: 1.9, lookAheadMiles: 0.1)), 0, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(route.bearing(atMile: 2, lookAheadMiles: 0.1)), 90, accuracy: 0.1)
        XCTAssertEqual(try XCTUnwrap(route.bearing(atMile: 4, lookAheadMiles: 0.5)), 90, accuracy: 0.1)
        // Looking across the bend: one mile north, then one mile east.
        XCTAssertEqual(try XCTUnwrap(route.bearing(atMile: 1, lookAheadMiles: 2)), 45, accuracy: 0.5)
    }

    func testTheBearingAtTheEndIsThatOfTheLastStretch() throws {
        let bend = north(2)
        let route = try RadarTestFixtures.route(through: [origin, bend, RadarTestFixtures.east(5, of: bend)])
        XCTAssertEqual(try XCTUnwrap(route.bearing(atMile: route.totalMiles, lookAheadMiles: 0.1)), 90, accuracy: 0.1)
        XCTAssertEqual(try XCTUnwrap(route.bearing(atMile: 99, lookAheadMiles: 0.1)), 90, accuracy: 0.1)
        // Without a look-ahead distance the next point that differs gives the direction.
        XCTAssertEqual(try XCTUnwrap(route.bearing(atMile: 1, lookAheadMiles: 0)), 0, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(route.bearing(atMile: 1, lookAheadMiles: .nan)), 0, accuracy: 1e-6)

        // A route that ends in a repeated point still has a direction there.
        let repeated = try RadarTestFixtures.route(through: [origin, north(3), north(3)])
        XCTAssertEqual(try XCTUnwrap(repeated.bearing(atMile: repeated.totalMiles, lookAheadMiles: 0.1)), 0, accuracy: 1e-6)
    }

    func testThePointsBetweenTwoMilesAreCutExactly() throws {
        let route = try RadarTestFixtures.straightRoute(miles: 10)
        let slice = route.points(fromMile: 2.5, toMile: 6.25)
        XCTAssertEqual(slice.count, 6, "The cut at 2.5, the points at 3, 4, 5 and 6, and the cut at 6.25")
        XCTAssertEqual(slice.first?.miles, 2.5, "Exactly the mile asked for")
        XCTAssertEqual(slice.last?.miles, 6.25)
        XCTAssertEqual(try XCTUnwrap(slice.first).coordinate.latitude, north(2.5).latitude, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(slice.last).coordinate.latitude, north(6.25).latitude, accuracy: 1e-9)
        for (sample, mile) in zip(slice.dropFirst().dropLast(), [3.0, 4, 5, 6]) {
            XCTAssertEqual(sample.miles, mile, accuracy: 1e-9)
            XCTAssertEqual(sample.coordinate.latitude, north(mile).latitude, accuracy: 1e-9)
        }
        XCTAssertEqual(slice.map(\.miles), slice.map(\.miles).sorted())
    }

    func testCutsOnRoutePointsAndOffTheRoute() throws {
        let route = try RadarTestFixtures.straightRoute(miles: 10)
        XCTAssertEqual(route.points(fromMile: route.mileposts[3], toMile: route.mileposts[5]).count, 3, "A cut on a route point does not repeat it")
        XCTAssertEqual(route.points(fromMile: 0, toMile: 10).count, 11)
        XCTAssertEqual(route.points(fromMile: -4, toMile: 40).count, 11, "Both miles are kept on the route")
        XCTAssertEqual(route.points(fromMile: 8.5, toMile: 40).last?.miles, route.totalMiles)

        let single = route.points(fromMile: 4.2, toMile: 4.2)
        XCTAssertEqual(single.count, 1)
        XCTAssertEqual(single.first?.miles, 4.2)
        XCTAssertTrue(route.points(fromMile: 6, toMile: 5).isEmpty, "The end lies before the start")
        XCTAssertEqual(route.points(fromMile: 20, toMile: 30).count, 1, "Both past the end: the end itself")
    }

    // MARK: Server offsets

    func testAServerOffsetBecomesAFractionOfTheDrivingDistance() throws {
        let route = try XCTUnwrap(RadarRoute(points: [origin, north(20)], totalMiles: 26))
        XCTAssertEqual(try XCTUnwrap(route.routeMiles(ofMeters: 0, lengthMeters: 40_000)), 0)
        XCTAssertEqual(try XCTUnwrap(route.routeMiles(ofMeters: 20_000, lengthMeters: 40_000)), 13, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(route.routeMiles(ofMeters: 40_000, lengthMeters: 40_000)), 26)
        XCTAssertEqual(try XCTUnwrap(route.routeMiles(ofMeters: 10_000, lengthMeters: 40_000)), 6.5, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(route.routeMiles(ofMeters: 41_000, lengthMeters: 40_000)), 26, "Kept on the route")
        XCTAssertEqual(try XCTUnwrap(route.routeMiles(ofMeters: -5, lengthMeters: 40_000)), 0)
        XCTAssertNil(route.routeMiles(ofMeters: 100, lengthMeters: 0))
        XCTAssertNil(route.routeMiles(ofMeters: 100, lengthMeters: -1))
        XCTAssertNil(route.routeMiles(ofMeters: .nan, lengthMeters: 40_000))
        XCTAssertNil(route.routeMiles(ofMeters: 100, lengthMeters: .infinity))
    }

    // MARK: Snapping

    func testAPositionOnAStraightRouteSnapsToItsMile() throws {
        let route = try RadarTestFixtures.straightRoute(miles: 10)
        for mile in [0, 0.4, 3.3, 5, 9.99, 10] {
            let snap = try XCTUnwrap(route.snap(north(mile)))
            XCTAssertEqual(snap.miles, mile, accuracy: 1e-6, "mile \(mile)")
            XCTAssertEqual(snap.distanceMeters, 0, accuracy: 0.01, "mile \(mile)")
        }
    }

    func testAPositionBesideTheRouteSnapsAcrossToIt() throws {
        let route = try RadarTestFixtures.straightRoute(miles: 10)
        let beside = try XCTUnwrap(route.snap(RadarTestFixtures.east(meters: 50, of: north(4.25))))
        XCTAssertEqual(beside.miles, 4.25, accuracy: 1e-4)
        XCTAssertEqual(beside.distanceMeters, 50, accuracy: 0.1)

        let west = try XCTUnwrap(route.snap(RadarTestFixtures.east(meters: -320, of: north(7))))
        XCTAssertEqual(west.miles, 7, accuracy: 1e-4)
        XCTAssertEqual(west.distanceMeters, 320, accuracy: 0.5)
    }

    func testPositionsBeyondTheEndsSnapToTheEnds() throws {
        let route = try RadarTestFixtures.straightRoute(miles: 10)
        let before = try XCTUnwrap(route.snap(north(-0.5)))
        XCTAssertEqual(before.miles, 0)
        XCTAssertEqual(before.distanceMeters, 0.5 * RadarRoute.metersPerMile, accuracy: 0.1)

        let after = try XCTUnwrap(route.snap(north(10.25)))
        XCTAssertEqual(after.miles, route.totalMiles)
        XCTAssertEqual(after.distanceMeters, 0.25 * RadarRoute.metersPerMile, accuracy: 0.1)

        let nearStart = try XCTUnwrap(route.snap(RadarTestFixtures.east(meters: 30, of: north(0.01))))
        XCTAssertEqual(nearStart.miles, 0.01, accuracy: 1e-4)
        let nearEnd = try XCTUnwrap(route.snap(RadarTestFixtures.east(meters: 30, of: north(9.99)), near: 9.9))
        XCTAssertEqual(nearEnd.miles, 9.99, accuracy: 1e-4)
        XCTAssertEqual(nearEnd.distanceMeters, 30, accuracy: 0.1)
    }

    func testAnInvalidPositionDoesNotSnap() throws {
        let route = try RadarTestFixtures.straightRoute(miles: 10)
        XCTAssertNil(route.snap(GeoCoordinate(latitude: .nan, longitude: -121.4)))
        XCTAssertNil(route.snap(GeoCoordinate(latitude: 38.5, longitude: 200), near: 3))
    }

    func testSnappingUsesRouteMilesNotGroundMiles() throws {
        // Ten miles on the ground that the routing service calls 26 driving miles.
        let route = try XCTUnwrap(RadarRoute(points: [origin, north(10)], totalMiles: 26))
        let snap = try XCTUnwrap(route.snap(north(5)))
        XCTAssertEqual(snap.miles, 13, accuracy: 1e-6)
    }

    func testARouteThatDoublesBackKeepsTheVehicleOnItsOwnPass() throws {
        // Three miles north, 30 metres across, and three miles back south beside the way out.
        let top = north(3)
        let acrossTop = RadarTestFixtures.east(meters: 30, of: top)
        let acrossBottom = RadarTestFixtures.east(meters: 30, of: origin)
        let route = try RadarTestFixtures.route(through: [origin, top, acrossTop, acrossBottom])
        let across = 30 / RadarRoute.metersPerMile
        XCTAssertEqual(route.totalMiles, 6 + across, accuracy: 1e-3)

        // A position on the way out, one mile up. The way back passes 30 metres from it.
        let outbound = north(1)
        let returnMile = 3 + across + 2

        let fresh = try XCTUnwrap(route.snap(outbound))
        XCTAssertEqual(fresh.miles, 1, accuracy: 1e-4, "Without a previous mile the nearest point of the whole route wins")
        XCTAssertEqual(fresh.distanceMeters, 0, accuracy: 0.05)

        let goingOut = try XCTUnwrap(route.snap(outbound, near: 0.9))
        XCTAssertEqual(goingOut.miles, 1, accuracy: 1e-4)

        let comingBack = try XCTUnwrap(route.snap(outbound, near: returnMile - 0.1))
        XCTAssertEqual(comingBack.miles, returnMile, accuracy: 1e-3, "The vehicle stays on the way back and does not jump four miles")
        XCTAssertEqual(comingBack.distanceMeters, 30, accuracy: 0.5)

        // And the other way round: a position on the way back, with the vehicle on the way out.
        let inbound = RadarTestFixtures.east(meters: 30, of: north(1))
        let freshInbound = try XCTUnwrap(route.snap(inbound))
        XCTAssertEqual(freshInbound.miles, returnMile, accuracy: 1e-3)
        let stillGoingOut = try XCTUnwrap(route.snap(inbound, near: 0.95))
        XCTAssertEqual(stillGoingOut.miles, 1, accuracy: 1e-3)
        XCTAssertEqual(stillGoingOut.distanceMeters, 30, accuracy: 0.5)
    }

    func testThePreferredStretchRunsFromAQuarterMileBehindToTwoMilesAhead() throws {
        let top = north(3)
        let route = try RadarTestFixtures.route(through: [origin, top, RadarTestFixtures.east(meters: 30, of: top), RadarTestFixtures.east(meters: 30, of: origin)])
        let across = 30 / RadarRoute.metersPerMile
        // The way-back mile opposite a point `up` miles north of the start.
        func returnMile(_ up: Double) -> Double { 3 + across + 3 - up }

        XCTAssertEqual(RadarRoute.snapBehindMiles, 0.25)
        XCTAssertEqual(RadarRoute.snapAheadMiles, 2)
        XCTAssertEqual(RadarRoute.snapPreferenceMeters, 150)

        // Previous mile 0.2 on the way out; the position is on the way back.
        // Up to two miles ahead is preferred, so the way out is kept.
        let ahead = try XCTUnwrap(route.snap(RadarTestFixtures.east(meters: 30, of: north(2.1)), near: 0.2))
        XCTAssertEqual(ahead.miles, 2.1, accuracy: 1e-3)
        // Further than two miles ahead the preferred stretch has no point within 150 metres,
        // so the whole route is searched and the way back wins.
        let beyond = try XCTUnwrap(route.snap(RadarTestFixtures.east(meters: 30, of: north(2.9)), near: 0.2))
        XCTAssertEqual(beyond.miles, returnMile(2.9), accuracy: 1e-3)
        // A quarter mile behind is preferred too.
        let behind = try XCTUnwrap(route.snap(RadarTestFixtures.east(meters: 30, of: north(1.8)), near: 2))
        XCTAssertEqual(behind.miles, 1.8, accuracy: 1e-3)
        // Further behind than that, the whole route is searched.
        let farBehind = try XCTUnwrap(route.snap(RadarTestFixtures.east(meters: 30, of: north(1)), near: 2))
        XCTAssertEqual(farBehind.miles, returnMile(1), accuracy: 1e-3)
    }

    func testAPositionFarFromThePreviousMileSearchesTheWholeRoute() throws {
        let route = try RadarTestFixtures.straightRoute(miles: 10)
        let snap = try XCTUnwrap(route.snap(north(8), near: 1))
        XCTAssertEqual(snap.miles, 8, accuracy: 1e-6)
        XCTAssertEqual(snap.distanceMeters, 0, accuracy: 0.01)
        let unusable = try XCTUnwrap(route.snap(north(8), near: .nan))
        XCTAssertEqual(unusable.miles, 8, accuracy: 1e-6)
    }
}
