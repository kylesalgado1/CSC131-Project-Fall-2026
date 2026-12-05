import Foundation

/// Why the radar does not know the traffic on the route (Traffic Radar contract, section 4.1).
/// The cases are in the contract's order, and the first one that holds gives the reason, so
/// `allCases` is also the order of precedence.
public enum RadarUnknownReason: Equatable, Hashable, Sendable, CaseIterable {
    /// There is no driving route.
    case noRoute
    /// The first answer has not arrived.
    case loading
    /// The route could not be loaded, or the server has no route service.
    case failed
    /// The answer carried no congestion, the route is a fallback route, or the congestion
    /// could not be read in full.
    case notReported
    /// The snapshot is `RouteCongestion.lifetime` old or older (`RouteCongestion.isExpired`).
    case outOfDate
    /// Location access is refused.
    case locationDenied
    /// Only approximate location is allowed, which cannot place a vehicle on a road.
    case approximateLocation
    /// No usable position yet, or none for `VehicleTracker.gracePeriod`.
    case noPosition
    /// The position's accuracy has been too poor for `VehicleTracker.gracePeriod`.
    case lowAccuracy
    /// Several fixes in a row were away from the route, or the vehicle moves back along it.
    case offRoute

    /// The reading's detail line for this reason, word for word from the contract.
    public var detail: String {
        switch self {
        case .noRoute: return "No driving route to scan"
        case .loading: return "Checking traffic on your route"
        case .failed: return "Traffic could not be loaded"
        case .notReported: return "The team backend sent no traffic for this route"
        case .outOfDate: return "Traffic data is out of date"
        case .locationDenied: return "Location access is off for this app"
        case .approximateLocation: return "Precise Location is off for this app"
        case .noPosition: return "Waiting for your position"
        case .lowAccuracy: return "GPS signal is too weak to place you on the route"
        case .offRoute: return "You are off the planned route"
        }
    }

    /// Of several reasons that hold at once, the one the contract names first, or `nil` when
    /// none holds.
    public static func first(of reasons: [RadarUnknownReason]) -> RadarUnknownReason? {
        allCases.first(where: reasons.contains)
    }
}

/// What the radar knows about traffic on the route: either the congestion a traffic service
/// reported, or the reason it is unknown. Unknown is never shown as clear; a known answer with
/// no zones is confirmed clear.
public enum RadarTraffic: Equatable, Sendable {
    /// Traffic is unknown, and why. No lamp is lit and the route is gray.
    case unknown(RadarUnknownReason)
    /// What a traffic service reported for the route, possibly no zones at all.
    case known(RouteCongestion)

    /// The reported congestion, or `nil` while traffic is unknown.
    public var congestion: RouteCongestion? {
        if case .known(let congestion) = self { return congestion }
        return nil
    }

    /// Why traffic is unknown, or `nil` while it is known.
    public var unknownReason: RadarUnknownReason? {
        if case .unknown(let reason) = self { return reason }
        return nil
    }

    /// True when a traffic service's answer is being shown.
    public var isKnown: Bool {
        congestion != nil
    }

    /// Resolves the contract's rule in one place. `reasons` are the conditions that hold right
    /// now, in any order; the one the contract names first wins. Having no congestion at all is
    /// itself the `notReported` condition, so the caller need not list it. Traffic is known
    /// only when nothing stands in the way.
    public static func resolve(reasons: [RadarUnknownReason], congestion: RouteCongestion?) -> RadarTraffic {
        let holding = congestion == nil ? reasons + [.notReported] : reasons
        if let reason = RadarUnknownReason.first(of: holding) {
            return .unknown(reason)
        }
        guard let congestion else { return .unknown(.notReported) }
        return .known(congestion)
    }
}
