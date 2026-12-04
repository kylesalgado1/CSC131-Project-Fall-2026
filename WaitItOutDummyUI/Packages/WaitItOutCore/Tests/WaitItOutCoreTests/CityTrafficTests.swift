import Foundation
import TomTomKit
import XCTest
@testable import WaitItOutCore

final class CityTrafficSummarizerTests: XCTestCase {
    private let home = CityFixtures.home
    private let mile = CityFixtures.mile
    /// A city 8 miles east of home: well inside the 15 mile radius.
    private lazy var cityPoint = AreaFixtures.point(from: home, bearing: 90, meters: 8 * mile)

    private func summary(_ incidents: [TrafficIncident], radius: TrafficRadius = .default) -> AreaTrafficSummary {
        AreaTrafficSummarizer.summarize(incidents, home: home, radius: radius)
    }

    private func nearCity(_ id: String, _ magnitude: TrafficMagnitude, miles: Double, bearing: Double = 0, delay: TimeInterval = 0) -> TrafficIncident {
        AreaFixtures.incident(id, magnitude, at: [AreaFixtures.point(from: cityPoint, bearing: bearing, meters: miles * mile)], delay: delay)
    }

    private func traffic(_ incidents: [TrafficIncident]) -> CityIncidentTraffic {
        CityTrafficSummarizer.traffic(near: cityPoint, in: summary(incidents))
    }

    func testNoIncidentsNearTheCityIsLightWithNothingReported() {
        let result = traffic([])
        XCTAssertEqual(result.level, .light)
        XCTAssertFalse(result.hasClosure)
        XCTAssertNil(result.headline)
        let farAway = traffic([AreaFixtures.incident("west", .major, bearing: 270, miles: 6)])
        XCTAssertEqual(farAway.level, .light, "An incident 14 miles from the city is another area's")
        XCTAssertNil(farAway.headline)
    }

    func testTheWorstMagnitudeNearTheCityDecidesTheLevel() {
        let cases: [(TrafficMagnitude, TrafficLevel)] = [(.unknown, .light), (.minor, .light), (.moderate, .moderate), (.undefined, .moderate), (.major, .heavy)]
        for (magnitude, level) in cases {
            XCTAssertEqual(traffic([nearCity("i", magnitude, miles: 2)]).level, level, "\(magnitude)")
        }
        let mixed = traffic([nearCity("a", .minor, miles: 1), nearCity("b", .moderate, miles: 2), nearCity("c", .unknown, miles: 3)])
        XCTAssertEqual(mixed.level, .moderate)
        XCTAssertEqual(mixed.headline?.id, "b")
    }

    func testCountsAndDelaysNeverRaiseACitysLevel() {
        let many = (0..<40).map { nearCity("m\($0)", .minor, miles: 1 + Double($0 % 4), bearing: Double($0 * 9), delay: 3_000) }
        let result = traffic(many)
        XCTAssertEqual(result.level, .light)
        XCTAssertNotNil(result.headline)
    }

    func testAClosureIsYellowWithAFlagAndAMajorIncidentStillOutranksIt() {
        let closure = traffic([nearCity("closed", .undefined, miles: 2)])
        XCTAssertEqual(closure.level, .moderate)
        XCTAssertTrue(closure.hasClosure)
        XCTAssertTrue(closure.headline?.isClosure ?? false)
        let both = traffic([nearCity("closed", .undefined, miles: 1), nearCity("major", .major, miles: 3)])
        XCTAssertEqual(both.level, .heavy)
        XCTAssertTrue(both.hasClosure, "The closure stays flagged")
        XCTAssertEqual(both.headline?.id, "major")
    }

    func testTheFiveMileEdgeIsInclusive() {
        let edge = AreaFixtures.point(from: cityPoint, bearing: 0, meters: CityTrafficSummarizer.cityRadiusMeters)
        let distance = ActivityValidator.distance(cityPoint, edge)
        XCTAssertEqual(CityTrafficSummarizer.cityRadiusMeters, 5 * mile)
        XCTAssertEqual(traffic([nearCity("in", .major, miles: 4.9)]).headline?.id, "in")
        XCTAssertEqual(traffic([nearCity("out", .major, miles: 5.1)]).headline?.id, nil)
        XCTAssertEqual(distance, 5 * mile, accuracy: 1)
    }

