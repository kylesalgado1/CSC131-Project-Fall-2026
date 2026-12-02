import Foundation
import TomTomKit
import XCTest
@testable import WaitItOutCore

enum AreaFixtures {
    static let earthRadius = 6_371_000.0
    static let mile = TrafficQuery.metersPerMile
    static let home = Fixtures.coordinate(38.4088, -121.3716)

    /// The point `meters` from `origin` along `bearing` degrees (great circle).
    static func point(from origin: GeoCoordinate, bearing: Double, meters: Double) -> GeoCoordinate {
        let angular = meters / earthRadius
        let theta = bearing * .pi / 180
        let lat1 = origin.latitude * .pi / 180
        let lon1 = origin.longitude * .pi / 180
        let lat2 = asin(sin(lat1) * cos(angular) + cos(lat1) * sin(angular) * cos(theta))
        let lon2 = lon1 + atan2(sin(theta) * sin(angular) * cos(lat1), cos(angular) - sin(lat1) * sin(lat2))
        var longitude = lon2 * 180 / .pi
        while longitude > 180 { longitude -= 360 }
        while longitude < -180 { longitude += 360 }
        return Fixtures.coordinate(lat2 * 180 / .pi, longitude)
    }

    static func incident(
        _ id: String,
        _ magnitude: TrafficMagnitude,
        at geometry: [GeoCoordinate],
        delay: TimeInterval = 0,
        roads: [String] = [],
        from: String? = nil,
        to: String? = nil,
        description: String? = nil,
        category: TrafficIncidentCategory = .jam
    ) -> TrafficIncident {
        TrafficIncident(
            id: id, magnitude: magnitude, category: category, delay: delay, lengthInMeters: nil, roads: roads,
            from: from, to: to, eventDescription: description, geometry: geometry
        )
    }

    /// An incident `miles` from home along `bearing`.
    static func incident(
        _ id: String,
        _ magnitude: TrafficMagnitude,
        bearing: Double,
        miles: Double,
        delay: TimeInterval = 0
    ) -> TrafficIncident {
        incident(id, magnitude, at: [point(from: home, bearing: bearing, meters: miles * mile)], delay: delay)
    }
}

final class CompassSectorTests: XCTestCase {
    func testSectorsAreCenteredOnTheCompassPoints() {
        let centers: [(Double, CompassSector)] = [
            (0, .north), (45, .northEast), (90, .east), (135, .southEast), (180, .south), (225, .southWest), (270, .west), (315, .northWest)
        ]
        for (bearing, sector) in centers {
            XCTAssertEqual(CompassSector(bearing: bearing), sector, "\(bearing)")
            XCTAssertEqual(sector.centerBearing, bearing)
        }
    }

    func testBearingsExactlyOnAnEdgeBelongToTheSectorClockwiseOfIt() {
        let edges: [(Double, CompassSector, CompassSector)] = [
            (22.5, .north, .northEast), (67.5, .northEast, .east), (112.5, .east, .southEast), (157.5, .southEast, .south),
            (202.5, .south, .southWest), (247.5, .southWest, .west), (292.5, .west, .northWest), (337.5, .northWest, .north)
        ]
        for (edge, before, after) in edges {
            XCTAssertEqual(CompassSector(bearing: edge.nextDown), before, "just under \(edge)")
            XCTAssertEqual(CompassSector(bearing: edge), after, "exactly \(edge)")
        }
    }

    func testWrapAroundAtNorth() {
        for bearing in [359.99, 337.5, 0, 0.01, 22.4, 360, 720, -22.4, -22.5, -0.0001] as [Double] {
            XCTAssertEqual(CompassSector(bearing: bearing), .north, "\(bearing)")
        }
        XCTAssertEqual(CompassSector(bearing: -22.6), .northWest)
        XCTAssertEqual(CompassSector(bearing: 337.4), .northWest)
        XCTAssertEqual(CompassSector(bearing: -90), .west)
        XCTAssertEqual(CompassSector(bearing: 450), .east)
    }

    func testNonFiniteBearingsHaveNoSector() {
        XCTAssertNil(CompassSector(bearing: .nan))
        XCTAssertNil(CompassSector(bearing: .infinity))
        XCTAssertNil(CompassSector(bearing: -.infinity))
    }

    func testNamesAreInCompassOrder() {
        XCTAssertEqual(CompassSector.allCases.map(\.abbreviation), ["N", "NE", "E", "SE", "S", "SW", "W", "NW"])
        XCTAssertEqual(CompassSector.allCases.map(\.title), ["North", "Northeast", "East", "Southeast", "South", "Southwest", "West", "Northwest"])
    }
}

