import Foundation

/// The editor's pending values. Nothing here is saved until `WaitItOutModel.saveDraft()`
/// validates it; the leave-home time is never a field.
public struct ActivityDraft: Hashable, Sendable {
    /// What saving the draft changes.
    public enum Scope: Hashable, Sendable {
        /// Adds a new activity.
        case new
        /// Replaces a one-time activity.
        case activity(UUID)
        /// Replaces a weekly series: every occurrence except ones changed on their own.
        case series(UUID)
        /// Changes one occurrence of a series. Saving skips that date in the series and adds a
        /// one-time activity in its place, so no other occurrence changes.
        case occurrence(OccurrenceID)
    }

    public let scope: Scope
    public var title: String
    public var date: LocalDate
    public var startTime: LocalTime
    public var endTime: LocalTime
    public var arrivalTime: LocalTime
    public var timeZoneIdentifier: String
    public var destination: Destination
    public var repeats: Bool
    public var repeatWeekdays: Set<Int>
    public let isSample: Bool

    public init(
        scope: Scope,
        title: String,
        date: LocalDate,
        startTime: LocalTime,
        endTime: LocalTime,
        arrivalTime: LocalTime,
        timeZoneIdentifier: String,
        destination: Destination,
        repeats: Bool,
        repeatWeekdays: Set<Int>,
        isSample: Bool
    ) {
        self.scope = scope
        self.title = title
        self.date = date
        self.startTime = startTime
        self.endTime = endTime
        self.arrivalTime = arrivalTime
        self.timeZoneIdentifier = timeZoneIdentifier
        self.destination = destination
        self.repeats = repeats
        self.repeatWeekdays = repeatWeekdays
        self.isSample = isSample
    }

    /// A new one-hour activity with an ideal arrival 30 minutes before the start.
    public static func newActivity(
        on date: LocalDate,
        start: LocalTime,
        end: LocalTime? = nil,
        timeZoneIdentifier: String = ScheduleDefaults.campusTimeZone.identifier
    ) -> ActivityDraft {
        ActivityDraft(
            scope: .new,
            title: "",
            date: date,
            startTime: start,
            endTime: end ?? start.adding(minutes: 60),
            arrivalTime: start.adding(minutes: -30),
            timeZoneIdentifier: timeZoneIdentifier,
            destination: .campus,
            repeats: false,
            repeatWeekdays: [],
            isSample: false
        )
    }

    /// Edits a one-time activity, or every occurrence of a series.
    public init(editing activity: Activity) {
        self.init(
            scope: activity.isRepeating ? .series(activity.id) : .activity(activity.id),
            title: activity.title,
            date: activity.date,
            startTime: activity.startTime,
            endTime: activity.endTime,
            arrivalTime: activity.arrivalTime,
            timeZoneIdentifier: activity.timeZoneIdentifier,
            destination: activity.destination,
            repeats: activity.isRepeating,
            repeatWeekdays: activity.repeatWeekdays,
            isSample: activity.isSample
        )
    }

    /// Edits only `occurrence` of its series. The draft starts as that occurrence and cannot repeat.
    public init(editingOccurrence occurrence: Occurrence) {
        let activity = occurrence.activity
        self.init(
            scope: activity.isRepeating ? .occurrence(occurrence.id) : .activity(activity.id),
            title: activity.title,
            date: occurrence.id.date,
            startTime: activity.startTime,
            endTime: activity.endTime,
            arrivalTime: activity.arrivalTime,
            timeZoneIdentifier: activity.timeZoneIdentifier,
            destination: activity.destination,
            repeats: false,
            repeatWeekdays: [],
            isSample: activity.isSample
        )
    }

    public var trimmedTitle: String {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// True when the editor offers repeat days: never for a single changed occurrence.
    public var allowsRepeat: Bool {
        if case .occurrence = scope { return false }
        return true
    }

    public var effectiveRepeatWeekdays: Set<Int> {
        repeats && allowsRepeat ? repeatWeekdays : []
    }

    public var endsNextDay: Bool { endTime <= startTime }

    /// The ideal arrival's day relative to the start day. The editor picks a time only, so the
    /// arrival is the instance of that time closest to the start: 11:45 PM for a 12:30 AM start
    /// is the evening before, and 9:15 AM for a 9:00 AM start is 15 minutes after it.
    public var arrivalDayOffset: Int {
        ActivityDraft.arrivalDayOffset(arrival: arrivalTime, start: startTime)
    }

    public static func arrivalDayOffset(arrival: LocalTime, start: LocalTime) -> Int {
        let difference = arrival.minutesSinceMidnight - start.minutesSinceMidnight
        if difference > 720 { return -1 }
        if difference < -720 { return 1 }
        return 0
    }

    public var timeZone: TimeZone {
        TimeZone(identifier: timeZoneIdentifier) ?? ScheduleDefaults.campusTimeZone
    }

    /// The activity this draft saves as. `id`, `skippedDates`, and `detachedFrom` come from the
    /// caller, which knows what the scope replaces.
    public func activity(id: UUID, skippedDates: Set<LocalDate> = [], detachedFrom: SeriesLink? = nil) -> Activity {
        let weekdays = effectiveRepeatWeekdays
        return Activity(
            id: id,
            title: trimmedTitle,
            date: date,
            startTime: startTime,
            endTime: endTime,
            arrivalTime: arrivalTime,
            arrivalDayOffset: arrivalDayOffset,
            timeZoneIdentifier: timeZoneIdentifier,
            destination: destination,
            repeatWeekdays: weekdays,
            skippedDates: weekdays.isEmpty ? [] : skippedDates,
            detachedFrom: detachedFrom,
            isSample: isSample
        )
    }

    /// The draft as an occurrence on its own date, for previews, validation, and its estimate.
    public var previewOccurrence: Occurrence? {
        var activity = activity(id: UUID())
        activity.repeatWeekdays = []
        return OccurrenceExpander.occurrence(of: activity, on: date)
    }

    /// False when the only differences are ones saving would ignore: whitespace around the
    /// title and repeat days while repeating is off.
    public func hasChanges(comparedTo original: ActivityDraft) -> Bool {
        trimmedTitle != original.trimmedTitle
            || date != original.date
            || startTime != original.startTime
            || endTime != original.endTime
            || arrivalTime != original.arrivalTime
            || timeZoneIdentifier != original.timeZoneIdentifier
            || destination != original.destination
            || effectiveRepeatWeekdays != original.effectiveRepeatWeekdays
    }

    /// Moves the start, keeping the duration and the arrival lead in wall-clock minutes.
    public mutating func moveStart(to newStart: LocalTime) {
        let delta = newStart.minutesSinceMidnight - startTime.minutesSinceMidnight
        startTime = newStart
        endTime = endTime.adding(minutes: delta)
        arrivalTime = arrivalTime.adding(minutes: delta)
    }

    /// Moves the date. A series that repeats on that one weekday only ("every Tuesday") follows
    /// the new weekday; a series with several days keeps them and validation asks for the new one.
    public mutating func moveDate(to newDate: LocalDate) {
        let calendar = Calendar.gregorian(in: timeZone)
        let oldWeekday = date.weekday(in: calendar)
        if repeats && repeatWeekdays == [oldWeekday] {
            repeatWeekdays = [newDate.weekday(in: calendar)]
        }
        date = newDate
    }
}