    func testAnIncidentCountsThroughItsNearestPointToTheCity() {
        let line = AreaFixtures.incident("line", .moderate, at: [
            AreaFixtures.point(from: cityPoint, bearing: 0, meters: 9 * mile),
            AreaFixtures.point(from: cityPoint, bearing: 0, meters: 4 * mile)
        ])
        XCTAssertEqual(traffic([line]).headline?.id, "line")
        let beyond = AreaFixtures.incident("beyond", .moderate, at: [
            AreaFixtures.point(from: cityPoint, bearing: 0, meters: 9 * mile),
            AreaFixtures.point(from: cityPoint, bearing: 0, meters: 7 * mile)
        ])
        XCTAssertEqual(traffic([beyond]).headline?.id, nil)
    }

    func testTheHeadlineTiesGoToTheLargerDelayThenTheIncidentNearerTheCity() {
        let bigDelay = nearCity("big", .major, miles: 4, delay: 600)
        let smallDelay = nearCity("small", .major, miles: 1, delay: 300)
        XCTAssertEqual(traffic([smallDelay, bigDelay]).headline?.id, "big")
        let near = nearCity("near", .major, miles: 1, bearing: 90, delay: 300)
        let far = nearCity("far", .major, miles: 4, bearing: 270, delay: 300)
        XCTAssertEqual(traffic([far, near]).headline?.id, "near", "Nearer to the city, not to home")
        XCTAssertEqual(traffic([near, far]).headline?.id, "near")
        // Nearer to home than to the city loses: the far incident is 4 miles west of the city, i.e. closer to home.
        XCTAssertLessThan(
            ActivityValidator.distance(home, AreaFixtures.point(from: cityPoint, bearing: 270, meters: 4 * mile)),
            ActivityValidator.distance(home, AreaFixtures.point(from: cityPoint, bearing: 90, meters: 1 * mile))
        )
    }

    func testIncidentsOutsideTheRadiusAroundHomeNeverReachACity() {
        // A city near the edge of the radius: 14 miles east. An incident 3.5 miles beyond it is within
        // 5 miles of the city but 17.5 miles from home, so the headline does not count it and neither may the row.
        let edgeCity = AreaFixtures.point(from: home, bearing: 90, meters: 14 * mile)
        let beyond = AreaFixtures.incident("beyond", .major, at: [AreaFixtures.point(from: home, bearing: 90, meters: 17.5 * mile)])
        let inside = AreaFixtures.incident("inside", .moderate, at: [AreaFixtures.point(from: home, bearing: 90, meters: 13 * mile)])
        let area = summary([beyond, inside])
        XCTAssertEqual(area.count, 1)
        XCTAssertEqual(area.level, .moderate)
        let row = CityTrafficSummarizer.traffic(near: edgeCity, in: area)
        XCTAssertEqual(row.level, .moderate)
        XCTAssertLessThanOrEqual(row.level, area.level)
        XCTAssertEqual(row.headline?.id, "inside")

        let onlyBeyond = summary([beyond])
        XCTAssertEqual(onlyBeyond.basisText, "No reported incidents within 15 mi")
        XCTAssertEqual(CityTrafficSummarizer.traffic(near: edgeCity, in: onlyBeyond).level, .light, "No row can be red under a green headline")
    }
}

final class CityRowTests: XCTestCase {
    private let home = CityFixtures.home
    private let mile = CityFixtures.mile

    private func summary(_ incidents: [TrafficIncident], radius: TrafficRadius = .default) -> AreaTrafficSummary {
        AreaTrafficSummarizer.summarize(incidents, home: home, radius: radius)
    }

    private func rows(
        _ result: CityDiscoveryResult?,
        incidents: [TrafficIncident] = [],
        destination: GeoCoordinate? = nil,
        radius: TrafficRadius = .default
    ) -> [CityRow] {
        let selection = NearbyCitySelector.select(result, home: home, radius: radius)
        return CityRowBuilder.rows(for: selection, in: summary(incidents, radius: radius), destination: destination)
    }

