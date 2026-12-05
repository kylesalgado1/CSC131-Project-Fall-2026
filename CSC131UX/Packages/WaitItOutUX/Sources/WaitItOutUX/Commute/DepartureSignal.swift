import Foundation

/// The Map's departure signal: a presentation of the existing forecast, never a new one. Pure:
/// it depends only on the departure state and the time from the Map's minute tick.
///
/// - A current backend recommendation (`.success` with a recommendation): "leave now" is
///   `leave` (late or not; the late wording stays where it is). "Wait" and "leave later" are
///   `wait` until `prepareLead` before the recommended departure and `prepare` from then on;
///   once that time passes the signal stays `prepare` until the backend itself says to leave
///   now (the model asks again shortly after a planned time passes). It never turns green
///   on the device's own word.
/// - The Demo data mode (`.success`, no recommendation, simulated): from the local leave-home
///   time, `wait`, `prepare` from `prepareLead` before it, `leave` from it on, and neutral once
///   the ideal arrival has passed.
/// - Everything else is neutral: loading, refreshing, a kept out-of-date recommendation, an
///   error, an unavailable or not-yet-plannable trip, and an estimate from a provider that is
///   neither the backend nor the demo.
public enum DepartureSignal: Equatable, Sendable {
    case wait
    case prepare
    case leave
    case neutral(NeutralReason)

    /// Why no signal is shown.
    public enum NeutralReason: Equatable, Sendable {
        /// A request is in flight (loading or refreshing).
        case checking
        /// The last recommendation is kept after a failed refresh.
        case outOfDate
        /// No usable recommendation: an error, an unavailable or not-yet-plannable trip, an
        /// arrival that has passed, or an estimate that is neither the backend's nor the demo's.
        case unavailable
    }

    /// `prepare` starts this long before the departure: 10 minutes, when the leave-home
    /// reminder fires (the React Native app's `REMINDER_LEAD_MINUTES`).
    public static let prepareLead: TimeInterval = 10 * 60

    /// The signal for `state` at `now`.
    public static func make(state: DepartureState, now: Date) -> DepartureSignal {
        switch state {
        case .success(let calculation):
            if let recommendation = calculation.recommendation {
                switch recommendation.advice {
                case .leaveNow:
                    return .leave
                case .wait, .leaveLater:
                    let departure = recommendation.recommendedDeparture
                    return now < departure.addingTimeInterval(-prepareLead) ? .wait : .prepare
                }
            }
            guard calculation.isSimulated else { return .neutral(.unavailable) }
            if calculation.timing(at: now) == .arrivalPassed { return .neutral(.unavailable) }
            if now >= calculation.leaveHome { return .leave }
            if now >= calculation.leaveHome.addingTimeInterval(-prepareLead) { return .prepare }
            return .wait
        case .loading, .refreshing:
            return .neutral(.checking)
        case .stale:
            return .neutral(.outOfDate)
        case .unavailable, .error:
            return .neutral(.unavailable)
        }
    }

    /// "Wait it out", "Get ready to leave", "Time to leave", or "No departure signal".
    public var title: String {
        switch self {
        case .wait: return "Wait it out"
        case .prepare: return "Get ready to leave"
        case .leave: return "Time to leave"
        case .neutral: return "No departure signal"
        }
    }

    /// A short reason next to the neutral title: "Checking…" or "Out of date"; `nil` otherwise.
    public var detail: String? {
        switch self {
        case .neutral(.checking): return "Checking…"
        case .neutral(.outOfDate): return "Out of date"
        case .neutral(.unavailable), .wait, .prepare, .leave: return nil
        }
    }

    /// The visible line: the title, with the reason when there is one.
    public var text: String {
        if let detail { return "\(title), \(detail)" }
        return title
    }

    /// "Departure signal: Get ready to leave". A simulated signal says so when spoken, as every
    /// simulated time does.
    public func accessibilityLabel(isSimulated: Bool) -> String {
        let label = "Departure signal: \(text)"
        if isSimulated, !isNeutral {
            return label + ". Simulated test data, not live traffic"
        }
        return label
    }

    public var isNeutral: Bool {
        if case .neutral = self { return true }
        return false
    }
}
