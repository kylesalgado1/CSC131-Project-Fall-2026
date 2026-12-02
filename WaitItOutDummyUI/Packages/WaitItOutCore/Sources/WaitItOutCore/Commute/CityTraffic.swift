import Foundation
import TomTomKit

/// Traffic near one reference point, from the incidents the area answer already holds.
public struct CityIncidentTraffic: Hashable, Sendable {
    public let level: TrafficLevel
    /// An incident near the reference point has magnitude Undefined (a road closure or open-ended delay).
    public let hasClosure: Bool
    /// The worst incident near the reference point; nil for none.
    public let headline: NearbyIncident?
}

/// The traffic level near a city, by the same rule as the whole radius: the worst incident magnitude alone
/// decides (none, unknown, or minor is light; moderate is moderate; major is heavy; a closure is moderate
/// and flagged). No counts or delay sums, and never described as TomTom's classification.
public enum CityTrafficSummarizer {
    /// An incident counts for a city when its nearest point is within 5 miles of the city's reference point.
    public static let cityRadiusMeters = 5 * TrafficQuery.metersPerMile

    /// Only incidents already counted in `summary` (inside the radius around home) are considered, so a city
    /// near the edge never reports an incident the headline does not count. That keeps every row's level at
    /// or below the headline level, and a row's closure flag implies the headline's.
    public static func traffic(near reference: GeoCoordinate, in summary: AreaTrafficSummary) -> CityIncidentTraffic {
        let near = summary.incidents.filter { incident in
            guard let nearest = AreaTrafficSummarizer.nearestPoint(of: incident.incident, to: reference) else { return false }
            return nearest.distance <= cityRadiusMeters
        }
        let worst = AreaTrafficSummarizer.worstIncident(in: near) { incident in
            AreaTrafficSummarizer.nearestPoint(of: incident.incident, to: reference)?.distance ?? .infinity
        }
        return CityIncidentTraffic(
            level: worst?.level ?? .light,
            hasClosure: near.contains { $0.isClosure },
            headline: worst
        )
    }
}

/// One of the tile's three rows, ready to draw. Color is never the only signal: `level` carries the word and
/// symbol, and `spoken` says everything for VoiceOver.
public struct CityRow: Identifiable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        /// A named city or town from TomTom.
        case city
        /// No city name: a direction from home. Shown when fewer than three cities were found, or names
        /// are unavailable.
        case direction
    }

    public let id: String
    public let kind: Kind
    /// "Davis, CA", or "Northeast of home" for a direction row.
    public let label: String
    /// "NW · 12 mi from home"
    public let detail: String
    public let direction: CompassSector
    public let distanceMeters: Double
    public let level: TrafficLevel
    public let hasClosure: Bool
    /// The worst of them; nil for none.
    public let headline: NearbyIncident?
    /// "I-80 · 8 min delay", or "No reported incidents near Davis" (never "free flowing"). When part of the
    /// 5 mile neighbourhood lies beyond the radius around home, where nothing was asked, the empty wording
    /// says so: "No reported incidents near Davis within 15 mi of home".
    public let incidentText: String
    /// The destination of the trip the tile is about lies within 5 miles of this row's reference point. At
    /// most one row has it: the nearest.
    public let isOnYourRoute: Bool
    /// For VoiceOver, so color is never the only signal.
    public let spoken: String
}

public enum CityRowBuilder {
    /// The rows for `selection`, named cities first. `destination` is the next trip's destination, for the
    /// "your route" mark; nil marks nothing.
    public static func rows(for selection: CitySelection, in summary: AreaTrafficSummary, destination: GeoCoordinate?) -> [CityRow] {
        let places: [RowSource] = selection.cities.map { .city($0) } + selection.directions.map { .direction($0) }
        let routeIndex = destination.flatMap { nearestIndex(to: $0, in: places) }
        return places.enumerated().map { index, place in
            row(for: place, in: summary, isOnYourRoute: index == routeIndex)
        }
    }

    private enum RowSource {
        case city(NearbyCity)
        case direction(DirectionArea)

        var reference: GeoCoordinate {
            switch self {
            case .city(let city): return city.reference
            case .direction(let area): return area.reference
            }
        }
    }

    private static func nearestIndex(to destination: GeoCoordinate, in places: [RowSource]) -> Int? {
        var best: (index: Int, distance: Double)?
        for (index, place) in places.enumerated() {
            let distance = ActivityValidator.distance(destination, place.reference)
            guard distance <= CityTrafficSummarizer.cityRadiusMeters else { continue }
            if best.map({ distance < $0.distance }) ?? true {
                best = (index, distance)
            }
        }
        return best?.index
    }

    private static func row(for place: RowSource, in summary: AreaTrafficSummary, isOnYourRoute: Bool) -> CityRow {
        let traffic = CityTrafficSummarizer.traffic(near: place.reference, in: summary)
        let direction: CompassSector
        let distance: Double
        let kind: CityRow.Kind
        let id: String
        let label: String
        let incidentText: String
        var spoken: String
        switch place {
        case .city(let city):
            direction = city.direction
            distance = city.distanceMeters
            kind = .city
            id = "city:\(city.municipality.identity)"
            label = city.municipality.displayName
            incidentText = traffic.headline?.detailText
                ?? "No reported incidents near \(city.municipality.name)\(coverageQualifier(distance: distance, in: summary))"
            spoken = "Near \(label), \(spokenDistance(distance)) \(direction.title.lowercased()) of home"
        case .direction(let area):
            direction = area.direction
            distance = area.distanceMeters
            kind = .direction
            id = "direction:\(area.direction.abbreviation)"
            label = "\(area.direction.title) of home"
            incidentText = traffic.headline?.detailText
                ?? "No reported incidents in this direction\(coverageQualifier(distance: distance, in: summary))"
            spoken = "\(label), about \(spokenDistance(distance))"
        }
        spoken += ": \(traffic.level.spoken.lowercased())."
        if traffic.hasClosure { spoken += " Closure reported." }
        spoken += traffic.headline == nil ? " \(incidentText)." : " Worst: \(incidentText)."
        if isOnYourRoute { spoken += " Your route is near here." }
        return CityRow(
            id: id,
            kind: kind,
            label: label,
            detail: "\(direction.abbreviation) · \(Fmt.distance(meters: Int(distance.rounded()))) from home",
            direction: direction,
            distanceMeters: distance,
            level: traffic.level,
            hasClosure: traffic.hasClosure,
            headline: traffic.headline,
            incidentText: incidentText,
            isOnYourRoute: isOnYourRoute,
            spoken: spoken
        )
    }

    /// " within 15 mi of home" when the row's 5 mile neighbourhood reaches past the radius around home: the
    /// request covered only the radius, so an empty answer says nothing about the part beyond it.
    private static func coverageQualifier(distance: Double, in summary: AreaTrafficSummary) -> String {
        distance + CityTrafficSummarizer.cityRadiusMeters > summary.radius.meters ? " within \(summary.radius.title) of home" : ""
    }

    private static func spokenDistance(_ meters: Double) -> String {
        TripTileText.spokenDistance(meters: Int(meters.rounded()))
    }
}
