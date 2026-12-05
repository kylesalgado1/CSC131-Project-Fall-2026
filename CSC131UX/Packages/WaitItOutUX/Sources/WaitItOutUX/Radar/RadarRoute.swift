import Foundation

/// The route measure of the Traffic Radar contract, section 3. It turns a route's points and
/// its driving distance into **route miles**: 0 at the first point, `totalMiles` at the last.
/// A position along the points is a fraction of the length this type measures over them, and a
/// fraction `f` is at route mile `f * totalMiles`, so every distance the radar shows is a
/// driving distance along the route and never a straight line.
///
/// Pure and valid by construction: at least two valid points, a measured length above zero,
/// and a positive, finite driving distance.
public struct RadarRoute: Equatable, Sendable {
    /// A point on the route together with its route mile.
    public struct Sample: Equatable, Sendable {
        /// The point.
        public let coordinate: GeoCoordinate
        /// The point's route mile.
        public let miles: Double

        /// A point and its route mile.
        public init(coordinate: GeoCoordinate, miles: Double) {
            self.coordinate = coordinate
            self.miles = miles
        }
    }

    /// Where a position falls on the route: the nearest route mile, and how far from the route
    /// the position is.
    public struct Snap: Equatable, Sendable {
        /// The route mile nearest the position.
        public let miles: Double
        /// Straight-line distance from the position to the route, in metres.
        public let distanceMeters: Double

        /// A route mile and the position's distance from it.
        public init(miles: Double, distanceMeters: Double) {
            self.miles = miles
            self.distanceMeters = distanceMeters
        }
    }

    /// Metres in one statute mile.
    public static let metersPerMile: Double = 1_609.344
    /// With a previous position, snapping first looks this far behind it.
    public static let snapBehindMiles: Double = 0.25
    /// With a previous position, snapping first looks this far ahead of it.
    public static let snapAheadMiles: Double = 2
    /// A point of that stretch is preferred only when it is this close to the position, in
    /// metres; otherwise the whole route is searched.
    public static let snapPreferenceMeters: Double = 150

    /// The valid points of the route, start to end.
    public let points: [GeoCoordinate]
    /// The driving distance the routing service reported.
    public let totalMiles: Double
    /// The length of `points` as this type measures it, in metres.
    public let measuredMeters: Double
    /// The route mile of every point: 0 for the first, `totalMiles` for the last.
    public let mileposts: [Double]

    /// Builds the measure. Points that are not valid coordinates are left out. `nil` when
    /// fewer than two valid points remain, when they all lie on one spot, or when `totalMiles`
    /// is not a positive, finite number.
    public init?(points: [GeoCoordinate], totalMiles: Double) {
        let valid = points.filter(\.isValid)
        guard valid.count >= 2, totalMiles.isFinite, totalMiles > 0 else { return nil }
        var cumulative: [Double] = [0]
        cumulative.reserveCapacity(valid.count)
        var length = 0.0
        for index in 1..<valid.count {
            length += valid[index - 1].distance(to: valid[index])
            cumulative.append(length)
        }
        guard length.isFinite, length > 0 else { return nil }
        self.init(
            measuredPoints: valid,
            mileposts: cumulative.map { $0 / length * totalMiles },
            measuredMeters: length,
            totalMiles: totalMiles
        )
    }

    /// The measure of a provider's route, or `nil` when its geometry cannot be measured.
    public init?(geometry: RouteGeometry) {
        self.init(points: geometry.points, totalMiles: geometry.distanceMiles)
    }

    /// Stores values that are already consistent. Internal: only the failable initialisers and
    /// the simulated drive's fixed routes use it.
    init(measuredPoints: [GeoCoordinate], mileposts: [Double], measuredMeters: Double, totalMiles: Double) {
        self.points = measuredPoints
        self.mileposts = mileposts
        self.measuredMeters = measuredMeters
        self.totalMiles = totalMiles
    }

