import XCTest
@testable import WaitItOutUX

/// Traffic Radar contract, section 4.1: the reasons traffic is unknown, their exact detail
/// lines, and the rule that the first reason in the contract's order wins.
final class RadarUnknownReasonTests: XCTestCase {
    func testEveryReasonHasTheContractsDetailLine() {
        let expected: [(RadarUnknownReason, String)] = [
            (.noRoute, "No driving route to scan"),
            (.loading, "Checking traffic on your route"),
            (.failed, "Traffic could not be loaded"),
            (.notReported, "The team backend sent no traffic for this route"),
            (.outOfDate, "Traffic data is out of date"),
            (.locationDenied, "Location access is off for this app"),
            (.approximateLocation, "Precise Location is off for this app"),
            (.noPosition, "Waiting for your position"),
            (.lowAccuracy, "GPS signal is too weak to place you on the route"),
            (.offRoute, "You are off the planned route")
        ]
        XCTAssertEqual(expected.map { $0.0 }, RadarUnknownReason.allCases, "The contract's order, which is also the order of precedence")
        for (reason, line) in expected {
            XCTAssertEqual(reason.detail, line)
        }
    }

    func testTheFirstReasonInTheContractsOrderWins() {
        XCTAssertNil(RadarUnknownReason.first(of: []))
        XCTAssertEqual(RadarUnknownReason.first(of: [.offRoute]), .offRoute)
        XCTAssertEqual(RadarUnknownReason.first(of: [.offRoute, .outOfDate]), .outOfDate)
        XCTAssertEqual(RadarUnknownReason.first(of: [.lowAccuracy, .noPosition, .locationDenied]), .locationDenied)
        XCTAssertEqual(RadarUnknownReason.first(of: [.noPosition, .approximateLocation]), .approximateLocation, "Why the position is poor comes before the wait for it")
        XCTAssertEqual(RadarUnknownReason.first(of: [.approximateLocation, .locationDenied]), .locationDenied)
        XCTAssertEqual(RadarUnknownReason.first(of: RadarUnknownReason.allCases.reversed()), .noRoute)
    }
}

/// Traffic Radar contract, sections 2 and 4.1: traffic is either known or unknown with a
/// reason, and unknown is never turned into clear.
final class RadarTrafficTests: XCTestCase {
    private let congestion = RouteCongestion(zones: [RadarTestFixtures.us50], checkedAt: RadarTestFixtures.checked, origin: .tomTom)

    func testKnownAndUnknownAreToldApart() {
        let known = RadarTraffic.known(congestion)
        XCTAssertTrue(known.isKnown)
        XCTAssertEqual(known.congestion, congestion)
        XCTAssertNil(known.unknownReason)

        let unknown = RadarTraffic.unknown(.outOfDate)
        XCTAssertFalse(unknown.isKnown)
        XCTAssertNil(unknown.congestion)
        XCTAssertEqual(unknown.unknownReason, .outOfDate)
    }

    func testNoZonesIsKnownAndConfirmedClear() {
        let clear = RadarTraffic.known(RouteCongestion(zones: [], checkedAt: RadarTestFixtures.checked, origin: .tomTom))
        XCTAssertTrue(clear.isKnown, "Asked and nothing congested is an answer, not unknown")
        XCTAssertEqual(clear.congestion?.zones, [])
    }

    func testResolvingWithNothingInTheWayIsKnown() {
        XCTAssertEqual(RadarTraffic.resolve(reasons: [], congestion: congestion), .known(congestion))
    }

    func testResolvingWithoutCongestionIsNotReported() {
        XCTAssertEqual(RadarTraffic.resolve(reasons: [], congestion: nil), .unknown(.notReported))
        XCTAssertEqual(RadarTraffic.resolve(reasons: [.offRoute, .noPosition], congestion: nil), .unknown(.notReported), "Named before the position reasons")
        XCTAssertEqual(RadarTraffic.resolve(reasons: [.loading], congestion: nil), .unknown(.loading), "Named after loading")
        XCTAssertEqual(RadarTraffic.resolve(reasons: [.noRoute, .failed], congestion: nil), .unknown(.noRoute))
    }

    func testAnyReasonMakesKnownCongestionUnknown() {
        for reason in RadarUnknownReason.allCases {
            XCTAssertEqual(RadarTraffic.resolve(reasons: [reason], congestion: congestion), .unknown(reason), "\(reason)")
        }
        XCTAssertEqual(RadarTraffic.resolve(reasons: [.offRoute, .outOfDate, .lowAccuracy], congestion: congestion), .unknown(.outOfDate))
    }
}
