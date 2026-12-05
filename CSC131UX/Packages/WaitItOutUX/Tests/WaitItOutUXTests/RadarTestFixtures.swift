import Foundation
import XCTest
@testable import WaitItOutUX

/// Shared values for the Traffic Radar tests: straight and bent test routes whose route miles
/// are their real length, and the scenario table of the contract's section 7, which the React
/// Native suite runs with the same values.
enum RadarTestFixtures {
    /// When the fixture congestion was checked: 2026-10-26 07:20 Pacific.
    static let checked = TestFixtures.date(2026, 10, 26, 7, 20)
    /// Where the test routes start.
    static let origin = GeoCoordinate(latitude: 38.5, longitude: -121.4)
    /// Metres in one degree of latitude on the sphere `GeoCoordinate.distance` measures on.
    static let metersPerDegree = 6_371_008.8 * Double.pi / 180

    /// The point `miles` due north of `start`.
    static func north(_ miles: Double, of start: GeoCoordinate = origin) -> GeoCoordinate {
        GeoCoordinate(latitude: start.latitude + miles * RadarRoute.metersPerMile / metersPerDegree, longitude: start.longitude)
    }

    /// The point `miles` due east of `start` (west for a negative value).
    static func east(_ miles: Double, of start: GeoCoordinate = origin) -> GeoCoordinate {
        let degrees = miles * RadarRoute.metersPerMile / (metersPerDegree * cos(start.latitude * .pi / 180))
        return GeoCoordinate(latitude: start.latitude, longitude: start.longitude + degrees)
    }

    /// The point `meters` due east of `start`.
    static func east(meters: Double, of start: GeoCoordinate) -> GeoCoordinate {
        east(meters / RadarRoute.metersPerMile, of: start)
    }

    /// A route through `points` whose route miles are its measured length, so a mile on the
    /// route is a mile on the ground.
    static func route(through points: [GeoCoordinate], file: StaticString = #filePath, line: UInt = #line) throws -> RadarRoute {
        let measured = try XCTUnwrap(RadarRoute(points: points, totalMiles: 1), file: file, line: line)
        return try XCTUnwrap(RadarRoute(points: points, totalMiles: measured.measuredMeters / RadarRoute.metersPerMile), file: file, line: line)
    }

    /// A straight route due north from `origin`, `miles` long, with a point every `spacing` miles.
    static func straightRoute(miles: Double, spacing: Double = 1, file: StaticString = #filePath, line: UInt = #line) throws -> RadarRoute {
        let steps = max(1, Int((miles / spacing).rounded()))
        let points = (0...steps).map { north(miles * Double($0) / Double(steps)) }
        return try route(through: points, file: file, line: line)
    }

    // MARK: The contract's scenario (section 7)

    /// The scenario route's driving distance.
    static let scenarioMiles: Double = 26

    static let us50 = CongestionZone(id: "us-50", startMiles: 8.4, endMiles: 10.6, severity: .moderate, delayMinutes: 6, roadName: "US-50 East", direction: .east, kind: .jam)
    static let i80 = CongestionZone(id: "i-80", startMiles: 18.2, endMiles: 21.0, severity: .heavy, delayMinutes: 18, roadName: "I-80 East", direction: .east, kind: .jam)

    /// Known traffic with the given zones, reported by the live service.
    static func known(_ zones: [CongestionZone], roads: [RoadStretch] = [], origin: RouteCongestion.Origin = .tomTom) -> RadarTraffic {
        .known(RouteCongestion(zones: zones, roads: roads, checkedAt: checked, origin: origin))
    }

    /// The scenario's traffic: the two zones of the table.
    static let scenarioTraffic = known([us50, i80])

    /// One row of the scenario table. `lamp` is `nil` for "none".
    struct Row {
        let progress: Double
        let range: Double
        let lamp: RadarLamp?
        let heading: String
        let title: String
        let distanceLine: String
        let detail: String
    }

    /// The rows with known traffic, in the table's order and with its exact values.
    static let scenarioRows: [Row] = [
        Row(progress: 0, range: 25, lamp: .yellow, heading: "UPCOMING CONGESTION AT", title: "US-50 East", distanceLine: "8.4 miles ahead", detail: "Moderate congestion \u{00B7} +6 min delay"),
        Row(progress: 3, range: 25, lamp: .yellow, heading: "UPCOMING CONGESTION AT", title: "US-50 East", distanceLine: "5.4 miles ahead", detail: "Moderate congestion \u{00B7} +6 min delay"),
        Row(progress: 3, range: 5, lamp: .green, heading: "TRAFFIC CLEAR", title: "Current route", distanceLine: "Next 5 miles", detail: "Normal traffic flow"),
        Row(progress: 8.4, range: 25, lamp: .yellow, heading: "CURRENT CONGESTION AT", title: "US-50 East", distanceLine: "Ends in 2.2 miles", detail: "Moderate congestion \u{00B7} +6 min delay"),
        Row(progress: 10.6, range: 25, lamp: .red, heading: "UPCOMING CONGESTION AT", title: "I-80 East", distanceLine: "7.6 miles ahead", detail: "Heavy congestion \u{00B7} +18 min delay"),
        Row(progress: 19, range: 25, lamp: .red, heading: "CURRENT CONGESTION AT", title: "I-80 East", distanceLine: "Ends in 2 miles", detail: "Heavy congestion \u{00B7} +18 min delay"),
        Row(progress: 21, range: 25, lamp: .green, heading: "TRAFFIC CLEAR", title: "Current route", distanceLine: "Next 5 miles", detail: "Normal traffic flow"),
        Row(progress: 25.97, range: 25, lamp: .green, heading: "TRAFFIC CLEAR", title: "Current route", distanceLine: "Next 150 feet", detail: "Normal traffic flow")
    ]

    /// The table's last row for one reason: with unknown traffic every progress reads this.
    static func unknownRow(_ reason: RadarUnknownReason, progress: Double = 0) -> Row {
        Row(progress: progress, range: 25, lamp: nil, heading: "TRAFFIC DATA UNAVAILABLE", title: "Current route", distanceLine: "Unable to verify upcoming conditions", detail: reason.detail)
    }

    /// Fails unless `reading` shows exactly what `row` says.
    static func assert(_ reading: RadarReading, matches row: Row, file: StaticString = #filePath, line: UInt = #line) {
        let name = "progress \(row.progress), range \(row.range)"
        XCTAssertEqual(reading.lamp, row.lamp, name, file: file, line: line)
        XCTAssertEqual(reading.heading, row.heading, name, file: file, line: line)
        XCTAssertEqual(reading.title, row.title, name, file: file, line: line)
        XCTAssertEqual(reading.distanceLine, row.distanceLine, name, file: file, line: line)
        XCTAssertEqual(reading.detail, row.detail, name, file: file, line: line)
    }
}
