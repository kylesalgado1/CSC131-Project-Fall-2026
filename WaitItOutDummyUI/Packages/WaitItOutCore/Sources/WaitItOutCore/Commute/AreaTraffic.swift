import Foundation
import TomTomKit

/// How far around home the traffic tile looks: a whole number of miles from 5 to 50 in steps of 5, nothing
/// in between. Stored as that one integer, so a saved 10 or 15 from the earlier two-value setting still loads.
public struct TrafficRadius: Hashable, Comparable, Codable, Identifiable, Sendable {
    public static let minimumMiles = 5
    public static let maximumMiles = 50
    public static let stepMiles = 5

    public static let minimum = TrafficRadius(validMiles: minimumMiles)
    public static let maximum = TrafficRadius(validMiles: maximumMiles)
    public static let `default` = TrafficRadius(validMiles: 15)

    /// Every allowed radius, smallest first: 5, 10, ... 50.
    public static let allowed: [TrafficRadius] = stride(from: minimumMiles, through: maximumMiles, by: stepMiles)
        .map { TrafficRadius(validMiles: $0) }

    /// What a `Slider` over the radius takes: `sliderRange` with `sliderStep`.
    public static let sliderRange = Double(minimumMiles)...Double(maximumMiles)
    public static let sliderStep = Double(stepMiles)

    public let miles: Int

    /// Nil unless `miles` is one of `allowed`.
    public init?(miles: Int) {
        guard (Self.minimumMiles...Self.maximumMiles).contains(miles),
              (miles - Self.minimumMiles).isMultiple(of: Self.stepMiles) else { return nil }
        self.miles = miles
    }

    /// The allowed radius nearest a slider position, so a position the slider reports a hair off a step still
    /// lands on it; anything outside the range is clamped, and a value that is not finite is the default.
    public init(sliderValue: Double) {
        guard sliderValue.isFinite else {
            self = .default
            return
        }
        let steps = ((min(max(sliderValue, Double(Self.minimumMiles)), Double(Self.maximumMiles)) - Double(Self.minimumMiles))
            / Double(Self.stepMiles)).rounded()
        self.init(validMiles: Self.minimumMiles + Int(steps) * Self.stepMiles)
    }

    private init(validMiles: Int) {
        miles = validMiles
    }

    /// An integer that is not an allowed radius throws, so a stored value that is not offered is rejected
    /// where it is read (`Preferences` then keeps its default).
    public init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer().decode(Int.self)
        guard let radius = TrafficRadius(miles: value) else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Not an offered radius: \(value) miles.")
            )
        }
        self = radius
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(miles)
    }

    public static func < (lhs: TrafficRadius, rhs: TrafficRadius) -> Bool { lhs.miles < rhs.miles }

    public var id: Int { miles }
    public var meters: Double { Double(miles) * TrafficQuery.metersPerMile }
    public var sliderValue: Double { Double(miles) }

    /// "15 mi"
    public var title: String { "\(miles) mi" }
    /// "15 miles"
    public var spokenTitle: String { "\(miles) miles" }
}

extension TrafficRadius {
    /// How many Incident Details requests one refresh of this radius around `home` costs; 0 when the area
    /// cannot be asked about at all (too near a pole).
    public func incidentRequestCount(near home: GeoCoordinate) -> Int {
        TrafficAreaPlan(center: home, radiusMeters: meters)?.requestCount ?? 0
    }

    /// The largest allowed radius that one request still covers around `home`; nil when even the smallest
    /// needs more.
    public static func largestSingleRequest(near home: GeoCoordinate) -> TrafficRadius? {
        allowed.last { $0.incidentRequestCount(near: home) == 1 }
    }

    /// "Above 25 mi this uses 4 TomTom requests per refresh." for a radius that needs more than one request;
    /// nil for one request (or none), where there is nothing to warn about. The 25 and the 4 both come from
    /// the area rule, not from numbers written here.
    public func costNote(near home: GeoCoordinate) -> String? {
        let count = incidentRequestCount(near: home)
        guard count > 1 else { return nil }
        guard let single = Self.largestSingleRequest(near: home) else {
            return "This uses \(count) TomTom requests per refresh."
        }
        return "Above \(single.title) this uses \(count) TomTom requests per refresh."
    }
}

extension TrafficLevel {
    /// The level one incident stands for, by this app's own rule: no or minor delay is light,
    /// moderate is moderate, major is heavy, and a closure or undefined delay is moderate (the closure
    /// itself is flagged separately). Not TomTom's classification.
    public init(magnitude: TrafficMagnitude) {
        switch magnitude {
        case .unknown, .minor: self = .light
        case .moderate, .undefined: self = .moderate
        case .major: self = .heavy
        }
    }
}

/// One of eight 45-degree directions from home, centered on the compass points.
public enum CompassSector: Int, CaseIterable, Hashable, Sendable {
    case north, northEast, east, southEast, south, southWest, west, northWest

    /// The eight edges from 22.5 to 337.5 degrees, 45 apart.
    private static let edgeBearings: [Double] = (0..<8).map { 22.5 + 45 * Double($0) }

