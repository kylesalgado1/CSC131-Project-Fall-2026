import Foundation

/// What the driver does at one point of the route, as the routing service described it
/// (Traffic Radar contract, section 2.1). The device never derives a maneuver from the shape
/// of the line: a route answer without guidance has no turns to show.
public enum RouteManeuver: String, Equatable, Hashable, Sendable, CaseIterable {
    /// The start of the route.
    case depart
    /// Carry straight on, usually onto a road with another name.
    case straight
    case slightLeft
    case slightRight
    case turnLeft
    case turnRight
    case sharpLeft
    case sharpRight
    /// Keep to one side at a fork.
    case keepLeft
    case keepRight
    case uTurn
    /// Enter, cross or leave a roundabout.
    case roundabout
    /// Merge onto a freeway or another road.
    case merge
    /// Take a ramp or exit on that side.
    case rampLeft
    case rampRight
    /// The end of the route.
    case arrive
}

/// One step of the route's directions, in route miles of the answer it came with.
public struct RouteStep: Equatable, Hashable, Sendable {
    /// Where along the route the maneuver happens.
    public let atMiles: Double
    /// What the driver does there.
    public let maneuver: RouteManeuver
    /// The display name of the road taken from there, such as "US-50" or "J Street", or `nil`
    /// when the service gave none.
    public let road: String?

    /// A step as reported. Nothing is checked here; see `isUsable`.
    public init(atMiles: Double, maneuver: RouteManeuver, road: String? = nil) {
        self.atMiles = atMiles
        self.maneuver = maneuver
        self.road = road
    }

    /// True when the step has a finite place on the route.
    public var isUsable: Bool {
        atMiles.isFinite && atMiles >= 0
    }
}

/// The turn-by-turn directions that came with one route answer (contract section 2.1). Like
/// the congestion, they belong to that answer's geometry and are never paired with another
/// answer's. `nil` guidance means the routing service gave none: the driving map then shows
/// the road and the distance to the destination, and never invents a turn.
public struct RouteGuidance: Equatable, Sendable {
    /// Where the directions came from.
    public enum Origin: Equatable, Hashable, Sendable, CaseIterable {
        /// The routing service behind the team backend (TomTom or OSRM).
        case service
        /// The backend's made-up test data; never called live.
        case fixture
        /// The simulated drive; never called live.
        case simulation
    }

    /// The usable steps, ordered by where they happen. Steps at the same mile keep the order
    /// they came in.
    public let steps: [RouteStep]
    /// Where the directions came from.
    public let origin: Origin

    /// Normalises what was reported: a step without a finite place is dropped, and the rest
    /// are ordered by place.
    public init(steps: [RouteStep], origin: Origin) {
        self.steps = steps
            .filter(\.isUsable)
            .enumerated()
            .sorted { ($0.element.atMiles, $0.offset) < ($1.element.atMiles, $1.offset) }
            .map(\.element)
        self.origin = origin
    }
}