    // MARK: Positions

    /// A route mile kept on the route: below 0 reads 0, past the end reads `totalMiles`, and a
    /// value that is not a number reads 0.
    public func clamped(_ mile: Double) -> Double {
        guard !mile.isNaN else { return 0 }
        return min(max(mile, 0), totalMiles)
    }

    /// The point at a route mile, interpolated along the segment it falls on. Miles off the
    /// route read its nearer end.
    public func coordinate(atMile mile: Double) -> GeoCoordinate {
        let target = clamped(mile)
        return interpolated(onSegment: segmentIndex(containing: target), atMile: target)
    }

    /// The route's direction at a route mile in degrees clockwise from north: the bearing from
    /// the point at `mile` to the route point `lookAheadMiles` further on. Where that gives no
    /// direction (the end of the route, or two points on one spot) it is the bearing to the
    /// next point that differs, and failing that the bearing of the stretch just driven. `nil`
    /// only when no direction exists at all.
    public func bearing(atMile mile: Double, lookAheadMiles: Double) -> Double? {
        let here = clamped(mile)
        let origin = coordinate(atMile: here)
        let lookAhead = lookAheadMiles.isFinite ? max(0, lookAheadMiles) : 0
        if lookAhead > 0, here < totalMiles,
           let ahead = RouteHeading.bearing(from: origin, to: coordinate(atMile: min(totalMiles, here + lookAhead))) {
            return ahead
        }
        let index = segmentIndex(containing: here)
        for next in (index + 1)..<points.count where mileposts[next] > here {
            if let forward = RouteHeading.bearing(from: origin, to: points[next]) {
                return forward
            }
        }
        for previous in stride(from: min(index + 1, points.count - 1), through: 0, by: -1) where mileposts[previous] < here {
            if let backward = RouteHeading.bearing(from: points[previous], to: origin) {
                return backward
            }
        }
        return nil
    }

    /// The route between two route miles, in order: the point exactly at `startMile`, every
    /// route point strictly between the two, and the point exactly at `endMile`. Both miles
    /// are kept on the route first. One sample when they coincide; empty when the end lies
    /// before the start.
    public func points(fromMile startMile: Double, toMile endMile: Double) -> [Sample] {
        let start = clamped(startMile)
        let end = clamped(endMile)
        guard start <= end else { return [] }
        var samples = [Sample(coordinate: coordinate(atMile: start), miles: start)]
        guard start < end else { return samples }
        var index = segmentIndex(containing: start) + 1
        while index < points.count, mileposts[index] < end {
            if mileposts[index] > start {
                samples.append(Sample(coordinate: points[index], miles: mileposts[index]))
            }
            index += 1
        }
        samples.append(Sample(coordinate: coordinate(atMile: end), miles: end))
        return samples
    }

    // MARK: Server offsets

    /// The route mile of an offset the server measured in metres along the points it sent:
    /// `offsetMeters / lengthMeters * totalMiles`, kept on the route. `nil` when either number
    /// is not finite or the server's length is not above zero.
    public func routeMiles(ofMeters offsetMeters: Double, lengthMeters: Double) -> Double? {
        guard offsetMeters.isFinite, lengthMeters.isFinite, lengthMeters > 0 else { return nil }
        return clamped(offsetMeters / lengthMeters * totalMiles)
    }

    // MARK: Snapping

