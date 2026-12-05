import Foundation
import TomTomKit
import XCTest
@testable import WaitItOutCore

enum CityFixtures {
    static let home = AreaFixtures.home
    static let mile = AreaFixtures.mile

    static func municipality(
        _ name: String,
        state: String? = "CA",
        country: String? = "US",
        position: GeoCoordinate? = nil
    ) -> Municipality {
        Municipality(name: name, state: state, countryCode: country, position: position)
    }

    /// A municipality whose reference position is `miles` from home along `bearing`.
    static func municipality(_ name: String, bearing: Double, miles: Double, from origin: GeoCoordinate = home) -> Municipality {
        municipality(name, position: AreaFixtures.point(from: origin, bearing: bearing, meters: miles * mile))
    }

    static func probe(_ direction: CompassSector, radius: TrafficRadius = .default, home: GeoCoordinate = home) -> CityProbe {
        CityProbeRing.probes(around: home, radius: radius).first { $0.direction == direction } ?? CityProbe(direction: direction, point: home)
    }

    /// A discovery result with one municipality (or none) per listed direction.
    static func result(
        home: GeoCoordinate = home,
        radius: TrafficRadius = .default,
        homeMunicipality: Municipality? = nil,
        found: [(CompassSector, Municipality?)]
    ) -> CityDiscoveryResult {
        let byDirection = Dictionary(found.map { ($0.0, $0.1) }, uniquingKeysWith: { first, _ in first })
        let hits = CityProbeRing.probes(around: home, radius: radius).map { probe in
            CityProbeHit(probe: probe, municipality: byDirection[probe.direction] ?? nil)
        }
        return CityDiscoveryResult(homeMunicipality: homeMunicipality, hits: hits)
    }
}

final class CityProbeRingTests: XCTestCase {
    private let home = CityFixtures.home

    func testEightProbesNorthFirstClockwise() {
        let probes = CityProbeRing.probes(around: home, radius: .default)
        XCTAssertEqual(probes.map(\.direction), CompassSector.allCases)
        XCTAssertEqual(probes.map(\.direction.abbreviation), ["N", "NE", "E", "SE", "S", "SW", "W", "NW"])
    }

    func testProbesSitAtSixtyPercentOfTheRadius() {
        XCTAssertEqual(CityProbeRing.radiusFraction, 0.6)
        XCTAssertEqual(CityProbeRing.ringMeters(for: .ten), 6 * CityFixtures.mile, accuracy: 1e-6)
        XCTAssertEqual(CityProbeRing.ringMeters(for: .default), 9 * CityFixtures.mile, accuracy: 1e-6)
        XCTAssertEqual(CityProbeRing.ringMeters(for: .minimum), 3 * CityFixtures.mile, accuracy: 1e-6, "5 mi: a 3 mi ring")
        XCTAssertEqual(CityProbeRing.ringMeters(for: .maximum), 30 * CityFixtures.mile, accuracy: 1e-6)
        for radius in TrafficRadius.allowed {
            for probe in CityProbeRing.probes(around: home, radius: radius) {
                let distance = ActivityValidator.distance(home, probe.point)
                XCTAssertEqual(distance, CityProbeRing.ringMeters(for: radius), accuracy: 1, "\(probe.direction) at \(radius.title)")
            }
        }
    }

    func testEachProbeLiesOnItsCompassBearing() {
        for probe in CityProbeRing.probes(around: home, radius: .default) {
            let measured = AreaTrafficSummarizer.bearing(from: home, to: probe.point)
            let difference = abs((measured - probe.direction.centerBearing + 540).truncatingRemainder(dividingBy: 360) - 180)
            XCTAssertLessThan(difference, 0.01, "\(probe.direction)")
            XCTAssertEqual(CompassSector(bearing: measured), probe.direction)
        }
    }

