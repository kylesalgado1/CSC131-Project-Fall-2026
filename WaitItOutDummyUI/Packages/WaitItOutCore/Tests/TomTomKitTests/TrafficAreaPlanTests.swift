import Foundation
import XCTest
@testable import TomTomKit

final class TrafficAreaPlanTests: XCTestCase {
    private let mile = TrafficQuery.metersPerMile
    private let home = GeoCoordinate.clamped(latitude: 38.4088, longitude: -121.3716)

    private func plan(miles: Double, at center: GeoCoordinate? = nil) throws -> TrafficAreaPlan {
        try XCTUnwrap(TrafficAreaPlan(center: center ?? home, radiusMiles: miles), "\(miles) mi")
    }

    private let allowedMiles = Array(stride(from: 5, through: 50, by: 5))

    // MARK: Box counts and areas

    func testOneRequestUpToTwentyFiveMilesAndFourAboveAtTheSampleHome() throws {
        for miles in allowedMiles {
            let plan = try plan(miles: Double(miles))
            XCTAssertEqual(plan.requestCount, miles <= 25 ? 1 : 4, "\(miles) mi")
            XCTAssertEqual(plan.boxes.count, plan.boxesPerSide * plan.boxesPerSide, "\(miles) mi")
            XCTAssertEqual(plan.boxesPerSide, miles <= 25 ? 1 : 2, "\(miles) mi")
            XCTAssertEqual(plan.queries.count, plan.requestCount)
        }
    }

    func testEveryBoxStaysUnderTheAreaLimitAtEveryRadiusAndLatitude() throws {
        for latitude in [-60.0, -38.4, 0, 38.4088, 60, 80] {
            let center = try XCTUnwrap(GeoCoordinate(latitude: latitude, longitude: 10))
            for miles in allowedMiles {
                let plan = try plan(miles: Double(miles), at: center)
                for box in plan.boxes {
                    XCTAssertLessThanOrEqual(box.areaSquareKilometers, TrafficBoundingBox.maximumAreaSquareKilometers, "\(latitude) \(miles) mi")
                }
                XCTAssertTrue([1, 4].contains(plan.requestCount), "\(latitude) \(miles) mi: \(plan.requestCount)")
            }
        }
    }

    func testTheGridIsTheSmallestOneThatFitsTheAreaRule() throws {
        for miles in allowedMiles {
            let plan = try plan(miles: Double(miles))
            guard plan.boxesPerSide > 1 else {
                XCTAssertLessThanOrEqual(plan.coverage.areaSquareKilometers, TrafficBoundingBox.maximumAreaSquareKilometers)
                continue
            }
            // One box fewer per side would put a box over the limit: the tiles of a smaller grid are larger.
            let side = plan.boxesPerSide - 1
            let largerTile = plan.coverage.areaSquareKilometers / Double(side * side)
            XCTAssertGreaterThan(largerTile * 1.05, TrafficBoundingBox.maximumAreaSquareKilometers, "\(miles) mi")
        }
        // The thresholds come from the 9,000 km2 limit: a square of 29 mi is 9,000 km2 at any latitude (about),
        // so 25 mi fits and 30 mi does not.
        XCTAssertEqual(try plan(miles: 25).requestCount, 1)
        XCTAssertEqual(try plan(miles: 30).requestCount, 4)
        XCTAssertEqual(try plan(miles: 28).requestCount, 1)
        XCTAssertEqual(try plan(miles: 30).boxesPerSide, 2)
    }

    func testAHugeRadiusHasNoPlanRatherThanManyRequests() throws {
        XCTAssertNotNil(TrafficAreaPlan(center: home, radiusMiles: 59))
        XCTAssertNil(TrafficAreaPlan(center: home, radiusMeters: 1_000_000))
        XCTAssertLessThanOrEqual(TrafficAreaPlan.maximumBoxesPerSide * TrafficAreaPlan.maximumBoxesPerSide, 25)
    }

    func testUnusableRadiiAndPolarCentersHaveNoPlan() throws {
        for radius in [0, -1, .nan, .infinity, -.infinity] as [Double] {
            XCTAssertNil(TrafficAreaPlan(center: home, radiusMeters: radius), "\(radius)")
        }
        XCTAssertNil(TrafficAreaPlan(center: try XCTUnwrap(GeoCoordinate(latitude: 89, longitude: 0)), radiusMiles: 15))
        XCTAssertNil(TrafficAreaPlan(center: try XCTUnwrap(GeoCoordinate(latitude: -90, longitude: 0)), radiusMiles: 15))
    }

    // MARK: Coverage