    /// The sector holding a bearing in degrees clockwise from north (any finite value; 360 is north).
    /// A bearing exactly on an edge (22.5, 67.5, ...) belongs to the sector clockwise of the edge, so
    /// 22.5 is northeast and 337.5 is north. Nil for a bearing that is not finite.
    public init?(bearing: Double) {
        guard bearing.isFinite else { return nil }
        var degrees = bearing.truncatingRemainder(dividingBy: 360)
        if degrees < 0 { degrees += 360 }
        // Compared against the edges themselves (exact in binary), so no rounding can move a bearing
        // that is just under an edge across it.
        let edgesAtOrBefore = Self.edgeBearings.filter { $0 <= degrees }.count
        self.init(rawValue: edgesAtOrBefore % 8)
    }

    /// The compass point at the middle of the sector, in degrees.
    public var centerBearing: Double { Double(rawValue) * 45 }

    /// "Northeast"
    public var title: String {
        switch self {
        case .north: return "North"
        case .northEast: return "Northeast"
        case .east: return "East"
        case .southEast: return "Southeast"
        case .south: return "South"
        case .southWest: return "Southwest"
        case .west: return "West"
        case .northWest: return "Northwest"
        }
    }

    /// "NE"
    public var abbreviation: String {
        switch self {
        case .north: return "N"
        case .northEast: return "NE"
        case .east: return "E"
        case .southEast: return "SE"
        case .south: return "S"
        case .southWest: return "SW"
        case .west: return "W"
        case .northWest: return "NW"
        }
    }
}

/// An incident inside the radius, with where it is. `distanceMeters` and `nearestPoint` are the nearest of
/// its geometry points to home.
public struct NearbyIncident: Identifiable, Hashable, Sendable {
    public let incident: TrafficIncident
    public let distanceMeters: Double
    public let nearestPoint: GeoCoordinate

    public init(incident: TrafficIncident, distanceMeters: Double, nearestPoint: GeoCoordinate) {
        self.incident = incident
        self.distanceMeters = distanceMeters
        self.nearestPoint = nearestPoint
    }

    public var id: String { incident.id }
    public var level: TrafficLevel { TrafficLevel(magnitude: incident.magnitude) }
    public var isClosure: Bool { incident.isClosure }

    /// "Stationary traffic", or the category when TomTom sent no description.
    public var title: String { incident.eventDescription ?? incident.category.title }

    /// "I-80", or "I-80, US-50"; nil without a road.
    public var roadText: String? {
        incident.roads.isEmpty ? nil : incident.roads.prefix(2).joined(separator: ", ")
    }

    /// "Exit 5 to Exit 9", "from Exit 5", or "to Exit 9"; nil with neither.
    public var stretchText: String? {
        switch (incident.from, incident.to) {
        case (let from?, let to?): return "\(from) to \(to)"
        case (let from?, nil): return "from \(from)"
        case (nil, let to?): return "to \(to)"
        case (nil, nil): return nil
        }
    }

    /// "4 min delay"; nil under half a minute (closures carry none).
    public var delayText: String? {
        guard incident.delay >= 30 else { return nil }
        return "\(max(1, Int((incident.delay / 60).rounded()))) min delay"
    }

    /// "7.2 mi from home"
    public var distanceText: String {
        "\(Fmt.distance(meters: Int(distanceMeters.rounded()))) from home"
    }

    /// The headline detail line: road, stretch, then the closure note or the delay, joined by " · ";
    /// the title when TomTom sent none of them.
    public var detailText: String {
        var parts: [String] = []
        if let roadText { parts.append(roadText) }
        if let stretchText { parts.append(stretchText) }
        if isClosure {
            parts.append("Closure reported")
        } else if let delayText {
            parts.append(delayText)
        }
        return parts.isEmpty ? title : parts.joined(separator: " · ")
    }
}

/// What the traffic tile shows for the whole radius. The three city rows are derived from `incidents`, so the
/// rows can never disagree with the headline: every row's level is at most `level`, and an incident a row
/// names is one of the `count` incidents counted here. Kept in memory only.
public struct AreaTrafficSummary: Hashable, Sendable {
    public static let attribution = "©TomTom"

    public let home: GeoCoordinate
    public let radius: TrafficRadius
    /// The worst level in the whole radius.
    public let level: TrafficLevel
    public let hasClosure: Bool
    /// Incidents inside the radius.
    public let count: Int
    /// The worst incident in the radius (worst magnitude, then larger delay, then nearer).
    public let headline: NearbyIncident?
    /// Every incident inside the radius, in the order TomTom listed them.
    public let incidents: [NearbyIncident]

    public init(
        home: GeoCoordinate,
        radius: TrafficRadius,
        level: TrafficLevel,
        hasClosure: Bool,
        count: Int,
        headline: NearbyIncident?,
        incidents: [NearbyIncident]
    ) {
        self.home = home
        self.radius = radius
        self.level = level
        self.hasClosure = hasClosure
        self.count = count
        self.headline = headline
        self.incidents = incidents
    }

