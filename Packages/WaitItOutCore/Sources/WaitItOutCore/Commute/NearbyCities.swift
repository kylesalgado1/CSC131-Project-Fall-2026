import Foundation
import TomTomKit

// TomTom has no request that returns "the cities near here". The app asks Reverse Geocode (which answers
// with at most one municipality) about home and about eight points on a ring around home, then ranks what
// came back. Everything here is pure; `WaitItOutModel+CityDiscovery` runs the requests.

/// One of the eight points on the ring around home that Reverse Geocode is asked about.
public struct CityProbe: Hashable, Sendable {
    public let direction: CompassSector
    public let point: GeoCoordinate

    public init(direction: CompassSector, point: GeoCoordinate) {
        self.direction = direction
        self.point = point
    }
}

public enum CityProbeRing {
    /// The ring sits at this share of the traffic radius, so 10 mi asks about points 6 mi out and 15 mi
    /// about points 9 mi out: inside the radius, where the traffic answer covers them.
    public static let radiusFraction = 0.6
    /// How far from each point TomTom may look for a municipality: about 4 km, so a point in open land still
    /// reaches a nearby town but not a far one.
    public static let searchRadiusMeters = TomTomReverseGeocodeClient.defaultRadiusMeters

    static let earthRadius = 6_371_000.0

    /// The ring distance from home in meters.
    public static func ringMeters(for radius: TrafficRadius) -> Double {
        radius.meters * radiusFraction
    }

    /// Eight points, north first and clockwise, each `ringMeters(for:)` from `home` along its compass bearing
    /// on the sphere. One degree of longitude covers less ground away from the equator, and the great-circle
    /// step accounts for that (a point 9 mi east of a home at 38 degrees north is about 0.17 degrees of
    /// longitude away, not 0.13). Longitudes wrap at the antimeridian.
    public static func probes(around home: GeoCoordinate, radius: TrafficRadius) -> [CityProbe] {
        let meters = ringMeters(for: radius)
        return CompassSector.allCases.map { direction in
            CityProbe(direction: direction, point: point(from: home, bearing: direction.centerBearing, meters: meters))
        }
    }

    /// The point `meters` from `origin` along `bearing` degrees clockwise from north (great circle).
    static func point(from origin: GeoCoordinate, bearing: Double, meters: Double) -> GeoCoordinate {
        let angular = meters / earthRadius
        let theta = bearing * .pi / 180
        let latitude1 = origin.latitude * .pi / 180
        let longitude1 = origin.longitude * .pi / 180
        let latitude2 = asin(sin(latitude1) * cos(angular) + cos(latitude1) * sin(angular) * cos(theta))
        let longitude2 = longitude1 + atan2(
            sin(theta) * sin(angular) * cos(latitude1),
            cos(angular) - sin(latitude1) * sin(latitude2)
        )
        var longitude = longitude2 * 180 / .pi
        while longitude > 180 { longitude -= 360 }
        while longitude < -180 { longitude += 360 }
        return .clamped(latitude: latitude2 * 180 / .pi, longitude: longitude)
    }
}

/// What one probe found: a municipality, or nothing.
public struct CityProbeHit: Hashable, Sendable {
    public let probe: CityProbe
    public let municipality: Municipality?

    public init(probe: CityProbe, municipality: Municipality?) {
        self.probe = probe
        self.municipality = municipality
    }
}

/// Everything discovery learned for one (home, radius): home's own municipality and the eight probes.
/// Kept in memory only, under that (home, radius) key.
public struct CityDiscoveryResult: Hashable, Sendable {
    /// What the probe at home itself found. That municipality is never listed as a nearby city.
    public let homeMunicipality: Municipality?
    public let hits: [CityProbeHit]

    public init(homeMunicipality: Municipality?, hits: [CityProbeHit]) {
        self.homeMunicipality = homeMunicipality
        self.hits = hits
    }
}

/// A named city chosen for a row. `reference` is TomTom's `position` for it when that is a valid coordinate
/// within the traffic radius of home, otherwise the point that was probed. It is a reference point for
/// distances, never described as the city's exact centre.
public struct NearbyCity: Hashable, Sendable {
    public let municipality: Municipality
    public let reference: GeoCoordinate
    /// The compass direction of `reference` from home.
    public let direction: CompassSector
    public let distanceMeters: Double

    public init(municipality: Municipality, reference: GeoCoordinate, direction: CompassSector, distanceMeters: Double) {
        self.municipality = municipality
        self.reference = reference
        self.direction = direction
        self.distanceMeters = distanceMeters
    }
}

/// A row with no city name: just a direction from home, with the probe point as its reference.
public struct DirectionArea: Hashable, Sendable {
    public let direction: CompassSector
    public let reference: GeoCoordinate
    public let distanceMeters: Double