    private func davis(miles: Double = 12) -> Municipality {
        CityFixtures.municipality("Davis", bearing: 300, miles: miles)
    }

    func testANamedCityRowCarriesItsLabelDirectionAndDistance() throws {
        let rows = rows(CityFixtures.result(found: [(.northWest, davis())]))
        let row = try XCTUnwrap(rows.first)
        XCTAssertEqual(row.kind, .city)
        XCTAssertEqual(row.label, "Davis, CA")
        XCTAssertEqual(row.detail, "NW · 12 mi from home")
        XCTAssertEqual(row.direction, .northWest)
        XCTAssertEqual(row.distanceMeters, 12 * mile, accuracy: 1)
        XCTAssertEqual(row.id, "city:davis|ca|us")
        XCTAssertEqual(row.level, .light)
        XCTAssertFalse(row.hasClosure)
        XCTAssertNil(row.headline)
        XCTAssertEqual(row.incidentText, "No reported incidents near Davis within 15 mi of home", "12 + 5 miles reaches past the 15 mile request")
        XCTAssertFalse(row.isOnYourRoute)
        XCTAssertEqual(rows.count, 3)
    }

    func testDistanceReadsLikeTheRestOfTheApp() throws {
        let near = try XCTUnwrap(rows(CityFixtures.result(found: [(.east, CityFixtures.municipality("Close", bearing: 90, miles: 7.2))])).first)
        XCTAssertEqual(near.detail, "E · 7.2 mi from home")
        let nameless = try XCTUnwrap(rows(CityFixtures.result(found: [(.east, CityFixtures.municipality("Plain", state: nil, country: nil, position: nil))])).first)
        XCTAssertEqual(nameless.label, "Plain", "No state: just the name")
        XCTAssertEqual(nameless.detail, "E · 9.0 mi from home")
    }

    func testRowsListNamedCitiesFirstThenDirectionsAndAlwaysThree() {
        let rows = rows(CityFixtures.result(found: [(.northWest, davis())]))
        XCTAssertEqual(rows.map(\.kind), [.city, .direction, .direction])
        XCTAssertEqual(rows.map(\.label), ["Davis, CA", "Northeast of home", "Southeast of home"])
        XCTAssertEqual(rows.dropFirst().map(\.detail), ["NE · 9.0 mi from home", "SE · 9.0 mi from home"])
        XCTAssertEqual(Set(rows.map(\.id)).count, 3)
    }

    func testDirectionRowsNeverInventAName() {
        let rows = rows(nil)
        XCTAssertEqual(rows.map(\.kind), [.direction, .direction, .direction])
        XCTAssertEqual(rows.map(\.label), ["North of home", "East of home", "South of home"])
        XCTAssertEqual(rows.map(\.detail), ["N · 9.0 mi from home", "E · 9.0 mi from home", "S · 9.0 mi from home"])
        XCTAssertTrue(rows.allSatisfy { $0.incidentText == "No reported incidents in this direction" }, "9 + 5 miles stays inside 15")
        let ten = CityRowBuilder.rows(
            for: NearbyCitySelector.select(nil, home: home, radius: .ten),
            in: summary([], radius: .ten),
            destination: nil
        )
        XCTAssertEqual(ten.first?.detail, "N · 6.0 mi from home")
        XCTAssertEqual(ten.first?.incidentText, "No reported incidents in this direction within 10 mi of home", "6 + 5 miles reaches past 10")
    }

