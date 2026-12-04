import Foundation

/// Identity of one occurrence: the activity plus the local day it starts on, in the activity's
/// zone. Details, departures, and reminders key on it; there is no other occurrence identity.
public struct OccurrenceID: Hashable, Codable, Sendable, CustomStringConvertible {
    public let activityID: UUID
    public let date: LocalDate

    public init(activityID: UUID, date: LocalDate) {
        self.activityID = activityID
        self.date = date
    }

    public var description: String { "\(activityID.uuidString)@\(date)" }
}

/// One concrete occurrence of an activity, resolved to instants.
public struct Occurrence: Identifiable, Hashable, Sendable {
    public let id: OccurrenceID
    public let activity: Activity
    public let start: Date
    public let end: Date
    public let idealArrival: Date

    public init(id: OccurrenceID, activity: Activity, start: Date, end: Date, idealArrival: Date) {
        self.id = id
        self.activity = activity
        self.start = start
        self.end = end
        self.idealArrival = idealArrival
    }

    public var title: String { activity.title }
    public var isSample: Bool { activity.isSample }
    public var isRepeating: Bool { activity.isRepeating }
    public var isDetached: Bool { activity.detachedFrom != nil }
    public var duration: TimeInterval { end.timeIntervalSince(start) }
    /// Seconds from the ideal arrival to the start; negative when the arrival is after the start.
    public var lead: TimeInterval { start.timeIntervalSince(idealArrival) }
    /// The activity block itself, start to end.
    public var activityInterval: Range<Date> { start..<end }
    /// What the calendar includes: the ideal arrival through the end.
    public var coverage: Range<Date> { min(idealArrival, start)..<max(end, idealArrival) }
}

/// The only way occurrences are made. Each date is resolved in the activity's own zone through
/// `LocalTimeResolver`, so wall times survive daylight-saving changes.
public enum OccurrenceExpander {
    /// The occurrence on `date`, or `nil` when the activity does not occur that day or a time
    /// cannot be resolved.
    public static func occurrence(of activity: Activity, on date: LocalDate) -> Occurrence? {
        guard activity.occurs(on: date) else { return nil }
        return resolve(activity, on: date)
    }

    /// Occurrences whose ideal-arrival-to-end span overlaps `range`, sorted by start.
    public static func occurrences(of activities: [Activity], in range: Range<Date>) -> [Occurrence] {
        guard !range.isEmpty else { return [] }
        var result: [Occurrence] = []
        for activity in activities {
            let calendar = activity.calendar
            // Arrival the day before, an overnight end, and a zone other than the range's can each
            // reach a day past the range's local dates, so look a few days beyond both ends.
            let first = LocalDate(range.lowerBound, in: calendar).adding(days: -3, in: calendar)
            let last = LocalDate(range.upperBound, in: calendar).adding(days: 2, in: calendar)
            for date in candidateDates(of: activity, from: first, through: last, calendar: calendar) {
                if let occurrence = resolve(activity, on: date), occurrence.coverage.overlaps(range) {
                    result.append(occurrence)
                }
            }
        }
        return result.sorted { lhs, rhs in
            if lhs.start != rhs.start { return lhs.start < rhs.start }
            if lhs.end != rhs.end { return lhs.end < rhs.end }
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }
    }

    /// The first occurrence that starts after `instant`, looking at most `limit` days ahead.
    public static func nextOccurrence(of activity: Activity, after instant: Date, limit: Int = 400) -> Occurrence? {
        let calendar = activity.calendar
        var date = max(activity.date, LocalDate(instant, in: calendar).adding(days: -1, in: calendar))
        for _ in 0..<max(1, limit) {
            if let occurrence = occurrence(of: activity, on: date), occurrence.start > instant {
                return occurrence
            }
            if !activity.isRepeating && date >= activity.date {
                return nil
            }
            date = date.adding(days: 1, in: calendar)
        }
        return nil
    }

    /// The next occurrence of the weekly series `occurrence` belongs to that starts after
    /// `instant`, counting occurrences of it changed into one-time activities, which the series
    /// skips. Nil for an activity that is not part of a series. Never assumes a next day: the
    /// series' own weekdays and skipped dates decide.
    public static func nextInSeries(of occurrence: Occurrence, in activities: [Activity], after instant: Date) -> Occurrence? {
        let seriesID: UUID
        if occurrence.activity.isRepeating {
            seriesID = occurrence.activity.id
        } else if let link = occurrence.activity.detachedFrom {
            seriesID = link.seriesID
        } else {
            return nil
        }
        var candidates: [Occurrence] = []
        if let series = activities.first(where: { $0.id == seriesID && $0.isRepeating }),
           let next = nextOccurrence(of: series, after: instant) {
            candidates.append(next)
        }
        for activity in activities where activity.detachedFrom?.seriesID == seriesID {
            if let moved = self.occurrence(of: activity, on: activity.date), moved.start > instant {
                candidates.append(moved)
            }
        }
        return candidates.filter { $0.id != occurrence.id }.min { $0.start < $1.start }
    }

    private static func candidateDates(of activity: Activity, from first: LocalDate, through last: LocalDate, calendar: Calendar) -> [LocalDate] {
        guard activity.isRepeating else {
            return (first...last).contains(activity.date) ? [activity.date] : []
        }
        var dates: [LocalDate] = []
        var date = max(first, activity.date)
        var guardCount = 0
        while date <= last && guardCount < 800 {
            if activity.occurs(on: date) {
                dates.append(date)
            }
            date = date.adding(days: 1, in: calendar)
            guardCount += 1
        }
        return dates
    }

    private static func resolve(_ activity: Activity, on date: LocalDate) -> Occurrence? {
        let calendar = activity.calendar
        guard let start = LocalTimeResolver.instant(of: activity.startTime, on: date, in: calendar) else { return nil }
        let endDate = activity.endsNextDay ? date.adding(days: 1, in: calendar) : date
        let arrivalDate = date.adding(days: activity.arrivalDayOffset, in: calendar)
        guard let end = LocalTimeResolver.instant(of: activity.endTime, on: endDate, in: calendar),
              let arrival = LocalTimeResolver.instant(of: activity.arrivalTime, on: arrivalDate, in: calendar),
              end > start else { return nil }
        return Occurrence(
            id: OccurrenceID(activityID: activity.id, date: date),
            activity: activity,
            start: start,
            end: end,
            idealArrival: arrival
        )
    }
}
