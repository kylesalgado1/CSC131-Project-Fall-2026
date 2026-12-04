import Foundation

/// How heavy traffic on the route is right now, as the team backend classified it. The
/// thresholds live in the backend only; the app never computes a level itself.
public enum TrafficLevel: Equatable, Sendable, CaseIterable {
    case light
    case moderate
    case heavy
}

/// One traffic reading for the Map's route, as the backend reported it next to the route
/// geometry. Kept apart from `RouteGeometry`, so a changed reading never republishes the route
/// or moves the camera.
public struct TrafficReading: Equatable, Sendable {
    public let level: TrafficLevel
    /// Drive time with traffic right now, in minutes.
    public let liveMinutes: Double
    /// Drive time with no traffic, in minutes.
    public let freeFlowMinutes: Double
    /// When the backend read it (the server's stamp, for display only).
    public let checkedAt: Date
    /// True for the backend's fixture data: labeled as test data, never as live traffic.
    public let isFixture: Bool

    /// How long a reading is shown after the device received it: 10 minutes, the same as a
    /// demo estimate's `EstimateFreshness.lifetime`. Afterwards the indicator is neutral ("Out
    /// of date") and the Map's minute tick asks again unless the last failure cannot clear on
    /// its own.
    public static let lifetime: TimeInterval = 10 * 60

    public init(level: TrafficLevel, liveMinutes: Double, freeFlowMinutes: Double, checkedAt: Date, isFixture: Bool) {
        self.level = level
        self.liveMinutes = liveMinutes
        self.freeFlowMinutes = freeFlowMinutes
        self.checkedAt = checkedAt
        self.isFixture = isFixture
    }

    /// True once a reading the device received at `receivedAt` is too old to show at `now`.
    /// Judged on the device clock, never from the server's `checkedAt`, so a server clock that
    /// runs ahead or behind cannot prolong or hide a reading. Exactly `lifetime` old is expired.
    public static func isExpired(receivedAt: Date, at now: Date) -> Bool {
        now.timeIntervalSince(receivedAt) >= lifetime
    }
}

/// What a route provider answered: the geometry and, when the backend had them, a traffic
/// reading and the congestion along the route. `traffic` is `nil` for a server without traffic
/// levels. `congestion` is `nil` when traffic along the route is not reported, which the
/// Traffic Radar states in words and never shows as clear; a value with no zones means the
/// traffic service was asked and reported none. The congestion is measured along this answer's
/// own `geometry` and is never paired with another answer's. `guidance` is the router's
/// turn-by-turn directions on the same geometry, independent of traffic (a fallback route may
/// carry it), and `nil` when the router gave none: the app never invents a turn.
public struct RouteAnswer: Equatable, Sendable {
    public let geometry: RouteGeometry
    public let traffic: TrafficReading?
    public let congestion: RouteCongestion?
    public let guidance: RouteGuidance?

    public init(geometry: RouteGeometry, traffic: TrafficReading?, congestion: RouteCongestion? = nil, guidance: RouteGuidance? = nil) {
        self.geometry = geometry
        self.traffic = traffic
        self.congestion = congestion
        self.guidance = guidance
    }
}

/// The Map's traffic indicator in words and level. Pure, so every sentence is testable; the
/// view only places it. Neutral whenever there is no current reading: the Demo data mode, no
/// route on screen, a server that reported none, or a reading older than
/// `TrafficReading.lifetime`. Never implies live traffic the app does not have.
public struct TrafficStatus: Equatable, Sendable {
    /// Why the indicator is neutral.
    public enum NeutralReason: Equatable, Sendable {
        /// The Demo data mode: nothing is looked up.
        case demo
        /// No driving route is shown, so there is nothing to read traffic for.
        case noRoute
        /// The backend sent no traffic level with the route.
        case notReported
        /// The last reading is older than `TrafficReading.lifetime`.
        case outOfDate
    }

    /// The lit level, or `nil` for the neutral indicator.
    public let level: TrafficLevel?
    /// "Moderate traffic", "Moderate traffic (test data)", or "Traffic level unavailable".
    public let title: String
    /// A short second line: the source and the time it was checked, or why there is no level.
    public let detail: String
    public let neutralReason: NeutralReason?
    public let isFixture: Bool

    /// The spoken form: "Traffic: Moderate traffic. TomTom, checked 7:20 AM".
    public var accessibilityLabel: String {
        "Traffic: \(title). \(detail)"
    }

    /// Resolves the indicator at `now`. `receivedAt` is when the device received `reading`;
    /// `timeText` formats the server's check time for people.
    public static func make(
        reading: TrafficReading?,
        receivedAt: Date?,
        now: Date,
        usesLiveBackend: Bool,
        routeState: RouteState,
        timeText: (Date) -> String
    ) -> TrafficStatus {
        guard usesLiveBackend else { return neutral(.demo) }
        guard let geometry = routeState.geometry else { return neutral(.noRoute) }
        // The fallback route on screen says "traffic not considered"; a later reading (from a
        // traffic-only re-ask, which keeps that route) belongs to a path that is not drawn.
        guard !geometry.isFallback else { return neutral(.notReported) }
        guard let reading, let receivedAt else { return neutral(.notReported) }
        if TrafficReading.isExpired(receivedAt: receivedAt, at: now) { return neutral(.outOfDate) }
        let name = levelTitle(reading.level)
        let checked = "checked \(timeText(reading.checkedAt))"
        return TrafficStatus(
            level: reading.level,
            title: reading.isFixture ? name + " (test data)" : name,
            detail: reading.isFixture ? "Test fixture, not live traffic, \(checked)" : "TomTom, \(checked)",
            neutralReason: nil,
            isFixture: reading.isFixture
        )
    }

    /// "Light traffic", "Moderate traffic", or "Heavy traffic".
    public static func levelTitle(_ level: TrafficLevel) -> String {
        switch level {
        case .light: return "Light traffic"
        case .moderate: return "Moderate traffic"
        case .heavy: return "Heavy traffic"
        }
    }

    public static let neutralTitle = "Traffic level unavailable"

    static func neutral(_ reason: NeutralReason) -> TrafficStatus {
        let detail: String
        switch reason {
        case .demo:
            detail = "No live traffic in the demo"
        case .noRoute:
            detail = "Shown with a driving route from the team backend"
        case .notReported:
            detail = "The team backend sent no traffic level"
        case .outOfDate:
            // Not "checking again": after a failure that waits for a trigger, nothing is asked.
            detail = "Out of date"
        }
        return TrafficStatus(level: nil, title: neutralTitle, detail: detail, neutralReason: reason, isFixture: false)
    }
}
