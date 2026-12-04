import Foundation
import TomTomKit

/// Where an occurrence stands at a moment, which decides what its trip cards show.
public enum ActivityPhase: Hashable, Sendable {
    /// The ideal arrival is ahead, so the trip from home is still to plan.
    case upcoming
    /// The ideal arrival has passed but the activity has not started.
    case arrivalPassed
    /// Started and not ended.
    case inProgress
    /// Ended.
    case ended

    /// An ideal arrival after the start (allowed with a warning) keeps the trip from home
    /// upcoming until that arrival.
    public init(occurrence: Occurrence, now: Date) {
        if now < occurrence.idealArrival {
            self = .upcoming
        } else if now < occurrence.start {
            self = .arrivalPassed
        } else if now < occurrence.end {
            self = .inProgress
        } else {
            self = .ended
        }
    }
}

/// How far around an activity's end the trip home is compared. Only the offered sizes exist,
/// so a window never asks TomTom about more than 13 times.
public struct ReturnWindow: Hashable, Sendable {
    /// Minutes before the end that can be compared.
    public static let beforeChoices = [0, 15, 30, 45, 60, 90, 120]
    /// Minutes after the end; always some, so a time at or after the end is compared.
    public static let afterChoices = [15, 30, 45, 60, 90, 120, 180]
    /// One hour before through one hour after the end.
    public static let standard = ReturnWindow(checkedBefore: 60, after: 60)

    public let minutesBefore: Int
    public let minutesAfter: Int

    /// Nil unless both values are offered choices.
    public init?(minutesBefore: Int, minutesAfter: Int) {
        guard Self.beforeChoices.contains(minutesBefore), Self.afterChoices.contains(minutesAfter) else { return nil }
        self.init(checkedBefore: minutesBefore, after: minutesAfter)
    }

    private init(checkedBefore: Int, after: Int) {
        minutesBefore = checkedBefore
        minutesAfter = after
    }

    public var before: TimeInterval { TimeInterval(minutesBefore * 60) }
    public var after: TimeInterval { TimeInterval(minutesAfter * 60) }
}

extension ReturnWindow: Codable {
    private enum CodingKeys: String, CodingKey {
        case minutesBefore, minutesAfter
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let before = try container.decode(Int.self, forKey: .minutesBefore)
        let after = try container.decode(Int.self, forKey: .minutesAfter)
        guard let window = ReturnWindow(minutesBefore: before, minutesAfter: after) else {
            throw DecodingError.dataCorruptedError(forKey: .minutesBefore, in: container, debugDescription: "Not an offered window size")
        }
        self = window
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(minutesBefore, forKey: .minutesBefore)
        try container.encode(minutesAfter, forKey: .minutesAfter)
    }
}

/// When to leave an activity for home.
public enum ReturnTiming: Hashable, Sendable {
    /// Right away; TomTom is asked without a departure time.
    case now
    /// At a time still ahead.
    case at(Date)

    public var instant: Date? {
        if case .at(let date) = self { return date }
        return nil
    }
}

/// The departure times the trip home compares at one moment.
public struct ReturnSchedule: Hashable, Sendable {
    public enum Window: Hashable, Sendable {
        /// Around the activity's end, as the window is set.
        case planned
        /// The planned window has passed, so the comparison has moved forward with the clock:
        /// now through as long after now as the window reaches past the end.
        case rolling
    }

    public let window: Window
    /// The window around the end, kept when it has passed so it can be named.
    public let planned: ClosedRange<Date>
    /// Where the compared times come from: the planned window, or the window moved forward.
    public let compared: ClosedRange<Date>
    /// Leave now first when the activity has ended (or leaving early is allowed and the person
    /// is there), then the times still ahead, earliest first.
    public let timings: [ReturnTiming]
}

/// Picks the departure times to compare. Everything is elapsed time from the activity's end, so
/// windows keep their real length across daylight-saving changes and past midnight.
public enum ReturnPlanner {
    /// A time less than this far ahead is not asked about; leaving now covers it, and TomTom
    /// would refuse a departure that has passed by the time the request arrives.
    public static let minimumLead: TimeInterval = 60
    static let quarterHour: TimeInterval = 15 * 60
    /// Windows up to three hours compare every quarter hour (at most 13 times); longer ones
    /// every half hour, aligned on the end, plus their edges.
    static let quarterHourWindowLimit: TimeInterval = 3 * 60 * 60