    func testAnEmptyAnswerSaysWhenItDidNotCoverTheWholeNeighbourhood() throws {
        func text(miles: Double, radius: TrafficRadius = .default) throws -> CityRow {
            let city = CityFixtures.municipality("Davis", bearing: 300, miles: miles)
            return try XCTUnwrap(rows(CityFixtures.result(radius: radius, found: [(.northWest, city)]), radius: radius).first)
        }
        let inside = try text(miles: 9.5)
        XCTAssertEqual(inside.incidentText, "No reported incidents near Davis", "9.5 + 5 miles is inside the 15 mile request")
        XCTAssertFalse(inside.spoken.contains("of home."), inside.spoken)
        let edge = try text(miles: 12)
        XCTAssertEqual(edge.incidentText, "No reported incidents near Davis within 15 mi of home")
        XCTAssertTrue(edge.spoken.hasSuffix("No reported incidents near Davis within 15 mi of home."), edge.spoken)
        let ten = try text(miles: 6.5, radius: .ten)
        XCTAssertEqual(ten.incidentText, "No reported incidents near Davis within 10 mi of home")
        // An incident the row names needs no qualifier: it is a statement about what was found.
        let cityPoint = try XCTUnwrap(CityFixtures.municipality("Davis", bearing: 300, miles: 12).position)
        let jam = AreaFixtures.incident("jam", .moderate, at: [cityPoint], delay: 480, roads: ["I-80"])
        let named = try XCTUnwrap(rows(CityFixtures.result(found: [(.northWest, davis())]), incidents: [jam]).first)
        XCTAssertEqual(named.incidentText, "I-80 · 8 min delay")
    }

    func testTrafficNearACityColorsItsRowAndNamesTheWorstIncident() throws {
        let cityPoint = try XCTUnwrap(davis().position)
        let incident = AreaFixtures.incident(
            "jam", .moderate, at: [AreaFixtures.point(from: cityPoint, bearing: 0, meters: 2 * mile)],
            delay: 480, roads: ["I-80"], description: "Stationary traffic"
        )
        let rows = rows(CityFixtures.result(found: [(.northWest, davis())]), incidents: [incident])
        let row = try XCTUnwrap(rows.first)
        XCTAssertEqual(row.level, .moderate)
        XCTAssertEqual(row.headline?.id, "jam")
        XCTAssertEqual(row.incidentText, "I-80 · 8 min delay")
        XCTAssertFalse(row.hasClosure)
        XCTAssertTrue(row.spoken.contains("Near Davis, CA, 12 miles northwest of home: moderate traffic."), row.spoken)
        XCTAssertTrue(row.spoken.contains("Worst: I-80 · 8 min delay."), row.spoken)
        XCTAssertFalse(row.spoken.contains("Closure"))
    }

    func testAClosureRowIsYellowWithTheFlagAndSaysSo() throws {
        let cityPoint = try XCTUnwrap(davis().position)
        let closed = AreaFixtures.incident(
            "closed", .undefined, at: [cityPoint], roads: ["SR-113"], description: "Closed", category: .roadClosed
        )
        let row = try XCTUnwrap(rows(CityFixtures.result(found: [(.northWest, davis())]), incidents: [closed]).first)
        XCTAssertEqual(row.level, .moderate)
        XCTAssertTrue(row.hasClosure)
        XCTAssertEqual(row.incidentText, "SR-113 · Closure reported")
        XCTAssertTrue(row.spoken.contains("Closure reported."))
    }

    func testEachRowHasItsOwnLevel() throws {
        let result = CityFixtures.result(found: [
            (.north, CityFixtures.municipality("Alpha", bearing: 0, miles: 6)),
            (.east, CityFixtures.municipality("Bravo", bearing: 90, miles: 8)),
            (.south, CityFixtures.municipality("Charlie", bearing: 180, miles: 10))
        ])
        let alphaPoint = try XCTUnwrap(result.hits.compactMap(\.municipality).first { $0.name == "Alpha" }?.position)
        let bravoPoint = try XCTUnwrap(result.hits.compactMap(\.municipality).first { $0.name == "Bravo" }?.position)
        let rows = rows(result, incidents: [
            AreaFixtures.incident("heavy", .major, at: [alphaPoint], delay: 900),
            AreaFixtures.incident("slow", .moderate, at: [bravoPoint]),
            AreaFixtures.incident("minor", .minor, at: [bravoPoint])
        ])
        XCTAssertEqual(rows.map(\.label), ["Alpha, CA", "Bravo, CA", "Charlie, CA"])
        XCTAssertEqual(rows.map(\.level), [.heavy, .moderate, .light])
        XCTAssertEqual(rows.map { $0.headline?.id }, ["heavy", "slow", nil])
    }