    func testLongitudeIsScaledByTheLatitude() throws {
        let probes = CityProbeRing.probes(around: home, radius: .default)
        let east = try XCTUnwrap(probes.first { $0.direction == .east })
        let north = try XCTUnwrap(probes.first { $0.direction == .north })
        let metersPerDegreeLatitude = 6_371_000.0 * .pi / 180
        // North: only latitude moves, by 9 miles.
        XCTAssertEqual((north.point.latitude - home.latitude) * metersPerDegreeLatitude, 9 * CityFixtures.mile, accuracy: 30)
        XCTAssertEqual(north.point.longitude, home.longitude, accuracy: 1e-6)
        // East: 9 miles is more degrees of longitude than of latitude, by 1 / cos(latitude).
        let longitudeDegrees = east.point.longitude - home.longitude
        let expected = 9 * CityFixtures.mile / (metersPerDegreeLatitude * cos(home.latitude * .pi / 180))
        XCTAssertEqual(longitudeDegrees, expected, accuracy: 0.002)
        XCTAssertGreaterThan(longitudeDegrees, 9 * CityFixtures.mile / metersPerDegreeLatitude * 1.2, "A naive equal-degrees ring would be too tight")
        XCTAssertEqual(east.point.latitude, home.latitude, accuracy: 0.002)
    }

    func testTheRingStaysTheRightSizeFarFromTheEquator() {
        let arctic = Fixtures.coordinate(64.84, -147.72)
        for probe in CityProbeRing.probes(around: arctic, radius: .default) {
            XCTAssertEqual(ActivityValidator.distance(arctic, probe.point), 9 * CityFixtures.mile, accuracy: 1, "\(probe.direction)")
        }
    }

    func testTheRingWrapsAcrossTheAntimeridian() {
        let edge = Fixtures.coordinate(0, 179.98)
        let probes = CityProbeRing.probes(around: edge, radius: .ten)
        let east = probes.first { $0.direction == .east }
        XCTAssertLessThan(east?.point.longitude ?? 0, 0, "East of 179.98 wraps to negative longitude")
        XCTAssertEqual(ActivityValidator.distance(edge, east?.point ?? edge), 6 * CityFixtures.mile, accuracy: 1)
        XCTAssertTrue(probes.allSatisfy { (-180.0...180.0).contains($0.point.longitude) })
    }

    func testTheRingNearAPoleStillHasEightValidPoints() {
        let probes = CityProbeRing.probes(around: Fixtures.coordinate(89.95, 10), radius: .default)
        XCTAssertEqual(probes.count, 8)
        XCTAssertTrue(probes.allSatisfy { (-90.0...90.0).contains($0.point.latitude) && (-180.0...180.0).contains($0.point.longitude) })
    }

    func testTheSearchRadiusIsAboutFourKilometers() {
        XCTAssertEqual(CityProbeRing.searchRadiusMeters, 4_000)
    }
}

final class NearbyCitySelectorTests: XCTestCase {
    private let home = CityFixtures.home
    private let mile = CityFixtures.mile

    private func select(_ result: CityDiscoveryResult?, radius: TrafficRadius = .default) -> CitySelection {
        NearbyCitySelector.select(result, home: home, radius: radius)
    }

    private func names(_ selection: CitySelection) -> [String] {
        selection.cities.map(\.municipality.name)
    }

    func testTheThreeNearestCitiesAreKeptNearestFirst() {
        let result = CityFixtures.result(found: [
            (.north, CityFixtures.municipality("Far", bearing: 0, miles: 14)),
            (.northEast, CityFixtures.municipality("Near", bearing: 45, miles: 3)),
            (.east, CityFixtures.municipality("Middle", bearing: 90, miles: 8)),
            (.south, CityFixtures.municipality("Farther", bearing: 180, miles: 12)),
            (.west, CityFixtures.municipality("Second", bearing: 270, miles: 5))
        ])
        let selection = select(result)
        XCTAssertEqual(names(selection), ["Near", "Second", "Middle"])
        XCTAssertTrue(selection.directions.isEmpty)
        XCTAssertEqual(selection.missingCityCount, 0)
        XCTAssertEqual(selection.cities.map(\.distanceMeters).sorted(), selection.cities.map(\.distanceMeters))
        XCTAssertEqual(selection.cities.first?.distanceMeters ?? 0, 3 * mile, accuracy: 1)
    }

    func testHomesOwnMunicipalityIsDropped() {
        let sacramento = CityFixtures.municipality("Sacramento", bearing: 10, miles: 2)
        let result = CityFixtures.result(
            homeMunicipality: sacramento,
            found: [
                (.north, sacramento),
                (.east, CityFixtures.municipality("Elk Grove", bearing: 90, miles: 7)),
                (.south, CityFixtures.municipality("SACRAMENTO", bearing: 180, miles: 4))
            ]
        )
        XCTAssertEqual(names(select(result)), ["Elk Grove"], "Same name, state, and country, whatever the letter case")
        let withoutHome = CityFixtures.result(homeMunicipality: nil, found: [(.north, sacramento)])
        XCTAssertEqual(names(select(withoutHome)), ["Sacramento"], "A home in no municipality drops nothing")
        let otherState = CityFixtures.result(
            homeMunicipality: CityFixtures.municipality("Sacramento", state: "OK"),
            found: [(.north, sacramento)]
        )
        XCTAssertEqual(names(select(otherState)), ["Sacramento"], "Another state's namesake is a different city")
    }

