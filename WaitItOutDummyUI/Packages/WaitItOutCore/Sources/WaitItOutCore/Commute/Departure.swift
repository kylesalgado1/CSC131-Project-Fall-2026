import Foundation
import TomTomKit

/// One trip TomTom is asked about: from home to an activity arriving by its ideal arrival, or
/// from an activity back home leaving at a chosen time or now. Estimates and their request
/// tokens are keyed by it, so an answer for an older version of an edited activity can only ever
/// land on that older trip.
public struct TripKey: Hashable, Sendable {
    public let origin: GeoCoordinate
    public let destination: GeoCoordinate
    public let timing: RouteQuery.Timing

    public init(origin: GeoCoordinate, destination: GeoCoordinate, timing: RouteQuery.Timing) {
        self.origin = origin
        self.destination = destination
        self.timing = timing
    }

    public init(origin: GeoCoordinate, destination: GeoCoordinate, arriveAt: Date) {
        self.init(origin: origin, destination: destination, timing: .arriveAt(arriveAt))
    }

    /// The ideal arrival of an arrive-by trip; nil for a trip that leaves at a time or now.
    public var arriveAt: Date? { query.arriveAt }

    public var query: RouteQuery {
        RouteQuery(origin: origin, destination: destination, timing: timing)
    }

    /// True once the arrival or departure the trip is planned around has come. Leaving now
    /// never passes.
    public func hasPassed(now: Date) -> Bool {
        switch timing {
        case .arriveAt(let date), .departAt(let date): return date <= now
        case .departNow: return false
        }
    }

    /// Origin and destination are so close that there is no trip, such as an activity at home.
    public var isSamePlace: Bool {
        ActivityValidator.distance(origin, destination) < ActivityValidator.samePlaceDistance
    }
}

/// Which traffic an estimate reflects. TomTom's Calculate Route takes into account current
/// traffic and the road speeds it usually sees on the requested day of the week and time of day;
/// it documents no cutoff for when live traffic stops counting, so only a trip leaving within the
/// hour is called live. A later trip is a forecast when TomTom's answer carries its time-of-day
/// (historic) traffic time for that departure, and otherwise a fallback: a typical driving time
/// without traffic detail, so nothing claims live or predicted traffic the answer does not show.
/// Recorded drives (the fourth source the cards name) are `DriveHistorySummary`, never a basis.
public enum TrafficBasis: String, Sendable {
    /// Leaving within the hour, so TomTom's current traffic counts.
    case current
    /// A later trip with TomTom's time-of-day traffic for that weekday and time.
    case forecast
    /// A later trip whose answer had no time-of-day traffic: shown as fallback data.
    case typical

    /// Departures within this window of the request are treated as current-traffic estimates.
    public static let currentWindow: TimeInterval = 60 * 60

    public static func basis(leavingAt leave: Date, requestedAt: Date, hasTimeOfDayTraffic: Bool) -> TrafficBasis {
        if leave.timeIntervalSince(requestedAt) <= currentWindow { return .current }
        return hasTimeOfDayTraffic ? .forecast : .typical
    }

    public var label: String {
        switch self {
        case .current: return "Live traffic"
        case .forecast: return "Traffic forecast"
        case .typical: return "Fallback: typical drive time"
        }
    }

    /// The short tag shown next to a time.
    public var badge: String {
        switch self {
        case .current: return "LIVE"
        case .forecast: return "FORECAST"
        case .typical: return "FALLBACK"
        }
    }

    /// What the route's traffic level (`Departure.trafficLevel`) describes for this basis.
    public var routeTrafficCaption: String {
        switch self {
        case .current: return "Traffic on your route right now"
        case .forecast: return "Usual traffic for that day and time, not live"
        case .typical: return "Usual traffic for that day and time, not live; TomTom sent no detail for this time"
        }
    }

    public var explanation: String {
        switch self {
        case .current:
            return "Leaving within the hour, so TomTom's live traffic is included. Conditions can still change before you go."
        case .forecast:
            return "A forecast from the traffic TomTom usually sees on that weekday at that time of day, not live conditions, which may differ. It updates as the trip gets closer."
        case .typical:
            return "Fallback data: TomTom sent no traffic detail for this time, so this is a typical driving time, not live traffic or a forecast. It updates as the trip gets closer."
        }
    }
}

