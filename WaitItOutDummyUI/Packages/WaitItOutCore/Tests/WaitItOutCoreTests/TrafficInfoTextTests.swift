import Foundation
import TomTomKit
import XCTest
@testable import WaitItOutCore

final class TrafficInfoTextTests: XCTestCase {
    private let home = AreaFixtures.home

    func testRefreshCostNamesTheSingleRequestLimitAndTheBoxCountFromTheAreaRule() {
        let text = TrafficInfoText.refreshCost(near: home)
        XCTAssertTrue(text.contains("once up to 25 mi and 4 times above 25 mi"), text)
        XCTAssertTrue(text.contains("2,500"), text)
        XCTAssertTrue(text.contains("only while this screen is showing"), text)
    }

    func testRefreshCostAgreesWithThePlannerForTheSampleHome() throws {
        let single = try XCTUnwrap(TrafficRadius.largestSingleRequest(near: home))
        XCTAssertEqual(single.incidentRequestCount(near: home), 1)
        XCTAssertEqual(TrafficRadius.maximum.incidentRequestCount(near: home), 4)
        XCTAssertTrue(TrafficInfoText.refreshCost(near: home).contains(single.title))
    }

    func testRefreshCostNearAPoleDoesNotInventARequestCount() {
        // Too near a pole no radius can be asked about: the sentence must not name boxes or a count.
        let pole = GeoCoordinate.clamped(latitude: 89.99, longitude: 0)
        XCTAssertEqual(TrafficRadius.maximum.incidentRequestCount(near: pole), 0)
        let text = TrafficInfoText.refreshCost(near: pole)
        XCTAssertFalse(text.contains("times above"), text)
        XCTAssertFalse(text.contains("asks TomTom once"), text)
    }

    func testCityLookupCostIsHomePlusTheEightRingPoints() {
        XCTAssertEqual(CityProbeRing.lookupRequestCount, 9)
        XCTAssertEqual(CityProbeRing.lookupRequestCount, CityProbeRing.probes(around: home, radius: .default).count + 1)
        let text = TrafficInfoText.cityLookupCost
        XCTAssertTrue(text.contains("9 TomTom requests"), text)
        XCTAssertTrue(text.contains("20,000"), text)
    }

    func testCityReachIsFiveMiles() {
        XCTAssertEqual(TrafficInfoText.cityReachMiles, 5)
        XCTAssertTrue(TrafficInfoText.cityRule.contains("within 5 mi of it"))
        XCTAssertTrue(TrafficInfoText.cityRule.contains("this app's own rule"))
    }

    func testRouteRuleReadsTheThresholdsTheRuleUses() {
        let text = TrafficInfoText.routeRule
        XCTAssertTrue(text.contains("under 2 minutes or under 15 % slower"), text)
        XCTAssertTrue(text.contains("under 40 % and under 15 minutes"), text)
        XCTAssertTrue(text.contains("this app's own rule"), text)
    }

    func testRouteWithoutAComparisonTimeSaysSo() {
        XCTAssertEqual(
            TrafficInfoText.routeNoComparison,
            "TomTom sent no drive time without traffic for this trip, so there is nothing to compare it with."
        )
    }

    func testRulesNeverCallFreeFlowingOrTomTomsRating() {
        XCTAssertTrue(TrafficInfoText.areaRule.contains("never means free flowing"))
        XCTAssertTrue(TrafficInfoText.areaRule.contains("not a TomTom rating"))
        XCTAssertTrue(TrafficInfoText.colorKey.contains("Gray means no traffic data"))
    }

    func testNotAForecastNamesHomeAndHoldsNoForecastClaim() {
        XCTAssertEqual(
            TrafficInfoText.notAForecast(homeName: "Sample home"),
            "Current conditions around Sample home, not a forecast for the trip."
        )
    }

    func testFreshnessSentencesReadTheLifetimesTheRulesUse() {
        XCTAssertTrue(TrafficInfoText.tripOutOfDate.contains("older than 10 minutes (an hour when the trip leaves in more than 2 hours)"), TrafficInfoText.tripOutOfDate)
        XCTAssertTrue(TrafficInfoText.areaFreshness.contains("up to 10 minutes old"), TrafficInfoText.areaFreshness)
        XCTAssertTrue(TrafficInfoText.areaFreshness.contains("never a forecast"))
        XCTAssertTrue(TrafficInfoText.areaFreshness.contains("OUT OF DATE"))
    }

    func testAreaStateSaysWhetherTheAnswerIsOutOfDate() {
        XCTAssertTrue(TrafficInfoText.areaState(isOutOfDate: true).contains("OUT OF DATE"))
        XCTAssertTrue(TrafficInfoText.areaState(isOutOfDate: true).contains("10 minutes"))
        XCTAssertTrue(TrafficInfoText.areaState(isOutOfDate: false).contains("LIVE"))
        XCTAssertFalse(TrafficInfoText.areaState(isOutOfDate: false).contains("OUT OF DATE"))
    }

    func testThousandsAreGrouped() {
        XCTAssertEqual(TrafficInfoText.grouped(2_500), "2,500")
        XCTAssertEqual(TrafficInfoText.grouped(20_000), "20,000")
        XCTAssertEqual(TrafficInfoText.grouped(999), "999")
    }
}
