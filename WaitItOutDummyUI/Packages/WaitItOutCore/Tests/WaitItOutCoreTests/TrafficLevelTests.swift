import Foundation
import TomTomKit
import XCTest
@testable import WaitItOutCore

final class RouteTrafficTests: XCTestCase {
    /// Free flow 2,000 s: 15 % is 300 s and 40 % is 800 s, exact in floating point.
    private func level(delay: TimeInterval, freeFlow: TimeInterval = 2_000) -> TrafficLevel? {
        RouteTraffic.level(travelTime: freeFlow + delay, freeFlowTime: freeFlow)
    }

    func testLightBelowTwoMinutesOrBelowFifteenPercent() {
        XCTAssertEqual(level(delay: 0), .light)
        XCTAssertEqual(level(delay: 119.9, freeFlow: 300), .light, "Under 2 minutes is light even at 40 % of a short drive")
        XCTAssertEqual(level(delay: 299), .light, "Under 15 % of free flow")
        // Exactly 15 % is no longer light.
        XCTAssertEqual(level(delay: 300), .moderate)
    }

    func testTwoMinuteBoundary() {
        XCTAssertEqual(level(delay: 119, freeFlow: 300), .light)
        // 120 s on a 300 s drive is 40 %: not under 2 minutes, not under 40 %: heavy.
        XCTAssertEqual(level(delay: 120, freeFlow: 300), .heavy)
        // On a 1,000 s drive 120 s is only 12 %, light by the percentage rule alone.
        XCTAssertEqual(level(delay: 120, freeFlow: 1_000), .light)
        XCTAssertEqual(level(delay: 150, freeFlow: 1_000), .moderate)
        XCTAssertEqual(level(delay: 149, freeFlow: 1_000), .light)
    }

    func testModerateBelowFortyPercent() {
        XCTAssertEqual(level(delay: 301), .moderate)
        XCTAssertEqual(level(delay: 799), .moderate)
        XCTAssertEqual(level(delay: 800), .heavy, "Exactly 40 % is heavy")
        XCTAssertEqual(level(delay: 1_500), .heavy)
    }

    func testModerateNeedsADelayUnderFifteenMinutes() {
        // 3,000 s free flow: 899 s is 29.97 %, 900 s is exactly 15 minutes.
        XCTAssertEqual(level(delay: 899, freeFlow: 3_000), .moderate)
        XCTAssertEqual(level(delay: 900, freeFlow: 3_000), .heavy)
        // 10,000 s: 1,499 s is under 15 % (light), 1,500 s is 15 % but over 15 minutes (heavy).
        XCTAssertEqual(level(delay: 1_499, freeFlow: 10_000), .light)
        XCTAssertEqual(level(delay: 1_500, freeFlow: 10_000), .heavy)
    }

    func testAFasterThanFreeFlowDriveHasNoDelay() throws {
        let traffic = try XCTUnwrap(RouteTraffic(travelTime: 900, freeFlowTime: 1_000))
        XCTAssertEqual(traffic.delay, 0)
        XCTAssertEqual(traffic.level, .light)
        XCTAssertEqual(traffic.delayText, "No delay")
    }

    func testUnknownWithoutAUsableFreeFlowTime() {
        XCTAssertNil(RouteTraffic.level(travelTime: 1_500, freeFlowTime: nil))
        for freeFlow in [0, -1, .nan, .infinity, 86_400, 100_000] as [TimeInterval] {
            XCTAssertNil(RouteTraffic.level(travelTime: 1_500, freeFlowTime: freeFlow), "\(freeFlow)")
            XCTAssertNil(RouteTraffic(travelTime: 1_500, freeFlowTime: freeFlow))
        }
        for travel in [0, -5, .nan, .infinity, 86_400] as [TimeInterval] {
            XCTAssertNil(RouteTraffic.level(travelTime: travel, freeFlowTime: 1_000), "\(travel)")
        }
    }