    /// `start` is when the person is first at the activity: its ideal arrival. Only times after
    /// it are compared, so the window never reaches back to before they could be there. (A 9:00
    /// to 9:50 class with an 8:15 arrival compares from 8:50, as the brief asks; times before
    /// 9:00 require leaving early and are marked as before it starts.)
    ///
    /// Once the activity has ended, leaving now is compared with waiting. When the planned
    /// window has passed, the comparison moves forward on its own (no dead end): now through
    /// `window.after` after now, rolling with the clock. During the activity, leaving now is
    /// offered only when `offersLeavingNowEarly` (the person allowed leaving early).
    public static func schedule(activityStart start: Date, activityEnd end: Date, window: ReturnWindow, now: Date, offersLeavingNowEarly: Bool = false) -> ReturnSchedule {
        let windowStart = end.addingTimeInterval(-window.before)
        let planned = min(max(windowStart, start), end)...end.addingTimeInterval(window.after)
        if now >= planned.upperBound {
            let compared = now...now.addingTimeInterval(window.after)
            var timings: [ReturnTiming] = [.now]
            var mark = firstQuarterHour(after: now.addingTimeInterval(minimumLead))
            while mark <= compared.upperBound {
                timings.append(.at(mark))
                mark = mark.addingTimeInterval(quarterHour)
            }
            return ReturnSchedule(window: .rolling, planned: planned, compared: compared, timings: timings)
        }
        let step = window.before + window.after <= quarterHourWindowLimit ? quarterHour : 2 * quarterHour
        let stepsBefore = Int((window.before / step).rounded(.down))
        let stepsAfter = Int((window.after / step).rounded(.down))
        var instants = (-stepsBefore...stepsAfter).map { end.addingTimeInterval(TimeInterval($0) * step) }
        if instants.first != windowStart {
            instants.insert(windowStart, at: 0)
        }
        if instants.last != planned.upperBound {
            instants.append(planned.upperBound)
        }
        let ahead = instants
            .filter { $0 > start && $0.timeIntervalSince(now) >= minimumLead }
            .map(ReturnTiming.at)
        let leavesNow = now >= end || (offersLeavingNowEarly && now >= start)
        return ReturnSchedule(window: .planned, planned: planned, compared: planned, timings: (leavesNow ? [.now] : []) + ahead)
    }

    /// The times compared for a later occurrence's forecast: from its end through the window's
    /// part after the end, every quarter hour. Leaving early is chosen per occurrence, on the
    /// day, so a forecast does not ask about it. Times less than a minute away are left out.
    public static func forecastSchedule(activityEnd end: Date, window: ReturnWindow, now: Date) -> ReturnSchedule {
        let planned = end...end.addingTimeInterval(window.after)
        var instants: [Date] = []
        var mark = end
        while mark <= planned.upperBound {
            instants.append(mark)
            mark = mark.addingTimeInterval(quarterHour)
        }
        if instants.last != planned.upperBound {
            instants.append(planned.upperBound)
        }
        let ahead = instants.filter { $0.timeIntervalSince(now) >= minimumLead }.map(ReturnTiming.at)
        return ReturnSchedule(window: .planned, planned: planned, compared: planned, timings: ahead)
    }

    /// The first quarter-hour mark at or after `instant`. Every zone's offset is a whole number
    /// of quarter hours, so these are local quarter hours too.
    static func firstQuarterHour(after instant: Date) -> Date {
        Date(timeIntervalSince1970: (instant.timeIntervalSince1970 / quarterHour).rounded(.up) * quarterHour)
    }
}

/// One departure time on the way home and what TomTom says about it.
public struct ReturnOption: Identifiable, Hashable, Sendable {
    public let timing: ReturnTiming
    public let trip: TripKey
    public let state: DepartureState
    /// Leaving at this time means leaving before the activity ends.
    public let requiresLeavingEarly: Bool

    public init(timing: ReturnTiming, trip: TripKey, state: DepartureState, requiresLeavingEarly: Bool) {
        self.timing = timing
        self.trip = trip
        self.state = state
        self.requiresLeavingEarly = requiresLeavingEarly
    }

    public var id: ReturnTiming { timing }

    public func leaveAt(now: Date) -> Date {
        timing.instant ?? now
    }

    public var travelTime: TimeInterval? { state.departure?.travelTime }

    /// Why the latest request for this time failed, also while an earlier estimate is shown.
    public var latestIssue: CommuteIssue? {
        switch state {
        case .unavailable(let issue): return issue
        case .estimate(let status): return status.issue
        case .loading, .notNeeded: return nil
        }
    }

    /// One drive after leaving. Leaving now counts from the clock, not from when TomTom answered.
    public func arrivalHome(now: Date) -> Date? {
        travelTime.map { leaveAt(now: now).addingTimeInterval($0) }
    }
}

