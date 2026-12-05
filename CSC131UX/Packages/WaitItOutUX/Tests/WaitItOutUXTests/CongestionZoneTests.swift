import XCTest
@testable import WaitItOutUX

/// Traffic Radar contract, section 2: a congestion zone in route miles. Heavy outranks
/// moderate, a zone holds its start and not its end, and only a zone with finite ends and a
/// length is usable.
final class CongestionZoneTests: XCTestCase {
    private func zone(_ start: Double, _ end: Double, _ severity: CongestionSeverity = .moderate) -> CongestionZone {
        CongestionZone(id: "z", startMiles: start, endMiles: end, severity: severity)
    }

    func testHeavyIsGreaterThanModerate() {
        XCTAssertLessThan(CongestionSeverity.moderate, .heavy)
        XCTAssertEqual([CongestionSeverity.heavy, .moderate, .heavy].max(), .heavy)
        XCTAssertEqual([CongestionSeverity.heavy, .moderate].min(), .moderate)
        XCTAssertEqual(CongestionSeverity.allCases, [.moderate, .heavy])
    }

    func testSeverityColoursAreTheLightingColours() {
        XCTAssertEqual(CongestionSeverity.moderate.tint, .yellow)
        XCTAssertEqual(CongestionSeverity.heavy.tint, .red)
        XCTAssertEqual(CongestionSeverity.moderate.tint.hex, 0xEAB308)
        XCTAssertEqual(CongestionSeverity.heavy.tint.hex, 0xEF4444)
    }

    func testAZoneHoldsItsStartAndNotItsEnd() {
        let jam = zone(8.4, 10.6)
        XCTAssertFalse(jam.contains(mile: 8.39))
        XCTAssertTrue(jam.contains(mile: 8.4))
        XCTAssertTrue(jam.contains(mile: 10.59))
        XCTAssertFalse(jam.contains(mile: 10.6), "At its very end the vehicle has left the zone")
    }

    func testOnlyAFiniteZoneWithALengthIsUsable() {
        XCTAssertTrue(zone(1, 2).isUsable)
        XCTAssertFalse(zone(2, 2).isUsable, "Empty")
        XCTAssertFalse(zone(3, 2).isUsable, "Reversed")
        XCTAssertFalse(zone(.nan, 2).isUsable)
        XCTAssertFalse(zone(1, .nan).isUsable)
        XCTAssertFalse(zone(1, .infinity).isUsable)
        XCTAssertFalse(zone(-.infinity, 2).isUsable)
    }

    func testDefaultsAndChangingTheSeverityKeepEverythingElse() {
        let plain = zone(1, 2)
        XCTAssertNil(plain.delayMinutes)
        XCTAssertNil(plain.roadName)
        XCTAssertNil(plain.direction)
        XCTAssertEqual(plain.kind, .jam)

        let full = RadarTestFixtures.us50
        let heavier = full.with(severity: .heavy)
        XCTAssertEqual(heavier.severity, .heavy)
        XCTAssertEqual(heavier.id, full.id)
        XCTAssertEqual(heavier.startMiles, 8.4)
        XCTAssertEqual(heavier.endMiles, 10.6)
        XCTAssertEqual(heavier.delayMinutes, 6)
        XCTAssertEqual(heavier.roadName, "US-50 East")
        XCTAssertEqual(heavier.direction, .east)
        XCTAssertEqual(heavier.kind, .jam)
        XCTAssertEqual(CongestionKind.allCases, [.jam, .roadWork, .closure, .other])
        XCTAssertEqual(CompassDirection.allCases, [.north, .east, .south, .west])
    }
}

/// Traffic Radar contract, sections 2 and 4.1: the congestion of one route. The initialiser
/// drops what cannot be drawn and orders the rest; a snapshot expires on the device clock
/// after `TrafficReading.lifetime`; an empty list is confirmed clear, not unknown.
final class RouteCongestionTests: XCTestCase {
    private let checked = RadarTestFixtures.checked

    private func zone(_ id: String, _ start: Double, _ end: Double, _ severity: CongestionSeverity = .moderate) -> CongestionZone {
        CongestionZone(id: id, startMiles: start, endMiles: end, severity: severity)
    }