    func testTheSameCityFoundTwiceIsListedOnceAtItsNearerReference() {
        let result = CityFixtures.result(found: [
            (.west, CityFixtures.municipality("Davis", bearing: 280, miles: 13)),
            (.northWest, CityFixtures.municipality("Davis", bearing: 300, miles: 11)),
            (.north, CityFixtures.municipality("DAVIS", bearing: 340, miles: 12))
        ])
        let selection = select(result)
        XCTAssertEqual(selection.cities.count, 1)
        XCTAssertEqual(selection.cities.first?.distanceMeters ?? 0, 11 * mile, accuracy: 1)
        XCTAssertEqual(selection.cities.first?.direction, .northWest)
    }

    func testDistanceTiesGoByName() {
        let result = CityFixtures.result(found: [
            (.north, CityFixtures.municipality("Zed")),
            (.east, CityFixtures.municipality("Alpha")),
            (.south, CityFixtures.municipality("Mid"))
        ])
        // Positions are nil, so each uses its probe point: all nine miles out, to the meter.
        XCTAssertEqual(names(select(result)), ["Alpha", "Mid", "Zed"])
    }

    func testTheReferenceIsTomTomsPositionWhenItIsValidAndWithinTheRadius() {
        let inside = CityFixtures.municipality("Inside", bearing: 90, miles: 4)
        let selection = select(CityFixtures.result(found: [(.north, inside)]))
        XCTAssertEqual(selection.cities.first?.reference, inside.position, "Even though the north probe found it")
        XCTAssertEqual(selection.cities.first?.direction, .east, "The direction is that of the reference point")
        XCTAssertEqual(selection.cities.first?.distanceMeters ?? 0, 4 * mile, accuracy: 1)
    }

    func testAPositionOutsideTheRadiusOrMissingFallsBackToTheProbePoint() {
        let probe = CityFixtures.probe(.east)
        let outside = CityFixtures.municipality("Outside", bearing: 90, miles: 16)
        let selection = select(CityFixtures.result(found: [(.east, outside)]))
        XCTAssertEqual(selection.cities.first?.reference, probe.point)
        XCTAssertEqual(selection.cities.first?.distanceMeters ?? 0, 9 * mile, accuracy: 1)

        let noPosition = select(CityFixtures.result(found: [(.east, CityFixtures.municipality("Nowhere"))]))
        XCTAssertEqual(noPosition.cities.first?.reference, probe.point)
        XCTAssertEqual(noPosition.cities.first?.direction, .east)

        // The radius is the chosen one: 12 miles is inside 15 but outside 10.
        let twelve = CityFixtures.municipality("Twelve", bearing: 90, miles: 12)
        let fifteen = NearbyCitySelector.select(CityFixtures.result(radius: .default, found: [(.east, twelve)]), home: home, radius: .default)
        XCTAssertEqual(fifteen.cities.first?.reference, twelve.position)
        let ten = NearbyCitySelector.select(CityFixtures.result(radius: .ten, found: [(.east, twelve)]), home: home, radius: .ten)
        XCTAssertEqual(ten.cities.first?.reference, CityFixtures.probe(.east, radius: .ten).point)
    }

    func testFewerThanThreeCitiesAreFilledWithSpreadOutCompassDirections() {
        let one = select(CityFixtures.result(found: [(.northEast, CityFixtures.municipality("Dixon", bearing: 45, miles: 9))]))
        XCTAssertEqual(names(one), ["Dixon"])
        XCTAssertEqual(one.directions.count, 2)
        XCTAssertEqual(one.missingCityCount, 2)
        XCTAssertFalse(one.directions.map(\.direction).contains(.northEast), "A direction a city already holds is not repeated")
        XCTAssertEqual(one.directions.map(\.direction), [.southEast, .southWest], "Spread around the compass, listed in compass order")

        let two = select(CityFixtures.result(found: [
            (.north, CityFixtures.municipality("A", bearing: 0, miles: 3)),
            (.south, CityFixtures.municipality("B", bearing: 180, miles: 4))
        ]))
        XCTAssertEqual(two.directions.map(\.direction), [.east])
        XCTAssertEqual(two.missingCityCount, 1)
    }