    /// The route mile closest to a position, and the position's distance from the route.
    ///
    /// With a previous route mile, the stretch from `snapBehindMiles` behind it to
    /// `snapAheadMiles` ahead of it is preferred whenever it has a point within
    /// `snapPreferenceMeters` of the position, so a route that crosses itself or doubles back
    /// does not make the vehicle jump to the other pass. Otherwise, and without a previous
    /// mile, the whole route is searched. `nil` for a position that is not a valid coordinate.
    public func snap(_ coordinate: GeoCoordinate, near previousMiles: Double? = nil) -> Snap? {
        guard coordinate.isValid else { return nil }
        if let previousMiles, previousMiles.isFinite {
            let low = clamped(previousMiles - Self.snapBehindMiles)
            let high = clamped(previousMiles + Self.snapAheadMiles)
            let preferred = nearest(to: coordinate, fromMile: low, toMile: high)
            if preferred.distanceMeters <= Self.snapPreferenceMeters {
                return preferred
            }
        }
        return nearest(to: coordinate, fromMile: 0, toMile: totalMiles)
    }

    /// The closest point of the stretch between two route miles. Works in a flat frame centred
    /// on the position, which is exact enough at the distances that matter here, and reports
    /// the great-circle distance to the point it chose. The first of several equally close
    /// points wins.
    private func nearest(to coordinate: GeoCoordinate, fromMile low: Double, toMile high: Double) -> Snap {
        let metersPerDegree = 6_371_008.8 * Double.pi / 180
        let eastScale = cos(coordinate.latitude * .pi / 180) * metersPerDegree
        func flat(_ point: GeoCoordinate) -> (x: Double, y: Double) {
            (
                MapCameraFit.longitudeDifference(from: coordinate.longitude, to: point.longitude) * eastScale,
                (point.latitude - coordinate.latitude) * metersPerDegree
            )
        }

        var bestMiles = low
        var bestDistance = Double.infinity
        for index in 0..<(points.count - 1) {
            let startMile = mileposts[index]
            let endMile = mileposts[index + 1]
            guard endMile >= low, startMile <= high else { continue }
            let span = endMile - startMile
            let lowest = span > 0 ? max(0, (low - startMile) / span) : 0
            let highest = span > 0 ? min(1, (high - startMile) / span) : 0
            let start = flat(points[index])
            let end = flat(points[index + 1])
            let deltaX = end.x - start.x
            let deltaY = end.y - start.y
            let lengthSquared = deltaX * deltaX + deltaY * deltaY
            // The position is the frame's origin, so its projection onto the segment is this.
            let projected = lengthSquared > 0 ? -(start.x * deltaX + start.y * deltaY) / lengthSquared : 0
            let fraction = min(max(projected, lowest), highest)
            let distance = ((start.x + deltaX * fraction) * (start.x + deltaX * fraction)
                + (start.y + deltaY * fraction) * (start.y + deltaY * fraction)).squareRoot()
            if distance < bestDistance {
                bestDistance = distance
                bestMiles = startMile + span * fraction
            }
        }
        let miles = clamped(bestMiles)
        return Snap(miles: miles, distanceMeters: coordinate.distance(to: self.coordinate(atMile: miles)))
    }

    // MARK: Segments

    /// The index of the segment a route mile falls on: the last point at or before the mile,
    /// and never the final point, so the segment always has an end.
    private func segmentIndex(containing mile: Double) -> Int {
        var low = 0
        var high = mileposts.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if mileposts[middle] <= mile {
                low = middle
            } else {
                high = middle - 1
            }
        }
        return min(low, mileposts.count - 2)
    }

    /// The point at a route mile on one segment. The segment's own ends are returned as they
    /// are, and longitude takes the short way around the 180th meridian.
    private func interpolated(onSegment index: Int, atMile mile: Double) -> GeoCoordinate {
        let start = points[index]
        let end = points[index + 1]
        let span = mileposts[index + 1] - mileposts[index]
        let fraction = span > 0 ? (mile - mileposts[index]) / span : 0
        if fraction <= 0 { return start }
        if fraction >= 1 { return end }
        let longitudeStep = MapCameraFit.longitudeDifference(from: start.longitude, to: end.longitude)
        return GeoCoordinate(
            latitude: start.latitude + (end.latitude - start.latitude) * fraction,
            longitude: MapCameraFit.normalized(start.longitude + longitudeStep * fraction)
        )
    }
}