    func testOneBoxPlanIsTheExistingSingleQuery() throws {
        for miles in [5.0, 10, 15, 20, 25] {
            let plan = try plan(miles: miles)
            XCTAssertEqual(plan.queries, [try XCTUnwrap(TrafficQuery(center: home, radiusMiles: miles))], "\(miles) mi")
            XCTAssertEqual(plan.boxes, [plan.coverage])
        }
        XCTAssertNil(TrafficQuery(center: home, radiusMiles: 30), "A single query still refuses a square over the limit")
    }

    func testTheBoxesTileTheCirclesSquareWithNoGapOrOverlap() throws {
        for miles in allowedMiles {
            let plan = try plan(miles: Double(miles))
            let side = plan.boxesPerSide
            let square = plan.coverage
            XCTAssertEqual(square, try XCTUnwrap(TrafficBoundingBox.enclosingSquare(around: home, radiusMeters: Double(miles) * mile)))
            // Exact edge equality at every seam, not merely close.
            for row in 0..<side {
                for column in 0..<side {
                    let box = plan.boxes[row * side + column]
                    if column + 1 < side { XCTAssertEqual(box.maxLongitude, plan.boxes[row * side + column + 1].minLongitude, "\(miles) mi seam east") }
                    if row + 1 < side { XCTAssertEqual(box.maxLatitude, plan.boxes[(row + 1) * side + column].minLatitude, "\(miles) mi seam north") }
                    XCTAssertLessThan(box.minLongitude, box.maxLongitude)
                    XCTAssertLessThan(box.minLatitude, box.maxLatitude)
                }
            }
            XCTAssertEqual(plan.boxes.first?.minLongitude, square.minLongitude)
            XCTAssertEqual(plan.boxes.first?.minLatitude, square.minLatitude)
            XCTAssertEqual(plan.boxes.last?.maxLongitude, square.maxLongitude)
            XCTAssertEqual(plan.boxes.last?.maxLatitude, square.maxLatitude)
            // The areas add up to the square's: nothing outside it and nothing counted twice.
            let total = plan.boxes.reduce(0) { $0 + $1.areaSquareKilometers }
            XCTAssertEqual(total, square.areaSquareKilometers, accuracy: square.areaSquareKilometers * 1e-9, "\(miles) mi")
        }
    }

    func testEveryPointOfTheCircleAndSeamsLiesInsideSomeBox() throws {
        for miles in allowedMiles {
            let plan = try plan(miles: Double(miles))
            func covered(_ point: GeoCoordinate) -> Bool {
                plan.boxes.contains { box in
                    (box.minLongitude...box.maxLongitude).contains(point.longitude)
                        && (box.minLatitude...box.maxLatitude).contains(point.latitude)
                }
            }
            // The circle's rim (a hair inside, so rounding at the square's own edge cannot matter) and a filled
            // grid of points inside the square, including the exact seams.
            for degrees in stride(from: 0.0, to: 360, by: 7.5) {
                let rim = Self.point(from: home, bearing: degrees, meters: Double(miles) * mile * 0.9999)
                XCTAssertTrue(covered(rim), "\(miles) mi at \(degrees)")
            }
            for step in 0...40 {
                for other in 0...40 {
                    let point = try XCTUnwrap(GeoCoordinate(
                        latitude: plan.coverage.minLatitude + (plan.coverage.maxLatitude - plan.coverage.minLatitude) * Double(step) / 40,
                        longitude: plan.coverage.minLongitude + (plan.coverage.maxLongitude - plan.coverage.minLongitude) * Double(other) / 40
                    ))
                    XCTAssertTrue(covered(point), "\(miles) mi grid \(step),\(other)")
                }
            }
            let latitudeMiddle = (plan.coverage.minLatitude + plan.coverage.maxLatitude) / 2
            let longitudeMiddle = (plan.coverage.minLongitude + plan.coverage.maxLongitude) / 2
            for seam in plan.boxes.map(\.maxLongitude) + plan.boxes.map(\.minLongitude) {
                XCTAssertTrue(covered(try XCTUnwrap(GeoCoordinate(latitude: latitudeMiddle, longitude: seam))), "\(miles) mi")
            }
            for seam in plan.boxes.map(\.maxLatitude) + plan.boxes.map(\.minLatitude) {
                XCTAssertTrue(covered(try XCTUnwrap(GeoCoordinate(latitude: seam, longitude: longitudeMiddle))), "\(miles) mi")
            }
        }
    }