    func testDelayWording() throws {
        XCTAssertEqual(try XCTUnwrap(RouteTraffic(travelTime: 1_029, freeFlowTime: 1_000)).delayText, "No delay")
        XCTAssertEqual(try XCTUnwrap(RouteTraffic(travelTime: 1_030, freeFlowTime: 1_000)).delayText, "About 1 min slower than with no traffic")
        let traffic = try XCTUnwrap(RouteTraffic(travelTime: 1_250, freeFlowTime: 1_000))
        XCTAssertEqual(traffic.delayMinutes, 4)
        XCTAssertEqual(traffic.delayText, "About 4 min slower than with no traffic")
    }

    func testLevelsOrderAndSayTheirWordNotJustAColor() {
        XCTAssertLessThan(TrafficLevel.light, .moderate)
        XCTAssertLessThan(TrafficLevel.moderate, .heavy)
        XCTAssertEqual(TrafficLevel.allCases.map(\.short), ["Light", "Moderate", "Heavy"])
        XCTAssertEqual(TrafficLevel.allCases.map(\.title), ["Light traffic", "Moderate traffic", "Heavy traffic"])
        XCTAssertEqual(TrafficLevel.light.areaTitle, "No or light traffic")
        XCTAssertEqual(TrafficLevel.allCases.map(\.symbol), ["checkmark.circle.fill", "exclamationmark.triangle.fill", "exclamationmark.octagon.fill"])
        XCTAssertEqual(TrafficLevel.noDataText, "No traffic data")
        XCTAssertEqual(TrafficLevel.noDataSymbol, "questionmark.circle")
        for level in TrafficLevel.allCases {
            XCTAssertFalse(level.spoken.isEmpty)
        }
    }

    func testMagnitudeMapsToALevel() {
        XCTAssertEqual(TrafficLevel(magnitude: .unknown), .light)
        XCTAssertEqual(TrafficLevel(magnitude: .minor), .light)
        XCTAssertEqual(TrafficLevel(magnitude: .moderate), .moderate)
        XCTAssertEqual(TrafficLevel(magnitude: .major), .heavy)
        XCTAssertEqual(TrafficLevel(magnitude: .undefined), .moderate)
    }
}

final class DepartureTrafficTests: XCTestCase {
    private let home = Place.sampleHome.coordinate
    private let campus = Place.sampleCampus.coordinate

    func testExistingInitializersKeepWorkingAndHaveNoFreeFlowTime() {
        let departure = Departure(
            leaveAt: Fixtures.monday7AM, arrival: Fixtures.monday7AM.addingTimeInterval(900), travelTime: 900,
            trafficDelay: 0, lengthInMeters: 1_000, basis: .current, fetchedAt: Fixtures.monday7AM, path: []
        )
        XCTAssertNil(departure.noTrafficTravelTime)
        XCTAssertNil(departure.routeTraffic)
        XCTAssertNil(departure.trafficLevel)
    }

    func testTheCalculatorKeepsTomTomsNoTrafficTimeAndExposesTheLevel() throws {
        let trip = TripKey(origin: home, destination: campus, arriveAt: Fixtures.instant(2026, 11, 3, 8, 15))
        // 25 minutes with traffic against 20.8 minutes with none: 20 % slower, 250 s.
        let departure = try XCTUnwrap(DepartureCalculator.departure(for: trip, estimate: Fixtures.estimate(minutes: 25, timeOfDay: true), fetchedAt: Fixtures.monday7AM))
        XCTAssertEqual(departure.noTrafficTravelTime, 1_250)
        XCTAssertEqual(departure.routeTraffic?.delay, 250)
        XCTAssertEqual(departure.trafficLevel, .moderate)
        XCTAssertEqual(departure.basis, .forecast)
    }

