import Foundation

extension Calendar {
    /// A Gregorian calendar in `zone` whose weeks run Sunday to Saturday.
    public static func gregorian(in zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.firstWeekday = 1
        return calendar
    }
}

/// A day on the calendar without a time zone, such as the day an occurrence starts in its
/// activity's zone or the day selected in the Calendar tab. Day arithmetic goes through noon,
/// which exists in every zone, so it never lands in a daylight-saving gap.
public struct LocalDate: Hashable, Comparable, Sendable, CustomStringConvertible {
    public let year: Int
    public let month: Int
    public let day: Int

    /// Out-of-range values are clamped: month to 1 through 12, day to the length of that month.
    public init(year: Int, month: Int, day: Int) {
        let clampedMonth = min(12, max(1, month))
        self.year = year
        self.month = clampedMonth
        self.day = min(LocalDate.daysInMonth(year: year, month: clampedMonth), max(1, day))
    }

    /// The day `instant` falls on in `calendar`'s time zone.
    public init(_ instant: Date, in calendar: Calendar) {
        let parts = calendar.dateComponents([.year, .month, .day], from: instant)
        self.init(year: parts.year ?? 2001, month: parts.month ?? 1, day: parts.day ?? 1)
    }

    /// Parses `yyyy-MM-dd`; `nil` for anything else, including days a month does not have.
    public init?(isoString: String) {
        let parts = isoString.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              (1...12).contains(month), day >= 1, day <= LocalDate.daysInMonth(year: year, month: month) else {
            return nil
        }
        self.init(year: year, month: month, day: day)
    }

    public static func < (lhs: LocalDate, rhs: LocalDate) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }

    public var description: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    static func daysInMonth(year: Int, month: Int) -> Int {
        switch month {
        case 2:
            let isLeap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
            return isLeap ? 29 : 28
        case 4, 6, 9, 11:
            return 30
        default:
            return 31
        }
    }

    /// Noon on this day, a safe instant to stand for the whole day.
    public func noon(in calendar: Calendar) -> Date? {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))
    }

    /// The first instant of this day in `calendar`'s zone (midnight, or the first instant after
    /// a gap in zones whose clocks change at midnight).
    public func start(in calendar: Calendar) -> Date? {
        noon(in: calendar).map { calendar.startOfDay(for: $0) }
    }

    /// The instants this day covers in `calendar`'s zone: 23, 24, or 25 hours.
    public func range(in calendar: Calendar) -> Range<Date>? {
        guard let start = start(in: calendar),
              let end = adding(days: 1, in: calendar).start(in: calendar),
              start < end else { return nil }
        return start..<end
    }

    public func adding(days: Int, in calendar: Calendar) -> LocalDate {
        guard days != 0 else { return self }
        guard let noon = noon(in: calendar), let moved = calendar.date(byAdding: .day, value: days, to: noon) else { return self }
        return LocalDate(moved, in: calendar)
    }

    /// Moves by whole months, keeping the day of the month when it exists and otherwise using
    /// the month's last day (January 31 plus one month is February 28 or 29).
    public func adding(months: Int, in calendar: Calendar) -> LocalDate {
        guard months != 0 else { return self }
        let index = year * 12 + (month - 1) + months
        let newYear = Int((Double(index) / 12).rounded(.down))
        let newMonth = index - newYear * 12 + 1
        return LocalDate(year: newYear, month: newMonth, day: day)
    }

    /// Calendar weekday: 1 is Sunday and 7 is Saturday.
    public func weekday(in calendar: Calendar) -> Int {
        guard let noon = noon(in: calendar) else { return 1 }
        return calendar.component(.weekday, from: noon)
    }

    /// Whole days from this day to `other`; negative when `other` is earlier.
    public func days(until other: LocalDate, in calendar: Calendar) -> Int {
        guard let from = noon(in: calendar), let to = other.noon(in: calendar) else { return 0 }
        return calendar.dateComponents([.day], from: from, to: to).day ?? 0
    }

    /// The first day of this day's month.
    public var firstOfMonth: LocalDate {
        LocalDate(year: year, month: month, day: 1)
    }
}

extension LocalDate: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard let value = LocalDate(isoString: text) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Expected a date such as 2026-11-04")
        }
        self = value
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}

/// A wall-clock time of day with minute precision.
public struct LocalTime: Hashable, Comparable, Sendable, CustomStringConvertible {
    public let hour: Int
    public let minute: Int

    /// Out-of-range values are clamped to 0 through 23 and 0 through 59.
    public init(hour: Int, minute: Int) {
        self.hour = min(23, max(0, hour))
        self.minute = min(59, max(0, minute))
    }

    /// Wraps around midnight, so -15 is 11:45 PM.
    public init(minutesSinceMidnight: Int) {
        let wrapped = ((minutesSinceMidnight % 1_440) + 1_440) % 1_440
        self.init(hour: wrapped / 60, minute: wrapped % 60)
    }

    /// The wall time of `instant` in `calendar`'s zone, seconds dropped.
    public init(_ instant: Date, in calendar: Calendar) {
        let parts = calendar.dateComponents([.hour, .minute], from: instant)
        self.init(hour: parts.hour ?? 0, minute: parts.minute ?? 0)
    }

    /// Parses `HH:mm` on a 24-hour clock.
    public init?(isoString: String) {
        let parts = isoString.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0].count == 2, parts[1].count == 2,
              let hour = Int(parts[0]), let minute = Int(parts[1]),
              (0...23).contains(hour), (0...59).contains(minute) else {
            return nil
        }
        self.init(hour: hour, minute: minute)
    }

    public var minutesSinceMidnight: Int { hour * 60 + minute }

    public func adding(minutes: Int) -> LocalTime {
        LocalTime(minutesSinceMidnight: minutesSinceMidnight + minutes)
    }

    public static func < (lhs: LocalTime, rhs: LocalTime) -> Bool {
        lhs.minutesSinceMidnight < rhs.minutesSinceMidnight
    }

    public var description: String {
        String(format: "%02d:%02d", hour, minute)
    }
}

extension LocalTime: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard let value = LocalTime(isoString: text) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Expected a time such as 08:15")
        }
        self = value
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}

/// Turns a wall time on a local day into an instant. The daylight-saving policy: a wall time
/// the clocks skip (2:30 AM when they spring forward) resolves to the first instant after the
/// gap, 3:00 AM; a wall time that happens twice (1:30 AM when they fall back) resolves to its
/// first occurrence, the one before the change. Recurring times always resolve through here,
/// never by adding multiples of 86 400 seconds.
public enum LocalTimeResolver {
    public static func instant(of time: LocalTime, on date: LocalDate, in calendar: Calendar) -> Date? {
        guard let dayStart = date.start(in: calendar) else { return nil }
        return calendar.date(
            bySettingHour: time.hour,
            minute: time.minute,
            second: 0,
            of: dayStart,
            matchingPolicy: .nextTime,
            repeatedTimePolicy: .first,
            direction: .forward
        )
    }

    /// True when the clocks skip `time` on `date`, so it resolves to a later wall time.
    public static func isSkipped(_ time: LocalTime, on date: LocalDate, in calendar: Calendar) -> Bool {
        guard let instant = instant(of: time, on: date, in: calendar) else { return false }
        return LocalTime(instant, in: calendar) != time || LocalDate(instant, in: calendar) != date
    }
}
