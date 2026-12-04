import Foundation

/// The name of the road the route follows over a stretch, in route miles. Answers "where am
/// I" for the clear reading's title.
public struct RoadStretch: Equatable, Hashable, Sendable {
    /// Where the stretch begins along the route.
    public let startMiles: Double
    /// Where the stretch ends along the route.
    public let endMiles: Double
    /// The display name, such as "US-50 East" or "J Street".
    public let name: String

    /// A stretch as reported. Nothing is checked here; see `isUsable`.
    public init(startMiles: Double, endMiles: Double, name: String) {
        self.startMiles = startMiles
        self.endMiles = endMiles
        self.name = name
    }

    /// True when both ends are finite, the start lies before the end, and the name is not blank.
    public var isUsable: Bool {
        startMiles.isFinite && endMiles.isFinite && startMiles < endMiles
            && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// The congestion a traffic service reported for one route (contract section 2), in route
/// miles. It belongs to the route geometry that came in the same answer; the two are never
/// mixed across answers. An empty `zones` list is a statement, "asked, and nothing is
/// congested", and is not the same as having no `RouteCongestion` at all, which is unknown.
public struct RouteCongestion: Equatable, Sendable {
    /// Where the congestion came from, for the source note under the radar.
    public enum Origin: Equatable, Hashable, Sendable, CaseIterable {
        /// The live traffic service.
        case tomTom
        /// The backend's made-up test data; never called live.
        case fixture
        /// The simulated drive; never called live.
        case simulation
    }

    /// The usable zones, ordered by where they start.
    public let zones: [CongestionZone]
    /// The usable road names, ordered by where they start.
    public let roads: [RoadStretch]
    /// When the traffic service was read, by the server's stamp. Shown in the source note,
    /// and counted for expiry when it is not later than the device's receipt (`isExpired`).
    public let checkedAt: Date
    /// Where the congestion came from.
    public let origin: Origin

    /// How long after the device receives congestion it is shown: the same 10 minutes as a
    /// traffic reading. Afterwards the radar reads "Traffic data is out of date".
    public static let lifetime: TimeInterval = TrafficReading.lifetime
    /// How long after the traffic service was read (`checkedAt`) congestion is shown, when that
    /// check time is not later than the receipt (contract section 2): fifteen minutes.
    public static let checkedLifetime: TimeInterval = 15 * 60

    /// Normalises what was reported: a zone or road whose ends are not finite, or that is empty
    /// or reversed, is dropped, and the rest are ordered by start. Zones that start at the same
    /// mile keep the order they came in.
    public init(zones: [CongestionZone], roads: [RoadStretch] = [], checkedAt: Date, origin: Origin) {
        self.zones = zones
            .filter(\.isUsable)
            .enumerated()
            .sorted { ($0.element.startMiles, $0.offset) < ($1.element.startMiles, $1.offset) }
            .map(\.element)
        self.roads = roads
            .filter(\.isUsable)
            .enumerated()
            .sorted { ($0.element.startMiles, $0.offset) < ($1.element.startMiles, $1.offset) }
            .map(\.element)
        self.checkedAt = checkedAt
        self.origin = origin
    }

    /// True once an answer the device received at `receivedAt`, whose traffic the service
    /// read at `checkedAt`, is too old to show at `now` (contract sections 2 and 4.1): ten
    /// minutes after the receipt, or fifteen minutes after the read, whichever comes first.
    ///
    /// `checkedAt` counts only when it is not later than `receivedAt`: a server clock that
    /// runs ahead cannot make an answer last longer. Exactly the limit old is expired. A
    /// device clock that reads earlier than the receipt is expired too, because nothing can
    /// then be said about the answer's age.
    public static func isExpired(receivedAt: Date, checkedAt: Date? = nil, at now: Date) -> Bool {
        guard now >= receivedAt else { return true }
        if now.timeIntervalSince(receivedAt) >= lifetime {
            return true
        }
        if let checkedAt, checkedAt <= receivedAt, now.timeIntervalSince(checkedAt) >= checkedLifetime {
            return true
        }
        return false
    }

    /// The name of the road at a route mile, or `nil` when no stretch covers it. A mile at the
    /// very end of the last stretch still reads that stretch's name.
    public func roadName(atMile mile: Double) -> String? {
        if let inside = roads.first(where: { $0.startMiles <= mile && mile < $0.endMiles }) {
            return inside.name
        }
        if let last = roads.last, mile == last.endMiles {
            return last.name
        }
        return nil
    }

    /// How far ahead of `progressMiles` the nearest zone starts, or `nil` when no zone starts
    /// ahead. A zone the vehicle is in does not count; it has already started.
    public func nextZoneAheadMiles(from progressMiles: Double) -> Double? {
        zones.first(where: { $0.startMiles > progressMiles }).map { $0.startMiles - progressMiles }
    }
}