    func testWithoutAFreeFlowTimeTheLevelIsUnknown() throws {
        let trip = TripKey(origin: home, destination: campus, arriveAt: Fixtures.instant(2026, 11, 3, 8, 15))
        let departure = try XCTUnwrap(DepartureCalculator.departure(for: trip, estimate: Fixtures.estimate(minutes: 25), fetchedAt: Fixtures.monday7AM))
        XCTAssertNil(departure.noTrafficTravelTime)
        XCTAssertNil(departure.trafficLevel)
        XCTAssertEqual(departure.basis, .typical)
    }

    func testAnUnusableFreeFlowTimeFromTheAnswerIsUnknownNotAnError() throws {
        var estimate = Fixtures.estimate(minutes: 25)
        estimate = RouteEstimate(
            travelTime: estimate.travelTime, trafficDelay: 0, lengthInMeters: 1_000, departureTime: nil, arrivalTime: nil,
            noTrafficTravelTime: 0, historicTrafficTravelTime: nil, liveTrafficIncidentsTravelTime: nil, path: []
        )
        let trip = TripKey(origin: home, destination: campus, timing: .departNow)
        let departure = try XCTUnwrap(DepartureCalculator.departure(for: trip, estimate: estimate, fetchedAt: Fixtures.monday7AM))
        XCTAssertNil(departure.trafficLevel)
    }

    func testTheLevelIsCalledUsualTrafficForALaterTripAndLiveOnlyForANearOne() {
        XCTAssertEqual(TrafficBasis.current.routeTrafficCaption, "Traffic on your route right now")
        XCTAssertTrue(TrafficBasis.forecast.routeTrafficCaption.contains("not live"))
        XCTAssertTrue(TrafficBasis.typical.routeTrafficCaption.contains("not live"))
    }

    func testDeparturesDifferingOnlyInFreeFlowTimeAreNotEqual() {
        let base = Departure(leaveAt: Fixtures.monday7AM, arrival: Fixtures.monday7AM, travelTime: 60, trafficDelay: 0, lengthInMeters: 1, basis: .current, fetchedAt: Fixtures.monday7AM, path: [])
        let withFreeFlow = Departure(leaveAt: Fixtures.monday7AM, arrival: Fixtures.monday7AM, travelTime: 60, trafficDelay: 0, lengthInMeters: 1, basis: .current, fetchedAt: Fixtures.monday7AM, path: [], noTrafficTravelTime: 50)
        XCTAssertNotEqual(base, withFreeFlow)
    }
}

final class TrafficRadiusTests: XCTestCase {
    func testTenWholeMileValuesFiveToFiftyWithFifteenTheDefault() {
        XCTAssertEqual(TrafficRadius.allowed.map(\.miles), [5, 10, 15, 20, 25, 30, 35, 40, 45, 50])
        XCTAssertEqual(TrafficRadius.minimum.miles, 5)
        XCTAssertEqual(TrafficRadius.maximum.miles, 50)
        XCTAssertEqual(TrafficRadius.default.miles, 15)
        XCTAssertEqual(TrafficRadius.allowed.first, .minimum)
        XCTAssertEqual(TrafficRadius.allowed.last, .maximum)
        XCTAssertEqual(TrafficRadius.allowed.map(\.id), [5, 10, 15, 20, 25, 30, 35, 40, 45, 50])
        XCTAssertEqual(TrafficRadius.allowed, TrafficRadius.allowed.sorted(), "Smallest first")
        XCTAssertEqual([TrafficRadius.minimumMiles, TrafficRadius.maximumMiles, TrafficRadius.stepMiles], [5, 50, 5])
        XCTAssertEqual(TrafficRadius.sliderRange, 5...50)
        XCTAssertEqual(TrafficRadius.sliderStep, 5)
    }

    func testTitlesAreWholeMilesWrittenAndSpoken() {
        XCTAssertEqual(TrafficRadius.allowed.map(\.title).prefix(3), ["5 mi", "10 mi", "15 mi"])
        XCTAssertEqual(TrafficRadius.allowed.map(\.spokenTitle).prefix(3), ["5 miles", "10 miles", "15 miles"])
        XCTAssertEqual(TrafficRadius.maximum.title, "50 mi")
        XCTAssertEqual(TrafficRadius.maximum.spokenTitle, "50 miles")
    }

