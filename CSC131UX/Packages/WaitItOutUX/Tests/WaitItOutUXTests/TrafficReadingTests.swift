import UIKit
import XCTest
@testable import WaitItOutUX

/// The optional `traffic` reading on POST /route (shared lighting spec, section 2), the Map's
/// traffic words, and the vehicle's heading. A missing, null, or malformed reading is no
/// reading and never costs the route; a reading is shown for `TrafficReading.lifetime` after
/// the device received it, and never in the demo or without a route.
final class TrafficReadingTests: XCTestCase {
    private let clock = ManualWallClock(TestFixtures.date(2026, 10, 26, 7, 0))
    private let home = CommutePlaces.sample.home.coordinate
    private let campus = CommutePlaces.sample.campus.coordinate
    private let checked = TestFixtures.date(2026, 10, 26, 7, 20)
    private let route = RouteState.route(TestBackend.route())

    private func body(traffic: String?) -> String {
        let points = #"[{"lat":38.4,"lng":-121.3},{"lat":38.5,"lng":-121.4}]"#
        let trafficField = traffic.map { #","traffic":"# + $0 } ?? ""
        return #"{"points":"# + points + #","distanceMiles":9.5,"source":"tomtom","fallback":false"# + trafficField + "}"
    }

    private func trafficJSON(level: String = "moderate", live: String = "38", freeFlow: String = "30", checkedAt: String? = nil, source: String = "tomtom") -> String {
        #"{"level":"\#(level)","liveMinutes":\#(live),"freeFlowMinutes":\#(freeFlow),"checkedAt":"\#(checkedAt ?? TestBackend.iso(checked))","source":"\#(source)"}"#
    }

    private func answer(_ body: String) async throws -> RouteAnswer {
        let provider = BackendRouteProvider(client: TestBackend.client(transport: ScriptedHTTPTransport(.http(status: 200, body: body)), clock: clock))
        return try await provider.routeAnswer(from: home, to: campus)
    }

    private func time(_ date: Date) -> String {
        Date.FormatStyle(locale: TestFixtures.enUS, timeZone: TestFixtures.pacific).hour().minute().format(date)
    }

    // MARK: Wire

    func testAReadingIsMappedExplicitly() async throws {
        let result = try await answer(body(traffic: trafficJSON()))
        XCTAssertEqual(result.geometry.points.count, 2)
        XCTAssertEqual(result.traffic, TrafficReading(level: .moderate, liveMinutes: 38, freeFlowMinutes: 30, checkedAt: checked, isFixture: false))

        let light = try await answer(body(traffic: trafficJSON(level: "light", live: "31")))
        XCTAssertEqual(light.traffic?.level, .light)
        let heavy = try await answer(body(traffic: trafficJSON(level: "heavy", live: "50.5")))
        XCTAssertEqual(heavy.traffic?.level, .heavy)
        XCTAssertEqual(heavy.traffic?.liveMinutes, 50.5)
        let fixture = try await answer(body(traffic: trafficJSON(source: "fixture")))
        XCTAssertEqual(fixture.traffic?.isFixture, true)
    }

    func testAbsentAndNullAreNoReadingAndTheRouteStays() async throws {
        let absent = try await answer(body(traffic: nil))
        XCTAssertNil(absent.traffic)
        XCTAssertEqual(absent.geometry.distanceMiles, 9.5)
        let null = try await answer(body(traffic: "null"))
        XCTAssertNil(null.traffic)
        XCTAssertEqual(null.geometry.distanceMiles, 9.5)
    }

    func testGarbageIsNoReadingAndNeverBreaksTheRoute() async throws {
        let garbage = [
            #""heavy""#,
            "42",
            "[]",
            "{}",
            trafficJSON(level: "gridlock"),
            trafficJSON(level: ""),
            trafficJSON(live: #""38""#),
            trafficJSON(live: "0"),
            trafficJSON(live: "-5"),
            trafficJSON(freeFlow: "0"),
            trafficJSON(freeFlow: "null"),
            trafficJSON(checkedAt: "yesterday"),
            trafficJSON(source: "here"),
            #"{"level":"light","liveMinutes":31,"freeFlowMinutes":30,"source":"tomtom"}"#,
            #"{"level":7,"liveMinutes":31,"freeFlowMinutes":30,"checkedAt":"2026-10-26T14:20:00.000Z","source":"tomtom"}"#
        ]
        for traffic in garbage {
            let result = try await answer(body(traffic: traffic))
            XCTAssertNil(result.traffic, traffic)
            XCTAssertEqual(result.geometry.distanceMiles, 9.5, traffic)
        }
        XCTAssertNil(BackendRouteProvider.traffic(from: WireTraffic(level: "light", liveMinutes: .infinity, freeFlowMinutes: 30, checkedAt: TestBackend.iso(checked), source: "tomtom")))
        XCTAssertNil(BackendRouteProvider.traffic(from: WireTraffic(level: "light", liveMinutes: 31, freeFlowMinutes: .nan, checkedAt: TestBackend.iso(checked), source: "tomtom")))
    }

    func testTheGeometryProtocolDefaultAnswersWithoutTraffic() async throws {
        let plain = ScriptedRouteProvider { _, _ in TestBackend.route() }
        let result = try await plain.routeAnswer(from: home, to: campus)
        XCTAssertEqual(result, RouteAnswer(geometry: TestBackend.route(), traffic: nil))
    }

    // MARK: Status

    func testLevelsInWords() {
        let reading = TrafficReading(level: .moderate, liveMinutes: 38, freeFlowMinutes: 30, checkedAt: checked, isFixture: false)
        let now = checked.addingTimeInterval(60)
        let status = TrafficStatus.make(reading: reading, receivedAt: now, now: now, usesLiveBackend: true, routeState: route, timeText: time)
        XCTAssertEqual(status.level, .moderate)
        XCTAssertEqual(status.title, "Moderate traffic")
        let shown = time(checked)
        XCTAssertTrue(shown.hasPrefix("7:20"), shown)
        XCTAssertEqual(status.detail, "TomTom, checked \(shown)")
        XCTAssertEqual(status.accessibilityLabel, "Traffic: Moderate traffic. TomTom, checked \(shown)")
        XCTAssertNil(status.neutralReason)
        XCTAssertEqual(TrafficStatus.levelTitle(.light), "Light traffic")
        XCTAssertEqual(TrafficStatus.levelTitle(.heavy), "Heavy traffic")
    }

    func testAFixtureReadingIsLabeledAsTestData() {
        let reading = TrafficReading(level: .heavy, liveMinutes: 50, freeFlowMinutes: 30, checkedAt: checked, isFixture: true)
        let status = TrafficStatus.make(reading: reading, receivedAt: checked, now: checked, usesLiveBackend: true, routeState: route, timeText: time)
        XCTAssertEqual(status.title, "Heavy traffic (test data)")
        XCTAssertFalse(status.detail.contains("TomTom"), "Fixture data is never attributed to a live source")
        XCTAssertTrue(status.detail.contains("not live"))
        XCTAssertTrue(status.isFixture)
    }

    func testAReadingExpiresAtItsLifetimeOnTheDeviceClock() {
        XCTAssertEqual(TrafficReading.lifetime, 10 * 60)
        let received = TestFixtures.date(2026, 10, 26, 7, 30)
        // The server's stamp is far in the past; only the device's receipt counts.
        let reading = TrafficReading(level: .light, liveMinutes: 31, freeFlowMinutes: 30, checkedAt: received.addingTimeInterval(-3_600), isFixture: false)
        func status(_ now: Date) -> TrafficStatus {
            TrafficStatus.make(reading: reading, receivedAt: received, now: now, usesLiveBackend: true, routeState: route, timeText: time)
        }
        XCTAssertFalse(TrafficReading.isExpired(receivedAt: received, at: received.addingTimeInterval(599)))
        XCTAssertTrue(TrafficReading.isExpired(receivedAt: received, at: received.addingTimeInterval(600)))
        XCTAssertEqual(status(received.addingTimeInterval(599)).level, .light)
        let expired = status(received.addingTimeInterval(600))
        XCTAssertNil(expired.level)
        XCTAssertEqual(expired.neutralReason, .outOfDate)
        XCTAssertEqual(expired.title, "Traffic level unavailable")
        // Never promises a re-ask: after a failure that waits for a trigger, none happens.
        XCTAssertEqual(expired.detail, "Out of date")
        XCTAssertEqual(expired.accessibilityLabel, "Traffic: Traffic level unavailable. Out of date")
    }

    func testNeutralWithoutACurrentReading() {
        let reading = TrafficReading(level: .heavy, liveMinutes: 50, freeFlowMinutes: 30, checkedAt: checked, isFixture: false)
        let demo = TrafficStatus.make(reading: reading, receivedAt: checked, now: checked, usesLiveBackend: false, routeState: route, timeText: time)
        XCTAssertNil(demo.level)
        XCTAssertEqual(demo.neutralReason, .demo)
        XCTAssertEqual(demo.title, "Traffic level unavailable")
        XCTAssertEqual(demo.detail, "No live traffic in the demo")

        for state in [RouteState.schematic, .loading, .unavailable] {
            let noRoute = TrafficStatus.make(reading: reading, receivedAt: checked, now: checked, usesLiveBackend: true, routeState: state, timeText: time)
            XCTAssertNil(noRoute.level)
            XCTAssertEqual(noRoute.neutralReason, .noRoute)
        }
        let none = TrafficStatus.make(reading: nil, receivedAt: checked, now: checked, usesLiveBackend: true, routeState: route, timeText: time)
        XCTAssertNil(none.level)
        XCTAssertEqual(none.neutralReason, .notReported)
        XCTAssertEqual(LightingStyle.traffic(none.level), .neutral)
    }

    func testAFallbackRouteOnScreenKeepsTheIndicatorNeutral() {
        // A traffic-only re-ask keeps a fallback route on screen ("traffic not considered");
        // a TomTom reading that arrives with it belongs to a path that is not drawn.
        let fallback = TestBackend.route()
        let shown = RouteGeometry(points: fallback.points, distanceMiles: fallback.distanceMiles, sourceLabel: "OpenStreetMap (OSRM)", isFallback: true, isFixture: false)
        let reading = TrafficReading(level: .heavy, liveMinutes: 50, freeFlowMinutes: 30, checkedAt: checked, isFixture: false)
        let status = TrafficStatus.make(reading: reading, receivedAt: checked, now: checked, usesLiveBackend: true, routeState: .route(shown), timeText: time)
        XCTAssertNil(status.level)
        XCTAssertEqual(status.neutralReason, .notReported)
        XCTAssertEqual(LightingStyle.traffic(status.level), .neutral)
    }

    // MARK: Vehicle heading

    func testBearings() throws {
        let origin = GeoCoordinate(latitude: 0, longitude: 0)
        XCTAssertEqual(try XCTUnwrap(RouteHeading.bearing(from: origin, to: GeoCoordinate(latitude: 1, longitude: 0))), 0, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(RouteHeading.bearing(from: origin, to: GeoCoordinate(latitude: 0, longitude: 1))), 90, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(RouteHeading.bearing(from: origin, to: GeoCoordinate(latitude: -1, longitude: 0))), 180, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(RouteHeading.bearing(from: origin, to: GeoCoordinate(latitude: 0, longitude: -1))), 270, accuracy: 0.001)
        XCTAssertNil(RouteHeading.bearing(from: origin, to: origin), "No direction between identical points")
    }

    func testTheMiddleBearingUsesTheNeighboursOfTheMiddlePoint() throws {
        let a = GeoCoordinate(latitude: 38.0, longitude: -121.0)
        let b = GeoCoordinate(latitude: 38.0, longitude: -120.9)
        let c = GeoCoordinate(latitude: 38.1, longitude: -120.9)
        // Middle index 1: from a to c, north-east.
        let bend = try XCTUnwrap(RouteHeading.middleBearing(of: [a, b, c]))
        XCTAssertGreaterThan(bend, 0)
        XCTAssertLessThan(bend, 90)
        // Two points: middle index 1, from a to b, east.
        XCTAssertEqual(try XCTUnwrap(RouteHeading.middleBearing(of: [a, b])), 90, accuracy: 0.1)
        // Identical neighbours fall back to the nearest pair that differs.
        XCTAssertEqual(try XCTUnwrap(RouteHeading.middleBearing(of: [a, a, b])), 90, accuracy: 0.1)
        XCTAssertNil(RouteHeading.middleBearing(of: [a]))
        XCTAssertNil(RouteHeading.middleBearing(of: []))
        XCTAssertNil(RouteHeading.middleBearing(of: [a, a, a]))
    }

    func testTheScreenRotationFollowsTheCamera() {
        XCTAssertEqual(RouteHeading.screenRotation(bearing: 90, cameraHeading: 0), 90)
        XCTAssertEqual(RouteHeading.screenRotation(bearing: 90, cameraHeading: 90), 0)
        XCTAssertEqual(RouteHeading.screenRotation(bearing: 10, cameraHeading: 30), 340)
        XCTAssertEqual(RouteHeading.screenRotation(bearing: nil, cameraHeading: 45), 0)
        XCTAssertEqual(RouteHeading.screenRotation(bearing: 90, cameraHeading: .nan), 90)
    }

    func testTheVehicleArtShipsInThePackage() {
        XCTAssertNotNil(UIImage(named: "Vehicle", in: .module, with: nil))
    }
}
