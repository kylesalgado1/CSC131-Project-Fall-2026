import Foundation

/// How heavy traffic is, in the three colors the Trip tab uses: green (light), yellow (moderate),
/// red (heavy). Unknown is not a level: views show "no traffic data" in gray. The mapping from
/// TomTom's numbers to a level is this app's own (see `RouteTraffic` and `AreaTrafficSummarizer`), never
/// described as TomTom's classification.
public enum TrafficLevel: Int, Hashable, Comparable, CaseIterable, Sendable {
    case light = 0
    case moderate = 1
    case heavy = 2

    public static func < (lhs: TrafficLevel, rhs: TrafficLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    /// "Light traffic"
    public var title: String {
        switch self {
        case .light: return "Light traffic"
        case .moderate: return "Moderate traffic"
        case .heavy: return "Heavy traffic"
        }
    }

    /// The one word shown beside the symbol: "Light".
    public var short: String {
        switch self {
        case .light: return "Light"
        case .moderate: return "Moderate"
        case .heavy: return "Heavy"
        }
    }

    /// The headline for the whole area: green means "no or light", because an area with no reported
    /// incidents is not a measurement of free flow.
    public var areaTitle: String {
        switch self {
        case .light: return "No or light traffic"
        case .moderate: return "Moderate traffic"
        case .heavy: return "Heavy traffic"
        }
    }

    /// For VoiceOver, so the color is never the only signal.
    public var spoken: String {
        switch self {
        case .light: return "Light traffic"
        case .moderate: return "Moderate traffic"
        case .heavy: return "Heavy traffic"
        }
    }

    /// SF Symbol shown with the word, so color is never the only signal.
    public var symbol: String {
        switch self {
        case .light: return "checkmark.circle.fill"
        case .moderate: return "exclamationmark.triangle.fill"
        case .heavy: return "exclamationmark.octagon.fill"
        }
    }

    /// What a tile with no level says and shows (gray).
    public static let noDataText = "No traffic data"
    public static let noDataSymbol = "questionmark.circle"
}

/// The traffic level of the route home to a destination: how much slower the drive is than
/// free flow. Pure and tested. The thresholds are this app's own:
///
/// - light when the delay is under 2 minutes, or under 15 % of the free-flow time;
/// - moderate when it is under 40 % of the free-flow time and under 15 minutes;
/// - heavy otherwise.
///
/// `trafficDelayInSeconds` is not used: it reflects real-time delay only and is unreliable for a later
/// trip, while `travelTime` is TomTom's answer for the requested departure either way.
public struct RouteTraffic: Hashable, Sendable {
    public static let lightDelay: TimeInterval = 2 * 60
    public static let lightFraction = 0.15
    public static let moderateFraction = 0.40
    public static let moderateDelayLimit: TimeInterval = 15 * 60

    public let travelTime: TimeInterval
    public let freeFlowTime: TimeInterval

    /// Nil unless both times are usable: finite, above zero, and under a day.
    public init?(travelTime: TimeInterval, freeFlowTime: TimeInterval) {
        guard DepartureCalculator.validatedTravelTime(travelTime) != nil,
              DepartureCalculator.validatedTravelTime(freeFlowTime) != nil else { return nil }
        self.travelTime = travelTime
        self.freeFlowTime = freeFlowTime
    }

    /// Seconds slower than free flow; never negative (a drive faster than free flow has no delay).
    public var delay: TimeInterval { max(0, travelTime - freeFlowTime) }

    /// The delay in whole minutes, rounded to the nearest.
    public var delayMinutes: Int { Int((delay / 60).rounded()) }

    public var level: TrafficLevel {
        let delay = delay
        let fraction = delay / freeFlowTime
        if delay < Self.lightDelay || fraction < Self.lightFraction { return .light }
        if fraction < Self.moderateFraction && delay < Self.moderateDelayLimit { return .moderate }
        return .heavy
    }

    /// The level for two times, or nil when either is unusable or free flow is absent.
    public static func level(travelTime: TimeInterval, freeFlowTime: TimeInterval?) -> TrafficLevel? {
        guard let freeFlowTime else { return nil }
        return RouteTraffic(travelTime: travelTime, freeFlowTime: freeFlowTime)?.level
    }

    /// "About 4 min slower than with no traffic", or "No delay" under half a minute.
    public var delayText: String {
        delay < 30 ? "No delay" : "About \(max(1, delayMinutes)) min slower than with no traffic"
    }
}