    func testOnlyMultiplesOfFiveFromFiveToFiftyAreRadii() {
        for miles in -10...60 {
            let expected = miles >= 5 && miles <= 50 && miles % 5 == 0
            XCTAssertEqual(TrafficRadius(miles: miles) != nil, expected, "\(miles)")
        }
        XCTAssertEqual(TrafficRadius(miles: 25)?.miles, 25)
        XCTAssertNil(TrafficRadius(miles: Int.max))
        XCTAssertNil(TrafficRadius(miles: Int.min))
    }

    func testMetersAreExactMiles() {
        XCTAssertEqual(TrafficRadius.ten.meters, 16_093.44, accuracy: 1e-9)
        XCTAssertEqual(TrafficRadius.default.meters, 24_140.16, accuracy: 1e-9)
        XCTAssertEqual(TrafficRadius.minimum.meters, 8_046.72, accuracy: 1e-9)
        XCTAssertEqual(TrafficRadius.maximum.meters, 80_467.2, accuracy: 1e-9)
    }

    func testSliderPositionsSnapToTheNearestStepAndClamp() {
        XCTAssertEqual(TrafficRadius.allowed.map(\.sliderValue), [5, 10, 15, 20, 25, 30, 35, 40, 45, 50])
        for radius in TrafficRadius.allowed {
            XCTAssertEqual(TrafficRadius(sliderValue: radius.sliderValue), radius)
            XCTAssertEqual(TrafficRadius(sliderValue: radius.sliderValue + 0.4), radius, "A hair above a step")
            XCTAssertEqual(TrafficRadius(sliderValue: radius.sliderValue - 0.4), radius, "A hair below a step")
        }
        XCTAssertEqual(TrafficRadius(sliderValue: 12.6).miles, 15)
        XCTAssertEqual(TrafficRadius(sliderValue: 12.4).miles, 10)
        XCTAssertEqual(TrafficRadius(sliderValue: -3).miles, 5)
        XCTAssertEqual(TrafficRadius(sliderValue: 400).miles, 50)
        XCTAssertEqual(TrafficRadius(sliderValue: .nan), .default)
        XCTAssertEqual(TrafficRadius(sliderValue: .infinity), .default)
    }

    func testCodableUsesTheMileCountAndRejectsOtherValues() throws {
        XCTAssertEqual(String(decoding: try JSONEncoder().encode([TrafficRadius.ten, .maximum]), as: UTF8.self), "[10,50]")
        XCTAssertEqual(try JSONDecoder().decode([TrafficRadius].self, from: Data("[5,10,15,50]".utf8)).map(\.miles), [5, 10, 15, 50])
        for unusable in ["[12]", "[0]", "[-5]", "[55]", "[7]", "[\"15\"]", "[15.5]", "[null]"] {
            XCTAssertThrowsError(try JSONDecoder().decode([TrafficRadius].self, from: Data(unusable.utf8)), unusable)
        }
    }

    func testEveryRadiusHasAPlanAtAnyUsableLatitudeAndTheCostNoteOnlyAboveOneRequest() throws {
        for latitude in [-60.0, 0, 38.4, 60, 80] {
            let center = Fixtures.coordinate(latitude, 0)
            for radius in TrafficRadius.allowed {
                let count = radius.incidentRequestCount(near: center)
                XCTAssertTrue([1, 4].contains(count), "\(latitude) \(radius.title): \(count)")
                XCTAssertEqual(radius.costNote(near: center) == nil, count == 1, "\(latitude) \(radius.title)")
            }
        }
        let home = Place.sampleHome.coordinate
        XCTAssertEqual(TrafficRadius.largestSingleRequest(near: home)?.miles, 25)
        XCTAssertNil(TrafficRadius.default.costNote(near: home))
        XCTAssertEqual(TrafficRadius(miles: 25)?.costNote(near: home), nil)
        XCTAssertEqual(TrafficRadius(miles: 30)?.costNote(near: home), "Above 25 mi this uses 4 TomTom requests per refresh.")
        XCTAssertEqual(TrafficRadius.maximum.costNote(near: home), "Above 25 mi this uses 4 TomTom requests per refresh.")
        let pole = Fixtures.coordinate(89, 0)
        XCTAssertEqual(TrafficRadius.default.incidentRequestCount(near: pole), 0, "Nothing can be asked this near a pole")
        XCTAssertNil(TrafficRadius.default.costNote(near: pole))
    }
}

