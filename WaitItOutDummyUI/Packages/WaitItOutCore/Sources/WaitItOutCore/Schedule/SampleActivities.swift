import Foundation

/// The labeled sample schedule, loaded and cleared only from Settings. Fixed ids, so loading
/// twice adds nothing.
public enum SampleActivities {
    public static let morningClassID = UUID(uuidString: "5A3B1E00-0000-4000-8000-000000000001") ?? UUID()
    public static let afternoonLabID = UUID(uuidString: "5A3B1E00-0000-4000-8000-000000000002") ?? UUID()

    /// "Sample morning class" on Monday, Wednesday, and Friday 9:00 to 9:50 AM, arrive by 8:15
    /// AM; "Sample afternoon lab" on Tuesday and Thursday noon to 5:15 PM, arrive by 11:15 AM.
    /// Both start in the week of `today`.
    public static func make(today: LocalDate) -> [Activity] {
        let zone = ScheduleDefaults.campusTimeZone
        let calendar = Calendar.gregorian(in: zone)
        let sunday = today.adding(days: 1 - today.weekday(in: calendar), in: calendar)
        return [
            Activity(
                id: morningClassID,
                title: "Sample morning class",
                date: sunday.adding(days: 1, in: calendar),
                startTime: LocalTime(hour: 9, minute: 0),
                endTime: LocalTime(hour: 9, minute: 50),
                arrivalTime: LocalTime(hour: 8, minute: 15),
                timeZoneIdentifier: zone.identifier,
                destination: .campus,
                repeatWeekdays: [2, 4, 6],
                isSample: true
            ),
            Activity(
                id: afternoonLabID,
                title: "Sample afternoon lab",
                date: sunday.adding(days: 2, in: calendar),
                startTime: LocalTime(hour: 12, minute: 0),
                endTime: LocalTime(hour: 17, minute: 15),
                arrivalTime: LocalTime(hour: 11, minute: 15),
                timeZoneIdentifier: zone.identifier,
                destination: .campus,
                repeatWeekdays: [3, 5],
                isSample: true
            ),
        ]
    }
}