/// A TomTom travel estimate for one trip: when to leave and when the trip arrives. For the trip
/// to an activity `leaveAt` is the leave-home time; for the trip back it is when to leave the
/// activity. Kept in memory only: never stored on an activity or written to disk.
public struct Departure: Hashable, Sendable {
    public let leaveAt: Date
    public let arrival: Date
    public let travelTime: TimeInterval
    public let trafficDelay: TimeInterval
    public let lengthInMeters: Int
    public let basis: TrafficBasis
    public let fetchedAt: Date
    public let path: [GeoCoordinate]
    /// The drive with no traffic at all (TomTom's `noTrafficTravelTimeInSeconds`), when the answer
    /// carried a usable one. The route's traffic level compares `travelTime` with it.
    public let noTrafficTravelTime: TimeInterval?

    public init(
        leaveAt: Date,
        arrival: Date,
        travelTime: TimeInterval,
        trafficDelay: TimeInterval,
        lengthInMeters: Int,
        basis: TrafficBasis,
        fetchedAt: Date,
        path: [GeoCoordinate],
        noTrafficTravelTime: TimeInterval? = nil
    ) {
        self.leaveAt = leaveAt
        self.arrival = arrival
        self.travelTime = travelTime
        self.trafficDelay = trafficDelay
        self.lengthInMeters = lengthInMeters
        self.basis = basis
        self.fetchedAt = fetchedAt
        self.path = path
        self.noTrafficTravelTime = noTrafficTravelTime
    }

    /// How slow the drive is against free flow, or nil without a free-flow time. For a later trip it
    /// describes the usual traffic for that day and time (see `basis`), not live conditions.
    public var routeTraffic: RouteTraffic? {
        noTrafficTravelTime.flatMap { RouteTraffic(travelTime: travelTime, freeFlowTime: $0) }
    }

    /// The route's traffic level; nil when it is unknown.
    public var trafficLevel: TrafficLevel? { routeTraffic?.level }
}

/// Leave home = ideal arrival minus the travel time, in elapsed seconds. Nothing else is
/// subtracted: study, parking, and buffer time are already inside the ideal arrival. A trip that
/// leaves at a time arrives one travel time later; leaving now leaves when TomTom answered.
public enum DepartureCalculator {
    public static let maximumTravelTime: TimeInterval = 86_400

    /// The travel time when it is usable: finite, more than zero, and under a day.
    public static func validatedTravelTime(_ seconds: TimeInterval) -> TimeInterval? {
        guard seconds.isFinite, seconds > 0, seconds < maximumTravelTime else { return nil }
        return seconds
    }

    public static func leaveHome(arrival: Date, travelTime: TimeInterval) -> Date? {
        validatedTravelTime(travelTime).map { arrival.addingTimeInterval(-$0) }
    }

    public static func departure(for trip: TripKey, estimate: RouteEstimate, fetchedAt: Date) -> Departure? {
        guard let travelTime = validatedTravelTime(estimate.travelTime) else { return nil }
        let leaveAt: Date
        let arrival: Date
        switch trip.timing {
        case .arriveAt(let date):
            guard let leaveHome = leaveHome(arrival: date, travelTime: travelTime) else { return nil }
            leaveAt = leaveHome
            arrival = date
        case .departAt(let date):
            leaveAt = date
            arrival = date.addingTimeInterval(travelTime)
        case .departNow:
            leaveAt = fetchedAt
            arrival = fetchedAt.addingTimeInterval(travelTime)
        }
        let delay = estimate.trafficDelay.isFinite ? max(0, estimate.trafficDelay) : 0
        return Departure(
            leaveAt: leaveAt,
            arrival: arrival,
            travelTime: travelTime,
            trafficDelay: delay,
            lengthInMeters: max(0, estimate.lengthInMeters),
            basis: .basis(leavingAt: leaveAt, requestedAt: fetchedAt, hasTimeOfDayTraffic: estimate.historicTrafficTravelTime != nil),
            fetchedAt: fetchedAt,
            path: estimate.path,
            noTrafficTravelTime: estimate.noTrafficTravelTime
        )
    }
}

