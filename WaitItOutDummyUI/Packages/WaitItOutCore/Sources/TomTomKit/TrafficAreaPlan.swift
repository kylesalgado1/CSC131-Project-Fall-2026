import Foundation

/// How one circle around a place is covered by Incident Details requests. One request may cover at most
/// `TrafficBoundingBox.maximumAreaSquareKilometers`, and the circle's bounding square grows with the
/// square of the radius, so a large circle is covered by an n by n grid of equal boxes, with n the
/// smallest count that brings every box under the limit (1 while the whole square fits). Pure: the
/// requests themselves are made by the caller, one at a time.
public struct TrafficAreaPlan: Hashable, Sendable {
    /// The most boxes along one side this package will plan; a circle that would need more has no plan.
    public static let maximumBoxesPerSide = 5

    public let center: GeoCoordinate
    public let radiusMeters: Double
    /// The circle's bounding square, which the boxes tile exactly.
    public let coverage: TrafficBoundingBox
    /// n, so `boxes.count` is n squared.
    public let boxesPerSide: Int
    /// Row by row from the south-west corner. Neighboring boxes share the edge value they were cut at
    /// (the same number, never two roundings of it), so the grid has no gap at a seam.
    public let boxes: [TrafficBoundingBox]

    /// Nil when the radius is not finite and above zero, the center is too near a pole (see
    /// `TrafficBoundingBox.enclosingSquare`), or no grid up to `maximumBoxesPerSide` per side gets every
    /// box under the area limit.
    public init?(center: GeoCoordinate, radiusMeters: Double) {
        guard let square = TrafficBoundingBox.enclosingSquare(around: center, radiusMeters: radiusMeters) else { return nil }
        for side in 1...Self.maximumBoxesPerSide {
            let boxes = Self.grid(of: square, side: side)
            if boxes.allSatisfy({ $0.areaSquareKilometers <= TrafficBoundingBox.maximumAreaSquareKilometers }) {
                self.center = center
                self.radiusMeters = radiusMeters
                coverage = square
                boxesPerSide = side
                self.boxes = boxes
                return
            }
        }
        return nil
    }

    public init?(center: GeoCoordinate, radiusMiles: Double) {
        self.init(center: center, radiusMeters: radiusMiles * TrafficQuery.metersPerMile)
    }

    /// How many requests one refresh of this circle costs.
    public var requestCount: Int { boxes.count }

    /// One query per box, in `boxes` order. With one box it equals `TrafficQuery(center:radiusMeters:)`.
    public var queries: [TrafficQuery] {
        boxes.map { TrafficQuery(center: center, radiusMeters: radiusMeters, boundingBox: $0) }
    }

    private static func grid(of square: TrafficBoundingBox, side: Int) -> [TrafficBoundingBox] {
        let longitudes = edges(from: square.minLongitude, to: square.maxLongitude, count: side)
        let latitudes = edges(from: square.minLatitude, to: square.maxLatitude, count: side)
        var boxes: [TrafficBoundingBox] = []
        for row in 0..<side {
            for column in 0..<side {
                boxes.append(TrafficBoundingBox(
                    minLongitude: longitudes[column],
                    minLatitude: latitudes[row],
                    maxLongitude: longitudes[column + 1],
                    maxLatitude: latitudes[row + 1]
                ))
            }
        }
        return boxes
    }

    /// `count + 1` edge values from `start` to `end`, evenly spaced, the first and last exactly the inputs.
    private static func edges(from start: Double, to end: Double, count: Int) -> [Double] {
        (0...count).map { index in
            if index == 0 { return start }
            if index == count { return end }
            return start + (end - start) * Double(index) / Double(count)
        }
    }
}

extension TrafficIncident {
    /// The incidents of several answers as one list: a repeated id keeps its first appearance (an incident
    /// that crosses two boxes is listed by both), in the order the answers came, and beyond
    /// `maximumIncidents` the most serious are kept, in listed order, by the same rule as a single answer.
    public static func merged(_ answers: [[TrafficIncident]]) -> [TrafficIncident] {
        var seen = Set<String>()
        var incidents: [TrafficIncident] = []
        for incident in answers.joined() where seen.insert(incident.id).inserted {
            incidents.append(incident)
        }
        return cappedToMaximum(incidents)
    }

    /// Keeps at most `maximumIncidents`: the most serious, ties by listed order, then back in listed order.
    static func cappedToMaximum(_ incidents: [TrafficIncident]) -> [TrafficIncident] {
        guard incidents.count > maximumIncidents else { return incidents }
        let kept = incidents.enumerated()
            .sorted { lhs, rhs in
                let left = lhs.element.magnitude.severityRank
                let right = rhs.element.magnitude.severityRank
                return left != right ? left > right : lhs.offset < rhs.offset
            }
            .prefix(maximumIncidents)
            .map(\.offset)
            .sorted()
        return kept.map { incidents[$0] }
    }
}