    func testTheGridIsCutAtTheAntimeridianLikeTheSingleBox() throws {
        let edge = try XCTUnwrap(GeoCoordinate(latitude: 10, longitude: 179.9))
        let plan = try plan(miles: 40, at: edge)
        XCTAssertEqual(plan.coverage.maxLongitude, 180)
        XCTAssertEqual(plan.boxes.map(\.maxLongitude).max(), 180)
        XCTAssertTrue(plan.boxes.allSatisfy { $0.minLongitude >= -180 && $0.maxLongitude <= 180 })
        XCTAssertTrue(plan.boxes.allSatisfy { $0.areaSquareKilometers <= TrafficBoundingBox.maximumAreaSquareKilometers })
    }

    func testEachQueryCarriesItsOwnBoxInTheRequestURL() throws {
        let client = TomTomTrafficClient(transport: StubTransport([]))
        let plan = try plan(miles: 40)
        var bboxes: [String] = []
        for query in plan.queries {
            let url = try XCTUnwrap(client.urlRequest(for: query, key: try sampleKey())?.url)
            let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
            bboxes.append(try XCTUnwrap(items.first { $0.name == "bbox" }?.value))
            XCTAssertEqual(bboxes.last, query.boundingBox.parameterValue)
            XCTAssertEqual(query.center, home)
            XCTAssertEqual(query.radiusMeters, 40 * mile, accuracy: 1e-9)
        }
        XCTAssertEqual(Set(bboxes).count, 4, "Four different bboxes")
    }

    // MARK: Merging

    private func incident(_ id: String, _ magnitude: TrafficMagnitude = .minor, delay: TimeInterval = 0) throws -> TrafficIncident {
        TrafficIncident(
            id: id, magnitude: magnitude, category: .jam, delay: delay, lengthInMeters: nil, roads: [],
            from: nil, to: nil, eventDescription: nil, geometry: [home]
        )
    }

    func testMergeListsAnIncidentThatCrossesTwoBoxesOnce() throws {
        let crossing = try incident("crossing", .major, delay: 120)
        let sameAgain = try incident("crossing", .minor, delay: 5)
        let merged = TrafficIncident.merged([
            [try incident("a"), crossing],
            [sameAgain, try incident("b")],
            [try incident("a"), try incident("c")]
        ])
        XCTAssertEqual(merged.map(\.id), ["a", "crossing", "b", "c"], "First appearance wins, in the order the answers came")
        XCTAssertEqual(merged.first { $0.id == "crossing" }, crossing)
        XCTAssertEqual(TrafficIncident.merged([]), [])
        XCTAssertEqual(TrafficIncident.merged([[], []]), [])
        XCTAssertEqual(TrafficIncident.merged([[try incident("only")]]).map(\.id), ["only"])
    }

    func testMergeCapsTheCombinedListAtFiveHundredKeepingTheMostSeriousInOrder() throws {
        var first: [TrafficIncident] = []
        var second: [TrafficIncident] = []
        for index in 0..<400 {
            first.append(try incident("minor-\(index)", .minor))
        }
        for index in 0..<400 {
            second.append(try incident("moderate-\(index)", .moderate))
        }
        second.append(try incident("major-last", .major))
        let merged = TrafficIncident.merged([first, second])
        XCTAssertEqual(merged.count, TrafficIncident.maximumIncidents)
        XCTAssertTrue(merged.contains { $0.id == "major-last" })
        XCTAssertEqual(merged.filter { $0.magnitude == .moderate }.count, 400, "Every moderate one is kept")
        XCTAssertEqual(merged.filter { $0.magnitude == .minor }.count, 99, "The first minor ones fill what is left")
        XCTAssertEqual(merged.filter { $0.magnitude == .minor }.map(\.id), (0..<99).map { "minor-\($0)" })
        XCTAssertEqual(merged.last?.id, "major-last", "Kept incidents stay in listed order")
        // Duplicates do not count towards the cap.
        let duplicated = TrafficIncident.merged([first, first])
        XCTAssertEqual(duplicated.count, 400)
    }

    // MARK: Helpers

    /// The point `meters` from `origin` along `bearing` degrees clockwise from north (great circle).
    private static func point(from origin: GeoCoordinate, bearing: Double, meters: Double) -> GeoCoordinate {
        let angular = meters / 6_371_000.0
        let theta = bearing * .pi / 180
        let latitude1 = origin.latitude * .pi / 180
        let longitude1 = origin.longitude * .pi / 180
        let latitude2 = asin(sin(latitude1) * cos(angular) + cos(latitude1) * sin(angular) * cos(theta))
        let longitude2 = longitude1 + atan2(sin(theta) * sin(angular) * cos(latitude1), cos(angular) - sin(latitude1) * sin(latitude2))
        return GeoCoordinate.clamped(latitude: latitude2 * 180 / .pi, longitude: longitude2 * 180 / .pi)
    }
}
