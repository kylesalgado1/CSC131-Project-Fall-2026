import Foundation

/// Text for dates, times, durations, and distances. Times are shown in the Calendar's zone
/// (the campus zone) unless a zone is passed, such as an activity's own.
public enum Fmt {
    public static let displayZone = ScheduleDefaults.campusTimeZone
    static let locale = Locale(identifier: "en_US")

    private static func style(_ zone: TimeZone?) -> Date.FormatStyle {
        let zone = zone ?? displayZone
        return Date.FormatStyle(locale: locale, calendar: .gregorian(in: zone), timeZone: zone)
    }

    /// ICU puts a narrow no-break space before AM and PM; plain spaces keep text predictable.
    private static func plain(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{202F}", with: " ")
    }

    /// "9:00 AM"
    public static func time(_ date: Date, in zone: TimeZone? = nil) -> String {
        plain(date.formatted(style(zone).hour().minute()))
    }

    /// "9 AM"
    public static func hour(_ date: Date, in zone: TimeZone? = nil) -> String {
        plain(date.formatted(style(zone).hour()))
    }

    /// "Wednesday, November 4"
    public static func day(_ date: Date, in zone: TimeZone? = nil) -> String {
        date.formatted(style(zone).weekday(.wide).month(.wide).day())
    }

    /// "Wed, Nov 4"
    public static func shortDay(_ date: Date, in zone: TimeZone? = nil) -> String {
        date.formatted(style(zone).weekday(.abbreviated).month(.abbreviated).day())
    }

    /// "Wed, Nov 4, 2026"
    public static func shortDayWithYear(_ date: Date, in zone: TimeZone? = nil) -> String {
        date.formatted(style(zone).weekday(.abbreviated).month(.abbreviated).day().year())
    }

    /// "Wed"
    public static func weekday(_ date: Date, in zone: TimeZone? = nil) -> String {
        date.formatted(style(zone).weekday(.abbreviated))
    }

    /// "Nov 4"
    public static func monthDay(_ date: Date, in zone: TimeZone? = nil) -> String {
        date.formatted(style(zone).month(.abbreviated).day())
    }

    /// "November 2026"
    public static func monthYear(_ date: Date, in zone: TimeZone? = nil) -> String {
        date.formatted(style(zone).month(.wide).year())
    }

    /// "4"
    public static func dayNumber(_ date: LocalDate) -> String {
        String(date.day)
    }

    /// A local date as text, read at noon in the display zone.
    public static func day(_ date: LocalDate) -> String {
        noon(of: date).map { day($0) } ?? date.description
    }

    public static func shortDay(_ date: LocalDate) -> String {
        noon(of: date).map { shortDay($0) } ?? date.description
    }

    public static func shortDayWithYear(_ date: LocalDate) -> String {
        noon(of: date).map { shortDayWithYear($0) } ?? date.description
    }

    public static func monthYear(_ date: LocalDate) -> String {
        noon(of: date).map { monthYear($0) } ?? date.description
    }

    private static func noon(of date: LocalDate) -> Date? {
        date.noon(in: .gregorian(in: displayZone))
    }

    /// "9:00 AM" for a wall time.
    public static func wallTime(_ time: LocalTime) -> String {
        let hour12 = time.hour % 12 == 0 ? 12 : time.hour % 12
        return String(format: "%d:%02d %@", hour12, time.minute, time.hour < 12 ? "AM" : "PM")
    }

    /// "Nov 1 – 7, 2026", "Oct 25 – Nov 1, 2026", or "Dec 27, 2026 – Jan 2, 2027".
    public static func weekRange(from first: LocalDate, to last: LocalDate) -> String {
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        let firstMonth = months[first.month - 1]
        let lastMonth = months[last.month - 1]
        if first.year != last.year {
            return "\(firstMonth) \(first.day), \(first.year) – \(lastMonth) \(last.day), \(last.year)"
        }
        if first.month != last.month {
            return "\(firstMonth) \(first.day) – \(lastMonth) \(last.day), \(last.year)"
        }
        return "\(firstMonth) \(first.day) – \(last.day), \(last.year)"
    }

    public static let weekdayNames = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
    public static let weekdayShortNames = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    public static let weekdayLetters = ["S", "M", "T", "W", "T", "F", "S"]

    /// Calendar weekday 1 (Sunday) to 7 (Saturday) as "Wednesday".
    public static func weekdayName(_ weekday: Int) -> String {
        weekdayNames.indices.contains(weekday - 1) ? weekdayNames[weekday - 1] : "that day"
    }

    /// "Mon, Wed, Fri", "Weekdays", or "Every day".
    public static func repeatDays(_ days: Set<Int>) -> String {
        if days == Set(1...7) { return "Every day" }
        if days == Set(2...6) { return "Weekdays" }
        if days == [1, 7] { return "Weekends" }
        return days.sorted()
            .compactMap { weekdayShortNames.indices.contains($0 - 1) ? weekdayShortNames[$0 - 1] : nil }
            .joined(separator: ", ")
    }

    /// "1 hour 5 minutes", for sentences.
    public static func duration(minutes: Int) -> String {
        let minutes = max(0, minutes)
        let hours = minutes / 60
        let rest = minutes % 60
        let hourText = "\(hours) hour\(hours == 1 ? "" : "s")"
        let minuteText = "\(rest) minute\(rest == 1 ? "" : "s")"
        if hours == 0 { return minuteText }
        if rest == 0 { return hourText }
        return "\(hourText) \(minuteText)"
    }