final class BearingTests: XCTestCase {
    func testCardinalBearingsFromHome() {
        let home = AreaFixtures.home
        for bearing in [0.0, 45, 90, 135, 180, 225, 270, 315] {
            let target = AreaFixtures.point(from: home, bearing: bearing, meters: 8_000)
            let measured = AreaTrafficSummarizer.bearing(from: home, to: target)
            let difference = abs((measured - bearing + 540).truncatingRemainder(dividingBy: 360) - 180)
            XCTAssertLessThan(difference, 0.01, "\(bearing) measured as \(measured)")
        }
    }

    func testBearingStaysInZeroToThreeSixty() {
        let home = AreaFixtures.home
        let west = AreaFixtures.point(from: home, bearing: 359.999, meters: 5_000)
        let measured = AreaTrafficSummarizer.bearing(from: home, to: west)
        XCTAssertGreaterThanOrEqual(measured, 0)
        XCTAssertLessThan(measured, 360)
        XCTAssertGreaterThan(measured, 359.9)
    }

    func testBearingIsRightAcrossTheAntimeridian() {
        let home = Fixtures.coordinate(0, 179.98)
        let east = Fixtures.coordinate(0, -179.98)
        XCTAssertEqual(AreaTrafficSummarizer.bearing(from: home, to: east), 90, accuracy: 0.001)
        XCTAssertEqual(AreaTrafficSummarizer.bearing(from: east, to: home), 270, accuracy: 0.001)
    }
}

final class AreaTrafficSummarizerTests: XCTestCase {
    private let home = AreaFixtures.home
    private let mile = AreaFixtures.mile

    private func summarize(_ incidents: [TrafficIncident], radius: TrafficRadius = .default) -> AreaTrafficSummary {
        AreaTrafficSummarizer.summarize(incidents, home: home, radius: radius)
    }

    // MARK: Empty and radius

    func testNoIncidentsIsGreenWithNothingReported() {
        let summary = summarize([])
        XCTAssertEqual(summary.level, .light)
        XCTAssertEqual(summary.count, 0)
        XCTAssertFalse(summary.hasClosure)
        XCTAssertNil(summary.headline)
        XCTAssertTrue(summary.incidents.isEmpty)
        XCTAssertEqual(summary.basisText, "No reported incidents within 15 mi")
        XCTAssertTrue(summary.spoken.contains("No reported incidents"))
        XCTAssertFalse(summary.spoken.lowercased().contains("free"), "Never claims free flow")
    }

    func testOnlyIncidentsWithinTheRadiusCount() {
        let inside = AreaFixtures.incident("in", .major, bearing: 90, miles: 14.9)
        let outside = AreaFixtures.incident("out", .major, bearing: 90, miles: 15.1)
        XCTAssertEqual(summarize([inside, outside]).count, 1)
        XCTAssertEqual(summarize([outside]).level, .light)
        let ten = summarize([AreaFixtures.incident("mid", .major, bearing: 90, miles: 12)], radius: .ten)
        XCTAssertEqual(ten.count, 0, "12 miles is outside a 10 mile radius")
        XCTAssertEqual(summarize([AreaFixtures.incident("mid", .major, bearing: 90, miles: 12)], radius: .default).count, 1)
        XCTAssertEqual(ten.radius, .ten)
        XCTAssertEqual(ten.basisText, "No reported incidents within 10 mi")
    }

    func testAnIncidentExactlyAtTheRadiusCountsAndOneBitBeyondDoesNot() {
        let point = AreaFixtures.point(from: home, bearing: 0, meters: TrafficRadius.ten.meters)
        let incident = AreaFixtures.incident("edge", .major, at: [point])
        let distance = ActivityValidator.distance(home, point)
        let at = AreaTrafficSummarizer.summarize([incident], home: home, radius: .ten, radiusMeters: distance)
        XCTAssertEqual(at.count, 1, "Exactly at the radius")
        let beyond = AreaTrafficSummarizer.summarize([incident], home: home, radius: .ten, radiusMeters: distance.nextDown)
        XCTAssertEqual(beyond.count, 0)
    }

    func testUsesTheNearestPointOfALongIncident() {
        let far = AreaFixtures.point(from: home, bearing: 90, meters: 20 * mile)
        let near = AreaFixtures.point(from: home, bearing: 90, meters: 6 * mile)
        let line = AreaFixtures.incident("line", .moderate, at: [far, near])
        let summary = summarize([line])
        XCTAssertEqual(summary.count, 1)
        let nearby = summary.headline
        XCTAssertEqual(nearby?.nearestPoint, near)
        XCTAssertEqual(nearby?.distanceMeters ?? 0, 6 * mile, accuracy: 1)
        let beyond = AreaFixtures.incident("far-only", .moderate, at: [far, AreaFixtures.point(from: home, bearing: 90, meters: 18 * mile)])
        XCTAssertEqual(summarize([beyond]).count, 0, "Every point is outside")
    }

