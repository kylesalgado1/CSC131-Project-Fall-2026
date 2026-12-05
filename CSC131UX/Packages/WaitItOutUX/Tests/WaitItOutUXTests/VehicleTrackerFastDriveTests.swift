import Foundation
import XCTest
@testable import WaitItOutUX

/// A drive replayed the way the simulator's moving location gives it: one fix a second along
/// the fixture server's straight route, each carrying a speed, at a pace well above any road's
/// limit. The tracker keeps the vehicle placed and its progress moving the whole way.
final class VehicleTrackerFastDriveTests: XCTestCase {
    func testAFastDriveAlongTheFixtureRouteIsNeverOffTheRoute() throws {
        let home = GeoCoordinate(latitude: 38.4088, longitude: -121.3716)
        let campus = GeoCoordinate(latitude: 38.5610, longitude: -121.4237)
        // The fixture's route: nine evenly spaced points on the straight line.
        let points = (0...8).map { index -> GeoCoordinate in
            let f = Double(index) / 8
            return GeoCoordinate(latitude: home.latitude + (campus.latitude - home.latitude) * f,
                                 longitude: home.longitude + (campus.longitude - home.longitude) * f)
        }
        let route = try XCTUnwrap(RadarRoute(points: points, totalMiles: 10.831868014827512))
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let speed = 60.0
        let seconds = Int(route.totalMiles * RadarRoute.metersPerMile / speed)
        var tracker = VehicleTracker(route: route)
        var last = -1.0
        for second in 0...seconds {
            let f = min(1, Double(second) * speed / (route.totalMiles * RadarRoute.metersPerMile))
            let now = start.addingTimeInterval(Double(second))
            let fix = try XCTUnwrap(VehicleFix.measured(
                latitude: home.latitude + (campus.latitude - home.latitude) * f,
                longitude: home.longitude + (campus.longitude - home.longitude) * f,
                horizontalAccuracyMeters: 5, speedMetersPerSecond: speed, timestamp: now))
            tracker.accept(fix, at: now)
            XCTAssertNil(tracker.problem, "second \(second): \(String(describing: tracker.problem))")
            let progress = try XCTUnwrap(tracker.progressMiles)
            XCTAssertGreaterThanOrEqual(progress, last)
            last = progress
        }
        XCTAssertEqual(last, route.totalMiles, accuracy: 0.05)
    }
}