/// Which compared departures can be recommended on the way home.
public enum ReturnRecommender {
    /// Drives within this of each other count as about the same.
    public static let similarTravelTime: TimeInterval = 2 * 60

    /// Options that can be recommended: they have an estimate, have not passed, and do not leave
    /// before the end unless leaving early is allowed.
    public static func eligible(_ options: [ReturnOption], allowsLeavingEarly: Bool, now: Date) -> [ReturnOption] {
        options.filter { option in
            guard option.travelTime != nil else { return false }
            if option.requiresLeavingEarly && !allowsLeavingEarly { return false }
            if let instant = option.timing.instant, instant < now { return false }
            return true
        }
    }
}

/// The trip home from one occurrence, as the details show it: the compared departures and the
/// advice drawn from them with the person's limits.
public struct ReturnPlan: Hashable, Sendable {
    /// Where the trip home starts: the activity's place.
    public let from: Place
    /// Where it ends: home.
    public let to: Place
    /// When the activity starts; earlier departures skip it, which the list says.
    public let activityStart: Date
    public let activityEnd: Date
    public let phase: ActivityPhase
    public let window: ReturnWindow
    public let waitLimit: WaitLimit
    public let schedule: ReturnSchedule
    public let options: [ReturnOption]
    /// Leave now, wait, or leave early; nil until some time has an estimate.
    public let advice: LeaveTimeAdvice?
    public let allowsLeavingEarly: Bool
    /// Why there is no trip home, such as an activity at home.
    public let skipReason: DepartureSkipReason?

    public init(
        from: Place,
        to: Place,
        activityStart: Date,
        activityEnd: Date,
        phase: ActivityPhase,
        window: ReturnWindow,
        waitLimit: WaitLimit,
        schedule: ReturnSchedule,
        options: [ReturnOption],
        advice: LeaveTimeAdvice?,
        allowsLeavingEarly: Bool,
        skipReason: DepartureSkipReason?
    ) {
        self.from = from
        self.to = to
        self.activityStart = activityStart
        self.activityEnd = activityEnd
        self.phase = phase
        self.window = window
        self.waitLimit = waitLimit
        self.schedule = schedule
        self.options = options
        self.advice = advice
        self.allowsLeavingEarly = allowsLeavingEarly
        self.skipReason = skipReason
    }

    /// The departure the advice points to.
    public var recommended: ReturnOption? { advice?.recommended }

    /// The route's length from any estimate, for the route line.
    public var lengthInMeters: Int? {
        options.lazy.compactMap { $0.state.departure?.lengthInMeters }.first
    }

    /// The route the map draws: the recommended time's, else any estimate's.
    public var path: [GeoCoordinate] {
        if let path = recommended?.state.departure?.path, path.count > 1 { return path }
        return options.lazy.compactMap { $0.state.departure?.path }.first { $0.count > 1 } ?? []
    }

    /// One label per option keyed by its timing, as the list shows it.
    public func labelsByTiming(now: Date) -> [ReturnTiming: String] {
        Dictionary(zip(options.map(\.id), leaveLabels(now: now)), uniquingKeysWith: { first, _ in first })
    }

    public func exceedsWaitLimit(_ option: ReturnOption, now: Date) -> Bool {
        LeaveTimeAdvisor.exceedsWaitLimit(option, activityEnd: activityEnd, now: now, waitLimit: waitLimit)
    }

    /// The issue every option's latest request ran into, when they all failed the same way,
    /// whether or not earlier estimates are still shown.
    public var sharedIssue: CommuteIssue? {
        let issues = options.map(\.latestIssue)
        guard let first = issues.first, let issue = first, issues.allSatisfy({ $0 == issue }) else { return nil }
        return issue
    }

    /// Nothing has an answer yet and something is being asked.
    public var isWaiting: Bool {
        !options.isEmpty && options.allSatisfy { $0.travelTime == nil } && options.contains { $0.state == .loading }
    }

    /// Some option failed in a way that asking again may fix.
    public var canRetry: Bool {
        options.contains { $0.latestIssue?.recovery == .retry }
    }

    /// Some compared time leaves before the activity ends.
    public var hasEarlyOptions: Bool {
        options.contains(where: \.requiresLeavingEarly)
    }

    /// One label per option, in order: "Leave now", "5:30 PM", "Fri 12:15 AM", or with the zone
    /// when two times would read the same. The list and the recommendation both use these.
    public func leaveLabels(now: Date) -> [String] {
        let labels = Fmt.optionTimes(options.map { $0.leaveAt(now: now) }, reference: schedule.compared.lowerBound)
        return zip(options, labels).map { option, label in option.timing == .now ? "Leave now" : label }
    }
}