    func testNoCitiesGivesThreeDirectionRowsAtTheProbePoints() {
        for selection in [select(nil), select(CityFixtures.result(found: []))] {
            XCTAssertTrue(selection.cities.isEmpty)
            XCTAssertEqual(selection.directions.map(\.direction), [.north, .east, .south])
            XCTAssertEqual(selection.missingCityCount, 3)
            for area in selection.directions {
                XCTAssertEqual(area.reference, CityFixtures.probe(area.direction).point)
                XCTAssertEqual(area.distanceMeters, 9 * mile, accuracy: 1)
            }
        }
        let ten = NearbyCitySelector.select(nil, home: home, radius: .ten)
        XCTAssertEqual(ten.directions.first?.distanceMeters ?? 0, 6 * mile, accuracy: 1)
    }

    func testAlwaysThreeRowsInTotalAndNeverMoreThanThreeCities() {
        for count in 0...8 {
            let found = CompassSector.allCases.prefix(count).map { direction -> (CompassSector, Municipality?) in
                (direction, CityFixtures.municipality("City \(direction.abbreviation)", bearing: direction.centerBearing, miles: 3 + Double(direction.rawValue)))
            }
            let selection = select(CityFixtures.result(found: Array(found)))
            XCTAssertEqual(selection.cities.count + selection.directions.count, NearbyCitySelector.maximumRows, "\(count) found")
            XCTAssertLessThanOrEqual(selection.cities.count, 3)
            let used = selection.cities.map(\.direction) + selection.directions.map(\.direction)
            XCTAssertEqual(Set(used).count, used.count, "No direction appears twice with \(count) found")
        }
    }

    func testTheSelectionDoesNotDependOnTheOrderTheProbesAnswered() {
        let found: [(CompassSector, Municipality?)] = [
            (.north, CityFixtures.municipality("A", bearing: 0, miles: 5)),
            (.east, CityFixtures.municipality("B", bearing: 90, miles: 6)),
            (.south, CityFixtures.municipality("C", bearing: 180, miles: 7)),
            (.west, CityFixtures.municipality("D", bearing: 270, miles: 8))
        ]
        let forward = select(CityFixtures.result(found: found))
        let reversed = select(CityFixtures.result(found: found.reversed()))
        XCTAssertEqual(forward, reversed)
    }
}

final class CityDiscoveryIssueTests: XCTestCase {
    func testEveryFailureHasAnIssueExceptCancellation() {
        let cases: [(TomTomFailure, CityDiscoveryIssue)] = [
            (.missingAPIKey, .missingKey),
            (.invalidAPIKey, .invalidKey),
            (.notPermitted, .invalidKey),
            (.rateLimited, .rateLimited),
            (.offline, .offline),
            (.timedOut, .timedOut),
            (.serviceUnavailable(status: 503), .serviceUnavailable),
            (.unexpectedResponse, .unreadableAnswer),
            (.invalidRequest(code: "BadRequest"), .rejected),
            (.noRouteFound, .rejected),
            (.invalidLocation, .rejected)
        ]
        for (failure, issue) in cases {
            XCTAssertEqual(CityDiscoveryIssue(failure), issue, "\(failure)")
        }
        XCTAssertNil(CityDiscoveryIssue(.cancelled))
    }

    func testWordingAndRecovery() {
        XCTAssertEqual(CityDiscoveryIssue.offline.note, "City names unavailable (you are offline). Showing directions instead.")
        XCTAssertEqual(CityDiscoveryIssue.rateLimited.reason, "TomTom request limit reached")
        XCTAssertEqual(CityDiscoveryIssue.missingKey.recovery, .openSettings)
        XCTAssertEqual(CityDiscoveryIssue.invalidKey.recovery, .openSettings)
        XCTAssertEqual(CityDiscoveryIssue.timedOut.recovery, .retry)
        let all: [CityDiscoveryIssue] = [.missingKey, .invalidKey, .rateLimited, .offline, .timedOut, .serviceUnavailable, .unreadableAnswer, .rejected]
        for issue in all {
            XCTAssertFalse(issue.reason.isEmpty)
            XCTAssertTrue(issue.note.hasSuffix("Showing directions instead."))
            XCTAssertFalse(issue.note.contains(testAPIKey))
        }
    }
}