final class TrafficIssueTests: XCTestCase {
    func testEveryFailureMapsAndOnlyCancellationIsSilent() {
        let cases: [(TomTomFailure, TrafficIssue?)] = [
            (.missingAPIKey, .missingKey), (.invalidAPIKey, .invalidKey), (.notPermitted, .notEnabled),
            (.rateLimited, .rateLimited), (.offline, .offline), (.timedOut, .timedOut),
            (.serviceUnavailable(status: 503), .serviceUnavailable), (.unexpectedResponse, .unreadableAnswer),
            (.invalidRequest(code: "BadRequest"), .rejected), (.noRouteFound, .rejected), (.invalidLocation, .rejected),
            (.cancelled, nil)
        ]
        for (failure, issue) in cases {
            XCTAssertEqual(TrafficIssue(failure), issue, "\(failure)")
        }
    }

    func testWordingTellsKeyRejectionApartFromTrafficNotEnabled() {
        XCTAssertEqual(TrafficIssue.invalidKey.title, "TomTom rejected the API key")
        XCTAssertEqual(TrafficIssue.notEnabled.title, "Traffic is not enabled for this key")
        XCTAssertNotEqual(TrafficIssue.invalidKey.message, TrafficIssue.notEnabled.message)
        XCTAssertTrue(TrafficIssue.notEnabled.message.contains("Traffic API"))
        XCTAssertEqual(TrafficIssue.missingKey.title, "TomTom is not set up")
        let titles = [TrafficIssue.missingKey, .invalidKey, .notEnabled, .rateLimited, .offline, .timedOut, .serviceUnavailable, .unreadableAnswer, .rejected].map(\.title)
        XCTAssertEqual(Set(titles).count, titles.count, "Every issue says something different")
    }

    func testRecoveryAndAutomaticRetries() {
        XCTAssertEqual(TrafficIssue.missingKey.recovery, .openSettings)
        XCTAssertEqual(TrafficIssue.invalidKey.recovery, .openSettings)
        XCTAssertEqual(TrafficIssue.notEnabled.recovery, .openSettings)
        for issue in [TrafficIssue.rateLimited, .offline, .timedOut, .serviceUnavailable, .unreadableAnswer, .rejected] {
            XCTAssertEqual(issue.recovery, .retry, "\(issue)")
        }
        XCTAssertTrue(TrafficIssue.offline.retriesOnRefresh)
        XCTAssertTrue(TrafficIssue.rateLimited.retriesOnRefresh)
        XCTAssertFalse(TrafficIssue.invalidKey.retriesOnRefresh)
        XCTAssertFalse(TrafficIssue.notEnabled.retriesOnRefresh)
        XCTAssertFalse(TrafficIssue.rejected.retriesOnRefresh)
    }

    func testTheRoutingIssueTreatsAForbiddenKeyAsARejectedKey() {
        XCTAssertEqual(CommuteIssue(.notPermitted), .invalidKey)
    }

    func testNoMessageMentionsAKey() {
        for issue in [TrafficIssue.missingKey, .invalidKey, .notEnabled, .rateLimited, .offline, .timedOut, .serviceUnavailable, .unreadableAnswer, .rejected] {
            XCTAssertFalse((issue.title + issue.message).contains(testAPIKey))
        }
    }
}