    /// The one line saying what the level is based on:
    /// "No reported incidents within 15 mi" or "Based on the worst of 3 reported incidents within 15 mi".
    public var basisText: String {
        switch count {
        case 0: return "No reported incidents within \(radius.title)"
        case 1: return "Based on 1 reported incident within \(radius.title)"
        default: return "Based on the worst of \(count) reported incidents within \(radius.title)"
        }
    }

    /// For VoiceOver.
    public var spoken: String {
        var text = "Traffic within \(radius.spokenTitle) of home: \(level.spoken.lowercased()). "
        text += count == 0 ? "No reported incidents." : "\(count) reported \(count == 1 ? "incident" : "incidents")."
        if hasClosure { text += " Closure reported." }
        if let headline { text += " Worst: \(headline.detailText)." }
        return text
    }
}

/// Turns TomTom's incident list into the traffic tile's numbers, as pure functions. Our own rule, never
/// TomTom's: an incident counts when its nearest geometry point is within the radius, and the level of the
/// whole radius is decided by the worst incident magnitude alone (see `TrafficLevel.init(magnitude:)`). No
/// counts or delay sums. `CityTrafficSummarizer` applies the same rule to the area around one city.
public enum AreaTrafficSummarizer {
    public static func summarize(_ incidents: [TrafficIncident], home: GeoCoordinate, radius: TrafficRadius) -> AreaTrafficSummary {
        summarize(incidents, home: home, radius: radius, radiusMeters: radius.meters)
    }

    static func summarize(_ incidents: [TrafficIncident], home: GeoCoordinate, radius: TrafficRadius, radiusMeters: Double) -> AreaTrafficSummary {
        let nearby = incidents.compactMap { nearbyIncident($0, home: home, radiusMeters: radiusMeters) }
        let worst = worstIncident(in: nearby) { $0.distanceMeters }
        return AreaTrafficSummary(
            home: home,
            radius: radius,
            level: worst?.level ?? .light,
            hasClosure: nearby.contains { $0.isClosure },
            count: nearby.count,
            headline: worst,
            incidents: nearby
        )
    }

    /// The incident with where it is, or nil when its nearest point is farther than `radiusMeters`
    /// (an incident exactly at the radius counts).
    static func nearbyIncident(_ incident: TrafficIncident, home: GeoCoordinate, radiusMeters: Double) -> NearbyIncident? {
        guard let nearest = nearestPoint(of: incident, to: home), nearest.distance <= radiusMeters else { return nil }
        return NearbyIncident(incident: incident, distanceMeters: nearest.distance, nearestPoint: nearest.point)
    }

    /// The point of the incident's geometry closest to `origin`, with its distance in meters; nil for an
    /// incident with no geometry (the parser never produces one).
    static func nearestPoint(of incident: TrafficIncident, to origin: GeoCoordinate) -> (point: GeoCoordinate, distance: Double)? {
        var nearest: (point: GeoCoordinate, distance: Double)?
        for point in incident.geometry {
            let distance = ActivityValidator.distance(origin, point)
            if nearest.map({ distance < $0.distance }) ?? true {
                nearest = (point, distance)
            }
        }
        return nearest
    }

    /// Initial great-circle bearing from `origin` to `target`, in degrees clockwise from north, from 0 up
    /// to but not including 360. Longitude differences wrap, so it holds across the antimeridian.
    public static func bearing(from origin: GeoCoordinate, to target: GeoCoordinate) -> Double {
        let latitude1 = origin.latitude * .pi / 180
        let latitude2 = target.latitude * .pi / 180
        let deltaLongitude = (target.longitude - origin.longitude) * .pi / 180
        let east = sin(deltaLongitude) * cos(latitude2)
        let north = cos(latitude1) * sin(latitude2) - sin(latitude1) * cos(latitude2) * cos(deltaLongitude)
        var degrees = atan2(east, north) * 180 / .pi
        if degrees < 0 { degrees += 360 }
        return degrees >= 360 ? 0 : degrees
    }

    /// The worst incident: higher severity, then larger delay, then nearer by `distance` (the first listed
    /// wins a complete tie). Nil for none. The one ordering the headline and every city row share.
    static func worstIncident(in incidents: [NearbyIncident], distance: (NearbyIncident) -> Double) -> NearbyIncident? {
        var worst: NearbyIncident?
        for incident in incidents where worst.map({ isWorse(incident, than: $0, distance: distance) }) ?? true {
            worst = incident
        }
        return worst
    }

    private static func isWorse(_ first: NearbyIncident, than second: NearbyIncident, distance: (NearbyIncident) -> Double) -> Bool {
        let firstRank = first.incident.magnitude.severityRank
        let secondRank = second.incident.magnitude.severityRank
        if firstRank != secondRank { return firstRank > secondRank }
        if first.incident.delay != second.incident.delay { return first.incident.delay > second.incident.delay }
        return distance(first) < distance(second)
    }
}
