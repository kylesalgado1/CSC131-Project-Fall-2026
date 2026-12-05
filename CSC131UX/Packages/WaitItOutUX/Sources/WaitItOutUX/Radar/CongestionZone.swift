import Foundation

/// How congested a stretch of the route is, as the team backend classified it (Traffic Radar
/// contract, section 2). The thresholds live in the backend only; the app never computes a
/// severity itself. Anything lighter than moderate is not a zone at all.
public enum CongestionSeverity: Int, Equatable, Hashable, Comparable, Sendable, CaseIterable {
    /// Slower than usual: the yellow lamp.
    case moderate
    /// Much slower than usual, or closed: the red lamp.
    case heavy

    /// Heavy is greater than moderate.
    public static func < (lhs: CongestionSeverity, rhs: CongestionSeverity) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    /// The colour of a route stretch and a marker of this severity: yellow or red.
    public var tint: LightingTint {
        switch self {
        case .moderate: return .yellow
        case .heavy: return .red
        }
    }
}

/// What kind of congestion a zone is, as the traffic service reported it.
public enum CongestionKind: Equatable, Hashable, Sendable, CaseIterable {
    /// Slow or standing traffic.
    case jam
    /// Road works.
    case roadWork
    /// The road is closed.
    case closure
    /// Anything else the service reported.
    case other
}

/// The direction of travel on a zone's road, when the traffic service gave one.
public enum CompassDirection: Equatable, Hashable, Sendable, CaseIterable {
    /// Northbound.
    case north
    /// Eastbound.
    case east
    /// Southbound.
    case south
    /// Westbound.
    case west
}

/// One congested stretch of the route in route miles (contract section 3): 0 at the route's
/// first point, the route's driving distance at its last. A plain value; `RouteCongestion`
/// drops the ones that cannot be drawn.
public struct CongestionZone: Equatable, Hashable, Sendable, Identifiable {
    /// Stable for the same jam between two answers when the traffic service gives an id. The
    /// voice alerts use it to speak about a zone only once.
    public let id: String
    /// Where the zone begins along the route.
    public let startMiles: Double
    /// Where the zone ends along the route; after `startMiles` in a usable zone.
    public let endMiles: Double
    /// How congested the zone is, as the backend classified it.
    public let severity: CongestionSeverity
    /// Extra travel time in the zone in minutes, or `nil` when the service reported none.
    public let delayMinutes: Double?
    /// The display name, such as "US-50 East" or "J Street", or `nil` when unknown.
    public let roadName: String?
    /// The direction of travel on the zone's road, or `nil` when the service gave none.
    public let direction: CompassDirection?
    /// What kind of congestion it is.
    public let kind: CongestionKind

    /// A zone as reported. Nothing is checked here; see `isUsable`.
    public init(
        id: String,
        startMiles: Double,
        endMiles: Double,
        severity: CongestionSeverity,
        delayMinutes: Double? = nil,
        roadName: String? = nil,
        direction: CompassDirection? = nil,
        kind: CongestionKind = .jam
    ) {
        self.id = id
        self.startMiles = startMiles
        self.endMiles = endMiles
        self.severity = severity
        self.delayMinutes = delayMinutes
        self.roadName = roadName
        self.direction = direction
        self.kind = kind
    }

    /// True when both ends are finite and the zone has a length: the start lies before the end.
    public var isUsable: Bool {
        startMiles.isFinite && endMiles.isFinite && startMiles < endMiles
    }

    /// True when the route mile lies in the zone. The start belongs to the zone and the end
    /// does not, so a vehicle at the very end of a zone has left it.
    public func contains(mile: Double) -> Bool {
        startMiles <= mile && mile < endMiles
    }

    /// The same zone with another severity. The simulated drive uses it to cycle a zone.
    public func with(severity: CongestionSeverity) -> CongestionZone {
        CongestionZone(
            id: id,
            startMiles: startMiles,
            endMiles: endMiles,
            severity: severity,
            delayMinutes: delayMinutes,
            roadName: roadName,
            direction: direction,
            kind: kind
        )
    }
}