/// How long an estimate counts as current. A trip leaving within two hours is asked again
/// after 10 minutes, so it follows traffic; a later trip after an hour, which keeps requests
/// well inside TomTom's free daily quota. While an occurrence's details are on screen, its
/// leave-now time and the times within the next half hour are asked again after 5 minutes,
/// because that is when the leave-now-or-wait choice is made. Nothing runs in the background.
public enum EstimateFreshness {
    public static let soonLifetime: TimeInterval = 10 * 60
    public static let laterLifetime: TimeInterval = 60 * 60
    public static let soonWindow: TimeInterval = 2 * 60 * 60
    /// Opening an occurrence's details, or coming back to the app with them open, asks again
    /// about estimates older than this.
    public static let openedRefreshAge: TimeInterval = 5 * 60
    /// With the details on screen, departures this close are refreshed every `openedRefreshAge`.
    public static let watchedWindow: TimeInterval = 30 * 60

    /// True for a trip the details refresh more often: leaving now, or within `watchedWindow`.
    public static func isWatched(_ trip: TripKey, now: Date) -> Bool {
        switch trip.timing {
        case .departNow: return true
        case .departAt(let date): return date.timeIntervalSince(now) <= watchedWindow
        case .arriveAt: return false
        }
    }

    public static func lifetime(for departure: Departure, now: Date) -> TimeInterval {
        departure.leaveAt.timeIntervalSince(now) <= soonWindow ? soonLifetime : laterLifetime
    }

    public static func isOutOfDate(_ departure: Departure, now: Date) -> Bool {
        now.timeIntervalSince(departure.fetchedAt) >= lifetime(for: departure, now: now)
    }
}

/// Why there is no trip to ask TomTom about.
public enum DepartureSkipReason: Hashable, Sendable {
    /// The ideal arrival has passed.
    case arrivalPassed
    /// The departure time has passed.
    case departurePassed
    /// The destination is at home.
    case sameAsHome

    public var message: String {
        switch self {
        case .arrivalPassed: return "This ideal arrival has passed. Pick a later arrival or date to plan when to leave home."
        case .departurePassed: return "This departure time has passed."
        case .sameAsHome: return "The destination is at home, so there is no trip."
        }
    }
}

/// A TomTom estimate as views show it.
public struct DepartureStatus: Hashable, Sendable {
    public let departure: Departure
    /// Older than its freshness lifetime, or kept after an update failed.
    public let isOutOfDate: Bool
    /// A newer estimate has been asked for.
    public let isUpdating: Bool
    /// Why the latest update failed, when it did.
    public let issue: CommuteIssue?

    public init(departure: Departure, isOutOfDate: Bool, isUpdating: Bool, issue: CommuteIssue?) {
        self.departure = departure
        self.isOutOfDate = isOutOfDate
        self.isUpdating = isUpdating
        self.issue = issue
    }
}

/// The estimate state of one trip, there or back. The schedule itself never depends on it.
public enum DepartureState: Hashable, Sendable {
    /// Asking TomTom with no earlier answer to show.
    case loading
    /// A TomTom answer: current, or out of date and marked so.
    case estimate(DepartureStatus)
    /// No estimate, and why.
    case unavailable(CommuteIssue)
    /// Nothing to ask TomTom.
    case notNeeded(DepartureSkipReason)

    public var departure: Departure? {
        if case .estimate(let status) = self { return status.departure }
        return nil
    }
}

/// The trip from home to an occurrence, as the details and the Trip tab show it.
public enum OutboundStatus: Hashable, Sendable {
    /// The ideal arrival is ahead: TomTom's leave-home time for it.
    case plan(DepartureState)
    /// The ideal arrival has passed but the activity has not started: what leaving home now
    /// would mean, which views compare with the start.
    case arrivalPassed(leaveNow: DepartureState)
    /// The activity has started, so there is no trip from home to plan.
    case inProgress
    /// The activity has ended.
    case ended
}