    /// "1 hr 5 min", for compact rows.
    public static func shortDuration(_ interval: TimeInterval) -> String {
        let minutes = max(0, Int((interval / 60).rounded()))
        let hours = minutes / 60
        let rest = minutes % 60
        if hours == 0 { return "\(rest) min" }
        if rest == 0 { return "\(hours) hr" }
        return "\(hours) hr \(rest) min"
    }

    /// A drive, rounded up to the minute: "37 min" for 36 minutes 36 seconds. Leave times are cut
    /// to the minute and arrivals round up, so leave plus drive equals the arrival on screen.
    public static func drive(_ interval: TimeInterval) -> String {
        shortDuration(TimeInterval(driveMinutes(interval) * 60))
    }

    /// The whole minutes `drive` shows, so drives are compared the way they read.
    public static func driveMinutes(_ interval: TimeInterval) -> Int {
        Int((max(0, interval) / 60).rounded(.up))
    }

    /// "10:27 AM" for 10:26:36: an arrival is never shown earlier than it is.
    public static func timeRoundedUp(_ date: Date, in zone: TimeZone? = nil) -> String {
        let seconds = date.timeIntervalSinceReferenceDate
        return time(Date(timeIntervalSinceReferenceDate: (seconds / 60).rounded(.up) * 60), in: zone)
    }

    /// "7.2 mi"
    public static func distance(meters: Int) -> String {
        let miles = Double(meters) / 1_609.344
        return miles < 10 ? String(format: "%.1f mi", miles) : String(format: "%.0f mi", miles)
    }

    /// "Updated 2:14 PM", or with the day when it was not today.
    public static func updated(_ date: Date, now: Date) -> String {
        let calendar = Calendar.gregorian(in: displayZone)
        if calendar.isDate(date, inSameDayAs: now) {
            return "Updated \(time(date))"
        }
        return "Updated \(shortDay(date)), \(time(date))"
    }

    /// "Today", "Tomorrow", or "Wed, Nov 11", in the display zone.
    public static func relativeDay(_ date: Date, now: Date) -> String {
        let calendar = Calendar.gregorian(in: displayZone)
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            return "Tomorrow"
        }
        return shortDay(date)
    }

    /// "5:15 PM" today, "tomorrow at 5:15 PM", or "Fri, Oct 30 at 5:15 PM", for the middle of a
    /// sentence.
    public static func dayAndTime(_ date: Date, now: Date) -> String {
        switch relativeDay(date, now: now) {
        case "Today": return time(date)
        case "Tomorrow": return "tomorrow at \(time(date))"
        case let day: return "\(day) at \(time(date))"
        }
    }

    /// "4:15 PM – 6:15 PM", naming the second day when the range crosses midnight.
    public static func timeRange(_ range: ClosedRange<Date>) -> String {
        optionTimes([range.lowerBound, range.upperBound], reference: range.lowerBound).joined(separator: " – ")
    }

    /// A departure window from two departure labels: "9:50–10:10 AM" when both are plain times
    /// with the same AM or PM, "11:50 AM–12:10 PM" when not, and whole labels when either names
    /// a day or a zone ("11:45 PM–Wed 12:15 AM", "1:15 AM PDT–1:15 AM PST") or is "now".
    public static func windowRange(_ first: String, _ last: String) -> String {
        let plain = "^[0-9]{1,2}:[0-9]{2} (AM|PM)$"
        if first.range(of: plain, options: .regularExpression) != nil,
           last.range(of: plain, options: .regularExpression) != nil,
           first.suffix(2) == last.suffix(2) {
            return "\(first.dropLast(3))–\(last)"
        }
        return "\(first)–\(last)"
    }

    /// "8:50–10:50 AM": a compared range in the window style, with days and zones only where
    /// the two ends need them.
    public static func compactTimeRange(_ range: ClosedRange<Date>) -> String {
        let labels = optionTimes([range.lowerBound, range.upperBound], reference: range.lowerBound)
        return windowRange(labels[0], labels[1])
    }

    /// Whole minutes between two arrivals as `timeRoundedUp` shows them, so the minutes a
    /// sentence names match the times on screen.
    public static func minutesBetweenShownArrivals(_ first: Date, _ second: Date) -> Int {
        let minute: TimeInterval = 60
        let shownFirst = (first.timeIntervalSinceReferenceDate / minute).rounded(.up)
        let shownSecond = (second.timeIntervalSinceReferenceDate / minute).rounded(.up)
        return Int(shownSecond - shownFirst)
    }

    /// Labels for a list of departure times: "5:30 PM", with the weekday when the day differs
    /// from `reference` ("Wed 12:15 AM"), and with the zone when two would otherwise read the
    /// same, as in the hour repeated when clocks fall back ("1:15 AM PDT", "1:15 AM PST").
    public static func optionTimes(_ dates: [Date], reference: Date) -> [String] {
        let calendar = Calendar.gregorian(in: displayZone)
        var labels = dates.map { date -> String in
            calendar.isDate(date, inSameDayAs: reference) ? time(date) : "\(weekday(date)) \(time(date))"
        }
        if Set(labels).count < labels.count {
            labels = zip(labels, dates).map { label, date in
                displayZone.abbreviation(for: date).map { "\(label) \($0)" } ?? label
            }
        }
        return labels
    }

    /// "Pacific Time (PST)"
    public static func zoneName(_ zone: TimeZone, at date: Date = Date()) -> String {
        let name = zone.localizedName(for: .generic, locale: locale) ?? zone.identifier
        if let abbreviation = zone.abbreviation(for: date), !abbreviation.hasPrefix("GMT") {
            return "\(name) (\(abbreviation))"
        }
        return name
    }
}