    func testUnusableZonesAreDroppedAndTheRestOrderedByStart() {
        let congestion = RouteCongestion(
            zones: [
                zone("late", 18.2, 21),
                zone("nan", .nan, 3),
                zone("empty", 5, 5),
                zone("reversed", 9, 7),
                zone("infinite", 1, .infinity),
                zone("early", 8.4, 10.6),
                zone("first", 0, 0.5)
            ],
            checkedAt: checked,
            origin: .tomTom
        )
        XCTAssertEqual(congestion.zones.map(\.id), ["first", "early", "late"])
        XCTAssertEqual(congestion.checkedAt, checked)
        XCTAssertEqual(congestion.origin, .tomTom)
        XCTAssertTrue(congestion.roads.isEmpty)
    }

    func testZonesThatStartTogetherKeepTheOrderTheyCameIn() {
        let congestion = RouteCongestion(
            zones: [zone("b", 4, 6), zone("a", 4, 5, .heavy), zone("c", 2, 9), zone("d", 4, 7)],
            checkedAt: checked,
            origin: .fixture
        )
        XCTAssertEqual(congestion.zones.map(\.id), ["c", "b", "a", "d"])
    }

    func testRoadsAreNormalisedTheSameWay() {
        let congestion = RouteCongestion(
            zones: [],
            roads: [
                RoadStretch(startMiles: 6, endMiles: 26, name: "US-50 East"),
                RoadStretch(startMiles: 3, endMiles: 3, name: "Nowhere"),
                RoadStretch(startMiles: 2, endMiles: 6, name: "  "),
                RoadStretch(startMiles: .nan, endMiles: 6, name: "Broken"),
                RoadStretch(startMiles: 0, endMiles: 6, name: "J Street")
            ],
            checkedAt: checked,
            origin: .tomTom
        )
        XCTAssertEqual(congestion.roads.map(\.name), ["J Street", "US-50 East"])
        XCTAssertTrue(congestion.zones.isEmpty, "Asked, and nothing is congested")
    }

    func testTheRoadAtAMile() {
        let congestion = RouteCongestion(
            zones: [],
            roads: [
                RoadStretch(startMiles: 0, endMiles: 6, name: "J Street"),
                RoadStretch(startMiles: 7, endMiles: 26, name: "US-50 East")
            ],
            checkedAt: checked,
            origin: .tomTom
        )
        XCTAssertEqual(congestion.roadName(atMile: 0), "J Street")
        XCTAssertEqual(congestion.roadName(atMile: 5.99), "J Street")
        XCTAssertNil(congestion.roadName(atMile: 6), "The gap between the two stretches has no name")
        XCTAssertNil(congestion.roadName(atMile: 6.5))
        XCTAssertEqual(congestion.roadName(atMile: 7), "US-50 East")
        XCTAssertEqual(congestion.roadName(atMile: 26), "US-50 East", "The route's last mile still has its road's name")
        XCTAssertNil(congestion.roadName(atMile: 27))
        XCTAssertNil(RouteCongestion(zones: [], checkedAt: checked, origin: .tomTom).roadName(atMile: 3))
    }

    func testTheNearestZoneAhead() throws {
        let congestion = try XCTUnwrap(RadarTestFixtures.scenarioTraffic.congestion)
        XCTAssertEqual(try XCTUnwrap(congestion.nextZoneAheadMiles(from: 0)), 8.4, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(congestion.nextZoneAheadMiles(from: 3)), 5.4, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(congestion.nextZoneAheadMiles(from: 8.4)), 9.8, accuracy: 1e-9, "A zone the vehicle is in has already started")
        XCTAssertEqual(try XCTUnwrap(congestion.nextZoneAheadMiles(from: 18.1)), 0.1, accuracy: 1e-9)
        XCTAssertNil(congestion.nextZoneAheadMiles(from: 18.2))
        XCTAssertNil(congestion.nextZoneAheadMiles(from: 25))
    }

