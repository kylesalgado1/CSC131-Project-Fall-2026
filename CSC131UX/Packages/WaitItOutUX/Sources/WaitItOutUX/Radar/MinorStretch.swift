import Foundation

/// One stretch of the route the backend found slower than free flow but lighter than a
/// congested zone (Traffic Radar contract, section 2), in route miles. It has no severity: the
/// backend decided it is neither moderate nor heavy, and the app never grades one itself.
///
/// Only the Map's overview line and its legend use it, to show where part of a moderate or
/// heavy trip's delay lies. The radar, its lamp, the driving map and the voice alerts never do:
/// for them "clear" still means no moderate or heavy zone, so a minor stretch lights no lamp.
public struct MinorStretch: Equatable, Hashable, Sendable, Identifiable {
    /// Unique among the answer's zones and minor stretches together.
    public let id: String
    /// Where the stretch begins along the route.
    public let startMiles: Double
    /// Where the stretch ends along the route; after `startMiles` in a usable stretch.
    public let endMiles: Double
    /// Extra travel time on the stretch in minutes, or `nil` when the traffic service graded
    /// it minor without a delay.
    public let delayMinutes: Double?
    /// The display name, such as "US-50 East" or "J Street", or `nil` when unknown.
    public let roadName: String?
    /// The direction of travel on the stretch's road, when the service gave one.
    public let direction: CompassDirection?
    /// What kind of slowdown it is.
    public let kind: CongestionKind

    /// A stretch as reported. Nothing is checked here; see `isUsable`.
    public init(
        id: String,
        startMiles: Double,
        endMiles: Double,
        delayMinutes: Double? = nil,
        roadName: String? = nil,
        direction: CompassDirection? = nil,
        kind: CongestionKind = .jam
    ) {
        self.id = id
        self.startMiles = startMiles
        self.endMiles = endMiles
        self.delayMinutes = delayMinutes
        self.roadName = roadName
        self.direction = direction
        self.kind = kind
    }

    /// True when both ends are finite and the stretch has a length: the start lies before the end.
    public var isUsable: Bool {
        startMiles.isFinite && endMiles.isFinite && startMiles < endMiles
    }
}