    func testDistanceIsRightAcrossTheAntimeridian() {
        let eastEdge = Fixtures.coordinate(0, 179.98)
        let incident = AreaFixtures.incident("across", .major, at: [Fixtures.coordinate(0, -179.98)])
        let summary = AreaTrafficSummarizer.summarize([incident], home: eastEdge, radius: .ten)
        XCTAssertEqual(summary.count, 1, "About 4.4 km away across the date line, not 40,000 km")
        XCTAssertEqual(summary.headline?.distanceMeters ?? 0, 4_448, accuracy: 20)
        let west = AreaTrafficSummarizer.summarize(
            [AreaFixtures.incident("w", .major, at: [Fixtures.coordinate(0, 179.98)])], home: Fixtures.coordinate(0, -179.98), radius: .ten
        )
        XCTAssertEqual(west.count, 1)
    }

    // MARK: Levels

    func testTheWorstMagnitudeAloneDecidesTheLevel() {
        let cases: [(TrafficMagnitude, TrafficLevel)] = [(.unknown, .light), (.minor, .light), (.moderate, .moderate), (.undefined, .moderate), (.major, .heavy)]
        for (magnitude, level) in cases {
            XCTAssertEqual(summarize([AreaFixtures.incident("i", magnitude, bearing: 90, miles: 5)]).level, level, "\(magnitude)")
        }
        let mixed = summarize([
            AreaFixtures.incident("a", .minor, bearing: 90, miles: 5),
            AreaFixtures.incident("b", .moderate, bearing: 90, miles: 6),
            AreaFixtures.incident("c", .unknown, bearing: 90, miles: 7)
        ])
        XCTAssertEqual(mixed.level, .moderate)
        XCTAssertEqual(mixed.count, 3)
    }

    func testCountsAndDelaysNeverRaiseALevel() {
        let many = (0..<60).map { AreaFixtures.incident("m\($0)", .minor, bearing: Double($0 * 6), miles: 2 + Double($0 % 10), delay: 3_000) }
        let summary = summarize(many)
        XCTAssertEqual(summary.count, 60)
        XCTAssertEqual(summary.level, .light, "Sixty minor incidents are still light: no count or delay-sum cutoffs")
    }

    func testAClosureIsYellowWithAClosureFlag() {
        let summary = summarize([AreaFixtures.incident("closed", .undefined, bearing: 180, miles: 8)])
        XCTAssertEqual(summary.level, .moderate)
        XCTAssertTrue(summary.hasClosure)
        XCTAssertTrue(summary.headline?.isClosure ?? false)
        XCTAssertTrue(summary.spoken.contains("Closure reported"))
    }

    func testAMajorIncidentOutranksAClosureButTheClosureStaysFlagged() {
        let summary = summarize([
            AreaFixtures.incident("closed", .undefined, bearing: 90, miles: 3),
            AreaFixtures.incident("major", .major, bearing: 90, miles: 9)
        ])
        XCTAssertEqual(summary.level, .heavy)
        XCTAssertTrue(summary.hasClosure)
        XCTAssertEqual(summary.headline?.id, "major")
    }

    // MARK: Headline

    func testHeadlineTiesGoToTheLargerDelayThenTheNearerIncident() {
        let bigDelay = AreaFixtures.incident("big", .major, bearing: 90, miles: 9, delay: 600)
        let smallDelay = AreaFixtures.incident("small", .major, bearing: 90, miles: 2, delay: 300)
        XCTAssertEqual(summarize([smallDelay, bigDelay]).headline?.id, "big")
        XCTAssertEqual(summarize([bigDelay, smallDelay]).headline?.id, "big")

        let near = AreaFixtures.incident("near", .major, bearing: 90, miles: 3, delay: 300)
        let far = AreaFixtures.incident("far", .major, bearing: 270, miles: 8, delay: 300)
        XCTAssertEqual(summarize([far, near]).headline?.id, "near")
        XCTAssertEqual(summarize([near, far]).headline?.id, "near")

        let worse = AreaFixtures.incident("worse", .major, bearing: 0, miles: 14, delay: 0)
        XCTAssertEqual(summarize([bigDelay, worse]).headline?.id, "big", "Equal magnitude: delay beats distance")
        let moderate = AreaFixtures.incident("moderate", .moderate, bearing: 0, miles: 1, delay: 3_000)
        XCTAssertEqual(summarize([moderate, smallDelay]).headline?.id, "small", "Magnitude comes before delay")
    }