    func testASnapshotExpiresOnTheDeviceClockLikeATrafficReading() {
        XCTAssertEqual(RouteCongestion.lifetime, TrafficReading.lifetime)
        XCTAssertEqual(RouteCongestion.lifetime, 600)
        let received = TestFixtures.date(2026, 10, 26, 7, 21)
        XCTAssertFalse(RouteCongestion.isExpired(receivedAt: received, at: received))
        XCTAssertFalse(RouteCongestion.isExpired(receivedAt: received, at: received.addingTimeInterval(599.9)))
        XCTAssertTrue(RouteCongestion.isExpired(receivedAt: received, at: received.addingTimeInterval(600)), "Exactly ten minutes old is out of date")
        XCTAssertTrue(RouteCongestion.isExpired(receivedAt: received, at: received.addingTimeInterval(3_600)))
        XCTAssertEqual(RouteCongestion.Origin.allCases, [.tomTom, .fixture, .simulation])
    }

    func testADeviceClockThatReadsEarlierThanTheReceiptIsOutOfDate() {
        let received = TestFixtures.date(2026, 10, 26, 7, 21)
        XCTAssertTrue(RouteCongestion.isExpired(receivedAt: received, at: received.addingTimeInterval(-0.5)))
        XCTAssertTrue(RouteCongestion.isExpired(receivedAt: received, at: received.addingTimeInterval(-1_800)), "Set back half an hour: the answer's age is unknown")
        XCTAssertTrue(RouteCongestion.isExpired(receivedAt: received, checkedAt: received.addingTimeInterval(-30), at: received.addingTimeInterval(-10)))
    }

    /// The backend keeps one traffic answer for five minutes, so an answer can be nearly that
    /// old when it arrives. Ten minutes run from the receipt; fifteen run from the service's read.
    func testTheTenMinutesRunFromTheReceiptAndTheFifteenFromTheCheck() {
        let received = TestFixtures.date(2026, 10, 26, 7, 21)
        let checked = received.addingTimeInterval(-290)
        XCTAssertFalse(RouteCongestion.isExpired(receivedAt: received, checkedAt: checked, at: received))
        XCTAssertFalse(RouteCongestion.isExpired(receivedAt: received, checkedAt: checked, at: received.addingTimeInterval(599.9)))
        XCTAssertTrue(RouteCongestion.isExpired(receivedAt: received, checkedAt: checked, at: received.addingTimeInterval(600)), "Ten minutes after the receipt")
        // Read eight minutes before the receipt: fifteen minutes from the read comes first.
        let early = received.addingTimeInterval(-480)
        XCTAssertFalse(RouteCongestion.isExpired(receivedAt: received, checkedAt: early, at: received.addingTimeInterval(419.9)))
        XCTAssertTrue(RouteCongestion.isExpired(receivedAt: received, checkedAt: early, at: received.addingTimeInterval(420)), "Fifteen minutes after the read, seven after the receipt")
        XCTAssertFalse(RouteCongestion.isExpired(receivedAt: received, checkedAt: received.addingTimeInterval(-600), at: received), "Fifteen minutes from a read ten minutes old still has five to run")
        XCTAssertTrue(RouteCongestion.isExpired(receivedAt: received, checkedAt: received.addingTimeInterval(-960), at: received), "Read sixteen minutes before: out of date on arrival")

        // A check stamped later than the receipt (a server clock that runs ahead) does not
        // count: the receipt decides, so the answer cannot last longer than ten minutes.
        let ahead = received.addingTimeInterval(900)
        XCTAssertFalse(RouteCongestion.isExpired(receivedAt: received, checkedAt: ahead, at: received.addingTimeInterval(599.9)))
        XCTAssertTrue(RouteCongestion.isExpired(receivedAt: received, checkedAt: ahead, at: received.addingTimeInterval(600)))
        XCTAssertFalse(RouteCongestion.isExpired(receivedAt: received, checkedAt: received, at: received.addingTimeInterval(599.9)), "Checked at the moment of receipt")
        XCTAssertFalse(RouteCongestion.isExpired(receivedAt: received, checkedAt: nil, at: received.addingTimeInterval(599.9)), "No check time: the receipt alone")
    }
}