    func testTheRouteMarkGoesToTheNearestRowWithinFiveMiles() throws {
        let result = CityFixtures.result(found: [
            (.northWest, CityFixtures.municipality("Davis", bearing: 300, miles: 12)),
            (.north, CityFixtures.municipality("Woodland", bearing: 340, miles: 13)),
            (.east, CityFixtures.municipality("Elk Grove", bearing: 90, miles: 8))
        ])
        let woodland = try XCTUnwrap(result.hits.compactMap(\.municipality).first { $0.name == "Woodland" }?.position)

        let near = rows(result, destination: AreaFixtures.point(from: woodland, bearing: 10, meters: 1 * mile))
        XCTAssertEqual(near.filter(\.isOnYourRoute).map(\.label), ["Woodland, CA"])
        XCTAssertTrue(near.first { $0.label == "Woodland, CA" }?.spoken.hasSuffix("Your route is near here.") ?? false)

        let none = rows(result, destination: AreaFixtures.point(from: home, bearing: 200, meters: 3 * mile))
        XCTAssertTrue(none.allSatisfy { !$0.isOnYourRoute }, "Near home, but within 5 miles of no listed reference point")
        XCTAssertTrue(rows(result, destination: nil).allSatisfy { !$0.isOnYourRoute })

        // Within 5 miles of two references, only the nearer is marked.
        let davisPoint = try XCTUnwrap(result.hits.compactMap(\.municipality).first { $0.name == "Davis" }?.position)
        let towardWoodland = AreaTrafficSummarizer.bearing(from: davisPoint, to: woodland)
        let between = AreaFixtures.point(from: davisPoint, bearing: towardWoodland, meters: 4.2 * mile)
        XCTAssertLessThanOrEqual(ActivityValidator.distance(between, davisPoint), 5 * mile)
        XCTAssertLessThanOrEqual(ActivityValidator.distance(between, woodland), 5 * mile)
        XCTAssertEqual(rows(result, destination: between).filter(\.isOnYourRoute).map(\.label), ["Davis, CA"])
    }

    func testADirectionRowCanCarryTheRouteMark() {
        let probe = CityFixtures.probe(.north)
        let rows = rows(nil, destination: AreaFixtures.point(from: probe.point, bearing: 90, meters: 2 * mile))
        XCTAssertEqual(rows.filter(\.isOnYourRoute).map(\.label), ["North of home"])
    }

    func testRowsNeverContradictTheHeadline() {
        var incidents: [TrafficIncident] = []
        for index in 0..<60 {
            let magnitude: TrafficMagnitude = [.unknown, .minor, .moderate, .major, .undefined][index % 5]
            incidents.append(AreaFixtures.incident(
                "i\(index)", magnitude, bearing: Double(index * 23 % 360), miles: 1 + Double(index % 19) * 1.1,
                delay: Double(index % 7) * 100
            ))
        }
        for radius in TrafficRadius.allowed {
            let area = summary(incidents, radius: radius)
            let found: [(CompassSector, Municipality?)] = CompassSector.allCases.map { direction in
                (direction, CityFixtures.municipality("City \(direction.abbreviation)", bearing: direction.centerBearing, miles: Double(radius.miles) - 0.5))
            }
            let selection = NearbyCitySelector.select(CityFixtures.result(radius: radius, found: found), home: home, radius: radius)
            let rows = CityRowBuilder.rows(for: selection, in: area, destination: nil)
            let counted = Set(area.incidents.map(\.id))
            XCTAssertEqual(rows.count, 3)
            for row in rows {
                XCTAssertLessThanOrEqual(row.level, area.level, "\(row.label) at \(radius.title)")
                if row.hasClosure { XCTAssertTrue(area.hasClosure) }
                if let headline = row.headline {
                    XCTAssertTrue(counted.contains(headline.id), "A row names only incidents the headline count includes")
                }
                if row.level != .light {
                    XCTAssertNotNil(row.headline)
                }
            }
            XCTAssertEqual(area.count, counted.count)
            XCTAssertEqual(area.level, area.headline?.level ?? .light)
        }
    }
}