    public init(direction: CompassSector, reference: GeoCoordinate, distanceMeters: Double) {
        self.direction = direction
        self.reference = reference
        self.distanceMeters = distanceMeters
    }
}

/// The three places the tile lists: the nearest named cities first, nearest first, then compass
/// directions for every slot no city filled.
public struct CitySelection: Hashable, Sendable {
    public let cities: [NearbyCity]
    public let directions: [DirectionArea]

    public init(cities: [NearbyCity], directions: [DirectionArea]) {
        self.cities = cities
        self.directions = directions
    }

    /// How many compass rows stand in for a city that was not found.
    public var missingCityCount: Int { directions.count }
}

public enum NearbyCitySelector {
    /// Rows on the tile.
    public static let maximumRows = 3

    /// Picks the rows. A `nil` result (discovery failed, or has not finished) gives compass rows only.
    ///
    /// Candidates are the municipalities the probes found, minus home's own municipality. Two results with
    /// the same name, state, and country are one city, kept at its nearer reference point. Cities rank by
    /// straight-line distance from home to the reference point, in whole meters (ties by name), and the
    /// nearest three stay.
    /// Each remaining slot gets a compass direction: the free direction farthest around the compass from
    /// the ones already used, the earlier in compass order on a tie, so the rows spread out.
    public static func select(
        _ result: CityDiscoveryResult?,
        home: GeoCoordinate,
        radius: TrafficRadius
    ) -> CitySelection {
        let cities = result.map { rankedCities($0, home: home, radius: radius) } ?? []
        let probes = CityProbeRing.probes(around: home, radius: radius)
        var used = Set(cities.map(\.direction))
        var directions: [DirectionArea] = []
        while cities.count + directions.count < maximumRows {
            guard let direction = freeDirection(avoiding: used) else { break }
            used.insert(direction)
            if let probe = probes.first(where: { $0.direction == direction }) {
                directions.append(DirectionArea(
                    direction: direction,
                    reference: probe.point,
                    distanceMeters: ActivityValidator.distance(home, probe.point)
                ))
            }
        }
        directions.sort { $0.direction.rawValue < $1.direction.rawValue }
        return CitySelection(cities: cities, directions: directions)
    }

    static func rankedCities(_ result: CityDiscoveryResult, home: GeoCoordinate, radius: TrafficRadius) -> [NearbyCity] {
        var nearestByIdentity: [String: NearbyCity] = [:]
        for hit in result.hits {
            guard let municipality = hit.municipality, municipality.identity != result.homeMunicipality?.identity else { continue }
            let reference = referencePoint(for: municipality, probe: hit.probe, home: home, radius: radius)
            let candidate = NearbyCity(
                municipality: municipality,
                reference: reference,
                direction: CompassSector(bearing: AreaTrafficSummarizer.bearing(from: home, to: reference)) ?? .north,
                distanceMeters: ActivityValidator.distance(home, reference)
            )
            if let existing = nearestByIdentity[municipality.identity], existing.distanceMeters <= candidate.distanceMeters { continue }
            nearestByIdentity[municipality.identity] = candidate
        }
        // Whole meters, so distances equal for the person (and differing only by rounding noise) tie by name.
        let ranked = nearestByIdentity.values.sorted { lhs, rhs in
            let left = lhs.distanceMeters.rounded()
            let right = rhs.distanceMeters.rounded()
            if left != right { return left < right }
            return lhs.municipality.identity < rhs.municipality.identity
        }
        return Array(ranked.prefix(maximumRows))
    }

    /// TomTom's `position` when it is a valid coordinate within the radius of home; the probed point otherwise.
    static func referencePoint(for municipality: Municipality, probe: CityProbe, home: GeoCoordinate, radius: TrafficRadius) -> GeoCoordinate {
        guard let position = municipality.position, ActivityValidator.distance(home, position) <= radius.meters else {
            return probe.point
        }
        return position
    }

    /// The compass direction not in `used` that is farthest from all of `used` (its smallest angular gap is the
    /// largest); the first in compass order wins a tie. With nothing used, north.
    static func freeDirection(avoiding used: Set<CompassSector>) -> CompassSector? {
        var best: (direction: CompassSector, gap: Int)?
        for direction in CompassSector.allCases where !used.contains(direction) {
            let gap = used.map { angularGap(direction, $0) }.min() ?? Int.max
            if best.map({ gap > $0.gap }) ?? true {
                best = (direction, gap)
            }
        }
        return best?.direction
    }

    /// Steps around the eight-point compass, 0 to 4.
    private static func angularGap(_ first: CompassSector, _ second: CompassSector) -> Int {
        let difference = abs(first.rawValue - second.rawValue)
        return min(difference, 8 - difference)
    }
}