    func testAClosureOutranksAModerateIncidentForTheHeadline() {
        let moderate = AreaFixtures.incident("slow", .moderate, bearing: 90, miles: 1, delay: 900)
        let closed = AreaFixtures.incident("closed", .undefined, bearing: 90, miles: 10)
        XCTAssertEqual(summarize([moderate, closed]).headline?.id, "closed")
        XCTAssertEqual(summarize([closed, moderate]).headline?.id, "closed")
        XCTAssertEqual(summarize([moderate, closed]).level, .moderate)
    }

    func testHeadlineTextShowsRoadStretchAndDelay() {
        let incident = AreaFixtures.incident(
            "jam", .major, at: [AreaFixtures.point(from: home, bearing: 0, meters: 5 * mile)],
            delay: 255, roads: ["I-80", "US-50", "SR-99"], from: "Exit 5", to: "Exit 9", description: "Stationary traffic"
        )
        let nearby = summarize([incident]).headline
        XCTAssertEqual(nearby?.title, "Stationary traffic")
        XCTAssertEqual(nearby?.roadText, "I-80, US-50")
        XCTAssertEqual(nearby?.stretchText, "Exit 5 to Exit 9")
        XCTAssertEqual(nearby?.delayText, "4 min delay")
        XCTAssertEqual(nearby?.detailText, "I-80, US-50 · Exit 5 to Exit 9 · 4 min delay")
        XCTAssertEqual(nearby?.distanceText, "5.0 mi from home")
        XCTAssertEqual(nearby?.level, .heavy)
        XCTAssertTrue(summarize([incident]).spoken.contains("Worst: I-80, US-50 · Exit 5 to Exit 9 · 4 min delay."))
    }

    func testHeadlineTextVariants() {
        func nearby(_ incident: TrafficIncident) -> NearbyIncident? { summarize([incident]).headline }
        let at = [AreaFixtures.point(from: home, bearing: 0, meters: 5 * mile)]
        XCTAssertEqual(nearby(AreaFixtures.incident("a", .minor, at: at, from: "Elm St"))?.stretchText, "from Elm St")
        XCTAssertEqual(nearby(AreaFixtures.incident("b", .minor, at: at, to: "Oak Ave"))?.stretchText, "to Oak Ave")
        XCTAssertNil(nearby(AreaFixtures.incident("c", .minor, at: at))?.stretchText)
        XCTAssertNil(nearby(AreaFixtures.incident("d", .minor, at: at, delay: 29))?.delayText, "Under half a minute is no delay")
        XCTAssertEqual(nearby(AreaFixtures.incident("e", .minor, at: at, delay: 30))?.delayText, "1 min delay")
        XCTAssertEqual(nearby(AreaFixtures.incident("f", .undefined, at: at, roads: ["SR-99"], category: .roadClosed))?.detailText, "SR-99 · Closure reported")
        let bare = nearby(AreaFixtures.incident("g", .minor, at: at, category: .accident))
        XCTAssertEqual(bare?.title, "Accident")
        XCTAssertEqual(bare?.detailText, "Accident", "Falls back to the title when TomTom sent nothing else")
        XCTAssertEqual(nearby(AreaFixtures.incident("h", .minor, at: at, description: "Slow traffic"))?.detailText, "Slow traffic")
    }

    func testCountWordingAndBasisLine() {
        let one = summarize([AreaFixtures.incident("a", .moderate, bearing: 0, miles: 5)])
        XCTAssertEqual(one.basisText, "Based on 1 reported incident within 15 mi")
        let three = summarize((0..<3).map { AreaFixtures.incident("x\($0)", .moderate, bearing: 0, miles: 5 + Double($0)) })
        XCTAssertEqual(three.basisText, "Based on the worst of 3 reported incidents within 15 mi")
        XCTAssertTrue(three.spoken.contains("3 reported incidents."))
        XCTAssertEqual(AreaTrafficSummary.attribution, "©TomTom")
    }

    func testSummaryRecordsItsHomeAndRadius() {
        let summary = summarize([], radius: .ten)
        XCTAssertEqual(summary.home, home)
        XCTAssertEqual(summary.radius, .ten)
    }

    func testTheSummaryKeepsEveryCountedIncidentInOrderWithItsDistanceFromHome() {
        let first = AreaFixtures.incident("first", .minor, bearing: 90, miles: 5)
        let outside = AreaFixtures.incident("outside", .major, bearing: 90, miles: 40)
        let second = AreaFixtures.incident("second", .moderate, bearing: 200, miles: 9)
        let summary = summarize([first, outside, second])
        XCTAssertEqual(summary.incidents.map(\.id), ["first", "second"])
        XCTAssertEqual(summary.count, summary.incidents.count)
        XCTAssertEqual(summary.incidents.first?.distanceMeters ?? 0, 5 * mile, accuracy: 1)
        XCTAssertEqual(summary.level, .moderate)
        XCTAssertEqual(summary.headline?.id, "second")
    }
}
