import Foundation

/// The Calendar tab's three views. The choice is remembered in the preferences.
public enum CalendarMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case day, week, month

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .day: return "Day"
        case .week: return "Week"
        case .month: return "Month"
        }
    }

    /// What previous and next move by, for accessibility labels: "Previous week".
    public var unitName: String {
        switch self {
        case .day: return "day"
        case .week: return "week"
        case .month: return "month"
        }
    }
}

/// Pure date math for the Calendar tab, in the display zone with Sunday-to-Saturday weeks.
/// Views place what this returns; they never add days themselves.
public struct CalendarNavigator: Sendable {
    public let calendar: Calendar

    public init(timeZone: TimeZone = Fmt.displayZone) {
        calendar = .gregorian(in: timeZone)
    }

    public var timeZone: TimeZone { calendar.timeZone }

    public func today(now: Date) -> LocalDate {
        LocalDate(now, in: calendar)
    }

    /// One step back or forward in `mode`: a day, a week, or a month. A month step keeps the
    /// day of the month when it exists and otherwise lands on the month's last day.
    public func moved(_ date: LocalDate, by steps: Int, in mode: CalendarMode) -> LocalDate {
        switch mode {
        case .day: return date.adding(days: steps, in: calendar)
        case .week: return date.adding(days: 7 * steps, in: calendar)
        case .month: return date.adding(months: steps, in: calendar)
        }
    }

    /// Sunday through Saturday of the week containing `date`.
    public func week(containing date: LocalDate) -> [LocalDate] {
        let sunday = date.adding(days: 1 - date.weekday(in: calendar), in: calendar)
        return (0..<7).map { sunday.adding(days: $0, in: calendar) }
    }

    /// The month grid: whole Sunday-to-Saturday weeks from the week of the 1st to the week of
    /// the last day, so 4 to 6 rows. Days of the neighboring months fill the edges.
    public func monthWeeks(containing date: LocalDate) -> [[LocalDate]] {
        let first = date.firstOfMonth
        let last = LocalDate(year: date.year, month: date.month, day: LocalDate.daysInMonth(year: date.year, month: date.month))
        var weeks: [[LocalDate]] = []
        var weekStart = week(containing: first)[0]
        while weekStart <= last && weeks.count < 6 {
            weeks.append((0..<7).map { weekStart.adding(days: $0, in: calendar) })
            weekStart = weekStart.adding(days: 7, in: calendar)
        }
        return weeks
    }

    public func isSameMonth(_ lhs: LocalDate, _ rhs: LocalDate) -> Bool {
        lhs.year == rhs.year && lhs.month == rhs.month
    }

    /// The instants `date` covers in the display zone.
    public func range(of date: LocalDate) -> Range<Date> {
        if let range = date.range(in: calendar) {
            return range
        }
        let start = date.noon(in: calendar) ?? Date(timeIntervalSinceReferenceDate: 0)
        return start..<start.addingTimeInterval(86_400)
    }

    /// Everything one view shows: the day, the week, or the whole month grid.
    public func visibleRange(for mode: CalendarMode, containing date: LocalDate) -> Range<Date> {
        let days: [LocalDate]
        switch mode {
        case .day: days = [date]
        case .week: days = week(containing: date)
        case .month: days = monthWeeks(containing: date).flatMap { $0 }
        }
        guard let first = days.first, let last = days.last else { return range(of: date) }
        return range(of: first).lowerBound..<range(of: last).upperBound
    }

    /// Header title: "Wednesday, Nov 4", "Nov 1 – 7, 2026", or "November 2026".
    public func title(for date: LocalDate, mode: CalendarMode, today: LocalDate) -> String {
        switch mode {
        case .day:
            let text = Fmt.day(date)
            return date.year == today.year ? text : "\(text), \(date.year)"
        case .week:
            let days = week(containing: date)
            guard let first = days.first, let last = days.last else { return "" }
            return Fmt.weekRange(from: first, to: last)
        case .month:
            return Fmt.monthYear(date)
        }
    }

    /// True when the view for `mode` already shows `today`, so Today would not move it.
    public func shows(_ today: LocalDate, from date: LocalDate, in mode: CalendarMode) -> Bool {
        switch mode {
        case .day: return date == today
        case .week: return week(containing: date).contains(today)
        case .month: return isSameMonth(date, today)
        }
    }
}
